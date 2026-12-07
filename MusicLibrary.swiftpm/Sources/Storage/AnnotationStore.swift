import Foundation
import PencilKit

/// Stores PencilKit drawings per page, separately from the PDF, in PDF page
/// coordinates (points), so they line up at any display size.
///
/// Layout: Annotations/<score id>/page-<index>.drawing
/// (A future layers feature can add page-<index>.<layer>.drawing files alongside.)
struct AnnotationStore {
    var paths: LibraryPaths = .shared

    /// Posted after annotations are saved or deleted on this device (for sync).
    static let didChange = Notification.Name("AnnotationStore.didChange")
    /// Posted after annotations arrive from another device. `object` is the score ID.
    static let remoteDidChange = Notification.Name("AnnotationStore.remoteDidChange")

    static func postRemoteChange(scoreID: UUID, page: Int) {
        NotificationCenter.default.post(name: remoteDidChange, object: scoreID, userInfo: ["page": page])
    }

    struct Page {
        let scoreID: UUID
        let page: Int
        let url: URL
    }

    /// Every annotated page on the device.
    func allPages() -> [Page] {
        let fileManager = FileManager.default
        let folders = (try? fileManager.contentsOfDirectory(
            at: paths.annotationsDirectory, includingPropertiesForKeys: nil)) ?? []
        var pages: [Page] = []
        for folder in folders {
            guard let scoreID = UUID(uuidString: folder.lastPathComponent) else { continue }
            let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "drawing" {
                let name = file.deletingPathExtension().lastPathComponent
                guard name.hasPrefix("page-"), let page = Int(name.dropFirst(5)) else { continue }
                pages.append(Page(scoreID: scoreID, page: page, url: file))
            }
        }
        return pages
    }

    // MARK: Director's markings

    /// The group owner's markings on a group score, as received by a member.
    /// Read-only on the member's device; never uploaded from it.
    /// Layout: Annotations/<score id>/director/page-<index>.drawing
    func directorFileURL(scoreID: UUID, page: Int) -> URL {
        paths.annotationsDirectory(for: scoreID)
            .appendingPathComponent("director", isDirectory: true)
            .appendingPathComponent("page-\(page).drawing")
    }

