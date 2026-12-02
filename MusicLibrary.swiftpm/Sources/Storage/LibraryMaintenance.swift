import Foundation
import SwiftData

/// One-off updates to existing libraries when the app's standards change.
@MainActor
enum LibraryMaintenance {
    private static let versionKey = "maintenance.version"
    /// 1: standard composer names, voicing, genres; IMSLP numbers removed.
    /// 2: names inside collections that aren't composers (lyrics, labels) removed.
    private static let currentVersion = 2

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
        if version < 2 {
            cleanCollectionNames(scores.filter(\.isCollection), context: context)
        }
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
