import XCTest
@testable import MusicLibrary

/// File names, built-in PDF titles and staff labels taken from real sample scores.
final class LabellingInputTests: XCTestCase {
    // MARK: - Words joined by dashes

    func testDashJoinedTitleIsSplit() {
        XCTAssertEqual(NameCleaning.unjoined("Ding-dong-merrily-on-high"), "Ding dong merrily on high")
        XCTAssertEqual(NameCleaning.unjoined("hear_my_prayer"), "hear my prayer")
        XCTAssertEqual(NameCleaning.unjoined("O+Magnum+Mysterium"), "O Magnum Mysterium")
    }

    func testRealHyphensAreKept() {
        XCTAssertEqual(NameCleaning.unjoined("Saint-Saëns"), "Saint-Saëns")
        XCTAssertEqual(NameCleaning.unjoined("Charles-Marie Widor"), "Charles-Marie Widor")
        XCTAssertEqual(NameCleaning.unjoined("Ding-dong! Merrily on high"), "Ding-dong! Merrily on high")
        XCTAssertEqual(NameCleaning.unjoined("Op. 51-2"), "Op. 51-2")
    }

    // MARK: - File names

    func testFileNamesAreCleaned() {
        let cases: [(String, String)] = [
            ("Ding-Dong-Merrily-on-Hig001.pdf", "Ding Dong Merrily on Hig"),
            ("IMSLP129918-WIMAbe5e-Elgar_Nimrod.pdf", "Elgar Nimrod"),
            ("[Free-scores.com]_davies-walford-christmas-coming-147583.pdf", "davies walford christmas coming"),
            ("pdfcoffee.com-potter-harry-piano-pdf.pdf", "potter harry piano"),
            ("13.-The-three-kings (2).pdf", "The three kings"),
            ("549_sullivan___the_mikado___the_sun__whose_rays 3.pdf", "sullivan the mikado the sun whose rays"),
            ("Tomorrow-Shall-Be-My-Dancing-Day 2.pdf", "Tomorrow Shall Be My Dancing Day"),
            ("The Road Home PDF 2.pdf", "The Road Home"),
            ("O+Magnum+Mysterium+-+Lauridsen+HEX 2.pdf", "O Magnum Mysterium - Lauridsen"),
            ("An die Musik Schubert (1).pdf", "An die Musik Schubert"),
            ("IMSLP412065 - 2 Part Songs, Op.26 (Elgar, Edward) - Complete Score.pdf", "2 Part Songs, Op.26 (Elgar, Edward)"),
        ]
        for (fileName, expected) in cases {
            XCTAssertEqual(NameCleaning.cleanFileName(fileName), expected, fileName)
        }
    }

    func testNumbersThatBelongToTheTitleAreKept() {
        XCTAssertEqual(NameCleaning.cleanFileName("Psalm 2.pdf"), "Psalm 2")
        XCTAssertEqual(NameCleaning.cleanFileName("Stanford Op. 51 No. 3.pdf"), "Stanford Op. 51 No. 3")
        XCTAssertEqual(NameCleaning.cleanFileName("Byrd - Mass for 4 voices.pdf"), "Byrd - Mass for 4 voices")
    }

    // MARK: - Built-in PDF titles

    func testJunkPDFTitlesAreDropped() {
        XCTAssertNil(NameCleaning.usefulPDFTitle("Microsoft Word - Document1"))
        XCTAssertNil(NameCleaning.usefulPDFTitle("\"CD Sheet Music\" by Stephens Publishing Company"))
        XCTAssertNil(NameCleaning.usefulPDFTitle("Finale 98 - [faur-003.MUS]"))
        XCTAssertNil(NameCleaning.usefulPDFTitle("Untitled"))
        XCTAssertNil(NameCleaning.usefulPDFTitle(""))
        XCTAssertNil(NameCleaning.usefulPDFTitle(nil))
    }