    func loadDirectorDrawing(scoreID: UUID, page: Int) -> PKDrawing {
        guard let data = try? Data(contentsOf: directorFileURL(scoreID: scoreID, page: page)),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    func removeDirectorFile(scoreID: UUID, page: Int) {
        try? FileManager.default.removeItem(at: directorFileURL(scoreID: scoreID, page: page))
        Self.postRemoteChange(scoreID: scoreID, page: page)
    }

    /// Whether members see the director's markings (a setting in iCloud & Groups).
    static let showDirectorKey = "groups.showDirectorMarkings"
    static var showsDirectorMarkings: Bool {
        UserDefaults.standard.object(forKey: showDirectorKey) as? Bool ?? true
    }

    /// Deletes one page's annotations without announcing a local change.
    func removeFile(scoreID: UUID, page: Int) {
        try? FileManager.default.removeItem(at: fileURL(scoreID: scoreID, page: page))
        Self.postRemoteChange(scoreID: scoreID, page: page)
    }

    func fileURL(scoreID: UUID, page: Int) -> URL {
        paths.annotationsDirectory(for: scoreID).appendingPathComponent("page-\(page).drawing")
    }

    func loadDrawing(scoreID: UUID, page: Int) -> PKDrawing {
        guard let data = try? Data(contentsOf: fileURL(scoreID: scoreID, page: page)),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    func save(_ drawing: PKDrawing, scoreID: UUID, page: Int) {
        let url = fileURL(scoreID: scoreID, page: page)
        defer { NotificationCenter.default.post(name: Self.didChange, object: scoreID) }
        if drawing.strokes.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try drawing.dataRepresentation().write(to: url, options: .atomic)
        } catch {
            print("Could not save annotations: \(error)")
        }
    }

    func hasAnnotations(for scoreID: UUID) -> Bool {
        let contents = try? FileManager.default.contentsOfDirectory(
            at: paths.annotationsDirectory(for: scoreID), includingPropertiesForKeys: nil)
        // Your own pages only (not a "director" folder of someone else's markings).
        return (contents ?? []).contains { ["drawing", "marks"].contains($0.pathExtension) }
    }

    // MARK: Stamps, text, layers (extra files)

    /// Files beside the drawings that sync the same way: `page-<n>.marks`
    /// (stamps, text, extra layers) and `score.extras` (the layer list).
    static let extrasFileName = "score.extras"

    static func marksFileName(page: Int) -> String { "page-\(page).marks" }

    /// The page a file belongs to, or nil for the score-wide file.
    static func page(ofExtraFile name: String) -> Int? {
        guard name.hasPrefix("page-"), name.hasSuffix(".marks") else { return nil }
        return Int(name.dropFirst(5).dropLast(6))
    }

    static func isExtraFileName(_ name: String) -> Bool {
        name == extrasFileName || page(ofExtraFile: name) != nil
    }

    struct ExtraFile {
        let scoreID: UUID
        let name: String
        let url: URL
    }

    /// Every stamps/text/layers file of your own on the device.
    func allExtraFiles() -> [ExtraFile] {
        let fileManager = FileManager.default
        let folders = (try? fileManager.contentsOfDirectory(
            at: paths.annotationsDirectory, includingPropertiesForKeys: nil)) ?? []
        var result: [ExtraFile] = []
        for folder in folders {
            guard let scoreID = UUID(uuidString: folder.lastPathComponent) else { continue }
            let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where Self.isExtraFileName(file.lastPathComponent) {
                result.append(ExtraFile(scoreID: scoreID, name: file.lastPathComponent, url: file))
            }
        }
        return result
    }

    func extraFileURL(scoreID: UUID, name: String, director: Bool = false) -> URL {
        var folder = paths.annotationsDirectory(for: scoreID)
        if director { folder = folder.appendingPathComponent("director", isDirectory: true) }
        return folder.appendingPathComponent(name)
    }

    func loadMarks(scoreID: UUID, page: Int, director: Bool = false) -> PageMarks {
        let url = extraFileURL(scoreID: scoreID, name: Self.marksFileName(page: page), director: director)
        return (try? Data(contentsOf: url)).flatMap(PageMarks.decode) ?? PageMarks()
    }

    func saveMarks(_ marks: PageMarks, scoreID: UUID, page: Int) {
        writeExtra(marks.isEmpty ? nil : marks.encoded(), scoreID: scoreID, name: Self.marksFileName(page: page))
    }

    func loadExtras(scoreID: UUID, director: Bool = false) -> ScoreExtras {
        let url = extraFileURL(scoreID: scoreID, name: Self.extrasFileName, director: director)
        return (try? Data(contentsOf: url)).flatMap(ScoreExtras.decode) ?? ScoreExtras()
    }

    func saveExtras(_ extras: ScoreExtras, scoreID: UUID) {
        writeExtra(extras.isDefault ? nil : extras.encoded(), scoreID: scoreID, name: Self.extrasFileName)
    }

    /// Writes (or with nil, removes) one of your own extra files and announces it for sync.
    private func writeExtra(_ data: Data?, scoreID: UUID, name: String) {
        let url = extraFileURL(scoreID: scoreID, name: name)
        defer { NotificationCenter.default.post(name: Self.didChange, object: scoreID) }
        guard let data else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Removes an extra file that was deleted on another device (or by the director).
    func removeExtraFile(scoreID: UUID, name: String, director: Bool) {
        try? FileManager.default.removeItem(at: extraFileURL(scoreID: scoreID, name: name, director: director))
        Self.postRemoteChange(scoreID: scoreID, page: Self.page(ofExtraFile: name) ?? -1)
    }

    /// Notification `userInfo` page for changes to the score-wide file.
    static let allPages = -1

    func deleteAll(for scoreID: UUID) {
        try? FileManager.default.removeItem(at: paths.annotationsDirectory(for: scoreID))
        NotificationCenter.default.post(name: Self.didChange, object: scoreID)
    }
}
