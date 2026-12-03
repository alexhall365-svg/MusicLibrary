import XCTest
@testable import MusicLibrary

/// Page layout, the prompt, the reference catalogue and the checks applied to
/// Apple Intelligence's answers.
final class LabelCheckingTests: XCTestCase {
    private func line(_ text: String, x: Double, y: Double, width: Double = 0.3, height: Double = 0.02) -> TextLine {
        TextLine(text: text, page: 0, x: x, y: y, width: width, height: height)
    }

    // MARK: - Page layout

    func testFirstPageIsSortedIntoSections() {
        let lines = [
            line("ANCIENT GROOVE MUSIC", x: 0.3, y: 0.03, height: 0.03),
            line("Expectans Expectavi", x: 0.35, y: 0.06),
            line("Words by C.H. Sorley", x: 0.05, y: 0.1, width: 0.2),
            line("Music by Charles Wood", x: 0.7, y: 0.1, width: 0.2),
            line("Soprano", x: 0.03, y: 0.16, width: 0.07),
            line("Alto", x: 0.03, y: 0.22, width: 0.05),
            line("Organ", x: 0.03, y: 0.4, width: 0.06),
            line("This sanc - tu - a - ry of my soul", x: 0.2, y: 0.5, width: 0.6),
            line("© 2018 Ben Byram-Wigfield", x: 0.3, y: 0.95),
        ]
        let sections = PageLayout.sections(of: lines)
        XCTAssertEqual(sections.heading, ["ANCIENT GROOVE MUSIC", "Expectans Expectavi", "Words by C.H. Sorley", "Music by Charles Wood"])
        XCTAssertEqual(sections.staffLabels, ["Soprano", "Alto", "Organ"])
        XCTAssertEqual(sections.firstLyrics, "This sanctuary of my soul")
        XCTAssertEqual(sections.footer, ["© 2018 Ben Byram-Wigfield"])
    }

    func testSyllablesAreJoined() {
        XCTAssertEqual(PageLayout.joinSyllables("Lit - tle lamb, who__ made thee?"), "Little lamb, who made thee?")
    }

    // MARK: - Prompt

    func testPromptUsesCleanNamesAndSections() {
        var input = SuggestionInput(fileName: "Ding-Dong-Merrily-on-Hig001.pdf", pdfTitle: "Microsoft Word - Document1")
        input.sections = PageSections(heading: ["10. DING DONG! MERRILY ON HIGH"], staffLabels: ["SOPRANO ALTO", "TENOR BASS"])
        let prompt = LabelPrompt.prompt(for: input)
        XCTAssertTrue(prompt.contains("File name: Ding Dong Merrily on Hig"))
        XCTAssertFalse(prompt.contains("Microsoft Word"))
        XCTAssertTrue(prompt.contains("Heading: 10. DING DONG! MERRILY ON HIGH"))
        XCTAssertTrue(prompt.contains("Voicing read from the staff labels: SATB"))
    }

    func testInstructionsIncludeTheDashRule() {
        XCTAssertTrue(LabelPrompt.instructions.contains("Ding-dong-merrily-on-high"))
        XCTAssertTrue(LabelPrompt.instructions.contains("Saint-Saëns"))
    }

    // MARK: - Reference catalogue

    private let catalog = ReferenceCatalog(tsv: """
    C\tHandel\tGeorge Frideric\t1685–1759\tHändel;Haendel
    C\tRachmaninoff\tSergei\t1873–1943\tRachmaninov
    C\tMozart\tWolfgang Amadeus\t1756–1791\t
    W\t0\tMessiah\tHWV 56\t
    W\t1\tBogoroditse Devo\tOp. 37 No. 6\tAve Maria;Rejoice, O Virgin
    W\t2\tRequiem\tK. 626\t
    W\t2\tDie Zauberflöte\tK. 620\tThe Magic Flute
    """)

    func testCatalogueFindsTitlesInText() {
        let matches = catalog.matches(in: "Bogoroditse Devo 2\nde Visperas Op. 37 Sergei Rachmaninov")
        XCTAssertEqual(matches.first?.work.title, "Bogoroditse Devo")
        XCTAssertEqual(matches.first?.composerFound, true)
    }

    func testOneWordTitlesNeedTheComposer() {
        XCTAssertTrue(catalog.matches(in: "Requiem aeternam").isEmpty)
        XCTAssertEqual(catalog.matches(in: "Mozart Requiem").first?.work.catalogueNumber, "K. 626")
    }

    func testComposerVariantsAreKnown() {
        XCTAssertTrue(catalog.isKnownComposer(surname: "Händel"))
        XCTAssertEqual(catalog.composers(withSurname: "Rachmaninov").first?.name, "Rachmaninoff, Sergei")
    }

