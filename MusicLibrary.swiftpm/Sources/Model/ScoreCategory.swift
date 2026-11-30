import Foundation

/// A broad grouping of what a score is for: "Choir" rather than "SATB + organ".
///
/// The category isn't stored. It is worked out from the voicing field (and the
/// genre when the voicing is empty), so existing libraries get categories
/// without any migration and the detailed voicing stays available.
enum ScoreCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case choir
    case soloVoice
    case organ
    case piano
    case instrumental
    case ensemble
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .choir: return "Choir"
        case .soloVoice: return "Solo voice"
        case .organ: return "Organ"
        case .piano: return "Piano"
        case .instrumental: return "Instrumental"
        case .ensemble: return "Orchestra & ensemble"
        case .other: return "Other"
        }
    }

    /// The category named by a word or label, e.g. "choir", "Solo voice", "keyboard".
    static func named(_ text: String) -> ScoreCategory? {
        let folded = ComposerNames.fold(text)
        if let exact = allCases.first(where: { ComposerNames.fold($0.label) == folded || $0.rawValue.lowercased() == folded }) {
            return exact
        }
        return namedWords[folded]
    }

    private static let namedWords: [String: ScoreCategory] = [
        "chorus": .choir, "choral": .choir, "mixed choir": .choir, "voices": .choir,
        "solo": .soloVoice, "voice": .soloVoice, "solo song": .soloVoice, "song": .soloVoice,
        "keyboard": .piano, "piano solo": .piano, "harpsichord": .piano,
        "orchestra": .ensemble, "orchestral": .ensemble, "ensemble": .ensemble, "band": .ensemble,
        "strings": .ensemble, "chamber": .ensemble, "orchestra and ensemble": .ensemble,
        "instrument": .instrumental, "solo instrument": .instrumental,
    ]

    /// Works out the category from a voicing such as "SATB + organ", "Soprano + piano"
    /// or "Organ", falling back on the genre. Nil when there's nothing to go on.
    static func derive(scoring: String, genre: String = "") -> ScoreCategory? {
        let text = scoring.trimmed
        if !text.isEmpty, let category = fromScoring(text) { return category }
        return fromGenre(genre)
    }

    private static func fromScoring(_ text: String) -> ScoreCategory? {
        if let named = named(text) { return named }
        let analysis = StaffLabels.analyse(text)
        if let category = analysis.category { return category }
        return nil
    }

    private static func fromGenre(_ genre: String) -> ScoreCategory? {
        switch GenreNames.normalized(genre, title: "") {
        case "Anthem", "Canticle", "Motet", "Mass", "Psalm", "Hymn", "Responses", "Carol", "Introit":
            return .choir
        case "Aria": return .soloVoice
        case "Organ": return .organ
        case "Instrumental": return .instrumental
        default: return nil
        }
    }
}
