import Foundation

/// What a suggester can look at.
struct SuggestionInput: Sendable {
    var fileName: String
    var pdfTitle: String?
    var pdfAuthor: String?
    var extractedText: String?
    /// The first page's text sorted into heading, staff labels, lyrics and footer.
    var sections: PageSections?
    var pageCount: Int = 0
    /// Likely matches from the user's library and the reference catalogue.
    var candidates: [ReferenceCatalog.Match] = []
}

struct MetadataSuggestion: Sendable, Equatable {
    var metadata: ScoreMetadata
    /// Confidence 0...1 per `MetadataField.rawValue`, plus "*" for the overall result.
    var confidence: [String: Double] = [:]
    /// Notes about anything that should be checked.
    var flags: [String] = []
    var source: String
    /// True when the model thinks the PDF holds several separate pieces.
    var mayBeCollection = false
}

/// One interface for every source of metadata suggestions.
///
/// Sources: `FilenameMetadataSuggester` (file names), `AppleIntelligenceSuggester`
/// (on-device model, iOS 26+), and metadata.json import packages.
protocol MetadataSuggester: Sendable {
    func suggest(for input: SuggestionInput) async -> MetadataSuggestion?
}
