import Foundation
import PDFKit

/// Labels one score: reads the PDF (built-in title, positioned page text),
/// finds likely matches in the library and the reference catalogue, asks the
/// suggester, and (separately, only when a cheap check says so) looks for the
/// pieces inside a collection.
struct LabellingPipeline: Sendable {
    let suggester: any MetadataSuggester
    let headingReader: (any CollectionHeadingReader)?
    /// Titles and composers already in the user's library, matched first.
    let library: ReferenceCatalog

    struct Result: Sendable {
        var suggestion: MetadataSuggestion
        var extractedText: String
        var signals: CollectionDetector.Signals
        /// Seconds spent reading the PDF and asking the model.
        var seconds: Double

        var shouldScanForPieces: Bool { CollectionDetector.shouldScan(signals) }
    }

    /// A pipeline using Apple Intelligence, or nil when it isn't available.
    @MainActor
    static func appleIntelligence(library scores: [Score]) -> LabellingPipeline? {
        guard let suggester = AppleIntelligence.makeSuggester() else { return nil }
        let entries = scores.filter { !$0.title.isEmpty && !$0.composer.isEmpty && $0.labelStatus != .autoUncertain }
            .map { (title: $0.title, composer: $0.composer, catalogue: $0.catalogueNumber) }
        return LabellingPipeline(
            suggester: suggester,
            headingReader: AppleIntelligence.makeHeadingReader(),
            library: ReferenceCatalog(library: entries))
    }

    // MARK: - Labelling

    func label(fileURL: URL, fileName: String) async -> Result? {
        let start = Date()
        guard let reading = await Self.read(fileURL) else { return nil }
        var input = SuggestionInput(
            fileName: fileName,
            pdfTitle: reading.title,
            pdfAuthor: reading.author,
            extractedText: TextExtractor.text(of: reading.lines),
            sections: PageLayout.sections(of: reading.lines),
            pageCount: reading.pageCount)
        input.candidates = candidates(for: LabelPrompt.searchText(for: input))

        guard let suggestion = await suggester.suggest(for: input) else { return nil }

        var names = [NameCleaning.cleanFileName(fileName), suggestion.metadata.title]
        if let title = NameCleaning.usefulPDFTitle(reading.title) { names.append(title) }
        let signals = CollectionDetector.Signals(
            pageCount: reading.pageCount,
            bookmarkCount: reading.bookmarks.count,
            hasContentsPage: CollectionDetector.isContentsPage(reading.lines.filter { $0.page == 0 })
                || CollectionDetector.isContentsPage(reading.lines.filter { $0.page == 1 }),
            names: names,
            modelSaysSeveral: suggestion.mayBeCollection,
            numberedHeadingPages: reading.numberedHeadingPages)
        return Result(
            suggestion: suggestion,
            extractedText: input.extractedText ?? "",
            signals: signals,
            seconds: Date().timeIntervalSince(start))
    }

    /// Matches from the library first, then the reference catalogue.
    func candidates(for text: String) -> [ReferenceCatalog.Match] {
        var result = library.matches(in: text, limit: 3)
        for match in ReferenceCatalog.shared.matches(in: text, limit: 5) where !result.contains(where: {
            CollectionDetector.sameTitle($0.work.title, match.work.title)
                && ComposerNames.groupingKey($0.work.composer.name) == ComposerNames.groupingKey(match.work.composer.name)
        }) {
            result.append(match)
        }
        // When some matches have their composer on the page, the others are noise.
        if result.contains(where: \.composerFound) { result = result.filter(\.composerFound) }
        return Array(result.prefix(5))
    }

    // MARK: - Collections

    /// The pieces inside a collection, or an empty list for a single piece.
    func scanForPieces(fileURL: URL) async -> [ContentsItem] {
        // 1. Bookmarks: free.
        let document = await Self.open(fileURL)
        guard let document else { return [] }
        let bookmarks = Self.bookmarks(of: document)
        let fromBookmarks = CollectionDetector.contents(fromBookmarks: bookmarks)
        if !fromBookmarks.isEmpty { return CollectionDetector.finished(fromBookmarks) }

        let pageCount = min(document.pageCount, CollectionDetector.maximumPages)
        let strips = await Task.detached(priority: .utility) {
            TextExtractor.topStrips(of: document, pages: 0..<pageCount)
        }.value

        // 2. A printed contents page in the first few pages.
        for page in 0..<min(4, pageCount) {
            let lines = await Task.detached(priority: .utility) {
                TextExtractor.lines(in: document, pages: page..<(page + 1), allowOCR: true)
            }.value
            if CollectionDetector.isContentsPage(lines) {
                let entries = CollectionDetector.contentsEntries(in: lines)
                let offset = CollectionDetector.pageOffset(for: entries, topStrips: strips)
                let shifted = entries.map { item -> ContentsItem in
                    var item = item
                    if item.page > 0 { item.page = min(max(item.page + offset, 1), document.pageCount) }
                    return item
                }
                let finished = CollectionDetector.finished(shifted)
                if !finished.isEmpty { return finished }
            }
        }

        // 3. Headings at the top of each page.
        var items: [ContentsItem] = []
        let byPage = Dictionary(grouping: strips, by: \.page)
        for page in 0..<pageCount {
            guard let top = byPage[page], !top.isEmpty else { continue }
            let earlier = items.map(\.title)
            guard let heading = CollectionDetector.heading(in: top, previousTitle: earlier.last, earlierTitles: earlier) else { continue }
            if heading.isCertain {
                items.append(heading.item)
                continue
            }
            // A likely title with no composer or number: only kept if Apple Intelligence
            // agrees a new piece starts here, with the same title.
            guard let headingReader else { continue }
            let text = top.map(\.text).joined(separator: "\n")
            if var item = await headingReader.readHeading(text),
               CollectionDetector.sameTitle(item.title, heading.item.title) || CollectionDetector.overlaps(item.title, heading.item.title),
               !earlier.contains(where: { CollectionDetector.sameTitle($0, item.title) || CollectionDetector.overlaps($0, item.title) }) {
                item.title = heading.item.title
                item.page = page + 1
                items.append(item)
            }
        }
        return CollectionDetector.finished(items)
    }

