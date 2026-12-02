import XCTest
@testable import MusicLibrary

/// Collections: deciding when to scan, reading headings and contents pages, and
/// storing the contents. Cases are modelled on real sample PDFs.
final class CollectionTests: XCTestCase {
    private func line(_ text: String, page: Int = 0, x: Double = 0.3, y: Double = 0.05, height: Double = 0.015) -> TextLine {
        TextLine(text: text, page: page, x: x, y: y, width: 0.4, height: height)
    }

    // MARK: - When to scan

    func testShortPDFsAreNeverScanned() {
        XCTAssertFalse(CollectionDetector.shouldScan(.init(pageCount: 4, bookmarkCount: 10, modelSaysSeveral: true)))
    }

    func testCheapSignalsTriggerAScan() {
        XCTAssertTrue(CollectionDetector.shouldScan(.init(pageCount: 22, names: ["Christmas 2", "Carols in the Park"])))
        XCTAssertTrue(CollectionDetector.shouldScan(.init(pageCount: 60, names: ["j.s. bach - 6 english suites"])))
        XCTAssertTrue(CollectionDetector.shouldScan(.init(pageCount: 40, names: ["Remembrance Service Booklet"])))
        XCTAssertTrue(CollectionDetector.shouldScan(.init(pageCount: 30, bookmarkCount: 5)))
        XCTAssertTrue(CollectionDetector.shouldScan(.init(pageCount: 30, modelSaysSeveral: true)))
    }

    func testSinglePiecesAreNotScanned() {
        for name in ["Dyson in F", "Salve Regina Pergolesi", "Safari 2", "O Thou the Central Orb Wood", "Expectans"] {
            XCTAssertFalse(CollectionDetector.shouldScan(.init(pageCount: 11, names: [name])), name)
        }
    }

    // MARK: - Headings

    func testNumberedHeadingWithArranger() {
        let top = [
            line("Traditional", x: 0.05, y: 0.04),
            line("32. We wish you a merry Christmas", y: 0.04, height: 0.025),
            line("Traditional, arr. Andrew Sims", x: 0.7, y: 0.06),
        ]
        let heading = CollectionDetector.heading(in: top, previousTitle: nil)
        XCTAssertEqual(heading?.item.title, "We wish you a merry Christmas")
        XCTAssertEqual(heading?.item.composer, "Traditional")
        XCTAssertEqual(heading?.item.arranger, "Sims, Andrew")
        XCTAssertEqual(heading?.item.page, 1)
        XCTAssertEqual(heading?.isCertain, true)
    }

    func testRunningHeaderIsNotANewPiece() {
        let top = [line("THE SNOW.", page: 3, y: 0.03, height: 0.012), line("8", page: 3, x: 0.9, y: 0.03)]
        XCTAssertNil(CollectionDetector.heading(in: top, previousTitle: "The snow"))
    }

    func testTempoMarkingsAreNotTitles() {
        let top = [line("Andante", y: 0.08, height: 0.03), line("mf", y: 0.1)]
        XCTAssertNil(CollectionDetector.heading(in: top, previousTitle: nil))
    }

    func testCreditWithDates() {
        let credit = CollectionDetector.parseCredit("MENDELSSOHN (1809–47) arr. DAVID WILLCOCKS")
        XCTAssertEqual(credit.composer, "Mendelssohn, Felix")
        XCTAssertEqual(credit.arranger, "Willcocks, David")
        XCTAssertEqual(CollectionDetector.parseCredit("Words by C. Wesley").composer, "")
    }

    func testNameOnTheRightIsTheComposer() {
        let top = [
            line("In Dulci Jubilo", y: 0.04, height: 0.025),
            line("A Capella", x: 0.4, y: 0.07),
            line("Robert Lucas Pearsall", x: 0.72, y: 0.07),
        ]
        let heading = CollectionDetector.heading(in: top, previousTitle: nil)
        // "Pearsall, Robert Lucas", or "… de" when the reference list is loaded.
        XCTAssertTrue(heading?.item.composer.hasPrefix("Pearsall, Robert Lucas") ?? false, heading?.item.composer ?? "nil")
        XCTAssertEqual(heading?.isCertain, true)
        XCTAssertEqual(CollectionDetector.parseCredit("15th century").composer, "Traditional")
    }

