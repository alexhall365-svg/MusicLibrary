import Foundation
import SwiftData

/// One-off updates to existing libraries when the app's standards change.
@MainActor
enum LibraryMaintenance {
    private static let versionKey = "maintenance.version"
    /// 1: standard composer names, voicing, genres; IMSLP numbers removed.
    /// 2: names inside collections that aren't composers (lyrics, labels) removed,
    ///    and variants of one composer's name stored in their fullest form.
    /// 3: scores that were copied into a group are merged back into one score.
    private static let currentVersion = 3

    static func runIfNeeded(context: ModelContext) {
        let defaults = UserDefaults.standard
        let version = defaults.integer(forKey: versionKey)
        guard version < currentVersion else { return }
        let scores = (try? context.fetch(FetchDescriptor<Score>())) ?? []
        if version < 1 {
            for score in scores {
                let current = score.metadata
                let tidied = current.normalized()
                if tidied != current { score.metadata = tidied }
            }
            try? context.save()
        }
        defaults.set(currentVersion, forKey: versionKey)
        if version < 3 {
            mergeGroupCopies(scores, context: context)
        }
        if version < 2 {
            let remaining = (try? context.fetch(FetchDescriptor<Score>())) ?? []
            mergeComposerVariants(remaining, context: context)
            cleanCollectionNames(remaining.filter(\.isCollection), context: context)
        }
    }

    /// For a while, adding your own score to a group made a copy, so the same PDF
    /// was both in your library and in the group. Each pair becomes one score in
    /// the group: details the group's copy lacks are filled in from yours, your
    /// setlists point at it, and markings it lacks are brought over. Only groups
    /// you host are touched.
    private static func mergeGroupCopies(_ scores: [Score], context: ModelContext) {
        let fileManager = FileManager.default
        let paths = LibraryPaths.shared
        var removed = false
        for mine in scores where mine.isPersonal && !mine.contentHash.isEmpty {
            guard let group = scores.first(where: {
                $0.id != mine.id && $0.contentHash == mine.contentHash && !$0.isPersonal && CloudSync.shared.canEdit($0)
            }) else { continue }

            var merged = group.metadata
            let own = mine.metadata
            if merged.title.isEmpty { merged.title = own.title }
            if merged.composer.isEmpty { merged.composer = own.composer }
            if merged.catalogueNumber.isEmpty { merged.catalogueNumber = own.catalogueNumber }
            if merged.scoring.isEmpty { merged.scoring = own.scoring }
            if merged.key.isEmpty { merged.key = own.key }
            if merged.genre.isEmpty { merged.genre = own.genre }
            if merged.notes.isEmpty { merged.notes = own.notes }
            if merged.contents.isEmpty { merged.contents = own.contents }
            merged.tags = ScoreMetadata.normalizedTags(merged.tags + own.tags)
            merged.extra.merge(own.extra) { groupValue, _ in groupValue }
            group.metadata = merged

            for entry in mine.setlistEntries ?? [] { entry.score = group }
            mine.setlistEntries = []

            // Markings on pages the group's copy has none for.
            let source = paths.annotationsDirectory(for: mine.id)
            let destination = paths.annotationsDirectory(for: group.id)
            let files = (try? fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []
            for file in files where ["drawing", "marks"].contains(file.pathExtension) || file.lastPathComponent == AnnotationStore.extrasFileName {
                let target = destination.appendingPathComponent(file.lastPathComponent)
                if !fileManager.fileExists(atPath: target.path) {
                    try? fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                    try? fileManager.copyItem(at: file, to: target)
                }
            }
            if group.lastOpened == nil || (mine.lastOpened ?? .distantPast) > (group.lastOpened ?? .distantPast) {
                group.lastOpened = mine.lastOpened
                group.lastPageIndex = mine.lastPageIndex
            }
            LibraryActions.delete(mine, context: context)
            removed = true
        }
        if removed {
            NotificationCenter.default.post(name: AnnotationStore.didChange, object: nil)
            try? context.save()
        }
    }

    /// "Davies, Walford" and "Davies, H. Walford" become one name (the fullest),
    /// where they clearly mean the same person. Group music you can't edit is left alone.
    private static func mergeComposerVariants(_ scores: [Score], context: ModelContext) {
        let merged = ComposerNames.mergedNames(scores.map { ComposerNames.normalized($0.composer) })
        var changed = false
        for score in scores where CloudSync.shared.canEdit(score) {
            let current = ComposerNames.normalized(score.composer)
            if let fullest = merged[current], fullest != current {
                var metadata = score.metadata
                metadata.composer = fullest
                score.metadata = metadata
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    /// Checks composer and arranger names inside collections against the stricter
    /// rules, in the background (it needs the reference catalogue, which takes a
    /// moment to load), then saves any changes.
    private static func cleanCollectionNames(_ scores: [Score], context: ModelContext) {
        let items = scores.map { (id: $0.id, contents: $0.contents) }
        guard !items.isEmpty else { return }
        Task.detached(priority: .utility) {
            var cleaned: [UUID: [ContentsItem]] = [:]
            for (id, contents) in items {
                let tidied = contents.map { item -> ContentsItem in
                    var item = item
                    item.composer = CollectionDetector.cleanName(item.composer)
                    item.arranger = CollectionDetector.cleanName(item.arranger)
                    return item
                }
                if tidied != contents { cleaned[id] = tidied }
            }
            ReferenceCatalog.releaseShared()
            guard !cleaned.isEmpty else { return }
            await MainActor.run {
                for score in scores {
                    guard let contents = cleaned[score.id], !score.isDeleted, CloudSync.shared.canEdit(score) else { continue }
                    var metadata = score.metadata
                    metadata.contents = contents
                    score.metadata = metadata
                }
                try? context.save()
            }
        }
    }
}