    // MARK: - Checking answers

    func testStaffLabelsBeatTheModelsVoicing() {
        var input = SuggestionInput(fileName: "Faure Ave Verum.pdf")
        input.sections = PageSections(heading: ["Ave verum", "Gabriel Fauré"], staffLabels: ["Manuel", "Pédale"])
        let answer = ModelAnswer(title: "Cantique de Jean Racine", composer: "Fauré", category: .choir, voicing: "SATB")
        let suggestion = LabelConsistency.suggestion(from: answer, input: input)
        XCTAssertEqual(suggestion.metadata.scoring, "Organ")
        XCTAssertEqual(suggestion.metadata.genre, "Organ")
    }

    func testCategoryIsUsedWhenThereIsNoVoicing() {
        let input = SuggestionInput(fileName: "Christmas is coming - Walford Davies.pdf")
        let answer = ModelAnswer(title: "Christmas is coming", composer: "Walford Davies", category: .choir)
        XCTAssertEqual(LabelConsistency.suggestion(from: answer, input: input).metadata.scoring, "Choir")
    }

    func testKeyNeedsEvidence() {
        let input = SuggestionInput(fileName: "Dyson in F.pdf")
        let withEvidence = ModelAnswer(title: "Magnificat and Nunc dimittis in F", composer: "Dyson, George", key: "F major")
        XCTAssertEqual(LabelConsistency.suggestion(from: withEvidence, input: input).metadata.key, "F major")

        let guessed = SuggestionInput(fileName: "Expectans.pdf")
        let answer = ModelAnswer(title: "Expectans expectavi", composer: "Wood", key: "E-flat major")
        XCTAssertEqual(LabelConsistency.suggestion(from: answer, input: guessed).metadata.key, "")
    }

    func testCatalogueNumberMustFitTheComposer() {
        let input = SuggestionInput(fileName: "Mozart Ave verum BWV 618.pdf")
        let answer = ModelAnswer(title: "Ave verum corpus", composer: "Mozart", catalogueNumber: "BWV 618")
        let suggestion = LabelConsistency.suggestion(from: answer, input: input)
        XCTAssertEqual(suggestion.metadata.catalogueNumber, "")
        XCTAssertTrue(suggestion.flags.contains { $0.contains("doesn't match") })
    }

    func testComposerNotOnThePageIsFlagged() {
        var input = SuggestionInput(fileName: "Safari 2.pdf")
        input.sections = PageSections(heading: ["Sonata II"])
        let answer = ModelAnswer(title: "Sonata II", composer: "Mendelssohn", confidence: 0.9)
        let suggestion = LabelConsistency.suggestion(from: answer, input: input)
        XCTAssertLessThanOrEqual(suggestion.confidence["*"] ?? 1, 0.6)
        XCTAssertTrue(AutoLabelLogic.isUncertain(suggestion))
    }

    func testArrangerAndLargerWorkGoToTheirOwnFields() {
        var input = SuggestionInput(fileName: "Ding-Dong-Merrily-on-Hig001.pdf")
        input.sections = PageSections(heading: ["DING DONG! MERRILY ON HIGH", "harmonized by CHARLES WOOD"])
        let answer = ModelAnswer(
            title: "DING DONG! MERRILY ON HIGH", composer: "Traditional", arranger: "harmonized by Charles Wood",
            partOf: "The Cambridge Carol Book")
        let metadata = LabelConsistency.suggestion(from: answer, input: input).metadata
        XCTAssertEqual(metadata.title, "Ding Dong! Merrily on High")
        XCTAssertEqual(metadata.composer, "Traditional")
        XCTAssertEqual(metadata.extra[LabelConsistency.arrangerField], "Wood, Charles")
        XCTAssertEqual(metadata.extra[LabelConsistency.partOfField], "The Cambridge Carol Book")
    }

    func testDashJoinedAnswerIsSplit() {
        XCTAssertEqual(LabelConsistency.tidyTitle("Tomorrow-shall-be-my-dancing-day"), "Tomorrow shall be my dancing day")
    }

    func testKnownWorkGivesUsualSpelling() {
        var input = SuggestionInput(fileName: "Bogoroditse Devo 2.pdf")
        input.sections = PageSections(heading: ["Bogoroditse Devo", "de Visperas Op. 37", "Sergei Rachmaninov"])
        input.candidates = catalog.matches(in: LabelPrompt.searchText(for: input))
        let answer = ModelAnswer(title: "Bogoroditse Devo", composer: "Rachmaninov")
        let metadata = LabelConsistency.suggestion(from: answer, input: input).metadata
        XCTAssertEqual(metadata.catalogueNumber, "Op. 37 No. 6")
        XCTAssertEqual(metadata.composer, "Rachmaninoff, Sergei")
    }
}