    // From testing on a real carol book.

    func testJunkIsNotAComposer() {
        for junk in ["By", "Sore", "Wen-, 1. Good King", "Wences!, 36 Good King", "Wenceslas, Good King",
                     "Tune), (Second", "(Second Tune)", "Words by", "Bring me"] {
            XCTAssertEqual(CollectionDetector.cleanName(junk), "", junk)
        }
        XCTAssertEqual(CollectionDetector.cleanName("Andrew Sims"), "Sims, Andrew")
        XCTAssertEqual(CollectionDetector.cleanName("Traditional"), "Traditional")
        XCTAssertEqual(CollectionDetector.cleanName("DAVID WILLCOCKS (1919–2015)"), "Willcocks, David")
    }

    func testLyricsAndLabelsAreNotTitles() {
        XCTAssertFalse(CollectionDetector.isPlausibleTitle("Bring me f", numbered: false))
        XCTAssertFalse(CollectionDetector.isPlausibleTitle("(sopranos)", numbered: false))
        XCTAssertFalse(CollectionDetector.isPlausibleTitle("Wen - ces - las", numbered: false))
        XCTAssertFalse(CollectionDetector.isPlausibleTitle("when the snow lay round about", numbered: false))
        XCTAssertTrue(CollectionDetector.isPlausibleTitle("Good King Wenceslas", numbered: false))
    }

    func testRunningHeaderInAnotherOrderIsNotANewPiece() {
        let top = [line("WENCESLAS, GOOD KING", page: 5, y: 0.03, height: 0.02)]
        XCTAssertNil(CollectionDetector.heading(in: top, previousTitle: nil, earlierTitles: ["Good King Wenceslas"]))
    }

    func testPoetIsNotTheComposer() {
        let top = [
            line("Words by", x: 0.05, y: 0.06),
            line("C. F. ALEXANDER", x: 0.05, y: 0.08),
            line("ONCE IN ROYAL DAVID'S CITY", y: 0.04, height: 0.03),
            line("H. J. GAUNTLETT", x: 0.7, y: 0.06),
        ]
        let heading = CollectionDetector.heading(in: top, previousTitle: nil)
        XCTAssertEqual(heading?.item.composer, "Gauntlett, H. J.")
    }

    func testUncertainHeadingIsNotTakenWithoutConfirmation() {
        // A big line with no number and no composer: only Apple Intelligence can confirm it.
        let top = [
            line("Bring Me Flesh And Bring Me Wine", y: 0.04, height: 0.03),
            line("Moderately", y: 0.08), line("small text here", y: 0.1), line("more text", y: 0.12),
        ]
        XCTAssertEqual(CollectionDetector.heading(in: top, previousTitle: nil)?.isCertain, false)
    }

    // MARK: - Contents pages and bookmarks

    func testContentsPageEntries() {
        let lines = [
            line("CONTENTS", y: 0.05, height: 0.03),
            line("Away in a manger ........ 3", y: 0.15),
            line("Coventry Carol – Traditional .... 8", y: 0.18),
            line("Deck the hall 9", y: 0.21),
            line("12 Ding dong! Merrily on high", y: 0.24),
        ]
        XCTAssertTrue(CollectionDetector.isContentsPage(lines))
        let entries = CollectionDetector.contentsEntries(in: lines)
        XCTAssertEqual(entries.map(\.title), ["Away in a manger", "Coventry Carol", "Deck the hall", "Ding dong! Merrily on high"])
        XCTAssertEqual(entries.map(\.page), [3, 8, 9, 12])
        XCTAssertEqual(entries[1].composer, "Traditional")
    }

    func testPrintedPagesAreMatchedToPDFPages() {
        let items = [ContentsItem(title: "Away in a manger", page: 3)]
        let strips = [line("Cover", page: 0), line("AWAY IN A MANGER", page: 4)]
        XCTAssertEqual(CollectionDetector.pageOffset(for: items, topStrips: strips), 2)
    }

    func testBookmarksBecomeContents() {
        let items = CollectionDetector.contents(fromBookmarks: [
            ("Cover", 0), ("Suite No. 1 in A major", 1), ("Suite No. 2 in A minor", 14),
        ])
        XCTAssertEqual(items.map(\.title), ["Suite No. 1 in A major", "Suite No. 2 in A minor"])
        XCTAssertEqual(items.map(\.page), [2, 15])
        XCTAssertTrue(CollectionDetector.contents(fromBookmarks: [("Page 1", 0)]).isEmpty)
    }