    func testUsefulPDFTitlesAreTidied() {
        XCTAssertEqual(NameCleaning.usefulPDFTitle("An die Musik by FRANZ SCHUBERT  (1797-1828)"), "An die Musik by FRANZ SCHUBERT (1797-1828)")
        XCTAssertEqual(NameCleaning.usefulPDFTitle("Dyson in F"), "Dyson in F")
        XCTAssertEqual(NameCleaning.usefulPDFTitle("Elgar_Nimrod.mus"), "Elgar Nimrod")
        XCTAssertEqual(NameCleaning.usefulPDFTitle("salve regina 1.0"), "salve regina")
        XCTAssertEqual(
            NameCleaning.usefulPDFTitle("Finale 2009 - [O HOLY NIGHT CANTIQUE DE NOEL OH NOITE SANTA.mus]"),
            "O HOLY NIGHT CANTIQUE DE NOEL OH NOITE SANTA")
    }

    func testPDFAuthorIsOnlyKeptWhenItIsAComposer() {
        XCTAssertNil(NameCleaning.usefulPDFAuthor("macbook"))
        XCTAssertNil(NameCleaning.usefulPDFAuthor("stuart.nicholson@LORRAINE"))
        XCTAssertNil(NameCleaning.usefulPDFAuthor("Family"))
        XCTAssertEqual(NameCleaning.usefulPDFAuthor("John Rutter"), "Rutter, John")
    }

    // MARK: - Staff labels

    func testChoirLabelsGiveVoicing() {
        let labels = StaffLabels.analyse(lines: ["SOPRANO", "ALTO", "TENOR", "BAJO", "S.", "A.", "T.", "B."])
        XCTAssertEqual(labels.voicing, "SATB")
        XCTAssertEqual(labels.category, .choir)
    }

    func testDividedAltosAreKept() {
        let labels = StaffLabels.analyse(lines: ["Minister", "Choir", "S.", "A.1", "A.2", "T.", "B."])
        XCTAssertEqual(labels.voicing, "SAATB")
        XCTAssertEqual(labels.category, .choir)
    }

    func testChoirWithOrganStaves() {
        let labels = StaffLabels.analyse(lines: ["Soprano", "Alto", "Tenor", "Bass", "Organ", "Man.", "Ped."])
        XCTAssertEqual(labels.voicing, "SATB + organ")
    }

    func testRehearsalPianoIsNotAccompaniment() {
        let labels = StaffLabels.analyse(lines: ["S", "A", "T", "B", "Piano for rehearsal only"])
        XCTAssertEqual(labels.voicing, "SATB")
    }

    func testOrganOnly() {
        XCTAssertEqual(StaffLabels.analyse(lines: ["Manuel", "Pédale"]).category, .organ)
        XCTAssertEqual(StaffLabels.analyse(lines: ["Man.", "Péd."]).voicing, "Organ")
    }

    func testSoloSongAndAria() {
        XCTAssertEqual(StaffLabels.analyse("Voice + piano").category, .soloVoice)
        let pergolesi = StaffLabels.analyse(lines: ["Soprano", "Violin I", "Violin II", "Viola", "Basso continuo"])
        XCTAssertEqual(pergolesi.category, .soloVoice)
        XCTAssertEqual(pergolesi.voicing, "Soprano + violin + viola + continuo")
    }

    func testBaritoneSoloWithChoir() {
        let labels = StaffLabels.analyse("Baritone solo + SATB")
        XCTAssertEqual(labels.category, .choir)
        XCTAssertEqual(labels.voicing, "SATB")
    }

    func testInstrumentKeysAreNotVoices() {
        let labels = StaffLabels.analyse(lines: ["Corni di B.", "Clarinet in A", "Fagotto"])
        XCTAssertTrue(labels.voices.isEmpty)
        XCTAssertEqual(labels.category, .ensemble)
    }

    // Found on real sample PDFs.

    func testBassIsAVoiceNotAVoicingCode() {
        XCTAssertEqual(StaffLabels.analyse(lines: ["Soprano", "Alto", "Tenor", "Bass", "Organ"]).voicing, "SATB + organ")
    }

    func testFullestSystemWins() {
        // Dyson in F: a soprano solo on the first system, then the full choir.
        let labels = StaffLabels.analyse(lines: ["Soprano", "Organ", "S.", "A.", "T.", "B.", "Org."])
        XCTAssertEqual(labels.voicing, "SATB + organ")
    }

