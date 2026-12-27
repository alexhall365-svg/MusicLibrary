import XCTest
@testable import MusicLibrary

final class ExportPageLayoutTests: XCTestCase {
    private let a4 = ExportPageLayout.a4
    private let letter = ExportPageLayout.letter

    func testMixedSetlistGetsOneSizeFromMostPages() {
        // Mostly A4, a Letter piece and an odd-sized scan: A4 throughout.
        let sizes = Array(repeating: a4, count: 6) + Array(repeating: letter, count: 2) + [CGSize(width: 640, height: 900)]
        XCTAssertEqual(ExportPageLayout.targetSize(for: sizes), a4)
        // Mostly Letter: Letter.
        XCTAssertEqual(ExportPageLayout.targetSize(for: Array(repeating: letter, count: 5) + [a4]), letter)
        // Half and half: A4.
        XCTAssertEqual(ExportPageLayout.targetSize(for: [letter, a4]), a4)
    }

    func testMostlySidewaysPagesGiveASidewaysPage() {
        let duet = CGSize(width: 842, height: 595)
        XCTAssertEqual(ExportPageLayout.targetSize(for: [duet, duet, a4]), CGSize(width: a4.height, height: a4.width))
        XCTAssertEqual(ExportPageLayout.targetSize(for: [duet, a4, a4]), a4)
    }

    func testEmptyOrBrokenSizesFallBackToA4() {
        XCTAssertEqual(ExportPageLayout.targetSize(for: []), a4)
        XCTAssertEqual(ExportPageLayout.targetSize(for: [.zero]), a4)
    }

    func testPagesFitInsideAndAreCentred() {
        // A Letter page on A4: full width, centred top to bottom.
        let frame = ExportPageLayout.fit(letter, in: a4)
        XCTAssertEqual(frame.width, a4.width, accuracy: 0.01)
        XCTAssertLessThanOrEqual(frame.height, a4.height + 0.01)
        XCTAssertEqual(frame.midY, a4.height / 2, accuracy: 0.01)
        XCTAssertEqual(frame.width / frame.height, letter.width / letter.height, accuracy: 0.001)
        // A sideways page on an upright one: fits the width, keeps its shape.
        let duet = ExportPageLayout.fit(CGSize(width: 842, height: 595), in: a4)
        XCTAssertEqual(duet.width, a4.width, accuracy: 0.01)
        XCTAssertEqual(duet.midX, a4.width / 2, accuracy: 0.01)
        XCTAssertEqual(duet.midY, a4.height / 2, accuracy: 0.01)
        // A big scan is shrunk to fit.
        let scan = ExportPageLayout.fit(CGSize(width: 2480, height: 3508), in: a4)
        XCTAssertEqual(scan.width, a4.width, accuracy: 0.5)
        XCTAssertEqual(scan.height, a4.height, accuracy: 0.5)
    }

    func testOnlyUniformFilesAreSharedAsTheyAre() {
        XCTAssertTrue(ExportPageLayout.allMatch([a4, CGSize(width: 595, height: 842)], a4))
        XCTAssertFalse(ExportPageLayout.allMatch([a4, letter], a4))
    }

    func testHeavyScansAreSlimmed() {
        XCTAssertTrue(ExportPageLayout.isHeavy(fileBytes: 30_000_000, pageCount: 10))
        XCTAssertFalse(ExportPageLayout.isHeavy(fileBytes: 2_000_000, pageCount: 10))
        XCTAssertFalse(ExportPageLayout.isHeavy(fileBytes: 2_000_000, pageCount: 0))
    }

    func testMarkingsImageCoversJustTheInk() {
        let page = CGRect(origin: .zero, size: a4)
        let rect = ExportPageLayout.markingsRect(inkBounds: CGRect(x: 100, y: 200, width: 50, height: 20), page: page)
        XCTAssertEqual(rect, CGRect(x: 96, y: 196, width: 58, height: 28))
        // Ink running off the edge is cut at the page.
        let edge = ExportPageLayout.markingsRect(inkBounds: CGRect(x: -20, y: -20, width: 40, height: 40), page: page)
        XCTAssertEqual(edge?.origin, .zero)
        XCTAssertNil(ExportPageLayout.markingsRect(inkBounds: .null, page: page))
        XCTAssertNil(ExportPageLayout.markingsRect(inkBounds: CGRect(x: 900, y: 900, width: 10, height: 10), page: page))
    }
}