    func testOnePieceIsNotACollection() {
        // "2 Part Songs, Op. 26" that only holds No. 1.
        XCTAssertTrue(CollectionDetector.finished([
            ContentsItem(title: "The snow", page: 1), ContentsItem(title: "The Snow", page: 2),
        ]).isEmpty)
        XCTAssertEqual(CollectionDetector.finished([
            ContentsItem(title: "The snow", page: 1), ContentsItem(title: "Fly, singing bird", page: 13),
        ]).count, 2)
    }

    // MARK: - Storing contents

    func testContentsSurviveJSON() {
        let items = [
            ContentsItem(title: "In dulci jubilo", composer: "Pearsall, Robert Lucas", page: 13),
            ContentsItem(title: "Ding dong! Merrily on high", composer: "Traditional", arranger: "Wood, Charles", page: 12),
        ]
        let json = ScoreContents.encode(items)
        XCTAssertEqual(ScoreContents.decode(json), items)
        XCTAssertNil(ScoreContents.encode([]))
        XCTAssertFalse(json?.contains("catalogueNumber") ?? true, "Empty fields are left out")
    }

    func testMetadataSortsContentsByPage() {
        var metadata = ScoreMetadata(title: "Carols in the Park")
        metadata.contents = [
            ContentsItem(title: "In dulci jubilo", composer: "pearsall", page: 13),
            ContentsItem(title: "  ", page: 1),
            ContentsItem(title: "Away in a manger", page: 3),
        ]
        let normalized = metadata.normalized()
        XCTAssertEqual(normalized.contents.map(\.title), ["Away in a manger", "In dulci jubilo"])
        XCTAssertTrue(normalized.isCollection)
    }

    func testCollectionComposer() {
        let various = [ContentsItem(title: "A", composer: "Traditional"), ContentsItem(title: "B", composer: "Pearsall")]
        XCTAssertEqual(ScoreContents.collectionComposer(for: various), "Various")
        XCTAssertEqual(ScoreContents.collectionComposer(for: various, editor: "David Willcocks"), "Willcocks, David (ed.)")
        let bach = [ContentsItem(title: "Suite 1", composer: "Bach"), ContentsItem(title: "Suite 2", composer: "J.S. Bach")]
        XCTAssertEqual(ScoreContents.collectionComposer(for: bach), "Bach")
    }

    func testExchangeFormatCarriesContents() throws {
        let json = """
        {"title": "Carols in the Park", "contents": [{"title": "Away in a manger", "page": 3}, {"title": "Deck the hall"}]}
        """
        let metadata = try JSONDecoder().decode(ExchangeMetadata.self, from: Data(json.utf8))
        let applied = metadata.applied(to: ScoreMetadata())
        XCTAssertEqual(applied.contents.map(\.title), ["Away in a manger", "Deck the hall"])
        XCTAssertEqual(applied.contents.first?.page, 3)
    }
}

final class LabellingTestReportTests: XCTestCase {
    func testCSVQuotesAndColumns() {
        var metadata = ScoreMetadata(title: "Carols in the Park", composer: "Various", scoring: "Choir")
        metadata.contents = [ContentsItem(title: "Away in a manger", page: 3), ContentsItem(title: "Deck the hall, \"Welsh\"", page: 9)]
        let csv = LabellingTestReport.csv([
            LabellingTestRow(fileName: "Christmas 2.pdf", metadata: metadata, confidence: 0.6, scannedForPieces: true, labelSeconds: 2.04, scanSeconds: 11.5),
            LabellingTestRow(fileName: "broken.pdf", failed: true),
        ])
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0].components(separatedBy: ",").count, LabellingTestReport.columns.count)
        XCTAssertTrue(lines[1].hasPrefix("Christmas 2.pdf,Carols in the Park,Various,,,Choir,Choir,,,,Yes,\"p. 3 Away in a manger\np. 9 Deck the hall, \"\"Welsh\"\"\",0.60"))
        XCTAssertTrue(csv.contains("broken.pdf,(couldn't be read)"))
    }
}
