import Foundation
import PDFKit
import PencilKit
import SwiftData

/// Applies page edits (reorder, delete, rotate, crop) to a score's PDF, and moves
/// everything that refers to its pages along with them: your markings, stamps,
/// text and links, bookmarks, the contents of a collection, setlist start pages
/// and the reading position.
@MainActor
enum PageEditing {
    enum EditError: LocalizedError {
        case unreadable, noPages, writeFailed

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The PDF couldn't be opened."
            case .noPages: return "A score needs at least one page."
            case .writeFailed: return "The edited PDF couldn't be saved."
            }
        }
    }

    /// Returns the new index of each original page, for the reader to follow.
    /// The PDF and markings are rewritten in the background, so the app never
    /// stops responding however long the score is.
    @discardableResult
    static func apply(_ edits: [PageEdit], to score: Score, context: ModelContext) async throws -> (Int) -> Int {
        guard !edits.isEmpty else { throw EditError.noPages }
        let url = score.fileURL
        let scoreID = score.id
        Diagnostics.note("Editing pages: \(edits.count) pages")
        defer { Diagnostics.note("Editing pages finished") }
        let rewritten = try await Task.detached(priority: .userInitiated) {
            try rewrite(edits, url: url, scoreID: scoreID)
        }.value
        let originalCount = rewritten.originalCount
        let mapPage = { (old: Int) in PageArrangement.newIndex(of: old, in: edits, originalCount: originalCount) }
        // The score may have been deleted meanwhile (e.g. by sync).
        guard score.modelContext != nil else { return mapPage }

        // 3. Everything else that points at pages.
        var metadata = score.metadata
        if !metadata.contents.isEmpty {
            metadata.contents = metadata.contents.map { item in
                var item = item
                if item.page > 0 { item.page = mapPage(item.page - 1) + 1 }
                return item
            }
            score.metadata = metadata
        }
        for entry in score.setlistEntries ?? [] {
            if let start = entry.startPage, start > 0 { entry.startPage = mapPage(start - 1) + 1 }
        }
        score.lastPageIndex = mapPage(score.lastPageIndex)
        score.pageCount = rewritten.newCount
        score.contentHash = rewritten.hash ?? score.contentHash
        score.extractedText = nil

        ThumbnailCache.shared.remove(score.id)
        PageImageStore.shared.remove(scoreID: score.id)
        PageRenderer.forgetMargins(scoreID: score.id)
        try? context.save()
        return mapPage
    }

    /// Writes the edited PDF in place of the old one and moves the markings.
    /// Runs off the main thread.
    nonisolated private static func rewrite(
        _ edits: [PageEdit], url: URL, scoreID: UUID
    ) throws -> (originalCount: Int, newCount: Int, hash: String?) {
        guard let original = PDFDocument(url: url) else { throw EditError.unreadable }
        let originalCount = original.pageCount
        let mapPage = { (old: Int) in PageArrangement.newIndex(of: old, in: edits, originalCount: originalCount) }

        // Sizes of the original pages as shown, for moving markings.
        var sizes: [Int: CGSize] = [:]
        for index in 0..<originalCount {
            if let page = original.page(at: index) { sizes[index] = PageRenderer.displaySize(of: page) }
        }

        // 1. The new PDF.
        let edited = PDFDocument()
        for (position, edit) in edits.enumerated() {
            guard let source = original.page(at: edit.source), let page = source.copy() as? PDFPage else { continue }
            let rotation = (page.rotation + edit.rotation) % 360
            page.rotation = rotation
            if let crop = edit.crop {
                let box = page.bounds(for: .cropBox)
                page.setBounds(PageArrangement.pdfCropBox(box: box, totalRotation: rotation, crop: crop), for: .cropBox)
            }
            edited.insert(page, at: position)
        }
        guard edited.pageCount == edits.count else { throw EditError.writeFailed }
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".editing-\(UUID().uuidString).pdf")
        guard edited.write(to: temporary) else { throw EditError.writeFailed }
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw EditError.writeFailed
        }

        // 2. Markings follow their pages.
        moveMarkings(scoreID: scoreID, edits: edits, sizes: sizes, mapPage: mapPage)
        return (originalCount, edits.count, try? FileHasher.sha256(of: url))
    }

    /// Rewrites your drawings, stamps, text and links (and the layer list's
    /// bookmarks) at their pages' new positions, turned and shifted to match.
    nonisolated private static func moveMarkings(scoreID: UUID, edits: [PageEdit], sizes: [Int: CGSize], mapPage: (Int) -> Int) {
        let store = AnnotationStore()
        let originalPages = Set(sizes.keys)
        var drawings: [Int: PKDrawing] = [:]
        var marks: [Int: PageMarks] = [:]
        for page in originalPages {
            let drawing = store.loadDrawing(scoreID: scoreID, page: page)
            if !drawing.strokes.isEmpty { drawings[page] = drawing }
            let pageMarks = store.loadMarks(scoreID: scoreID, page: page)
            if !pageMarks.isEmpty { marks[page] = pageMarks }
        }

        // Clear the old files, then write each kept page's markings in its new place.
        for page in drawings.keys { store.save(PKDrawing(), scoreID: scoreID, page: page) }
        for page in marks.keys { store.saveMarks(PageMarks(), scoreID: scoreID, page: page) }
        for (position, edit) in edits.enumerated() {
            let size = sizes[edit.source] ?? CGSize(width: 595, height: 842)
            let map = PageArrangement.markingsMap(width: Double(size.width), height: Double(size.height), edit: edit)
            let transform = CGAffineTransform(a: map.a, b: map.b, c: map.c, d: map.d, tx: map.tx, ty: map.ty)
            if let drawing = drawings[edit.source] {
                store.save(map.isIdentity ? drawing : drawing.transformed(using: transform), scoreID: scoreID, page: position)
            }
            if var pageMarks = marks[edit.source] {
                pageMarks.items = pageMarks.items.map { item in
                    var item = item
                    let point = map.apply(x: item.x, y: item.y)
                    item.x = point.x
                    item.y = point.y
                    if let target = item.target {
                        item.target = mapPage(target)
                        if item.kind == .link { item.text = PageMark.linkTitle(target: mapPage(target)) }
                    }
                    return item
                }
                if !map.isIdentity {
                    pageMarks.layerDrawings = pageMarks.layerDrawings.compactMapValues { data in
                        (try? PKDrawing(data: data))?.transformed(using: transform).dataRepresentation()
                    }
                }
                store.saveMarks(pageMarks, scoreID: scoreID, page: position)
            }
        }

        var extras = store.loadExtras(scoreID: scoreID)
        if !extras.bookmarks.isEmpty {
            extras.bookmarks = extras.bookmarks.map { bookmark in
                var bookmark = bookmark
                bookmark.page = mapPage(bookmark.page)
                return bookmark
            }
            store.saveExtras(extras, scoreID: scoreID)
        }
    }
}
