import UIKit
import PDFKit
import PencilKit

/// Makes PDFs to share, print or save: one score, a folder of scores or a
/// setlist, as one combined PDF or one file per score, with or without markings.
///
/// Every page of a PDF is the same size (A4 or Letter, see `ExportPageLayout`),
/// with each page scaled to fit. The music stays as sharp as the original (pages
/// are copied as vectors), except very heavy scans, which are redrawn at 200 dpi
/// to keep the file a sensible size. Markings are drawn on top as images cropped
/// to the ink.
enum ScoreExporter {
    /// What one score needs for export, read on the main actor.
    struct Item: Sendable {
        let id: UUID
        let fileName: String
        let fileURL: URL
        let pageCount: Int
    }

    struct Options: Sendable {
        var myMarkings = true
        var directorMarkings = true
        /// One PDF for everything, or one per score.
        var combine = false
        /// The combined file's name (without ".pdf").
        var combinedName = "Scores"
    }

    enum ExportError: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "\"\(name)\" couldn't be read."
            }
        }
    }

    @MainActor
    static func items(for scores: [Score]) -> [Item] {
        var used: [String: Int] = [:]
        return scores.map { score in
            var name = safeFileName(score.displayTitle)
            let count = (used[name.lowercased()] ?? 0) + 1
            used[name.lowercased()] = count
            if count > 1 { name += " (\(count))" }
            return Item(id: score.id, fileName: name, fileURL: score.fileURL, pageCount: score.pageCount)
        }
    }

    /// Writes the PDFs to a fresh temporary folder and returns their URLs.
    /// Runs off the main thread; `progress` reports pages done and total.
    static func export(
        _ items: [Item], options: Options,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> [URL] {
        try await Task.detached(priority: .userInitiated) {
            let folder = LibraryPaths.shared.exportsDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let total = max(items.reduce(0) { $0 + max($1.pageCount, 1) }, 1)
            var done = 0

            let withMarkings = options.myMarkings || options.directorMarkings
            if options.combine && items.count > 1 {
                let url = folder.appendingPathComponent(safeFileName(options.combinedName) + ".pdf")
                try render(items, to: url, options: options) { done += 1; progress(done, total) }
                return [url]
            }
            var urls: [URL] = []
            for item in items {
                let url = folder.appendingPathComponent(item.fileName + ".pdf")
                if (withMarkings && hasMarkings(item, options: options)) || !canShareAsIs(item) {
                    try render([item], to: url, options: options) { done += 1; progress(done, total) }
                } else {
                    // Untouched, one page size and not too heavy: share the original file itself.
                    try FileManager.default.copyItem(at: item.fileURL, to: url)
                    done += max(item.pageCount, 1)
                    progress(done, total)
                }
                urls.append(url)
            }
            return urls
        }.value
    }

    /// Removes files from earlier exports.
    static func clearOldExports() {
        try? FileManager.default.removeItem(at: LibraryPaths.shared.exportsDirectory)
    }

    // MARK: - Rendering

    private static func render(_ items: [Item], to url: URL, options: Options, pageDone: () -> Void) throws {
        let store = AnnotationStore()
        let documents: [(item: Item, document: PDFDocument, heavy: Bool)] = try items.map { item in
            guard let document = PDFDocument(url: item.fileURL) else { throw ExportError.unreadable(item.fileName) }
            let heavy = ExportPageLayout.isHeavy(fileBytes: fileSize(item.fileURL), pageCount: document.pageCount)
            return (item, document, heavy)
        }
        let target = ExportPageLayout.targetSize(for: documents.flatMap { pageSizes($0.document) })
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextCreator as String: AppConfig.displayName]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: target), format: format)

        try renderer.writePDF(to: url) { context in
            for (item, document, heavy) in documents {
                for index in 0..<document.pageCount {
                    autoreleasepool {
                        guard let page = document.page(at: index) else { return }
                        let size = PageRenderer.displaySize(of: page)
                        let bounds = CGRect(origin: .zero, size: size)
                        context.beginPage(withBounds: CGRect(origin: .zero, size: target), pageInfo: [:])
                        let cg = context.cgContext

                        // Scale the page to fit the export's page size, centred.
                        // Everything below is drawn in the page's own coordinates.
                        let frame = ExportPageLayout.fit(size, in: target)
                        cg.saveGState()
                        cg.translateBy(x: frame.minX, y: frame.minY)
                        cg.scaleBy(x: frame.width / size.width, y: frame.height / size.height)

                        if heavy, let image = jpegImage(of: page, size: size) {
                            UIImage(cgImage: image).draw(in: bounds)
                        } else {
                            // The page itself, as vectors. PDF coordinates start at
                            // the bottom left, so flip; PDFKit applies the rotation.
                            cg.saveGState()
                            cg.translateBy(x: 0, y: size.height)
                            cg.scaleBy(x: 1, y: -1)
                            page.draw(with: .cropBox, to: cg)
                            cg.restoreGState()
                        }

                        // Markings, in page coordinates: the director's under yours,
                        // as in the reader. Only layers that are showing are included.
                        var ink = PKDrawing()
                        var marks: [PageMark] = []
                        if options.directorMarkings {
                            let layers = visibleLayers(store, item.id, index, director: true)
                            layers.drawings.forEach { ink.append($0) }
                            marks += layers.marks
                        }
                        if options.myMarkings {
                            let layers = visibleLayers(store, item.id, index, director: false)
                            layers.drawings.forEach { ink.append($0) }
                            marks += layers.marks
                        }
                        // One image per page, just around the ink, rather than a
                        // full-page image for every layer.
                        if !ink.strokes.isEmpty,
                           let rect = ExportPageLayout.markingsRect(inkBounds: ink.bounds, page: bounds) {
                            image(of: ink, in: rect).draw(in: rect)
                        }
                        for mark in marks { draw(mark) }
                        cg.restoreGState()
                        pageDone()
                    }
                }
            }
        }
    }

    /// Whether a score can be shared as its original file: every page already
    /// the export page size, and not so heavy that it should be slimmed down.
    private static func canShareAsIs(_ item: Item) -> Bool {
        guard let document = PDFDocument(url: item.fileURL) else { return true }
        guard !ExportPageLayout.isHeavy(fileBytes: fileSize(item.fileURL), pageCount: document.pageCount) else { return false }
        let sizes = pageSizes(document)
        return ExportPageLayout.allMatch(sizes, ExportPageLayout.targetSize(for: sizes))
    }

    private static func pageSizes(_ document: PDFDocument) -> [CGSize] {
        (0..<document.pageCount).compactMap { document.page(at: $0).map(PageRenderer.displaySize(of:)) }
    }

    private static func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// A heavy scanned page redrawn as a JPEG at `ExportPageLayout.rasterDPI`.
    /// Made from JPEG data, so the PDF stores it as a JPEG.
    private static func jpegImage(of page: PDFPage, size: CGSize) -> CGImage? {
        let scale = ExportPageLayout.rasterDPI / 72
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: pixels, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pixels))
            let cg = context.cgContext
            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            page.draw(with: .cropBox, to: cg)
        }
        guard let data = image.jpegData(compressionQuality: ExportPageLayout.jpegQuality),
              let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The strokes and stamps/text of every layer that isn't hidden.
    private static func visibleLayers(
        _ store: AnnotationStore, _ scoreID: UUID, _ page: Int, director: Bool
    ) -> (drawings: [PKDrawing], marks: [PageMark]) {
        let hidden = store.loadExtras(scoreID: scoreID, director: director).hiddenLayerIDs
        let pageMarks = store.loadMarks(scoreID: scoreID, page: page, director: director)
        var drawings: [PKDrawing] = []
        if !hidden.contains(AnnotationLayer.mainID) {
            drawings.append(director
                ? store.loadDirectorDrawing(scoreID: scoreID, page: page)
                : store.loadDrawing(scoreID: scoreID, page: page))
        }
        for id in pageMarks.layerDrawings.keys.sorted() where !hidden.contains(id) {
            if let data = pageMarks.layerDrawings[id], let drawing = try? PKDrawing(data: data) { drawings.append(drawing) }
        }
        return (drawings, pageMarks.items.filter { !hidden.contains($0.layer) })
    }

    /// A stamp or text, as in the reader, in page coordinates.
    private static func draw(_ mark: PageMark) {
        let font: UIFont
        if mark.kind == .stamp && MusicStamps.isDynamic(mark.text) {
            font = UIFont(name: "TimesNewRomanPS-BoldItalicMT", size: mark.size) ?? .italicSystemFont(ofSize: mark.size)
        } else {
            font = .systemFont(ofSize: mark.size, weight: mark.kind == .stamp ? .semibold : .medium)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let text = NSAttributedString(string: mark.text, attributes: [
            .font: font,
            .foregroundColor: (InkColor(rawValue: mark.color) ?? .black).uiColor,
            .paragraphStyle: paragraph,
        ])
        let size = text.boundingRect(with: CGSize(width: 400, height: 400), options: [.usesLineFragmentOrigin], context: nil).size
        text.draw(in: CGRect(x: mark.x - size.width / 2 - 2, y: mark.y - size.height / 2 - 1,
                             width: size.width + 4, height: size.height + 2))
    }

    /// Ink is drawn in light mode so colours match the page, not dark mode.
    private static func image(of drawing: PKDrawing, in bounds: CGRect) -> UIImage {
        var result = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            result = drawing.image(from: bounds, scale: 3)
        }
        return result
    }

    private static func hasMarkings(_ item: Item, options: Options) -> Bool {
        let store = AnnotationStore()
        let folder = store.paths.annotationsDirectory(for: item.id)
        let fileManager = FileManager.default
        if options.myMarkings,
           ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .contains(where: { ["drawing", "marks"].contains($0.pathExtension) }) {
            return true
        }
        if options.directorMarkings,
           ((try? fileManager.contentsOfDirectory(
                at: folder.appendingPathComponent("director", isDirectory: true), includingPropertiesForKeys: nil)) ?? [])
            .contains(where: { ["drawing", "marks"].contains($0.pathExtension) }) {
            return true
        }
        return false
    }

    /// A name that's safe as a file name everywhere (Files, Mail, Windows).
    static func safeFileName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = name.components(separatedBy: banned).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let short = String(cleaned.prefix(120))
        return short.isEmpty ? "Score" : short
    }
}
