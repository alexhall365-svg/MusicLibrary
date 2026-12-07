import XCTest
@testable import MusicLibrary

final class PagePairingTests: XCTestCase {
    func testNormalPairsStartOnEvenPages() {
        XCTAssertEqual((0..<6).map { PagePairing.spreadStart(of: $0, offset: 0) }, [0, 0, 2, 2, 4, 4])
    }

    func testShiftedPairsLeaveFirstPageAlone() {
        XCTAssertEqual((0..<6).map { PagePairing.spreadStart(of: $0, offset: 1) }, [0, 1, 1, 3, 3, 5])
    }
}
