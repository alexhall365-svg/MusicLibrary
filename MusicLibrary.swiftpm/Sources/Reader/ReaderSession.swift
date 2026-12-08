import Foundation
import Observation

/// Page-turning state for the reader: a single score or a whole setlist.
@MainActor
@Observable
final class ReaderSession {
    let scores: [Score]
    /// The pages each setlist entry plays; nil (or missing) means the whole score.
    let pageRanges: [Range<Int>?]
    private(set) var scoreIndex: Int
    private(set) var renderer: PageRenderer
    private(set) var pageIndex = 0
    private(set) var isLandscape = false
    /// Two pages only fit side by side on wide screens (iPad, not iPhone).
    private(set) var hasRoomForTwoPages = true
    private(set) var twoUpEnabled: Bool
    /// Upright device, wide pages: two pages one above the other.
    private(set) var stackEnabled: Bool
    /// Whether most of this score's pages are wider than tall (e.g. duets).
    private(set) var hasWidePages = false
    /// 1 when pairs are shifted by a page (the first page shows alone, then 2–3,
    /// 4–5…), so the pages you want are together. Remembered per score.
    private(set) var pairOffset = 0

    var isAnnotating = false
    var isPerformanceMode: Bool = ReaderSettings.performanceMode {
        didSet { UserDefaults.standard.set(isPerformanceMode, forKey: ReaderSettings.performanceModeKey) }
    }
    var chromeVisible = true

    /// Half-page turns: the top half of the next page is showing over the bottom
    /// half of this one.
    private(set) var isPeeking = false
    /// Which way the last turn went, for the page-turn animation.
    private(set) var turnedForward = true

