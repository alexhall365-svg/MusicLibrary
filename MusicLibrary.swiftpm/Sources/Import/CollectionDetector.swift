import Foundation

/// Reads the heading at the top of a page and says whether a new piece starts there.
protocol CollectionHeadingReader: Sendable {
    func readHeading(_ text: String) async -> ContentsItem?
}

/// Decides whether a PDF might hold several pieces, and finds them.
///
/// Scanning every page is slow, so it only happens when a cheap check suggests a
/// collection: bookmarks, a contents page, a title such as "Carols for Choirs",
/// numbered headings partway through, or Apple Intelligence saying so. Short PDFs
/// are never scanned.
enum CollectionDetector {
    /// PDFs shorter than this are always single pieces.
    static let minimumPages = 5
    /// No more pages than this are scanned.
    static let maximumPages = 400

    struct Signals: Equatable, Sendable {
        var pageCount = 0
        var bookmarkCount = 0
        var hasContentsPage = false
        var names: [String] = []
        var modelSaysSeveral = false
        /// Pages (after the first) whose text layer starts with a numbered heading.
        var numberedHeadingPages = 0
    }

    static func shouldScan(_ signals: Signals) -> Bool {
        guard signals.pageCount >= minimumPages else { return false }
        if signals.bookmarkCount >= 2 || signals.hasContentsPage || signals.modelSaysSeveral { return true }
        if signals.numberedHeadingPages >= 2 { return true }
        return signals.names.contains(where: soundsLikeCollection)
    }

