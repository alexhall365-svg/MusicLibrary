import Foundation

/// One piece inside a collection PDF (a carol book, a service booklet, "Six Anthems").
/// The collection stays one score; its contents make each piece findable by
/// title and composer, and let the reader and setlists jump to it.
struct ContentsItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    var title: String
    var composer: String = ""
    var arranger: String = ""
    var catalogueNumber: String = ""
    var genre: String = ""
    var scoring: String = ""
    /// The page the piece starts on, counting from 1. 0 when not known.
    var page: Int = 0

    /// Identity for lists while editing; not stored and not compared.
    var id = UUID()

    static func == (lhs: ContentsItem, rhs: ContentsItem) -> Bool {
        lhs.title == rhs.title && lhs.composer == rhs.composer && lhs.arranger == rhs.arranger
            && lhs.catalogueNumber == rhs.catalogueNumber && lhs.genre == rhs.genre
            && lhs.scoring == rhs.scoring && lhs.page == rhs.page
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(title)
        hasher.combine(composer)
        hasher.combine(page)
    }

    /// The page index (from 0) to open at.
    var pageIndex: Int { max(page - 1, 0) }

    /// "Wood, Charles (arr.)"-style credit for lists.
    var credit: String {
        var parts: [String] = []
        if !composer.isEmpty { parts.append(composer) }
        if !arranger.isEmpty { parts.append("arr. \(arranger)") }
        return parts.joined(separator: ", ")
    }

    /// "p. 12 Ding dong! Merrily on high – Traditional, arr. Wood, Charles"
    var summary: String {
        var text = page > 0 ? "p. \(page) \(title)" : title
        if !credit.isEmpty { text += " – \(credit)" }
        return text
    }

    init(title: String, composer: String = "", arranger: String = "", catalogueNumber: String = "",
         genre: String = "", scoring: String = "", page: Int = 0) {
        self.title = title
        self.composer = composer
        self.arranger = arranger
        self.catalogueNumber = catalogueNumber
        self.genre = genre
        self.scoring = scoring
        self.page = page
    }

    enum CodingKeys: String, CodingKey {
        case title, composer, arranger, catalogueNumber, genre, scoring, page
    }

    /// Missing fields are allowed, so hand-written import packages can be brief.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        composer = try container.decodeIfPresent(String.self, forKey: .composer) ?? ""
        arranger = try container.decodeIfPresent(String.self, forKey: .arranger) ?? ""
        catalogueNumber = try container.decodeIfPresent(String.self, forKey: .catalogueNumber) ?? ""
        genre = try container.decodeIfPresent(String.self, forKey: .genre) ?? ""
        scoring = try container.decodeIfPresent(String.self, forKey: .scoring) ?? ""
        page = (try? container.decodeIfPresent(Int.self, forKey: .page)) ?? 0
    }

    /// Leaves out empty fields to keep synced records small.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        if !composer.isEmpty { try container.encode(composer, forKey: .composer) }
        if !arranger.isEmpty { try container.encode(arranger, forKey: .arranger) }
        if !catalogueNumber.isEmpty { try container.encode(catalogueNumber, forKey: .catalogueNumber) }
        if !genre.isEmpty { try container.encode(genre, forKey: .genre) }
        if !scoring.isEmpty { try container.encode(scoring, forKey: .scoring) }
        if page > 0 { try container.encode(page, forKey: .page) }
    }

    /// The library's standard forms, as for a whole score.
    func normalized() -> ContentsItem {
        var copy = self
        copy.title = title.trimmed
        copy.composer = ComposerNames.normalized(composer)
        copy.arranger = ComposerNames.normalized(arranger)
        copy.catalogueNumber = CatalogueNumbers.tidy(catalogueNumber)
        copy.genre = GenreNames.normalized(genre, title: title)
        copy.scoring = ScoringNames.normalized(scoring)
        copy.page = max(page, 0)
        return copy
    }
}

/// Storage of a contents list as a JSON string (one SwiftData and CloudKit field).
enum ScoreContents {
    static func encode(_ items: [ContentsItem]) -> String? {
        guard !items.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(items)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func decode(_ json: String?) -> [ContentsItem] {
        guard let json, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ContentsItem].self, from: data)) ?? []
    }

    /// Tidied, without empty titles, in page order.
    static func normalized(_ items: [ContentsItem]) -> [ContentsItem] {
        items.map { $0.normalized() }
            .filter { !$0.title.isEmpty }
            .enumerated()
            .sorted { ($0.element.page == 0 ? Int.max : $0.element.page, $0.offset) < ($1.element.page == 0 ? Int.max : $1.element.page, $1.offset) }
            .map(\.element)
    }

    /// The composer field for a collection: the one composer when every piece
    /// shares it, else the editor ("Willcocks, David (ed.)") or "Various".
    static func collectionComposer(for items: [ContentsItem], editor: String = "") -> String {
        let composers = Set(items.map { ComposerNames.groupingKey($0.composer) }.filter { !$0.isEmpty })
        if composers.count == 1, let first = items.first(where: { !$0.composer.isEmpty }),
           items.allSatisfy({ !$0.composer.isEmpty }) {
            return first.composer
        }
        let editor = ComposerNames.normalized(editor)
        if !editor.isEmpty && !["Various", "Traditional", "Anonymous"].contains(editor) {
            return "\(editor) (ed.)"
        }
        return "Various"
    }
}
