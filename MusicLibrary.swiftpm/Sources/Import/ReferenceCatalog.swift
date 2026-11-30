import Foundation

/// A built-in list of composers and well-known works (from Wikidata, CC0), used
/// to suggest likely matches to Apple Intelligence and to check its answers.
///
/// The data is a tab-separated file in the app bundle (`ReferenceCatalog.tsv`,
/// built by `scripts/build_reference_catalog.py`):
///
///     C <tab> Surname <tab> Forenames <tab> Years <tab> Other surnames (;)
///     W <tab> Composer row number <tab> Title <tab> Catalogue <tab> Other titles (;)
///
/// Composer row numbers count `C` rows from 0.
struct ReferenceCatalog: Sendable {
    struct Composer: Equatable, Sendable {
        var surname: String
        var forenames: String
        var years: String

        /// "Surname, Forenames", the library's standard form.
        var name: String { forenames.isEmpty ? surname : "\(surname), \(forenames)" }
    }

    struct Work: Equatable, Sendable {
        var title: String
        var composer: Composer
        var catalogueNumber: String
        var otherTitles: [String]
    }

    struct Match: Equatable, Sendable {
        var work: Work
        /// 0...1: how much of the title was found, weighted by how rare the words are.
        var score: Double
        /// True when the composer's surname also appears in the text.
        var composerFound: Bool
    }

    private(set) var composers: [Composer] = []
    private var composersBySurname: [String: [Int]] = [:]

    // Works are stored compactly (this list has ~100,000 of them, and older
    // devices have little memory): plain arrays, with title words as numbers.
    private var titles: [String] = []
    private var catalogueNumbers: [String] = []
    private var otherTitleText: [String] = []
    private var workComposer: [Int32] = []
    /// Word numbers of every title variant, end to end; `variantStart` marks where
    /// each variant begins and `workVariantStart` which variants belong to each work.
    private var variantWords: [Int32] = []
    private var variantStart: [Int32] = []
    private var workVariantStart: [Int32] = []
    private var wordIDs: [String: Int32] = [:]
    /// For each word, the works whose titles contain it (`postingStart` marks where
    /// each word's list begins in `postings`).
    private var postingStart: [Int32] = []
    private var postings: [Int32] = []

    var workCount: Int { titles.count }

    func work(_ index: Int) -> Work {
        Work(
            title: titles[index],
            composer: composers[Int(workComposer[index])],
            catalogueNumber: catalogueNumbers[index],
            otherTitles: otherTitleText[index].isEmpty ? [] : otherTitleText[index].split(separator: ";").map(String.init))
    }

    // MARK: - Loading

    static let resourceName = "ReferenceCatalog"

    /// The catalogue in the app bundle, loaded when first needed. It takes a few tens
    /// of megabytes, so it is only kept while labelling: `releaseShared()` frees it
    /// (called when labelling ends and on low-memory warnings).
    static var shared: ReferenceCatalog { SharedCatalog.instance.catalog }

    static func releaseShared() { SharedCatalog.instance.release() }