    /// Turns a labelled collection into its final form: the contents, a title for
    /// the whole book, and the editor or "Various" as composer.
    static func applyContents(_ items: [ContentsItem], to suggestion: inout MetadataSuggestion, fileName: String, pdfTitle: String?) {
        guard !items.isEmpty else { return }
        var metadata = suggestion.metadata
        // The model often names the first piece; the book needs its own title.
        if metadata.title.isEmpty || items.contains(where: { CollectionDetector.sameTitle($0.title, metadata.title) }) {
            metadata.title = NameCleaning.usefulPDFTitle(pdfTitle) ?? NameCleaning.cleanFileName(fileName)
        }
        let editor = metadata.extra.removeValue(forKey: LabelConsistency.arrangerField) ?? ""
        metadata.composer = ScoreContents.collectionComposer(for: items, editor: editor)
        metadata.catalogueNumber = ""
        metadata.key = ""
        metadata.extra.removeValue(forKey: LabelConsistency.partOfField)
        metadata.contents = items
        suggestion.metadata = metadata.normalized()
        suggestion.flags.append("A collection of \(items.count) pieces – check the title and contents")
        suggestion.confidence["*"] = min(suggestion.confidence["*"] ?? 1, 0.6)
    }

    // MARK: - Reading the PDF

    struct Reading: Sendable {
        var pageCount: Int
        var title: String?
        var author: String?
        var lines: [TextLine]
        var bookmarks: [(title: String, pageIndex: Int)]
        var numberedHeadingPages: Int
    }

    private static func open(_ url: URL) async -> PDFDocument? {
        await Task.detached(priority: .utility) { PDFDocument(url: url) }.value
    }

    static func read(_ url: URL) async -> Reading? {
        await Task.detached(priority: .utility) {
            guard let document = PDFDocument(url: url) else { return nil }
            let attributes = document.documentAttributes
            let lines = TextExtractor.lines(in: document, pages: 0..<min(2, document.pageCount), allowOCR: true)
            // A quick look for numbered headings in the text layer (no recognition).
            var numbered = 0
            if document.pageCount >= CollectionDetector.minimumPages {
                for page in stride(from: 2, to: min(document.pageCount, 40), by: 1) {
                    guard let text = document.page(at: page)?.string?.prefix(80) else { continue }
                    if text.range(of: #"^\s*\d{1,3}[.)]\s+\p{L}{3,}"#, options: .regularExpression) != nil { numbered += 1 }
                }
            }
            return Reading(
                pageCount: document.pageCount,
                title: attributes?[PDFDocumentAttribute.titleAttribute] as? String,
                author: attributes?[PDFDocumentAttribute.authorAttribute] as? String,
                lines: lines,
                bookmarks: bookmarks(of: document),
                numberedHeadingPages: numbered)
        }.value
    }

    static func bookmarks(of document: PDFDocument) -> [(title: String, pageIndex: Int)] {
        guard let root = document.outlineRoot else { return [] }
        var result: [(title: String, pageIndex: Int)] = []
        func visit(_ outline: PDFOutline, depth: Int) {
            for index in 0..<outline.numberOfChildren {
                guard let child = outline.child(at: index) else { continue }
                if let label = child.label?.trimmed, !label.isEmpty,
                   let page = child.destination?.page {
                    result.append((title: label, pageIndex: document.index(for: page)))
                }
                if depth < 1 { visit(child, depth: depth + 1) }
            }
        }
        visit(root, depth: 0)
        return result
    }
}

extension ReferenceCatalog {
    /// A small catalogue made from the library's own titles and composers.
    init(library entries: [(title: String, composer: String, catalogue: String)]) {
        var lines: [String] = []
        var composerRows: [String: Int] = [:]
        for entry in entries {
            let composer = ComposerNames.normalized(entry.composer)
            guard !composer.isEmpty, !["Various", "Anonymous", "Traditional"].contains(composer) else { continue }
            let parts = composer.split(separator: ",", maxSplits: 1).map { String($0).trimmed }
            let key = ComposerNames.fold(composer)
            let row: Int
            if let existing = composerRows[key] {
                row = existing
            } else {
                row = composerRows.count
                composerRows[key] = row
                lines.append("C\t\(parts[0])\t\(parts.count > 1 ? parts[1] : "")\t\t")
            }
            let title = entry.title.replacingOccurrences(of: "\t", with: " ")
            lines.append("W\t\(row)\t\(title)\t\(entry.catalogue)\t")
        }
        self.init(tsv: lines.joined(separator: "\n"))
    }
}