    var appearance: PageAppearance = ReaderSettings.appearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: ReaderSettings.appearanceKey) }
    }
    var trimMargins: Bool = ReaderSettings.trimMargins {
        didSet { UserDefaults.standard.set(trimMargins, forKey: ReaderSettings.trimMarginsKey) }
    }
    var halfTurns: Bool = ReaderSettings.halfTurns {
        didSet {
            UserDefaults.standard.set(halfTurns, forKey: ReaderSettings.halfTurnsKey)
            if !halfTurns { isPeeking = false }
        }
    }
    let animateTurns = ReaderSettings.animateTurns
    /// Turn pages by turning your head (front camera). Stays on for every score
    /// until it's switched off.
    var headGestures: Bool = ReaderSettings.headGestures {
        didSet { UserDefaults.standard.set(headGestures, forKey: ReaderSettings.headGesturesKey) }
    }
    /// Which face movement turns pages: a head turn, a mouth movement or a wink.
    var faceGesture: FaceGesture = ReaderSettings.faceGesture {
        didSet { UserDefaults.standard.set(faceGesture.rawValue, forKey: ReaderSettings.faceGestureKey) }
    }

    private static let twoUpKey = "reader.twoUpInLandscape"
    private static func pairOffsetKey(_ score: Score) -> String { "reader.pairOffset.\(score.id.uuidString)" }

    init(scores: [Score], startIndex: Int, pageRanges: [Range<Int>?] = [], startPage: Int? = nil) {
        precondition(!scores.isEmpty, "The reader needs at least one score")
        self.scores = scores
        self.pageRanges = pageRanges
        let index = min(max(startIndex, 0), scores.count - 1)
        self.scoreIndex = index
        let score = scores[index]
        self.renderer = Diagnostics.measure("Opening PDF") { PageRenderer(scoreID: score.id, url: score.fileURL) }
        self.twoUpEnabled = UserDefaults.standard.object(forKey: Self.twoUpKey) as? Bool ?? true
        self.stackEnabled = ReaderSettings.stackWidePages
        // A setlist always starts each piece at the top; a single score resumes.
        self.pageIndex = scores.count > 1 ? 0 : min(score.lastPageIndex, max(renderer.pageCount - 1, 0))
        if let range = pageRanges.indices.contains(index) ? pageRanges[index] : nil {
            self.pageIndex = range.lowerBound
        } else if let startPage {
            self.pageIndex = startPage
        }
        score.lastOpened = Date()
        loadPairing()
        normalize()
    }

    // MARK: Derived state

    var currentScore: Score { scores[scoreIndex] }
    var pageCount: Int { renderer.pageCount }
    var isSetlist: Bool { scores.count > 1 }
    var hasNextScore: Bool { scoreIndex < scores.count - 1 }
    var hasPreviousScore: Bool { scoreIndex > 0 }
    var pagesPerSpread: Int {
        if isLandscape { return twoUpEnabled && hasRoomForTwoPages ? 2 : 1 }
        return isStacking ? 2 : 1
    }
    /// The two-page button: side by side in landscape (iPad), stacked when
    /// upright with wide pages.
    var canShowTwoPages: Bool { isLandscape ? hasRoomForTwoPages : hasWidePages }
    var showsTwoPages: Bool { isLandscape ? twoUpEnabled : stackEnabled }
    /// Two pages one above the other.
    var isStacking: Bool { !isLandscape && hasWidePages && stackEnabled }

    /// Pages in the spread starting at `page`: with shifted pairs the first
    /// page shows alone.
    private func spreadSize(at page: Int) -> Int {
        pagesPerSpread == 2 && page < pairOffset ? 1 : pagesPerSpread
    }

    var visiblePages: [Int] {
        guard pageCount > 0 else { return [] }
        return Array(pageIndex..<min(pageIndex + spreadSize(at: pageIndex), pageCount))
    }

    /// The next page, while half of it is showing (half-page turns).
    var peekPage: Int? { isPeeking ? pageIndex + 1 : nil }

    /// Half-page turns work one page at a time.
    private var canPeek: Bool { halfTurns && pagesPerSpread == 1 && pageIndex + 1 < currentRange.upperBound }

    /// The pages of the current setlist entry: one piece of a collection, or every page.
    var currentRange: Range<Int> {
        let all = 0..<max(pageCount, 1)
        guard pageRanges.indices.contains(scoreIndex), let range = pageRanges[scoreIndex] else { return all }
        return range.clamped(to: all)
    }

    /// The piece being played when a setlist entry is one piece of a collection.
    var currentPiece: ContentsItem? {
        guard pageRanges.indices.contains(scoreIndex), let range = pageRanges[scoreIndex] else { return nil }
        return currentScore.contents.first { $0.pageIndex == range.lowerBound }
    }

    /// In a collection, the piece on the page being shown.
    var pieceOnPage: ContentsItem? {
        currentScore.contents.filter { $0.page > 0 && $0.pageIndex <= pageIndex }.max { $0.page < $1.page }
    }

    var canGoForward: Bool { pageIndex + spreadSize(at: pageIndex) < currentRange.upperBound || hasNextScore }
    var canGoBack: Bool { pageIndex > currentRange.lowerBound || hasPreviousScore }

    var pageLabel: String {
        guard let first = visiblePages.first, let last = visiblePages.last else { return "" }
        let range = first == last ? "\(first + 1)" : "\(first + 1)–\(last + 1)"
        return "\(range) of \(pageCount)"
    }

    // MARK: Actions

    func updateLayout(for size: CGSize) {
        let landscape = size.width > size.height
        let roomy = size.width >= 1000  // every iPad in landscape; no iPhone (max ~956 pt)
        guard landscape != isLandscape || roomy != hasRoomForTwoPages else { return }
        Diagnostics.note("Reader size \(Int(size.width))×\(Int(size.height))")
        isPeeking = false
        isLandscape = landscape
        hasRoomForTwoPages = roomy
        normalize()
    }

    func toggleTwoUp() {
        Diagnostics.note("Two-page button")
        isPeeking = false
        if isLandscape {
            twoUpEnabled.toggle()
            UserDefaults.standard.set(twoUpEnabled, forKey: Self.twoUpKey)
        } else {
            stackEnabled.toggle()
            UserDefaults.standard.set(stackEnabled, forKey: ReaderSettings.stackWidePagesKey)
        }
        normalize()
    }

    /// Shifts which pages are paired by one (1–2, 3–4 ↔ 1, 2–3, 4–5), in both
    /// orientations, for this score.
    func shiftPairs() {
        Diagnostics.note("Shift pairs")
        isPeeking = false
        pairOffset = pairOffset == 0 ? 1 : 0
        UserDefaults.standard.set(pairOffset, forKey: Self.pairOffsetKey(currentScore))
        normalize()
    }

    private func loadPairing() {
        pairOffset = UserDefaults.standard.integer(forKey: Self.pairOffsetKey(currentScore)) == 1 ? 1 : 0
        let sample = Array(currentRange.prefix(5))
        let wide = sample.filter { page in
            let size = renderer.pageSize(page)
            return size.width > size.height
        }.count
        hasWidePages = !sample.isEmpty && wide * 2 > sample.count
    }

    func nextPage() {
        turnedForward = true
        if isPeeking {
            isPeeking = false
            pageIndex += 1
            saveProgress()
            return
        }
        if canPeek {
            isPeeking = true
            return
        }
        let next = pageIndex + spreadSize(at: pageIndex)
        if next < currentRange.upperBound {
            pageIndex = next
            saveProgress()
        } else if hasNextScore {
            moveToScore(scoreIndex + 1, atEnd: false)
        }
    }

    func previousPage() {
        turnedForward = false
        if isPeeking {
            isPeeking = false
            return
        }
        if pageIndex > currentRange.lowerBound {
            pageIndex = max(currentRange.lowerBound, pageIndex - pagesPerSpread)
            normalize()
            saveProgress()
        } else if hasPreviousScore {
            moveToScore(scoreIndex - 1, atEnd: true)
        }
    }

    func goToPage(_ index: Int) {
        isPeeking = false
        turnedForward = index >= pageIndex
        pageIndex = min(max(index, 0), max(pageCount - 1, 0))
        normalize()
        saveProgress()
    }

    func nextScore() {
        turnedForward = true
        if hasNextScore { moveToScore(scoreIndex + 1, atEnd: false) }
    }

    func previousScore() {
        turnedForward = false
        if hasPreviousScore { moveToScore(scoreIndex - 1, atEnd: false) }
    }

    /// After the score's pages were edited: reopen it, keeping your place.
    func reloadCurrentScore(mapPage: (Int) -> Int) {
        let score = currentScore
        let page = mapPage(pageIndex)
        isPeeking = false
        renderer = Diagnostics.measure("Opening PDF") { PageRenderer(scoreID: score.id, url: score.fileURL) }
        pageIndex = page
        loadPairing()
        normalize()
        saveProgress()
    }

    func saveProgress() {
        Diagnostics.note("Page \(pageIndex + 1)\(pagesPerSpread == 2 ? " (two pages\(isStacking ? ", stacked" : ""))" : "")")
        currentScore.lastPageIndex = pageIndex
    }

    private func moveToScore(_ index: Int, atEnd: Bool) {
        Diagnostics.note("Next/previous score in setlist")
        isPeeking = false
        saveProgress()
        scoreIndex = index
        let score = currentScore
        renderer = Diagnostics.measure("Opening PDF") { PageRenderer(scoreID: score.id, url: score.fileURL) }
        score.lastOpened = Date()
        pageIndex = atEnd ? max(currentRange.upperBound - 1, 0) : currentRange.lowerBound
        loadPairing()
        normalize()
    }

    /// With two pages showing, spreads start on even pages (1–2, 3–4, …), or
    /// with shifted pairs on odd ones after the first page (1, 2–3, 4–5, …).
    private func normalize() {
        pageIndex = min(max(pageIndex, 0), max(pageCount - 1, 0))
        if pagesPerSpread == 2 {
            pageIndex = PagePairing.spreadStart(of: pageIndex, offset: pairOffset)
        }
    }
}

/// Which pages go together when two show at once.
enum PagePairing {
    /// The first page of the spread holding `page`.
    static func spreadStart(of page: Int, offset: Int) -> Int {
        guard page >= offset else { return 0 }
        return page - (page - offset) % 2
    }
}