    static func loadBundled() -> ReferenceCatalog {
        guard let url = bundledURL(), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ReferenceCatalog(tsv: "")
        }
        return ReferenceCatalog(tsv: text)
    }

    private static func bundledURL() -> URL? {
        if let url = Bundle.main.url(forResource: resourceName, withExtension: "tsv") { return url }
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: resourceName, withExtension: "tsv")
        #else
        return nil
        #endif
    }

    init(tsv: String) {
        var workWordLists: [[Int32]] = []  // distinct words per work, for the postings
        for line in tsv.split(separator: "\n", omittingEmptySubsequences: true) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard let kind = fields.first else { continue }
            if kind == "C", fields.count >= 3 {
                let composer = Composer(surname: String(fields[1]), forenames: String(fields[2]), years: fields.count > 3 ? String(fields[3]) : "")
                let index = composers.count
                composers.append(composer)
                var keys = [ComposerNames.fold(composer.surname)]
                if fields.count > 4 {
                    keys += fields[4].split(separator: ";").map { ComposerNames.fold(String($0)) }
                }
                for key in Set(keys) where !key.isEmpty {
                    composersBySurname[key, default: []].append(index)
                }
            } else if kind == "W", fields.count >= 3, let composerIndex = Int(fields[1]), composers.indices.contains(composerIndex) {
                let title = String(fields[2])
                let others = fields.count > 4 ? String(fields[4]) : ""
                titles.append(title)
                catalogueNumbers.append(fields.count > 3 ? String(fields[3]) : "")
                otherTitleText.append(others)
                workComposer.append(Int32(composerIndex))
                workVariantStart.append(Int32(variantStart.count))
                var distinct = Set<Int32>()
                for variant in [title] + others.split(separator: ";").map(String.init) {
                    let words = Self.words(in: variant)
                    guard !words.isEmpty else { continue }
                    variantStart.append(Int32(variantWords.count))
                    for word in words.sorted() {
                        let id = intern(word)
                        variantWords.append(id)
                        distinct.insert(id)
                    }
                }
                workWordLists.append(Array(distinct))
            }
        }
        workVariantStart.append(Int32(variantStart.count))
        variantStart.append(Int32(variantWords.count))

        // Build the word → works lists in two passes, into flat arrays.
        var counts = [Int32](repeating: 0, count: wordIDs.count + 1)
        for list in workWordLists { for id in list { counts[Int(id)] += 1 } }
        postingStart = [Int32](repeating: 0, count: wordIDs.count + 1)
        var running: Int32 = 0
        for id in 0..<wordIDs.count {
            postingStart[id] = running
            running += counts[id]
        }
        postingStart[wordIDs.count] = running
        postings = [Int32](repeating: 0, count: Int(running))
        var fill = postingStart
        for (work, list) in workWordLists.enumerated() {
            for id in list {
                postings[Int(fill[Int(id)])] = Int32(work)
                fill[Int(id)] += 1
            }
        }
    }

    private mutating func intern(_ word: String) -> Int32 {
        if let id = wordIDs[word] { return id }
        let id = Int32(wordIDs.count)
        wordIDs[word] = id
        return id
    }

    private func worksContaining(_ id: Int32) -> ArraySlice<Int32> {
        postings[Int(postingStart[Int(id)])..<Int(postingStart[Int(id) + 1])]
    }

    /// The word lists of each title variant of a work.
    private func variants(of work: Int) -> [ArraySlice<Int32>] {
        (Int(workVariantStart[work])..<Int(workVariantStart[work + 1])).map { variant in
            variantWords[Int(variantStart[variant])..<Int(variantStart[variant + 1])]
        }
    }

    var isEmpty: Bool { composers.isEmpty }

    // MARK: - Composers

    func isKnownComposer(surname: String) -> Bool {
        composersBySurname[ComposerNames.fold(surname)] != nil
    }

    func composers(withSurname surname: String) -> [Composer] {
        (composersBySurname[ComposerNames.fold(surname)] ?? []).map { composers[$0] }
    }

    /// Composers whose surname appears as a word in the text.
    func composers(mentionedIn text: String) -> [Composer] {
        let words = Self.orderedWords(in: text)
        var found: [Int] = []
        for (index, word) in words.enumerated() {
            if word.count >= 3 { found += composersBySurname[word] ?? [] }
            // Two-word surnames ("Vaughan Williams", "Lloyd Webber").
            if index + 1 < words.count { found += composersBySurname["\(word) \(words[index + 1])"] ?? [] }
        }
        return Array(Set(found)).sorted().map { composers[$0] }
    }

    // MARK: - Works

    /// Works whose title appears in the text (file name, heading, PDF title and
    /// first lyrics), best first. A title counts when most of its words are found;
    /// rare words count for more than common ones.
    func matches(in text: String, limit: Int = 5) -> [Match] {
        let textIDs = Set(Self.allWords(in: text).compactMap { wordIDs[$0] })
        guard !textIDs.isEmpty else { return [] }
        var candidates = Set<Int32>()
        for id in textIDs {
            let list = worksContaining(id)
            if list.count < 4000 { candidates.formUnion(list) }
        }
        let surnames = Set(composers(mentionedIn: text).map { ComposerNames.fold($0.surname) })
        var results: [Match] = []
        for candidate in candidates {
            let index = Int(candidate)
            let composer = composers[Int(workComposer[index])]
            let composerFound = surnames.contains(ComposerNames.fold(composer.surname))
            let nameIDs = Set(Self.words(in: composer.name).compactMap { wordIDs[$0] })
            var best = 0.0
            for variant in variants(of: index) {
                // A "title" that is just a name (a work called "Gabriel" by Gabriel) says nothing.
                if variant.allSatisfy(nameIDs.contains) { continue }
                let total = variant.reduce(0.0) { $0 + weight(of: $1) }
                guard total > 0 else { continue }
                let found = variant.filter(textIDs.contains).reduce(0.0) { $0 + weight(of: $1) }
                let fraction = found / total
                // Without the composer on the page, every word of a title of two or more
                // words must be there; with the composer, most of the title will do.
                if composerFound ? fraction >= 0.75 : (fraction >= 0.999 && variant.count >= 2) {
                    best = max(best, fraction)
                }
            }
            if best > 0 {
                results.append(Match(work: work(index), score: composerFound ? min(1, best + 0.2) : best * 0.8, composerFound: composerFound))
            }
        }
        return Array(results.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.work.title.count > $1.work.title.count
        }.prefix(limit))
    }

    /// The catalogue's spelling of a title by this composer, when it's the same work.
    func canonicalWork(title: String, composer: String) -> Work? {
        let surname = ComposerNames.normalized(composer).split(separator: ",").first.map(String.init) ?? composer
        let titleIDs = Self.words(in: title).map { wordIDs[$0] }
        guard !titleIDs.isEmpty, !titleIDs.contains(nil) else { return nil }
        let wanted = Set(titleIDs.compactMap { $0 })
        let folded = ComposerNames.fold(surname)
        guard let first = wanted.first else { return nil }
        for candidate in worksContaining(first) {
            let index = Int(candidate)
            guard ComposerNames.fold(composers[Int(workComposer[index])].surname) == folded else { continue }
            if variants(of: index).contains(where: { Set($0) == wanted }) { return work(index) }
        }
        return nil
    }

    // MARK: - Words

    private func weight(of id: Int32) -> Double {
        // Rarer words say more: "Bogoroditse" more than "Mass".
        let count = Double(max(worksContaining(id).count, 1))
        return 1 / log2(2 + count)
    }

    static let stopWords: Set<String> = [
        "the", "a", "an", "and", "of", "in", "on", "to", "for", "by", "with", "from", "my", "o", "oh",
        "de", "la", "le", "les", "des", "du", "et", "der", "die", "das", "und", "il", "di", "del", "e",
        "no", "nr", "op", "major", "minor", "dur", "moll", "is", "be", "me", "thy", "thou", "ye",
    ]

    /// Significant title words: folded, no punctuation, no stop words or numbers.
    static func words(in text: String) -> Set<String> {
        Set(allWords(in: text).filter { !stopWords.contains($0) && !$0.allSatisfy(\.isNumber) })
    }

    static func allWords(in text: String) -> Set<String> {
        Set(orderedWords(in: text))
    }

    static func orderedWords(in text: String) -> [String] {
        let folded = ComposerNames.fold(text)
        return folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}

/// Holds the bundled catalogue while it's in use, and lets it go afterwards.
private final class SharedCatalog: @unchecked Sendable {
    static let instance = SharedCatalog()
    private let lock = NSLock()
    private var loaded: ReferenceCatalog?
    private var observer: NSObjectProtocol?

    private init() {
        #if canImport(UIKit)
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("UIApplicationDidReceiveMemoryWarningNotification"), object: nil, queue: nil
        ) { [weak self] _ in self?.release() }
        #endif
    }

    var catalog: ReferenceCatalog {
        lock.lock()
        defer { lock.unlock() }
        if let loaded { return loaded }
        let catalog = ReferenceCatalog.loadBundled()
        loaded = catalog
        return catalog
    }

    func release() {
        lock.lock()
        loaded = nil
        lock.unlock()
    }
}