    /// Titles such as "Carols for Choirs", "Six Anthems", "Volume 2", "Service booklet".
    static func soundsLikeCollection(_ name: String) -> Bool {
        let words = ReferenceCatalog.orderedWords(in: name)
        let collectionWords: Set<String> = [
            "carols", "anthems", "hymns", "songs", "motets", "chorales", "partsongs", "madrigals", "canticles",
            "collection", "collected", "anthology", "album", "book", "volume", "vol", "selected", "favourite",
            "favorite", "suites", "pieces", "preludes", "voluntaries", "booklet", "programme", "program",
            "service", "christmas", "advent", "easter", "remembrance", "lessons", "repertoire", "folder",
        ]
        if words.contains(where: collectionWords.contains) { return true }
        // "6 English Suites", "Six Anthems", "Three Motets".
        let counts: Set<String> = ["two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "twelve", "24"]
        return words.enumerated().contains { index, word in
            (counts.contains(word) || (Int(word).map { $0 >= 2 && $0 <= 60 } ?? false)) && index + 1 < words.count
                && words[(index + 1)...].contains { $0.hasSuffix("s") && $0.count > 4 }
        }
    }

    // MARK: - Bookmarks

    /// Bookmarks as contents, when they look like pieces rather than "Page 1" or a single entry.
    static func contents(fromBookmarks bookmarks: [(title: String, pageIndex: Int)]) -> [ContentsItem] {
        let items = bookmarks.compactMap { entry -> ContentsItem? in
            let title = LabelConsistency.tidyTitle(entry.title)
            let folded = ComposerNames.fold(title)
            if title.isEmpty || folded.hasPrefix("page ") || folded == "cover" || folded == "contents" || folded == "index" {
                return nil
            }
            let parts = splitCredit(title)
            return ContentsItem(title: parts.title, composer: parts.composer, page: entry.pageIndex + 1)
        }
        return items.count >= 2 ? items : []
    }

    // MARK: - Contents page

    private static let contentsWords: Set<String> = ["contents", "index", "inhalt", "inhaltsverzeichnis", "table", "sommaire", "indice"]
    private static let trailingPageRegex = try! NSRegularExpression(pattern: #"^(.{3,}?)[\s.·…_-]+(\d{1,4})$"#)
    private static let leadingPageRegex = try! NSRegularExpression(pattern: #"^(\d{1,4})[\s.]+(.{3,})$"#)

    /// True when the page reads like a contents list.
    static func isContentsPage(_ lines: [TextLine]) -> Bool {
        let top = lines.filter { $0.y < 0.3 }.map { ComposerNames.fold($0.text) }
        let hasHeading = top.contains { line in ReferenceCatalog.orderedWords(in: line).contains(where: contentsWords.contains) }
        return hasHeading && contentsEntries(in: lines).count >= 3
    }

    /// Entries such as "Ding dong! Merrily on high ........ 12" with their printed page.
    static func contentsEntries(in lines: [TextLine]) -> [ContentsItem] {
        lines.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.compactMap { line -> ContentsItem? in
            let text = line.text.trimmed
            let range = NSRange(text.startIndex..., in: text)
            var title: String?
            var page: Int?
            if let match = trailingPageRegex.firstMatch(in: text, range: range),
               let titleRange = Range(match.range(at: 1), in: text), let pageRange = Range(match.range(at: 2), in: text) {
                title = String(text[titleRange]); page = Int(text[pageRange])
            } else if let match = leadingPageRegex.firstMatch(in: text, range: range),
                      let pageRange = Range(match.range(at: 1), in: text), let titleRange = Range(match.range(at: 2), in: text) {
                title = String(text[titleRange]); page = Int(text[pageRange])
            }
            guard let rawTitle = title, let page, rawTitle.filter(\.isLetter).count >= 3 else { return nil }
            if contentsWords.contains(ComposerNames.fold(rawTitle)) { return nil }
            let parts = splitCredit(rawTitle.trimmingCharacters(in: CharacterSet(charactersIn: " .·…_-")))
            return ContentsItem(title: LabelConsistency.tidyTitle(parts.title), composer: parts.composer, page: page)
        }
    }

    /// Printed page numbers rarely match PDF pages (covers, front matter).
    /// Finds the offset from the page where the first listed title appears.
    static func pageOffset(for items: [ContentsItem], topStrips: [TextLine]) -> Int {
        for item in items.prefix(3) where item.page > 0 {
            let words = ReferenceCatalog.words(in: item.title)
            guard !words.isEmpty else { continue }
            let pages = Dictionary(grouping: topStrips, by: \.page)
            if let found = pages.keys.sorted().first(where: { page in
                let text = pages[page]!.map(\.text).joined(separator: " ")
                return Double(ReferenceCatalog.words(in: text).intersection(words).count) / Double(words.count) >= 0.75
            }) {
                return found - (item.page - 1)
            }
        }
        return 0
    }

    // MARK: - Headings

    struct Heading: Equatable, Sendable {
        var item: ContentsItem
        /// True when the rules are sure; otherwise Apple Intelligence can be asked.
        var isCertain: Bool
    }

    private static let numberedRegex = try! NSRegularExpression(pattern: #"^(\d{1,3})[.)]\s+(\S.*)$"#)
    private static let yearsRegex = try! NSRegularExpression(pattern: #"\(?\b1[0-9]{3}\s*[-–]\s*(1[0-9]{3}|20[0-9]{2})?\)?"#)

    private static let tempoWords: Set<String> = [
        "andante", "allegro", "adagio", "moderato", "largo", "lento", "presto", "vivace", "allegretto",
        "andantino", "grave", "maestoso", "slow", "slowly", "quick", "quickly", "lively", "gently", "brightly",
        "flowing", "steady", "tempo", "rit", "cresc", "dim", "mf", "mp", "pp", "ff", "solo", "tutti",
        "soprano", "alto", "tenor", "bass", "organ", "piano", "unison", "harmony", "verse", "refrain",
    ]

    /// The heading at the top of a page, if a new piece seems to start there.
    /// `previousTitle` is the piece in progress and `earlierTitles` every piece found
    /// so far: their running headers ("GOOD KING WENCESLAS" on each page) are ignored.
    static func heading(in topLines: [TextLine], previousTitle: String?, earlierTitles: [String] = []) -> Heading? {
        let lines = topLines.filter { line in
            let text = line.text.trimmed
            let words = ReferenceCatalog.orderedWords(in: text)
            if text.filter(\.isLetter).count < 3 || !PageLayout.isReadable(text) { return false }
            if words.allSatisfy({ tempoWords.contains($0) || $0.allSatisfy(\.isNumber) }) { return false }
            return true
        }
        guard !lines.isEmpty else { return nil }
        let heights = lines.map(\.height).sorted()
        let median = heights[heights.count / 2]

        var titleLine: TextLine?
        var numbered = false
        for line in lines {
            let text = line.text.trimmed
            let range = NSRange(text.startIndex..., in: text)
            if let match = numberedRegex.firstMatch(in: text, range: range), let titleRange = Range(match.range(at: 2), in: text),
               String(text[titleRange]).filter(\.isLetter).count >= 4, isPlausibleTitle(String(text[titleRange]), numbered: true) {
                titleLine = TextLine(text: String(text[titleRange]), page: line.page, x: line.x, y: line.y, width: line.width, height: line.height)
                numbered = true
                break
            }
        }
        if titleLine == nil {
            titleLine = lines.filter { line in
                let letters = line.text.filter(\.isLetter)
                let isCaps = letters.count >= 6 && letters == letters.uppercased()
                return (line.height >= median * 1.3 || isCaps) && !isCredit(line.text) && isPlausibleTitle(line.text, numbered: false)
            }.max { $0.height < $1.height }
        }
        guard let title = titleLine else { return nil }

        let titleText = LabelConsistency.tidyTitle(title.text.trimmingCharacters(in: CharacterSet(charactersIn: " .")))
        guard titleText.filter(\.isLetter).count >= 3 else { return nil }
        for earlier in ([previousTitle].compactMap { $0 } + earlierTitles) where sameTitle(titleText, earlier) || overlaps(titleText, earlier) {
            return nil
        }

        // Lines just below "Words by" or "Text:" name the poet, not the composer.
        let wordsCredits = lines.filter { line in
            let folded = ComposerNames.fold(line.text)
            return ["words", "text", "poem", "translated", "paraphrase", "lyrics"].contains { folded.hasPrefix($0) }
        }
        let poetLines = lines.filter { line in
            wordsCredits.contains { credit in
                credit == line || (abs(line.x - credit.x) < 0.15 && line.y > credit.y && line.y - credit.y < 0.04)
            }
        }
        let creditLines = lines.filter { line in
            line != title && !poetLines.contains(line)
                && (isCredit(line.text) || (line.x >= 0.5 && looksLikeName(line.text)))
        }

        var item = ContentsItem(title: titleText, page: title.page + 1)
        for line in creditLines {
            let credit = parseCredit(line.text)
            if item.composer.isEmpty { item.composer = cleanName(credit.composer) }
            if item.arranger.isEmpty { item.arranger = cleanName(credit.arranger) }
        }
        let certain = numbered || !item.composer.isEmpty || !item.arranger.isEmpty
        return Heading(item: item, isCertain: certain)
    }

    /// Rules out lyrics, voice labels and markings that are big or in capitals but
    /// aren't titles: "Bring me f", "(sopranos)", "Wen-ces-las".
    static func isPlausibleTitle(_ text: String, numbered: Bool) -> Bool {
        let trimmed = text.trimmed
        guard let first = trimmed.first else { return false }
        if "([{-–".contains(first) || trimmed.hasSuffix("-") { return false }
        let words = ReferenceCatalog.orderedWords(in: trimmed)
        guard (1...14).contains(words.count) else { return false }
        let markings: Set<String> = ["f", "p", "mf", "mp", "ff", "pp", "fff", "ppp", "sf", "sfz", "cresc", "dim", "rit", "rall", "tutti", "solo", "unis"]
        if words.contains(where: markings.contains) { return false }
        if words.allSatisfy({ StaffLabels.isLabelWord($0) || tempoWords.contains($0) }) { return false }
        // Lyrics start in lower case and are broken into syllables.
        if !numbered && first.isLetter && first.isLowercase { return false }
        if trimmed.contains(" - ") || trimmed.range(of: #"\p{L}-\s"#, options: .regularExpression) != nil { return false }
        return true
    }

    /// "Good King Wenceslas" and "Wenceslas, Good King" or "Good King": the same heading.
    static func overlaps(_ a: String, _ b: String) -> Bool {
        let x = ReferenceCatalog.words(in: a), y = ReferenceCatalog.words(in: b)
        guard x.count >= 2, y.count >= 2 else { return false }
        return x.isSubset(of: y) || y.isSubset(of: x)
    }

    // MARK: - Names

    /// Words that never appear in a composer's name: they come from titles, lyrics or labels.
    private static let nonNameWords: Set<String> = [
        "the", "and", "of", "my", "me", "our", "your", "his", "her", "thy", "thee", "good", "king", "lord", "god",
        "christ", "jesus", "christmas", "carol", "carols", "song", "songs", "hymn", "hymns", "tune", "second", "first",
        "third", "verse", "verses", "refrain", "chorus", "choir", "unison", "organ", "piano", "soprano", "sopranos",
        "alto", "altos", "tenor", "tenors", "bass", "basses", "by", "words", "music", "text", "arr", "arranged", "harm",
        "harmonised", "harmonized", "descant", "version", "part", "parts", "page", "no", "op", "bring", "come", "all",
        "ye", "faithful", "o", "oh", "sing", "holy", "night", "day", "in", "on", "to", "for", "with", "from", "is",
        "edition", "score", "copyright", "publisher", "press", "printed", "anthem", "motet", "mass", "psalm",
    ]

    /// A composer or arranger name worth keeping, in the library's form ("Surname,
    /// Forenames"), or "" for anything that isn't a name. Known composers get their
    /// usual spelling ("Davies, H. Walford" becomes "Davies, Walford").
    static func cleanName(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"\(?\b1[0-9]{3}\s*[-–]\s*(?:1[0-9]{3}|20[0-9]{2}|[0-9]{2})?\)?"#, with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:"))
        // A full stop ends a sentence, but not an initial ("H. J.").
        if text.hasSuffix("."), text.dropLast().split(separator: " ").last.map({ $0.count > 1 && !$0.hasSuffix(".") }) == true {
            text = String(text.dropLast())
        }
        guard !text.isEmpty else { return "" }
        let folded = ComposerNames.fold(text)
        if ["traditional", "trad", "anonymous", "anon", "plainsong"].contains(folded) { return ComposerNames.normalized(text) }
        if text.contains(where: { "!?()[]0123456789\"/&".contains($0) }) { return "" }
        let words = ReferenceCatalog.orderedWords(in: text)
        guard (1...5).contains(words.count), !words.contains(where: nonNameWords.contains) else { return "" }
        let normalized = ComposerNames.normalized(text)
        if let canonical = canonicalName(normalized) { return canonical }
        // A single word is only a name when it's a well-known composer in the app's
        // own list ("Bach"), never just any surname in the large reference list.
        if words.count == 1 { return ComposerNames.isWellKnown(normalized) ? normalized : "" }
        if ComposerNames.isKnown(normalized) { return normalized }
        // Someone not in the reference list: needs a forename and a surname, capitalised.
        let displayWords = normalized.replacingOccurrences(of: ",", with: " ").split(separator: " ")
        guard displayWords.count >= 2, looksLikeName(displayWords.joined(separator: " ")) else { return "" }
        return normalized
    }

    /// The reference catalogue's form of a composer's name, when the surname and
    /// forenames clearly point to one person ("Davies, H. Walford" → "Davies, Walford").
    /// Only the catalogue's main surnames count here, not older or other names.
    static func canonicalName(_ name: String) -> String? {
        let parts = name.split(separator: ",", maxSplits: 1).map { String($0).trimmed }
        guard let surname = parts.first, !surname.isEmpty, parts.count == 2, !parts[1].isEmpty else { return nil }
        let folded = ComposerNames.fold(surname)
        let candidates = ReferenceCatalog.shared.composers(withSurname: surname)
            .filter { ComposerNames.fold($0.surname) == folded }
        let matching = candidates.filter { candidate in
            let theirs = candidate.name
            return ComposerNames.fold(theirs) == ComposerNames.fold(name)
                || ComposerNames.isVariant(theirs, of: name) || ComposerNames.isVariant(name, of: theirs)
        }
        return matching.count == 1 ? matching[0].name : nil
    }

    /// Lines that name a composer or arranger.
    static func isCredit(_ text: String) -> Bool {
        let folded = ComposerNames.fold(text)
        let creditWords = ["arr.", "arr ", "arranged", "harm", "music by", "words by", "traditional", "trad.", "anon", "century",
                           "composed", "edited", "ed. "]
        if creditWords.contains(where: { folded.contains($0) }) { return true }
        if yearsRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return true }
        let surnames = ReferenceCatalog.shared.composers(mentionedIn: text)
        return !surnames.isEmpty && ReferenceCatalog.orderedWords(in: text).count <= 5
    }

    /// "Robert Lucas Pearsall", "JOHN GARDNER": two to four capitalised words.
    static func looksLikeName(_ text: String) -> Bool {
        let words = text.trimmed.split(separator: " ")
        guard (2...4).contains(words.count) else { return false }
        let particles: Set<String> = ["van", "von", "de", "da", "di", "der", "le", "la"]
        return words.allSatisfy { word in
            let letters = word.filter { $0.isLetter }
            guard letters.count == word.filter({ !".-'’".contains($0) }).count, let first = letters.first else { return false }
            return first.isUppercase || particles.contains(String(word))
        }
    }

    /// "arranged by DAVID WILLCOCKS" → arranger; "Felix Mendelssohn (1809–47)" → composer.
    static func parseCredit(_ text: String) -> (composer: String, arranger: String) {
        var clean = text.replacingOccurrences(of: #"\(?\b1[0-9]{3}\s*[-–]\s*(?:1[0-9]{3}|20[0-9]{2}|[0-9]{2})?\)?"#, with: "", options: .regularExpression)
        clean = clean.trimmed
        let folded = ComposerNames.fold(clean)
        if folded.hasPrefix("words") || folded.hasPrefix("text") || folded.hasPrefix("poem") { return ("", "") }
        if let range = clean.range(of: #"(?i)\b(arr(anged)?|harm(oni[sz]ed)?|descant[^,]*|ed(ited)?)\.?\s*(by)?\s+"#, options: .regularExpression) {
            let before = String(clean[..<range.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;"))
            let after = String(clean[range.upperBound...])
            let composer = before.isEmpty ? "" : creditName(before)
            return (composer, ComposerNames.normalized(after.trimmingCharacters(in: CharacterSet(charactersIn: " ,;."))))
        }
        clean = clean.replacingOccurrences(of: #"(?i)^(music|composed|melody|tune)( by)?\s*:?\s*"#, with: "", options: .regularExpression)
        return (creditName(clean), "")
    }

    private static func creditName(_ text: String) -> String {
        let folded = ComposerNames.fold(text)
        if folded.contains("traditional") || folded.hasPrefix("trad") || folded.contains("century") { return "Traditional" }
        if folded.hasPrefix("anon") || folded.contains("composer unknown") { return "Anonymous" }
        return ComposerNames.normalized(text.trimmingCharacters(in: CharacterSet(charactersIn: " ,;.")))
    }

    /// "Ding dong! Merrily on high – Traditional" → title and composer.
    static func splitCredit(_ text: String) -> (title: String, composer: String) {
        for separator in [" – ", " — ", " - ", " / "] {
            if let range = text.range(of: separator, options: .backwards) {
                let tail = String(text[range.upperBound...])
                if isCredit(tail) || ComposerNames.isKnown(tail) {
                    return (String(text[..<range.lowerBound]).trimmed, creditName(tail))
                }
            }
        }
        return (text.trimmed, "")
    }

    static func sameTitle(_ a: String, _ b: String) -> Bool {
        let x = ReferenceCatalog.words(in: a), y = ReferenceCatalog.words(in: b)
        guard !x.isEmpty, !y.isEmpty else { return ComposerNames.fold(a) == ComposerNames.fold(b) }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) >= 0.75
    }

    /// The finished contents: at least two different pieces, or nothing.
    static func finished(_ items: [ContentsItem]) -> [ContentsItem] {
        let items = items.map { item -> ContentsItem in
            var item = item
            item.composer = cleanName(item.composer)
            item.arranger = cleanName(item.arranger)
            return item
        }
        var result: [ContentsItem] = []
        for item in items where !result.contains(where: { sameTitle($0.title, item.title) && abs($0.page - item.page) <= 1 }) {
            result.append(item)
        }
        let distinct = Set(result.map { ReferenceCatalog.words(in: $0.title) })
        return distinct.count >= 2 ? result : []
    }
}
