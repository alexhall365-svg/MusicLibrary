import Foundation

/// Tidies the names that come with a PDF: its file name and its built-in title
/// and author, which are often junk ("Microsoft Word - Document1", "macbook").
enum NameCleaning {
    // MARK: - Words joined by dashes

    /// Splits words joined by dashes, underscores or plus signs:
    /// "Ding-Dong-Merrily-on-High" → "Ding Dong Merrily on High",
    /// "hear_my_prayer" → "hear my prayer".
    ///
    /// Only a run of three or more words is split, so hyphens that belong in a
    /// name stay: "Saint-Saëns", "Charles-Marie Widor", "Ding-dong!", "Op. 51-2".
    static func unjoined(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "_", with: " ")
        if !result.contains(" ") || result.filter({ $0 == "+" }).count >= 2 {
            result = result.replacingOccurrences(of: "+", with: " ")
        }
        let words = result.split(separator: " ", omittingEmptySubsequences: true).map { token -> String in
            let parts = token.split(separator: "-", omittingEmptySubsequences: true)
            let wordParts = parts.filter { $0.contains(where: \.isLetter) }
            guard parts.count >= 3, wordParts.count >= 2 else { return String(token) }
            return parts.joined(separator: " ")
        }
        return words.joined(separator: " ")
    }

    // MARK: - File names

    /// The useful part of a file name: no extension, download-site prefixes,
    /// IMSLP numbers, copy numbers or scanner counters, and words split apart.
    /// "IMSLP129918-WIMAbe5e-Elgar_Nimrod.pdf" → "Elgar Nimrod";
    /// "Ding-Dong-Merrily-on-Hig001.pdf" → "Ding Dong Merrily on Hig".
    static func cleanFileName(_ fileName: String) -> String {
        var name = (fileName as NSString).deletingPathExtension
        for (pattern, template) in fileNameRules {
            name = name.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
        }
        name = unjoined(name)
        name = stripCopyNumber(name)
        return collapse(name).trimmingCharacters(in: edgeJunk)
    }

    private static let fileNameRules: [(String, String)] = [
        // "[Free-scores.com]_", "pdfcoffee.com-", "www.cpdl.org - "
        (#"^\[?(?:www\.)?[a-z0-9-]+\.(?:com|org|net|nl|de|fr|co\.uk|info)\]?[\s_\-]*"#, ""),
        // IMSLP/PMLP numbers and WIMA codes.
        (#"\b(?:IMSLP|PMLP)\d+[\s_\-]*"#, ""),
        (#"\bWIMA[a-z0-9]{2,8}\b[\s_\-]*"#, ""),
        // Download site ids at the end: "-147583".
        (#"[\s_\-]\d{5,}$"#, ""),
        // "- Complete Score", "Full Score", "PDF", "HEX", "copy", "final" as separate words.
        (#"[\s_\-]*\b(?:complete score|full score|pdf|hex|copy|final|scan|print)\b"#, ""),
        // Track or index numbers at the start: "549_", "13.-" (but not "2 Part Songs").
        (#"^\d{1,3}[._\-]+(?=\D)"#, ""),
        // Scanner counters glued to the last word: "Hig001".
        (#"(?<=[a-z])0\d{2}$"#, ""),
    ]

    /// Removes " 2", " (1)" copy markers, but keeps "Psalm 23", "Op. 51 No. 2", "Mass No. 2".
    private static func stripCopyNumber(_ text: String) -> String {
        var name = text.trimmed
        name = name.replacingOccurrences(of: #"\s*\(\d\)$"#, with: "", options: .regularExpression)
        if let match = name.range(of: #"\s[2-9]$"#, options: .regularExpression) {
            let before = name[..<match.lowerBound].split(separator: " ").last.map { ComposerNames.fold(String($0)) } ?? ""
            let numberWords: Set<String> = [
                "no", "no.", "nr", "op", "op.", "psalm", "mass", "sonata", "suite", "part", "book", "vol",
                "vol.", "volume", "variation", "symphony", "concerto", "prelude", "fugue", "set", "series", "in",
            ]
            if !numberWords.contains(before) { name = String(name[..<match.lowerBound]) }
        }
        return name
    }

    // MARK: - Built-in PDF title and author

    /// The built-in PDF title when it says something about the music, tidied.
    /// Nil for software or placeholder titles. "Finale 2009 - [O HOLY NIGHT.mus]"
    /// gives "O HOLY NIGHT"; "Microsoft Word - Document1" gives nil.
    static func usefulPDFTitle(_ raw: String?) -> String? {
        guard var title = raw?.trimmed, !title.isEmpty else { return nil }
        let folded = ComposerNames.fold(title)
        if junkTitlePhrases.contains(where: { folded.contains($0) }) { return nil }

        // "Finale 2009 - [faur-003.MUS]": keep what's in the brackets.
        if let open = title.firstIndex(of: "["), let close = title.lastIndex(of: "]"), open < close {
            let software = ComposerNames.fold(String(title[..<open]))
            if notationSoftware.contains(where: { software.contains($0) }) {
                title = String(title[title.index(after: open)..<close])
            }
        }
        // Notation and word-processor file names: "Elgar_Nimrod.mus", "smith-responses.cap".
        title = title.replacingOccurrences(
            of: #"\.(mus|musx|mscz|mscx|sib|cap|capx|doc|docx|pdf|ly|xml|musicxml|pages|odt)$"#,
            with: "", options: [.regularExpression, .caseInsensitive])
        // "salve regina 1.0"
        title = title.replacingOccurrences(of: #"\s+v?\d+\.\d+$"#, with: "", options: .regularExpression)
        title = unjoined(title)
        title = collapse(title).trimmingCharacters(in: edgeJunk)

        let tidy = ComposerNames.fold(title)
        if placeholderTitles.contains(where: { tidy == $0 || tidy.hasPrefix($0 + " ") && tidy.dropFirst($0.count + 1).allSatisfy(\.isNumber) }) {
            return nil
        }
        // Mostly numbers or a code ("faur 003", "scan0042"): no use.
        let letters = title.filter(\.isLetter).count
        if letters < 4 || Double(letters) < Double(title.count) * 0.5 { return nil }
        if title.contains(where: \.isNumber) && letters < 6 { return nil }
        if notationSoftware.contains(where: { tidy.hasPrefix($0) }) { return nil }
        return title
    }

    /// The built-in PDF author, only when it is a known composer. Authors are
    /// usually the typesetter, the computer or a login name.
    static func usefulPDFAuthor(_ raw: String?) -> String? {
        guard let author = raw?.trimmed, !author.isEmpty, !author.contains("@") else { return nil }
        let normalized = ComposerNames.normalized(author)
        return ComposerNames.isKnown(normalized) ? normalized : nil
    }

    private static let notationSoftware = [
        "finale", "sibelius", "musescore", "dorico", "capella", "lilypond", "noteflight", "encore", "notion",
    ]

    private static let junkTitlePhrases = [
        "microsoft word", "microsoft powerpoint", "microsoft excel", "sheet music\" by", "sheet music by",
        "publishing", "music software", "acrobat", "scanned", "scanner", "camscanner", "printed from",
        "adobe", "pdf creator", "pdfcreator", "ghostscript",
    ]

    private static let placeholderTitles = [
        "untitled", "document", "document1", "untitled document", "title", "score", "full score",
        "scan", "image", "img", "doc", "new document", "print", "music", "sheet music", "pdf",
    ]

    // MARK: - Helpers

    private static let edgeJunk = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—,;:_+."))

    private static func collapse(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
