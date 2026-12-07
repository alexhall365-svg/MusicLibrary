import XCTest
import SwiftData
@testable import MusicLibrary

@MainActor
final class LibraryModelTests: XCTestCase {
    private lazy var container: ModelContainer = LibraryDatabase.makeContainer(inMemory: true)
    private lazy var context: ModelContext = ModelContext(container)

    private func makeScore(_ metadata: ScoreMetadata, file: String = "file.pdf") -> Score {
        let score = Score(
            storedFileName: "\(UUID().uuidString).pdf", originalFileName: file,
            contentHash: UUID().uuidString, pageCount: 1, metadata: metadata)
        context.insert(score)
        return score
    }

    func testScoreCopiedIntoAGroupIsListedOnce() {
        let pergolesi = ScoreMetadata(title: "Stabat Mater", composer: "Pergolesi, Giovanni Battista")
        let mine = makeScore(pergolesi)
        let groupCopy = makeScore(pergolesi)
        groupCopy.contentHash = mine.contentHash
        groupCopy.cloudLibrary = "group-1"
        let groupOnly = makeScore(ScoreMetadata(title: "Salve Regina", composer: "Pergolesi, Giovanni Battista"))
        groupOnly.cloudLibrary = "group-1"

        let unique = LibraryFilter.uniqueByFile([groupCopy, mine, groupOnly])
        XCTAssertEqual(unique.map(\.id), [mine.id, groupOnly.id], "Your own copy is kept; group-only music stays")
        XCTAssertEqual(LibraryFilter.facetValues(.composer, in: unique).first?.count, 2)
    }

    func testMetadataIsNormalisedOnSave() {
        let score = makeScore(ScoreMetadata())
        score.metadata = ScoreMetadata(
            title: "  Hear my prayer ", tags: ["Lent", " lent", "", "Evensong"], extra: ["Empty": " ", "Copies": "20"])
        XCTAssertEqual(score.title, "Hear my prayer")
        XCTAssertEqual(score.tags, ["Lent", "Evensong"])
        XCTAssertEqual(score.extraFields, ["Copies": "20"])
    }

    func testDisplayTitleFallsBackToFileName() {
        let score = makeScore(ScoreMetadata(), file: "Scan 0042.pdf")
        XCTAssertEqual(score.displayTitle, "Scan 0042")
        XCTAssertTrue(score.needsLabels)
    }

    func testSearchMatchesAcrossFieldsIgnoringAccents() {
        _ = makeScore(ScoreMetadata(title: "Cantique de Jean Racine", composer: "Fauré, Gabriel", catalogueNumber: "Op. 11"))
        _ = makeScore(ScoreMetadata(title: "Requiem", composer: "Duruflé, Maurice", catalogueNumber: "Op. 9"))
        let all = (try? context.fetch(FetchDescriptor<Score>())) ?? []
        let results = LibraryFilter.apply(all, search: "faure op. 11", facet: nil, sort: .title)
        XCTAssertEqual(results.map(\.title), ["Cantique de Jean Racine"])
    }

    func testSearchIgnoresApostrophesAndHyphens() {
        _ = makeScore(ScoreMetadata(title: "While Shepherd's Watched", composer: "O'Regan, Tarik"))
        _ = makeScore(ScoreMetadata(title: "Ding-dong merrily on high", composer: "Wood, Charles"))
        _ = makeScore(ScoreMetadata(title: "Requiem", composer: "Fauré, Gabriel"))
        let all = (try? context.fetch(FetchDescriptor<Score>())) ?? []
        for search in ["shepherd’s", "shepherds", "Shepherd's watched", "o’regan", "oregan"] {
            XCTAssertEqual(LibraryFilter.apply(all, search: search, facet: nil, sort: .title).map(\.title),
                           ["While Shepherd's Watched"], search)
        }
        for search in ["ding dong", "ding-dong", "Ding–dong"] {
            XCTAssertEqual(LibraryFilter.apply(all, search: search, facet: nil, sort: .title).map(\.title),
                           ["Ding-dong merrily on high"], search)
        }
        XCTAssertEqual(ComposerNames.normalized("O’Regan, Tarik"), ComposerNames.normalized("O'Regan, Tarik"))
    }

    func testFacetFilterAndCounts() throws {
        _ = makeScore(ScoreMetadata(title: "A", composer: "Byrd, William", tags: ["Advent", "Latin"]))
        _ = makeScore(ScoreMetadata(title: "B", composer: "byrd, william", tags: ["advent"]))
        _ = makeScore(ScoreMetadata(title: "C", composer: "Tallis, Thomas"))
        let all = try context.fetch(FetchDescriptor<Score>())

        let composers = LibraryFilter.facetValues(.composer, in: all)
        XCTAssertEqual(composers.map(\.count), [2, 1])
        XCTAssertEqual(LibraryFilter.facetValues(.tag, in: all).first { $0.value.lowercased() == "advent" }?.count, 2)

        let byrd = LibraryFilter.apply(all, search: "", facet: Facet(kind: .composer, value: "Byrd, William"), sort: .title)
        XCTAssertEqual(byrd.map(\.title), ["A", "B"])
    }

