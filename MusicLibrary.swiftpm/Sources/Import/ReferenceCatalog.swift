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
    private(set) var works: [Work] = []
    private var composersBySurname: [String: [Int]] = [:]
    /// Title word → works whose title (or other title) contains it.
    private var worksByWord: [String: [Int]] = [:]
    private var workWords: [[Set<String>]] = []

    // MARK: - Loading

    static let resourceName = "ReferenceCatalog"

    /// The catalogue in the app bundle, loaded on first use. Empty if missing.
    static let shared: ReferenceCatalog = {
        guard let url = bundledURL(), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ReferenceCatalog(tsv: "")
        }
        return ReferenceCatalog(tsv: text)
    }()

    private static func bundledURL() -> URL? {
        if let url = Bundle.main.url(forResource: resourceName, withExtension: "tsv") { return url }
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: resourceName, withExtension: "tsv")
        #else
        return nil
        #endif
    }

    init(tsv: String) {
        for line in tsv.split(separator: "\n", omittingEmptySubsequences: true) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let kind = fields.first else { continue }
            if kind == "C", fields.count >= 3 {
                let composer = Composer(surname: fields[1], forenames: fields[2], years: fields.count > 3 ? fields[3] : "")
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
                let others = fields.count > 4 ? fields[4].split(separator: ";").map(String.init) : []
                let work = Work(
                    title: fields[2], composer: composers[composerIndex],
                    catalogueNumber: fields.count > 3 ? fields[3] : "", otherTitles: others)
                let index = works.count
                works.append(work)
                let titleWords = ([work.title] + others).map { Self.words(in: $0) }.filter { !$0.isEmpty }
                workWords.append(titleWords)
                for word in titleWords.reduce(into: Set<String>(), { $0.formUnion($1) }) {
                    worksByWord[word, default: []].append(index)
                }
            }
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
        let textWords = Self.allWords(in: text)
        guard !textWords.isEmpty else { return [] }
        var candidates = Set<Int>()
        for word in textWords where word.count >= 3 {
            if let list = worksByWord[word], list.count < 4000 { candidates.formUnion(list) }
        }
        let surnames = Set(composers(mentionedIn: text).map { ComposerNames.fold($0.surname) })
        var results: [Match] = []
        for index in candidates {
            var best = 0.0
            for titleWords in workWords[index] {
                let total = titleWords.reduce(0.0) { $0 + weight(of: $1) }
                guard total > 0 else { continue }
                let found = titleWords.filter { textWords.contains($0) }.reduce(0.0) { $0 + weight(of: $1) }
                best = max(best, found / total)
            }
            let work = works[index]
            let composerFound = surnames.contains(ComposerNames.fold(work.composer.surname))
            // A one-word title ("Gloria") needs the composer too.
            let singleWord = workWords[index].allSatisfy { $0.count <= 1 }
            if best >= 0.75 && (!singleWord || composerFound) {
                results.append(Match(work: work, score: composerFound ? min(1, best + 0.2) : best * 0.8, composerFound: composerFound))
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
        let titleWords = Self.words(in: title)
        guard !titleWords.isEmpty else { return nil }
        let candidates = titleWords.flatMap { worksByWord[$0] ?? [] }
        let folded = ComposerNames.fold(surname)
        for index in Set(candidates) where ComposerNames.fold(works[index].composer.surname) == folded {
            if workWords[index].contains(titleWords) { return works[index] }
        }
        return nil
    }

    // MARK: - Words

    private func weight(of word: String) -> Double {
        // Rarer words say more: "Bogoroditse" more than "Mass".
        let count = Double(worksByWord[word]?.count ?? 1)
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
