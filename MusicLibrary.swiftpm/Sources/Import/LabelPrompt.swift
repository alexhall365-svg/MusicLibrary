import Foundation

/// The instructions and prompt given to the on-device model. Kept apart from the
/// Foundation Models code so they can be read and tested on their own.
///
/// The model has a small context window (about 4,000 tokens for instructions,
/// prompt and answer together), so everything here is kept short.
enum LabelPrompt {
    static let instructions = """
    You catalogue sheet music for a musician's library: choral and church music, songs, \
    organ, piano and instrumental pieces. You get a PDF's file name, its built-in title, and the \
    text of its first page sorted into heading, staff labels, first sung words and footer. The \
    text can contain OCR mistakes. Identify the piece.

    Rules:
    - The title is usually the biggest line of the heading. Ignore publishers, series names, \
    prices, copyright lines, tempo markings and page numbers.
    - File names and PDF titles often use dashes or underscores instead of spaces, e.g. \
    "Ding-dong-merrily-on-high" or "hear_my_prayer". Treat them as spaces and give the title in \
    normal written form ("Ding dong! Merrily on high"). Keep hyphens that belong in a name, such \
    as "Saint-Saëns" or "Charles-Marie".
    - The composer is often top right, after "Music by" or with dates. Names after "arr.", \
    "harm.", "ed." or "transcr." are the arranger or editor, not the composer. For a traditional \
    tune the composer is "Traditional".
    - Staff labels show who performs: Soprano, Alto, Tenor and Bass mean a choir; one voice with \
    piano is a solo song; Manual and Pedal (Man., Ped.) mean organ.
    - A piece may come from a larger work such as an opera, oratorio, mass or numbered set: put \
    that work in partOf.
    - Possible matches are only suggestions. Use one only if the text supports it.
    - Leave a field empty rather than guessing.
    """

    static func prompt(for input: SuggestionInput, maxOtherCharacters: Int = 500) -> String {
        var lines: [String] = []
        let cleanName = NameCleaning.cleanFileName(input.fileName)
        lines.append("File name: \(cleanName.isEmpty ? input.fileName : cleanName)")
        if let title = NameCleaning.usefulPDFTitle(input.pdfTitle) {
            lines.append("PDF title: \(title)")
        }
        if let author = NameCleaning.usefulPDFAuthor(input.pdfAuthor) {
            lines.append("PDF author: \(author)")
        }
        if input.pageCount > 0 {
            lines.append("Pages: \(input.pageCount)")
        }

        if let sections = input.sections, !sections.isEmpty {
            if !sections.heading.isEmpty {
                lines.append("Heading: \(sections.heading.joined(separator: " | "))")
            }
            if !sections.staffLabels.isEmpty {
                lines.append("Staff labels: \(unique(sections.staffLabels).joined(separator: ", "))")
                let voicing = StaffLabels.analyse(lines: sections.staffLabels).voicing
                if !voicing.isEmpty { lines.append("Voicing read from the staff labels: \(voicing)") }
            }
            if let lyrics = sections.firstLyrics {
                lines.append("First sung words: \(lyrics)")
            }
            if !sections.footer.isEmpty {
                lines.append("Footer: \(sections.footer.joined(separator: " | ").prefix(300))")
            }
            let other = sections.other.joined(separator: " | ")
            if !other.isEmpty {
                lines.append("Other text: \(other.prefix(maxOtherCharacters))")
            }
        } else {
            let text = input.extractedText?.trimmed ?? ""
            lines.append("Text from the first pages:")
            lines.append(text.isEmpty ? "(no text could be read)" : String(text.prefix(1500)))
        }

        if !input.candidates.isEmpty {
            lines.append("Possible matches:")
            for match in input.candidates.prefix(5) {
                let work = match.work
                var line = "- \(work.title) – \(work.composer.name)"
                if !work.catalogueNumber.isEmpty { line += " (\(work.catalogueNumber))" }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Everything the matcher should search for titles and names.
    static func searchText(for input: SuggestionInput) -> String {
        var parts = [NameCleaning.cleanFileName(input.fileName)]
        if let title = NameCleaning.usefulPDFTitle(input.pdfTitle) { parts.append(title) }
        if let sections = input.sections {
            parts += sections.heading
            if let lyrics = sections.firstLyrics { parts.append(lyrics) }
        } else if let text = input.extractedText {
            parts.append(String(text.prefix(600)))
        }
        return parts.joined(separator: "\n")
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.lowercased()).inserted }
    }
}
