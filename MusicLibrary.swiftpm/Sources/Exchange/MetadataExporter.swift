import Foundation
import PDFKit

/// One prepared export: the JSON file, and for an anthology the PDF of its page
/// tops that goes with it.
struct ExportedFile: Identifiable {
    let id = UUID()
    let json: URL
    var pageImages: URL?
    /// The PDF the page images are made from.
    var source: URL?
    /// The anthology's title, for the list.
    var title: String?

    /// Everything to share together in one chat.
    var items: [URL] { [json] + (pageImages.map { [$0] } ?? []) }
}

/// Writes scores to JSON files in the import format, for labelling with an
/// external AI assistant or for editing elsewhere and importing back.
@MainActor
enum MetadataExporter {
    /// Books of several pieces need the assistant to see every page, so they get
    /// their own file with page images: those already known to be collections,
    /// long scores, and medium ones whose name sounds like a collection.
    static func isLikelyAnthology(_ score: Score) -> Bool {
        if score.isCollection { return true }
        if score.pageCount >= 12 { return true }
        let names = [score.displayTitle, NameCleaning.cleanFileName(score.originalFileName)]
        return score.pageCount >= CollectionDetector.minimumPages && names.contains(where: CollectionDetector.soundsLikeCollection)
    }

    /// Each score's PDF title (when useful), read in the background: opening
    /// hundreds of PDFs would otherwise stop the app responding.
    static func pdfTitles(for scores: [Score]) async -> [UUID: String] {
        let files = scores.map { ($0.id, $0.fileURL) }
        return await Task.detached(priority: .userInitiated) {
            var titles: [UUID: String] = [:]
            for (id, url) in files {
                autoreleasepool {
                    if let document = PDFDocument(url: url),
                       let title = NameCleaning.usefulPDFTitle(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String) {
                        titles[id] = title
                    }
                }
            }
            return titles
        }.value
    }

    static func entry(for score: Score, includeText: Bool, pageImages: String? = nil, pdfTitles: [UUID: String] = [:]) -> ExchangeEntry {
        let pdfTitle = includeText ? pdfTitles[score.id] : nil
        // Existing contents of an anthology are included, so they can be corrected.
        let metadata = ExchangeMetadata(score.metadata)
        return ExchangeEntry(
            id: score.id.uuidString,
            file: score.originalFileName,
            sha256: score.contentHash,
            pageCount: score.pageCount,
            text: includeText ? (score.extractedText ?? "") : nil,
            pdfTitle: pdfTitle,
            metadata: metadata,
            pageImages: pageImages
        )
    }

    /// Writes JSON files to a temporary folder. With page text (for labelling),
    /// likely anthologies each get a file of their own, paired with page images
    /// that the caller then writes (see `PageTopsSheet`).
    static func writeFiles(
        for scores: [Score],
        includeText: Bool,
        batchSize: Int?,
        fileStem: String,
        pdfTitles: [UUID: String] = [:]
    ) throws -> [ExportedFile] {
        let directory = LibraryPaths.shared.exportsDirectory
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let date = formatter.string(from: Date())
        let anthologies = includeText ? scores.filter(isLikelyAnthology) : []
        let others = scores.filter { score in !anthologies.contains { $0.id == score.id } }

        var files: [ExportedFile] = []
        let size = max(batchSize ?? others.count, 1)
        let chunks = stride(from: 0, to: others.count, by: size).map { Array(others[$0..<min($0 + size, others.count)]) }
        for (index, chunk) in chunks.enumerated() {
            let name = chunks.count > 1
                ? "\(fileStem) \(date) part \(index + 1) of \(chunks.count).json"
                : "\(fileStem) \(date).json"
            let url = directory.appendingPathComponent(name)
            try write(chunk.map { entry(for: $0, includeText: includeText, pdfTitles: pdfTitles) }, includeText: includeText, to: url)
            files.append(ExportedFile(json: url))
        }

        for score in anthologies {
            let base = safeName(score.displayTitle)
            let imagesName = "\(base) page tops.pdf"
            let url = directory.appendingPathComponent("\(base) \(date).json")
            try write([entry(for: score, includeText: true, pageImages: imagesName, pdfTitles: pdfTitles)], includeText: true, to: url)
            files.append(ExportedFile(
                json: url, pageImages: directory.appendingPathComponent(imagesName),
                source: score.fileURL, title: score.displayTitle))
        }
        return files
    }

    private static func write(_ entries: [ExchangeEntry], includeText: Bool, to url: URL) throws {
        let file = MetadataExchangeFile(
            scores: entries,
            generator: "\(AppConfig.displayName) \(AppConfig.version)",
            instructionsForAI: includeText ? ExternalAIInstructions.labelling : nil
        )
        try MetadataExchangeCodec.encode(file).write(to: url, options: .atomic)
    }

    /// A title usable as a file name.
    private static func safeName(_ text: String) -> String {
        let cleaned = text.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: " ")
        let trimmed = String(cleaned.trimmed.prefix(60))
        return trimmed.isEmpty ? "Anthology" : trimmed
    }
}
