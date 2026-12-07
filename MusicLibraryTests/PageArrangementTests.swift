import XCTest
@testable import MusicLibrary

/// Editing pages: markings, bookmarks and setlists follow their pages.
final class PageArrangementTests: XCTestCase {
    func testReorderAndDelete() {
        // Five pages; page 2 (index 1) deleted, the last moved to the front.
        let edits = [4, 0, 2, 3].map { PageEdit(source: $0) }
        XCTAssertTrue(PageArrangement.changesAnything(edits, originalCount: 5))
        XCTAssertFalse(PageArrangement.changesAnything((0..<5).map { PageEdit(source: $0) }, originalCount: 5))
        XCTAssertEqual(PageArrangement.newIndex(of: 4, in: edits, originalCount: 5), 0)
        XCTAssertEqual(PageArrangement.newIndex(of: 0, in: edits, originalCount: 5), 1)
        // The deleted page's bookmark goes to the next page kept.
        XCTAssertEqual(PageArrangement.newIndex(of: 1, in: edits, originalCount: 5), 2)
    }

    func testDeletingTheLastPageFallsBack() {
        let edits = [0, 1].map { PageEdit(source: $0) }
        XCTAssertEqual(PageArrangement.newIndex(of: 2, in: edits, originalCount: 3), 1)
    }

    func testMarkingsTurnWithThePage() {
        // A4 portrait turned clockwise: the top-left corner goes to the top-right.
        let map = PageArrangement.markingsMap(width: 595, height: 842, edit: PageEdit(source: 0, rotation: 90))
        let topLeft = map.apply(x: 0, y: 0)
        XCTAssertEqual(topLeft.x, 842, accuracy: 0.01)
        XCTAssertEqual(topLeft.y, 0, accuracy: 0.01)
        let bottomLeft = map.apply(x: 0, y: 842)
        XCTAssertEqual(bottomLeft.x, 0, accuracy: 0.01)
        XCTAssertEqual(bottomLeft.y, 0, accuracy: 0.01)
        // Half way turns upside down.
        let half = PageArrangement.markingsMap(width: 595, height: 842, edit: PageEdit(source: 0, rotation: 180))
        XCTAssertEqual(half.apply(x: 10, y: 20).x, 585, accuracy: 0.01)
        XCTAssertEqual(half.apply(x: 10, y: 20).y, 822, accuracy: 0.01)
        let back = PageArrangement.markingsMap(width: 595, height: 842, edit: PageEdit(source: 0, rotation: 270))
        XCTAssertEqual(back.apply(x: 0, y: 0).y, 595, accuracy: 0.01)
    }

    func testMarkingsShiftWithTheCrop() {
        let edit = PageEdit(source: 0, rotation: 0, crop: CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.7))
        let map = PageArrangement.markingsMap(width: 600, height: 800, edit: edit)
        let point = map.apply(x: 100, y: 200)
        XCTAssertEqual(point.x, 40, accuracy: 0.01)
        XCTAssertEqual(point.y, 40, accuracy: 0.01)
    }

    func testCropBoxInPDFCoordinates() {
        let box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let crop = CGRect(x: 0.1, y: 0.25, width: 0.5, height: 0.5)
        // Unrotated: PDF y counts up from the bottom.
        let flat = PageArrangement.pdfCropBox(box: box, totalRotation: 0, crop: crop)
        XCTAssertEqual(flat.minX, 60, accuracy: 0.01)
        XCTAssertEqual(flat.minY, 200, accuracy: 0.01)
        XCTAssertEqual(flat.width, 300, accuracy: 0.01)
        XCTAssertEqual(flat.height, 400, accuracy: 0.01)
        // Turned 90°: shown 800 wide by 600 high.
        let turned = PageArrangement.pdfCropBox(box: box, totalRotation: 90, crop: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(turned.width, 600, accuracy: 0.01)
        XCTAssertEqual(turned.height, 400, accuracy: 0.01)
        XCTAssertEqual(turned.minY, 0, accuracy: 0.01)
    }

    func testTurningClearsTheCrop() {
        var edit = PageEdit(source: 3, crop: CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
        edit.rotateClockwise()
        XCTAssertEqual(edit.rotation, 90)
        XCTAssertNil(edit.crop)
    }
}
