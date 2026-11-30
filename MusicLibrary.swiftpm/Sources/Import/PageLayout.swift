import Foundation

/// One line of text on a page, from the PDF's text layer or from text recognition.
/// Positions are fractions of the page size, measured from the top left.
struct TextLine: Codable, Equatable, Sendable {
    var text: String
    var page: Int
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

/// The text of a score's first page sorted by where it sits: the heading at the
/// top, staff labels in the left margin, copyright lines at the bottom and the
/// first words sung. A small language model does much better with these sorted
/// than with one jumbled block of text.
struct PageSections: Equatable, Sendable {
    var heading: [String] = []
    var staffLabels: [String] = []
    var footer: [String] = []
    var firstLyrics: String?
    var other: [String] = []

    var isEmpty: Bool {
        heading.isEmpty && staffLabels.isEmpty && footer.isEmpty && firstLyrics == nil && other.isEmpty
    }
}

enum PageLayout {
    /// Lines in the left margin narrower than this are staff labels.
    static let labelMargin = 0.14
    /// Lines below this are footers.
    static let footerTop = 0.9

    static func sections(of lines: [TextLine]) -> PageSections {
        let page = lines.map(\.page).min() ?? 0
        let firstPage = lines
            .filter { $0.page == page && !$0.text.trimmed.isEmpty }
            .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        var sections = PageSections()

        var labels = firstPage.filter(isStaffLabel)
        // A label run together with the music beside it: keep just the leading label word.
        for line in firstPage where line.x < labelMargin && !isStaffLabel(line) {
            if let first = line.text.split(separator: " ").first, StaffLabels.isLabelWord(String(first)) {
                labels.append(TextLine(text: String(first), page: line.page, x: line.x, y: line.y, width: 0.05, height: line.height))
            }
        }
        labels.sort { ($0.y, $0.x) < ($1.y, $1.x) }
        sections.staffLabels = labels.map { $0.text.trimmed }

        let lyricLines = firstPage.filter { isLyric($0.text) && !isStaffLabel($0) }
        if let first = lyricLines.first {
            sections.firstLyrics = joinSyllables(first.text)
        }

        // The heading is everything above the first system (the first label or lyric).
        let systemTop = ([labels.first?.y, lyricLines.first?.y].compactMap { $0 }.min() ?? 0.3) - 0.01
        let headingLimit = min(max(systemTop, 0.12), 0.4)
        for line in firstPage {
            let text = line.text.trimmed
            if isStaffLabel(line) || !isReadable(text) { continue }
            if line.y >= footerTop || isCopyright(text) {
                sections.footer.append(text)
            } else if line.y < headingLimit {
                sections.heading.append(text)
            } else if !isLyric(text) {
                sections.other.append(text)
            }
        }
        sections.heading = Array(sections.heading.prefix(14))
        sections.other = sections.other.filter { $0.count > 2 }
        return sections
    }

    /// Lines at the top of a page, for spotting where a new piece starts.
    static func topStrip(of lines: [TextLine], page: Int, fraction: Double = 0.22) -> [TextLine] {
        lines.filter { $0.page == page && $0.y < fraction && !$0.text.trimmed.isEmpty }
            .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }

    // MARK: - Classifying lines

    static func isStaffLabel(_ line: TextLine) -> Bool {
        guard line.x < labelMargin, line.x + line.width < labelMargin + 0.08,
              isReadable(line.text) || StaffLabels.isShortLabel(line.text) else { return false }
        let words = line.text.split(whereSeparator: { $0.isWhitespace })
        return !words.isEmpty && words.count <= 4 && line.text.count <= 28 && line.text.contains(where: \.isLetter)
    }

    /// Sung text split into syllables: "Lit - tle lamb, who made thee?"
    static func isLyric(_ text: String) -> Bool {
        guard isReadable(text) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        let hyphens = syllableRegex.numberOfMatches(in: text, range: range)
        let words = text.split(whereSeparator: { $0.isWhitespace })
        return hyphens >= 2 && words.count >= 4
    }

    private static let syllableRegex = try! NSRegularExpression(pattern: #"\p{L}\s*-+\s+\p{L}|\p{L}\s+-+\s*\p{L}"#)

    /// Music-notation fonts put glyphs in the text layer ("& b b c", "œ ˙ ™"). Real
    /// text is mostly letters, with at least one word of two or more letters.
    static func isReadable(_ text: String) -> Bool {
        let visible = text.filter { !$0.isWhitespace }
        guard !visible.isEmpty else { return false }
        if visible.contains(where: { musicGlyphs.contains($0) }) { return false }
        // Private-use characters come from music fonts such as Bravura or Maestro.
        if visible.unicodeScalars.contains(where: { (0xE000...0xF8FF).contains($0.value) }) { return false }
        let letters = visible.filter { $0.isLetter }
        guard letters.count >= 2, Double(letters.count) >= Double(visible.count) * 0.5 else { return false }
        let words = text.split(whereSeparator: { !$0.isLetter })
        return words.contains { $0.count >= 2 } || words.count == 1 && text.trimmed.count <= 4
    }

    private static let musicGlyphs: Set<Character> = [
        "œ", "˙", "™", "°", "Ó", "‰", "Œ", "∑", "Â", "≈", "\u{FFFD}", "&", "?", "@", "#", "$", "!", "§",
    ]

    static func isCopyright(_ text: String) -> Bool {
        let folded = ComposerNames.fold(text)
        return text.contains("©") || folded.contains("copyright") || folded.contains("all rights reserved")
            || folded.contains("photocopying") || folded.contains("printed in")
    }

    /// "Lit - tle lamb, who made thee?" → "Little lamb, who made thee?"
    static func joinSyllables(_ text: String) -> String {
        var result = text.replacingOccurrences(of: #"\s*-+\s*(?=\p{L})"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "_", with: "")
        return result.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