    func testMusicFontGlyphsAreIgnored() {
        let labels = StaffLabels.analyse(lines: ["& b b c", "? b b ˙˙˙", "b", "I 2 2 S", "Hedwig's Theme", "A Q 4 3"])
        XCTAssertTrue(labels.isEmpty, "\(labels)")
        XCTAssertFalse(PageLayout.isReadable("œ . œ Jœ . œ œ j . œ"))
        XCTAssertTrue(PageLayout.isReadable("Magnificat and Nunc Dimittis in F"))
    }

    func testLabelRunIntoTheMusicIsFound() {
        let lines = [
            TextLine(text: "Bethlehem Down", page: 0, x: 0.4, y: 0.05, width: 0.2, height: 0.02),
            TextLine(text: "Soprano \u{00B0} b 6 ™", page: 0, x: 0.05, y: 0.15, width: 0.8, height: 0.02),
            TextLine(text: "Alto", page: 0, x: 0.05, y: 0.2, width: 0.05, height: 0.02),
        ]
        XCTAssertEqual(PageLayout.sections(of: lines).staffLabels, ["Soprano", "Alto"])
    }

    // MARK: - Variants of one composer's name

    func testNameVariantsAreTheSamePerson() {
        XCTAssertTrue(ComposerNames.isVariant("Davies, Walford", of: "Davies, H. Walford"))
        XCTAssertTrue(ComposerNames.isVariant("Shaw, Martin", of: "Shaw, Martin Fallas"))
        XCTAssertTrue(ComposerNames.isVariant("Bach, J. S.", of: "Bach, Johann Sebastian"))
        XCTAssertFalse(ComposerNames.isVariant("Bach, Johann Christian", of: "Bach, Johann Sebastian"))
        XCTAssertFalse(ComposerNames.isVariant("Wood, Charles", of: "Wood, Haydn"))
        XCTAssertFalse(ComposerNames.isVariant("Davies, H. Walford", of: "Davies, Walford"))
    }

    func testVariantsMergeOnlyWhenThereIsOnePerson() {
        let merged = ComposerNames.mergedNames([
            "Davies, Walford", "Davies, H. Walford", "Shaw, Martin", "Shaw, Martin Fallas",
            "Bach, J.", "Bach, Johann Sebastian", "Bach, Johann Christian", "Traditional",
        ])
        XCTAssertEqual(merged["Davies, Walford"], "Davies, H. Walford")
        XCTAssertEqual(merged["Shaw, Martin"], "Shaw, Martin Fallas")
        XCTAssertEqual(merged["Bach, J."], "Bach, J.", "Could be either Bach")
        XCTAssertEqual(merged["Traditional"], "Traditional")
    }

    // MARK: - Categories

    func testCategoryFromVoicing() {
        XCTAssertEqual(ScoreCategory.derive(scoring: "SATB + organ"), .choir)
        XCTAssertEqual(ScoreCategory.derive(scoring: "SSA"), .choir)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Unison + organ"), .choir)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Choir"), .choir)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Organ"), .organ)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Piano"), .piano)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Soprano + piano"), .soloVoice)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Trumpet + organ"), .instrumental)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Orchestra"), .ensemble)
        XCTAssertEqual(ScoreCategory.derive(scoring: "Solo voice"), .soloVoice)
    }

    func testCategoryFallsBackOnGenre() {
        XCTAssertEqual(ScoreCategory.derive(scoring: "", genre: "Canticle"), .choir)
        XCTAssertEqual(ScoreCategory.derive(scoring: "", genre: "Organ voluntary"), .organ)
        XCTAssertEqual(ScoreCategory.derive(scoring: "", genre: "Aria"), .soloVoice)
        XCTAssertNil(ScoreCategory.derive(scoring: "", genre: ""))
    }

    func testAriaIsAStandardGenre() {
        XCTAssertEqual(GenreNames.normalized("aria", title: "Der Hölle Rache"), "Aria")
        XCTAssertEqual(GenreNames.normalized("Recitative", title: ""), "Aria")
    }
}
