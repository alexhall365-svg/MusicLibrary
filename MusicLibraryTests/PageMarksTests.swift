import XCTest
@testable import MusicLibrary

/// Stamps, text and layers: what's stored beside the drawings.
final class PageMarksTests: XCTestCase {
    func testMarksSurviveSavingAndLoading() throws {
        var marks = PageMarks()
        marks.items = [
            PageMark(kind: .stamp, text: "mf", x: 120, y: 300, size: 18),
            PageMark(kind: .text, text: "Breathe here", x: 80, y: 410, size: 12, color: "red", layer: "concert"),
        ]
        marks.layerDrawings["concert"] = Data([1, 2, 3])
        let data = try XCTUnwrap(marks.encoded())
        XCTAssertEqual(PageMarks.decode(data), marks)
        XCTAssertFalse(marks.isEmpty)
        XCTAssertTrue(PageMarks().isEmpty)
    }

    func testLayersKeepTheMainLayerFirst() {
        var extras = ScoreExtras()
        XCTAssertTrue(extras.isDefault)
        let concert = extras.addLayer(named: " Concert ")
        XCTAssertEqual(extras.allLayers.map(\.name), ["Markings", "Concert"])
        extras.setHidden(concert.id, true)
        XCTAssertEqual(extras.hiddenLayerIDs, [concert.id])
        extras.rename(concert.id, to: "Concert, 12 May")
        XCTAssertEqual(extras.allLayers.last?.name, "Concert, 12 May")
        extras.removeLayer(AnnotationLayer.mainID)
        XCTAssertEqual(extras.allLayers.count, 2, "The main layer can't be removed")
        extras.removeLayer(concert.id)
        XCTAssertTrue(extras.isDefault)
        XCTAssertEqual(extras.addLayer(named: "").name, "Layer 2")
    }

    func testBookmarksAndOlderFiles() throws {
        var extras = ScoreExtras()
        extras.addBookmark(named: "Gloria", page: 12)
        extras.addBookmark(named: "", page: 3)
        XCTAssertEqual(extras.sortedBookmarks.map(\.name), ["Page 4", "Gloria"])
        XCTAssertFalse(extras.isDefault)
        let data = try XCTUnwrap(extras.encoded())
        XCTAssertEqual(ScoreExtras.decode(data), extras)
        // A file from before bookmarks existed still reads.
        let older = try XCTUnwrap(ScoreExtras.decode(Data(#"{"layers":[{"id":"main","name":"Markings","isHidden":false}]}"#.utf8)))
        XCTAssertTrue(older.bookmarks.isEmpty)
        XCTAssertEqual(PageMark.linkTitle(target: 4), "\u{21AA} p. 5")
    }

    func testOnlyKnownFilesSync() {
        XCTAssertEqual(AnnotationStore.page(ofExtraFile: "page-12.marks"), 12)
        XCTAssertNil(AnnotationStore.page(ofExtraFile: "score.extras"))
        XCTAssertTrue(AnnotationStore.isExtraFileName("score.extras"))
        XCTAssertFalse(AnnotationStore.isExtraFileName("page-3.drawing"))
        XCTAssertFalse(AnnotationStore.isExtraFileName("notes.txt"))
    }
}
