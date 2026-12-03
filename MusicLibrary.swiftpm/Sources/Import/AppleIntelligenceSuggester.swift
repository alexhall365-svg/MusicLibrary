#if canImport(FoundationModels)
import Foundation
import FoundationModels

@available(iOS 26.0, *)
@Generable
enum GeneratedCategory {
    case choir, soloVoice, organ, piano, instrumental, orchestraOrEnsemble, unknown
}

@available(iOS 26.0, *)
extension GeneratedCategory {
    var category: ScoreCategory? {
        switch self {
        case .choir: return .choir
        case .soloVoice: return .soloVoice
        case .organ: return .organ
        case .piano: return .piano
        case .instrumental: return .instrumental
        case .orchestraOrEnsemble: return .ensemble
        case .unknown: return nil
        }
    }
}

@available(iOS 26.0, *)
@Generable
enum GeneratedGenre {
    case anthem, canticle, motet, mass, psalm, hymn, responses, carol, introit, song, aria, organ, instrumental, other, unknown
}

@available(iOS 26.0, *)
extension GeneratedGenre {
    var name: String {
        switch self {
        case .anthem: return "Anthem"
        case .canticle: return "Canticle"
        case .motet: return "Motet"
        case .mass: return "Mass"
        case .psalm: return "Psalm"
        case .hymn: return "Hymn"
        case .responses: return "Responses"
        case .carol: return "Carol"
        case .introit: return "Introit"
        case .song: return "Song"
        case .aria: return "Aria"
        case .organ: return "Organ"
        case .instrumental: return "Instrumental"
        case .other: return "Other"
        case .unknown: return ""
        }
    }
}

/// The structure the on-device model fills in for each score.
@available(iOS 26.0, *)
@Generable
struct GeneratedScoreDetails {
    @Guide(description: "The piece's title in normal written form, e.g. 'Hear my prayer' or 'Magnificat and Nunc dimittis in F'. Not the composer, publisher or larger work. Empty if unknown.")
    var title: String

    @Guide(description: "The composer as 'Surname, Forenames', e.g. 'Stanford, Charles Villiers'. 'Traditional' for a traditional tune, 'Anonymous' where that applies. Empty if unknown.")
    var composer: String

    @Guide(description: "The arranger, harmoniser, editor or transcriber, as 'Surname, Forenames'. Empty if none.")
    var arranger: String

    @Guide(description: "The composer's catalogue number if printed, e.g. 'BWV 147', 'K. 618', 'Op. 51 No. 1'. Never an IMSLP, publisher, plate or page number. Usually empty.")
    var catalogueNumber: String

    @Guide(description: "The larger work this piece comes from, e.g. 'Messiah', 'The Mikado', 'Enigma Variations'. Empty if it stands alone.")
    var partOf: String

    @Guide(description: "Who performs it.")
    var category: GeneratedCategory

    @Guide(description: "Voicing or instrumentation in short form, e.g. 'SATB', 'SSA + organ', 'Soprano + piano', 'Organ', 'Violin + piano'. Empty if not clear.")
    var voicing: String

    @Guide(description: "The key only if the title or text names it, e.g. 'G major'. Empty otherwise.")
    var key: String

    @Guide(description: "The kind of piece. Any Magnificat, Nunc dimittis, Te Deum or Jubilate is a canticle; an opera or oratorio solo is an aria.")
    var genre: GeneratedGenre

    @Guide(description: "True only if the PDF clearly holds several separate pieces, such as a book of carols.")
    var severalPieces: Bool

    @Guide(description: "How sure you are about the title and composer, from 0.0 (a guess) to 1.0 (certain).")
    var confidence: Double

    @Guide(description: "A short note if something should be checked, e.g. 'Composer unclear'. Empty if nothing.")
    var concern: String
}

/// Suggests metadata with Apple's on-device model. Free, private and offline.
@available(iOS 26.0, *)
struct AppleIntelligenceSuggester: MetadataSuggester {
    func suggest(for input: SuggestionInput) async -> MetadataSuggestion? {
        let session = LanguageModelSession(instructions: LabelPrompt.instructions)
        do {
            let response = try await session.respond(
                to: LabelPrompt.prompt(for: input),
                generating: GeneratedScoreDetails.self,
                options: GenerationOptions(temperature: 0.1)
            )
            let details = response.content
            let answer = ModelAnswer(
                title: details.title,
                composer: details.composer,
                arranger: details.arranger,
                catalogueNumber: details.catalogueNumber,
                partOf: details.partOf,
                category: details.category.category,
                voicing: details.voicing,
                key: details.key,
                genre: details.genre.name,
                severalPieces: details.severalPieces,
                confidence: details.confidence,
                concern: details.concern
            )
            return LabelConsistency.suggestion(from: answer, input: input)
        } catch {
            print("Apple Intelligence couldn't label \(input.fileName): \(error)")
            return nil
        }
    }
}

/// Reads the heading at the top of one page of a collection.
@available(iOS 26.0, *)
@Generable
struct GeneratedPieceHeading {
    @Guide(description: "True if this text is the heading of a new piece (a title, usually with a composer or arranger). False for running headers, page numbers or music in progress.")
    var startsNewPiece: Bool

    @Guide(description: "The piece's title in normal written form, without any number in front. Empty if none.")
    var title: String

    @Guide(description: "The composer as 'Surname, Forenames', or 'Traditional'. Empty if not shown.")
    var composer: String

    @Guide(description: "The arranger, harmoniser or editor as 'Surname, Forenames'. Empty if none.")
    var arranger: String
}

@available(iOS 26.0, *)
struct AppleIntelligenceHeadingReader: CollectionHeadingReader {
    static let instructions = """
    You read the text at the top of one page of a sheet-music book and say whether a new piece \
    starts there. A new piece has a title, often numbered, and usually a composer or arranger. \
    A running header repeating the title of the piece in progress is not a new piece. Leave \
    fields empty rather than guessing.
    """

    func readHeading(_ text: String) async -> ContentsItem? {
        let session = LanguageModelSession(instructions: Self.instructions)
        do {
            let response = try await session.respond(
                to: "Top of the page:\n\(text.prefix(600))",
                generating: GeneratedPieceHeading.self,
                options: GenerationOptions(temperature: 0)
            )
            let heading = response.content
            guard heading.startsNewPiece else { return nil }
            let title = LabelConsistency.tidyTitle(heading.title)
            guard !title.isEmpty else { return nil }
            return ContentsItem(
                title: title,
                composer: ComposerNames.normalized(heading.composer),
                arranger: LabelConsistency.tidyArranger(heading.arranger))
        } catch {
            return nil
        }
    }
}
#endif
