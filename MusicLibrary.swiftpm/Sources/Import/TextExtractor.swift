import Foundation
import PDFKit
import UIKit
import Vision

/// Reads text from a PDF so Apple Intelligence can identify the piece.
/// Uses the PDF's own text layer when there is one, otherwise on-device text
/// recognition (Vision) for scanned pages. Lines keep their position on the
/// page so the heading, staff labels and footer can be told apart.
enum TextExtractor {
    /// - Parameter allowOCR: false skips text recognition (fast, but scans give no text).
    static func extractText(
        from url: URL, maxPages: Int = 2, maxCharacters: Int = 1500, allowOCR: Bool = true
    ) async -> String {
        await Task.detached(priority: .utility) {
            TextExtractor.extractSynchronously(
                from: url, maxPages: maxPages, maxCharacters: maxCharacters, allowOCR: allowOCR)
        }.value
    }

    static func extractSynchronously(from url: URL, maxPages: Int, maxCharacters: Int, allowOCR: Bool = true) -> String {
        guard let document = PDFDocument(url: url) else { return "" }
        let lines = lines(in: document, pages: 0..<min(maxPages, document.pageCount), allowOCR: allowOCR)
        return text(of: lines, maxCharacters: maxCharacters)
    }

    /// Positioned lines from the first pages, for labelling.
    static func extractLines(from url: URL, maxPages: Int = 2, allowOCR: Bool = true) async -> [TextLine] {
        await Task.detached(priority: .utility) {
            guard let document = PDFDocument(url: url) else { return [] }
            return TextExtractor.lines(in: document, pages: 0..<min(maxPages, document.pageCount), allowOCR: allowOCR)
        }.value
    }

    /// Plain text of lines, page by page, for the cached `extractedText`.
    static func text(of lines: [TextLine], maxCharacters: Int = 1500) -> String {
        let pages = Dictionary(grouping: lines, by: \.page).sorted { $0.key < $1.key }
        let chunks = pages.map { _, pageLines in
            pageLines.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map(\.text).joined(separator: "\n")
        }
        return String(chunks.joined(separator: "\n---\n").prefix(maxCharacters))
    }

    static func lines(in document: PDFDocument, pages: Range<Int>, allowOCR: Bool) -> [TextLine] {
        var result: [TextLine] = []
        for index in pages {
            guard let page = document.page(at: index) else { continue }
            var pageLines = textLayerLines(of: page, index: index)
            let layerText = pageLines.map(\.text).joined()
            if allowOCR && layerText.filter(\.isLetter).count < 40 {
                let recognized = recognizedLines(on: page, index: index)
                if recognized.map(\.text).joined().count > layerText.count { pageLines = recognized }
            }
            result += pageLines
        }
        return result
    }

    /// The top of each page in a range, for finding where pieces start in a collection.
    /// Cheap: the text layer when there is one, otherwise low-resolution recognition
    /// of just the top strip.
    static func topStrips(of document: PDFDocument, pages: Range<Int>, fraction: Double = 0.22) -> [TextLine] {
        var result: [TextLine] = []
        for index in pages {
            guard let page = document.page(at: index) else { continue }
            var lines = textLayerLines(of: page, index: index).filter { $0.y < fraction }
            if lines.map(\.text).joined().filter(\.isLetter).count < 6 {
                lines = recognizedLines(on: page, index: index, topFraction: fraction, width: 1100)
            }
            result += lines
        }
        return result
    }

    // MARK: - Text layer

    private static func textLayerLines(of page: PDFPage, index: Int) -> [TextLine] {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 0, bounds.height > 0,
              let selection = page.selection(for: bounds) else { return [] }
        return selection.selectionsByLine().compactMap { line -> TextLine? in
            guard let text = line.string.map(tidy), !text.isEmpty else { return nil }
            let box = line.bounds(for: page)
            return TextLine(
                text: text, page: index,
                x: Double((box.minX - bounds.minX) / bounds.width),
                y: Double((bounds.maxY - box.maxY) / bounds.height),
                width: Double(box.width / bounds.width),
                height: Double(box.height / bounds.height))
        }
    }

    // MARK: - Text recognition

    private static func recognizedLines(on page: PDFPage, index: Int, topFraction: Double = 1, width: CGFloat = 1800) -> [TextLine] {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 0, bounds.height > 0 else { return [] }
        let size = CGSize(width: width, height: width * bounds.height / bounds.width)
        guard var cgImage = page.thumbnail(of: size, for: .cropBox).cgImage else { return [] }
        let fraction = min(max(topFraction, 0.05), 1)
        if fraction < 1 {
            let crop = CGRect(x: 0, y: 0, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height) * fraction)
            guard let cropped = cgImage.cropping(to: crop) else { return [] }
            cgImage = cropped
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).compactMap { observation -> TextLine? in
            guard let text = observation.topCandidates(1).first?.string.trimmed, !text.isEmpty else { return nil }
            let box = observation.boundingBox  // Normalised, origin at the bottom left of the image.
            return TextLine(
                text: text, page: index,
                x: Double(box.minX),
                y: Double(1 - box.maxY) * fraction,
                width: Double(box.width),
                height: Double(box.height) * fraction)
        }
    }

    /// Collapses runs of spaces.
    private static func tidy(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).joined(separator: " ")
    }
}
