import XCTest
import PDFKit
import UIKit
@testable import MusicLibrary

final class ExportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        ScoreExporter.clearOldExports()
    }

    private func makePDF(pages: Int) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: url) { context in
            for page in 0..<pages {
                context.beginPage()
                ("Page \(page + 1)" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: nil)
            }
        }
        return url
    }

    func testSafeFileNames() {
        XCTAssertEqual(ScoreExporter.safeFileName("Evensong: Advent / Sunday"), "Evensong Advent Sunday")
        XCTAssertEqual(ScoreExporter.safeFileName("  "), "Score")
    }

    func testCombinedExportKeepsEveryPageInOrder() async throws {
        let a = ScoreExporter.Item(id: UUID(), fileName: "Introit", fileURL: try makePDF(pages: 2), pageCount: 2)
        let b = ScoreExporter.Item(id: UUID(), fileName: "Anthem", fileURL: try makePDF(pages: 3), pageCount: 3)
        var options = ScoreExporter.Options()
        options.combine = true
        options.combinedName = "Advent Service"
        let urls = try await ScoreExporter.export([a, b], options: options) { _, _ in }
        XCTAssertEqual(urls.map(\.lastPathComponent), ["Advent Service.pdf"])
        XCTAssertEqual(PDFDocument(url: urls[0])?.pageCount, 5)
        XCTAssertEqual(PDFDocument(url: urls[0])?.page(at: 2)?.string?.contains("Page 1"), true)
    }

    func testSeparateExportMakesOneFilePerScore() async throws {
        let a = ScoreExporter.Item(id: UUID(), fileName: "Introit", fileURL: try makePDF(pages: 1), pageCount: 1)
        let b = ScoreExporter.Item(id: UUID(), fileName: "Anthem", fileURL: try makePDF(pages: 2), pageCount: 2)
        let urls = try await ScoreExporter.export([a, b], options: ScoreExporter.Options()) { _, _ in }
        XCTAssertEqual(urls.map(\.lastPathComponent), ["Introit.pdf", "Anthem.pdf"])
        XCTAssertEqual(PDFDocument(url: urls[1])?.pageCount, 2)
    }
}