    func testComposerSortPutsUnknownLast() throws {
        _ = makeScore(ScoreMetadata(title: "Z", composer: "Allegri, Gregorio"))
        _ = makeScore(ScoreMetadata(title: "Unknown piece"))
        _ = makeScore(ScoreMetadata(title: "A", composer: "Wood, Charles"))
        let sorted = LibraryFilter.sorted(try context.fetch(FetchDescriptor<Score>()), by: .composer)
        XCTAssertEqual(sorted.map(\.title), ["Z", "A", "Unknown piece"])
    }

    func testCatalogueSortIsNumeric() throws {
        _ = makeScore(ScoreMetadata(title: "x", catalogueNumber: "BWV 1000"))
        _ = makeScore(ScoreMetadata(title: "y", catalogueNumber: "BWV 227"))
        let sorted = LibraryFilter.sorted(try context.fetch(FetchDescriptor<Score>()), by: .catalogue)
        XCTAssertEqual(sorted.map(\.catalogueNumber), ["BWV 227", "BWV 1000"])
    }

    func testRecentSortUsesLaterOfAddedAndOpened() throws {
        let old = makeScore(ScoreMetadata(title: "Opened today"))
        old.dateAdded = Date(timeIntervalSinceNow: -30 * 86_400)
        old.lastOpened = Date(timeIntervalSinceNow: -60)
        let untouched = makeScore(ScoreMetadata(title: "Old"))
        untouched.dateAdded = Date(timeIntervalSinceNow: -10 * 86_400)
        let new = makeScore(ScoreMetadata(title: "Just added"))
        new.dateAdded = Date()
        let sorted = LibraryFilter.sorted(try context.fetch(FetchDescriptor<Score>()), by: .recent)
        XCTAssertEqual(sorted.map(\.title), ["Just added", "Opened today", "Old"])
    }

    func testGroupedByComposerFoldersAlphabeticalWithUnknownLast() throws {
        let a = makeScore(ScoreMetadata(title: "Ave verum", composer: "Mozart"))
        let b = makeScore(ScoreMetadata(title: "Jesu meine Freude", composer: "Bach"))
        let c = makeScore(ScoreMetadata(title: "Lacrimosa", composer: "Mozart"))
        let d = makeScore(ScoreMetadata(title: "Folk song"))
        let groups = LibraryFilter.groupedByComposer([a, b, c, d])
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups.last?.composer, LibraryFilter.unknownComposer)
        XCTAssertEqual(groups.last?.scores.map(\.title), ["Folk song"])
        let mozart = try XCTUnwrap(groups.first { $0.scores.contains { $0.title == "Ave verum" } })
        XCTAssertEqual(mozart.scores.map(\.title), ["Ave verum", "Lacrimosa"])
        XCTAssertTrue(groups.firstIndex { $0.scores.contains { $0.title == "Jesu meine Freude" } }! < groups.firstIndex { $0.composer == mozart.composer }!)
    }

    func testSetlistOrderingAndCascade() throws {
        let first = makeScore(ScoreMetadata(title: "Introit"))
        let second = makeScore(ScoreMetadata(title: "Anthem"))
        let setlist = LibraryActions.createSetlist(named: "Evensong", context: context)
        LibraryActions.add([second, first], to: setlist, context: context)
        XCTAssertEqual(setlist.orderedScores.map(\.title), ["Anthem", "Introit"])

        var entries = setlist.orderedEntries
        entries.reverse()
        LibraryActions.renumber(entries)
        XCTAssertEqual(setlist.orderedScores.map(\.title), ["Introit", "Anthem"])

        context.delete(first)
        try context.save()
        XCTAssertEqual(setlist.orderedScores.map(\.title), ["Anthem"])
    }

    func testReaderSessionTurnsThroughSetlistBoundaries() throws {
        // Real PDFs aren't needed: missing files give zero pages, which exercises
        // the hand-over from one piece to the next.
        let first = makeScore(ScoreMetadata(title: "One"))
        let second = makeScore(ScoreMetadata(title: "Two"))
        let session = ReaderSession(scores: [first, second], startIndex: 0)
        XCTAssertTrue(session.isSetlist)
        XCTAssertTrue(session.canGoForward)
        session.nextPage()
        XCTAssertEqual(session.currentScore.title, "Two")
        XCTAssertFalse(session.hasNextScore)
        session.previousPage()
        XCTAssertEqual(session.currentScore.title, "One")
    }

    func testTwoPagesOnlyWhereThereIsRoom() {
        let score = makeScore(ScoreMetadata(title: "One"))
        let session = ReaderSession(scores: [score], startIndex: 0)
        session.updateLayout(for: CGSize(width: 956, height: 440))   // largest iPhone, landscape
        XCTAssertFalse(session.canShowTwoPages)
        XCTAssertEqual(session.pagesPerSpread, 1)
        session.updateLayout(for: CGSize(width: 1366, height: 1024))  // iPad Pro 13", landscape
        XCTAssertTrue(session.canShowTwoPages)
        XCTAssertEqual(session.pagesPerSpread, session.twoUpEnabled ? 2 : 1)
        session.updateLayout(for: CGSize(width: 1024, height: 1366))  // iPad portrait
        XCTAssertEqual(session.pagesPerSpread, 1)
    }
}
