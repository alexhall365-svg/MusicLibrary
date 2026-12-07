import XCTest
@testable import MusicLibrary

/// Fitting pages to the screen and finding their margins.
final class PageFitTests: XCTestCase {
    private let a4 = CGSize(width: 595, height: 842)

    func testWholePageFitsWhenNotTrimmed() {
        let frame = PageFit.pageFrame(pageSize: a4, visible: nil, in: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(frame.height, 1000, accuracy: 0.5)
        XCTAssertEqual(frame.midX, 500, accuracy: 0.5)
    }

    func testTrimmedPageFillsMoreOfTheScreen() {
        let space = CGSize(width: 820, height: 1180)  // iPad portrait
        let printed = CGRect(x: 40, y: 40, width: 515, height: 762)
        let full = PageFit.pageFrame(pageSize: a4, visible: nil, in: space)
        let trimmed = PageFit.pageFrame(pageSize: a4, visible: printed, in: space)
        XCTAssertGreaterThan(trimmed.width, full.width)
        // The printed part sits inside the screen and touches one pair of sides.
        let scale = trimmed.width / a4.width
        let printedOnScreen = CGRect(
            x: trimmed.minX + printed.minX * scale, y: trimmed.minY + printed.minY * scale,
            width: printed.width * scale, height: printed.height * scale)
        XCTAssertGreaterThanOrEqual(printedOnScreen.minX, -0.5)
        XCTAssertLessThanOrEqual(printedOnScreen.maxX, space.width + 0.5)
        XCTAssertGreaterThanOrEqual(printedOnScreen.minY, -0.5)
        XCTAssertLessThanOrEqual(printedOnScreen.maxY, space.height + 0.5)
        XCTAssertTrue(abs(printedOnScreen.width - space.width) < 1 || abs(printedOnScreen.height - space.height) < 1)
    }

    func testSmallPrintedAreaIsNotBlownUp() {
        let space = CGSize(width: 820, height: 1180)
        let full = PageFit.pageFrame(pageSize: a4, visible: nil, in: space)
        let trimmed = PageFit.pageFrame(pageSize: a4, visible: CGRect(x: 200, y: 300, width: 100, height: 60), in: space)
        XCTAssertLessThanOrEqual(trimmed.width, full.width * PageFit.maxTrimEnlargement + 0.5)
    }

    func testSinglePortraitPageInLandscapeIsNotTrimmed() {
        XCTAssertFalse(PageFit.shouldTrim(pageSize: a4, in: CGSize(width: 1180, height: 820)))
        XCTAssertTrue(PageFit.shouldTrim(pageSize: a4, in: CGSize(width: 820, height: 1180)))
        // Each half of a two-page landscape spread is portrait, so it is trimmed.
        XCTAssertTrue(PageFit.shouldTrim(pageSize: a4, in: CGSize(width: 590, height: 820)))
        // A landscape page on a landscape screen is trimmed too.
        XCTAssertTrue(PageFit.shouldTrim(pageSize: CGSize(width: 842, height: 595), in: CGSize(width: 1180, height: 820)))
    }

    func testTwoUpPagesMeetInTheMiddle() {
        let space = CGSize(width: 590, height: 820)
        let left = PageFit.pageFrame(pageSize: a4, visible: nil, in: space, alignment: .trailing)
        XCTAssertEqual(left.maxX, 590, accuracy: 0.5)
    }

    // MARK: Margins

    private func page(width: Int = 100, height: Int = 140, printed: (x: Range<Int>, y: Range<Int>)) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height)
        for y in printed.y {
            for x in printed.x where (x + y) % 3 == 0 { pixels[y * width + x] = 20 }
        }
        return pixels
    }

    func testFindsThePrintedArea() throws {
        let bounds = try XCTUnwrap(PageTrim.contentBounds(pixels: page(printed: (10..<90, 15..<120)), width: 100, height: 140))
        XCTAssertEqual(bounds.minX, 0.08, accuracy: 0.02)
        XCTAssertEqual(bounds.maxX, 0.92, accuracy: 0.02)
        XCTAssertEqual(bounds.minY, 15.0 / 140 - 0.02, accuracy: 0.02)
    }

    func testBlankPageAndFullBleedAreLeftAlone() {
        XCTAssertNil(PageTrim.contentBounds(pixels: [UInt8](repeating: 255, count: 100 * 140), width: 100, height: 140))
        XCTAssertNil(PageTrim.contentBounds(pixels: page(printed: (1..<99, 1..<139)), width: 100, height: 140))
    }

    func testScannerShadowAtTheEdgeIsIgnored() throws {
        var pixels = page(printed: (20..<80, 20..<120))
        for y in 0..<140 { for x in 0..<3 { pixels[y * 100 + x] = 0 } }  // dark strip down the left edge
        let bounds = try XCTUnwrap(PageTrim.contentBounds(pixels: pixels, width: 100, height: 140))
        XCTAssertGreaterThan(bounds.minX, 0.1)
    }
}
