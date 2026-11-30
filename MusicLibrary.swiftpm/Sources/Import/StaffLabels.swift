import Foundation

/// Reads voices and instruments from staff labels ("Soprano", "S.", "Org.",
/// "Man./Ped.", "Violino I", "Fagotto") or from a typed voicing ("SATB + organ").
///
/// Rule-based and multilingual, so the voicing doesn't depend on the language
/// model guessing. Unknown words are ignored, which makes it safe to feed in a
/// whole column of margin text.
enum StaffLabels {
    enum Voice: String, CaseIterable, Sendable {
        case soprano = "S", alto = "A", tenor = "T", bass = "B"

        var name: String {
            switch self {
            case .soprano: return "Soprano"
            case .alto: return "Alto"
            case .tenor: return "Tenor"
            case .bass: return "Bass"
            }
        }
    }

    struct Analysis: Equatable, Sendable {
        /// Voice parts in score order, e.g. [S, A, A, T, B] for SAATB.
        var voices: [Voice] = []
        /// Solo singers named outside a choir ("Baritone solo", "Voice").
        var soloVoiceNames: [String] = []
        /// Words such as "choir", "chorus", "unison" or "4-part".
        var choirWord: String?
        /// Canonical instrument names in the order first seen.
        var instruments: [String] = []

        var isEmpty: Bool {
            voices.isEmpty && soloVoiceNames.isEmpty && choirWord == nil && instruments.isEmpty
        }

        var isChoir: Bool {
            choirWord != nil || Set(voices).count >= 2 || voices.count >= 3
        }

        var category: ScoreCategory? {
            if isChoir { return .choir }
            if !voices.isEmpty || !soloVoiceNames.isEmpty { return .soloVoice }
            let set = Set(instruments)
            if set.isEmpty { return nil }
            if set == ["organ"] { return .organ }
            if set.isSubset(of: StaffLabels.keyboards) { return .piano }
            if set.contains(where: { StaffLabels.ensembleWords.contains($0) }) || set.count >= 3 { return .ensemble }
            return .instrumental
        }

        /// A tidy voicing, e.g. "SATB + organ", "Soprano + piano", "Organ", "Violin + piano".
        var voicing: String {
            var parts: [String] = []
            if isChoir {
                if voices.count >= 2 {
                    parts.append(voices.map(\.rawValue).joined())
                } else if let choirWord {
                    parts.append(choirWord)
                } else {
                    parts.append("Choir")
                }
            } else if let solo = soloVoiceNames.first {
                parts.append(solo)
            } else if let voice = voices.first {
                parts.append(voice.name)
            }
            parts += instruments
            guard let first = parts.first else { return "" }
            parts[0] = first.prefix(1).uppercased() + first.dropFirst()
            return parts.joined(separator: " + ")
        }
    }

    // MARK: - Vocabulary

    static let keyboards: Set<String> = ["piano", "keyboard", "harpsichord"]
    static let ensembleWords: Set<String> = ["orchestra", "strings", "band", "ensemble", "brass", "wind"]

    /// Multi-word phrases, matched before single words.
    private static let phrases: [(words: [String], instrument: String)] = [
        (["double", "bass"], "double bass"), (["basso", "continuo"], "continuo"),
        (["side", "drum"], "percussion"), (["snare", "drum"], "percussion"),
        (["bass", "drum"], "percussion"), (["french", "horn"], "horn"),
        (["english", "horn"], "cor anglais"), (["cor", "anglais"], "cor anglais"),
        (["string", "orchestra"], "strings"), (["brass", "band"], "brass"),
        (["wind", "band"], "band"), (["concert", "band"], "band"),
    ]

    private static let instrumentWords: [String: String] = [
        // Organ, including manual and pedal staves.
        "organ": "organ", "org": "organ", "orgue": "organ", "orgel": "organ", "organo": "organ",
        "manual": "organ", "manuals": "organ", "manuale": "organ", "man": "organ",
        "ped": "organ", "pedal": "organ", "pedals": "organ", "pedale": "organ", "pedalier": "organ",
        "harmonium": "organ",
        // Keyboards.
        "piano": "piano", "pianoforte": "piano", "pf": "piano", "pno": "piano", "pft": "piano",
        "klavier": "piano", "clavier": "piano", "keyboard": "keyboard", "kbd": "keyboard",
        "harpsichord": "harpsichord", "cembalo": "harpsichord", "clavecin": "harpsichord",
        // Strings.
        "violin": "violin", "violins": "violin", "violino": "violin", "violini": "violin",
        "violine": "violin", "violon": "violin", "vn": "violin", "vl": "violin", "vln": "violin",
        "viola": "viola", "violas": "viola", "vla": "viola", "bratsche": "viola",
        "cello": "cello", "cellos": "cello", "violoncello": "cello", "vc": "cello", "vlc": "cello",
        "contrabass": "double bass", "kontrabass": "double bass", "contrabbasso": "double bass", "cb": "double bass",
        "continuo": "continuo", "bc": "continuo",
        "harp": "harp", "arpa": "harp", "harfe": "harp", "harpe": "harp",
        "guitar": "guitar", "gitarre": "guitar", "chitarra": "guitar", "guitare": "guitar",
        "strings": "strings", "archi": "strings",
        // Wind and brass.
        "flute": "flute", "flutes": "flute", "flauto": "flute", "flauti": "flute", "flote": "flute", "fl": "flute",
        "piccolo": "piccolo", "recorder": "recorder", "blockflote": "recorder",
        "oboe": "oboe", "oboes": "oboe", "hautbois": "oboe", "ob": "oboe",
        "clarinet": "clarinet", "clarinets": "clarinet", "clarinetto": "clarinet", "klarinette": "clarinet",
        "clarinette": "clarinet", "cl": "clarinet",
        "bassoon": "bassoon", "bassoons": "bassoon", "fagotto": "bassoon", "fagott": "bassoon",
        "basson": "bassoon", "fg": "bassoon", "bsn": "bassoon",
        "saxophone": "saxophone", "sax": "saxophone",
        "horn": "horn", "horns": "horn", "corno": "horn", "corni": "horn", "cor": "horn", "hn": "horn",
        "trumpet": "trumpet", "trumpets": "trumpet", "tromba": "trumpet", "trombe": "trumpet",
        "trompete": "trumpet", "trompette": "trumpet", "tpt": "trumpet", "trp": "trumpet",
        "trombone": "trombone", "trombones": "trombone", "posaune": "trombone", "tbn": "trombone", "trb": "trombone",
        "tuba": "tuba", "euphonium": "euphonium", "cornet": "cornet",
        // Percussion.
        "timpani": "timpani", "timp": "timpani", "pauken": "timpani", "timbales": "timpani",
        "percussion": "percussion", "perc": "percussion", "drum": "percussion", "drums": "percussion",
        "tambourine": "percussion", "cymbal": "percussion", "cymbals": "percussion",
        "glockenspiel": "percussion", "triangle": "percussion", "handbells": "handbells",
        // Groups.
        "orchestra": "orchestra", "orch": "orchestra", "orchester": "orchestra", "orchestre": "orchestra",
        "band": "band", "ensemble": "ensemble", "brass": "brass",
    ]

    private static let voiceWords: [String: Voice] = [
        "soprano": .soprano, "sopranos": .soprano, "sopr": .soprano, "sop": .soprano, "s": .soprano,
        "treble": .soprano, "trebles": .soprano, "descant": .soprano, "cantus": .soprano, "sopran": .soprano,
        "superius": .soprano,
        "alto": .alto, "altos": .alto, "alt": .alto, "a": .alto, "contralto": .alto, "contr": .alto,
        "countertenor": .alto, "mezzo": .alto, "altus": .alto,
        "tenor": .tenor, "tenors": .tenor, "tenore": .tenor, "ten": .tenor, "t": .tenor, "tenori": .tenor,
        "bass": .bass, "basses": .bass, "basso": .bass, "bassi": .bass, "bajo": .bass, "basse": .bass,
        "b": .bass, "bar": .bass, "baritone": .bass, "bariton": .bass, "bassus": .bass,
    ]

    private static let soloVoiceWords: [String: String] = [
        "voice": "Voice", "singstimme": "Voice", "voix": "Voice", "gesang": "Voice", "canto": "Voice",
        "medium voice": "Voice", "high voice": "Voice", "low voice": "Voice",
    ]

    private static let choirWords: [String: String] = [
        "choir": "Choir", "chorus": "Choir", "chor": "Choir", "coro": "Choir", "choeur": "Choir",
        "unison": "Unison", "unisono": "Unison",
    ]

    private static let partRegex = try! NSRegularExpression(pattern: #"^([1-8])(?:-?part|-?stimmig)$"#)
    private static let voiceLettersRegex = try! NSRegularExpression(pattern: #"^[satb]{2,8}$"#)
    private static let dividedVoiceRegex = try! NSRegularExpression(pattern: #"^[satb][12]$"#)

    // MARK: - API

    /// Reads one typed voicing or a whole column of staff labels.
    static func analyse(_ text: String) -> Analysis {
        analyse(lines: text.components(separatedBy: .newlines))
    }

    /// Reads staff labels, one label per line (the order of voices is kept).
    static func analyse(lines: [String]) -> Analysis {
        var analysis = Analysis()
        // Labels repeat on every system; counting stops when the voices start again
        // from the top (B followed by S), but divided parts (A1, A2) are kept.
        var voicesFinished = false
        for line in lines {
            let lineTokens = tokens(of: line)
            if lineTokens.isEmpty { continue }
            // Ignore lines that are clearly not labels (lyrics, long sentences).
            if lineTokens.count > 8 { continue }
            let rehearsalOnly = lineTokens.contains("rehearsal")
            // "Corni di B." or "Clarinet in A": single letters there are keys, not voices.
            let hasInstrument = lineTokens.contains { instrumentWords[$0] != nil }
            var index = 0
            var lineVoices: [Voice] = []
            while index < lineTokens.count {
                if let phrase = phrases.first(where: { matches($0.words, in: lineTokens, at: index) }) {
                    if !rehearsalOnly { add(phrase.instrument, to: &analysis) }
                    index += phrase.words.count
                    continue
                }
                let word = lineTokens[index]
                index += 1
                if matches(voiceLettersRegex, word) {
                    lineVoices += word.uppercased().compactMap { Voice(rawValue: String($0)) }
                } else if matches(dividedVoiceRegex, word), let voice = Voice(rawValue: String(word.prefix(1)).uppercased()) {
                    lineVoices.append(voice)
                } else if let voice = voiceWords[word] {
                    // A lone "a" or "b" only counts as a voice on a short label line.
                    if word.count == 1 && (lineTokens.count > 3 || hasInstrument) { continue }
                    // "Baritone solo", "Solo tenor": a soloist, not a choir part.
                    let next = index < lineTokens.count ? lineTokens[index] : ""
                    let previous = index >= 2 ? lineTokens[index - 2] : ""
                    if next == "solo" || previous == "solo" {
                        let name = word == "baritone" || word == "bariton" || word == "bar" ? "Baritone" : voice.name
                        analysis.soloVoiceNames.append("\(name) solo")
                        if next == "solo" { index += 1 }
                        continue
                    }
                    lineVoices.append(voice)
                } else if let choir = choirWords[word] {
                    if analysis.choirWord == nil || choir != "Choir" { analysis.choirWord = choir }
                } else if let partsMatch = partRegex.firstMatch(in: word, range: NSRange(word.startIndex..., in: word)),
                          let range = Range(partsMatch.range(at: 1), in: word) {
                    analysis.choirWord = "\(word[range])-part"
                } else if let solo = soloVoiceWords[word] {
                    analysis.soloVoiceNames.append(solo)
                } else if let instrument = instrumentWords[word] {
                    if !rehearsalOnly { add(instrument, to: &analysis) }
                }
            }
            for voice in lineVoices where !voicesFinished {
                if let last = analysis.voices.last, analysis.voices.count >= 2, order(voice) < order(last) {
                    voicesFinished = true
                } else {
                    analysis.voices.append(voice)
                }
            }
        }
        if analysis.isChoir {
            analysis.soloVoiceNames.removeAll()
        }
        analysis.voices = ordered(analysis.voices)
        return analysis
    }

    // MARK: - Helpers

    /// Lowercased, accent-free words with punctuation and roman/arabic part numbers removed.
    static func tokens(of text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let separators = CharacterSet(charactersIn: ".,;:()[]/+&*|\"'’").union(.whitespaces)
        return folded.components(separatedBy: separators)
            .map { $0.hasSuffix("-") ? String($0.dropLast()) : $0 }
            .filter { !$0.isEmpty && !ignoredWords.contains($0) }
    }

    /// Part numbers and joining words that never change the meaning of a label.
    private static let ignoredWords: Set<String> = [
        "i", "ii", "iii", "iv", "1", "2", "3", "4", "in", "or", "and", "with", "for", "only",
        "the", "e", "et", "und", "ou", "o", "y", "di", "de", "ad", "lib", "optional",
    ]

    private static func order(_ voice: Voice) -> Int {
        Voice.allCases.firstIndex(of: voice) ?? 0
    }

    private static func matches(_ words: [String], in tokens: [String], at index: Int) -> Bool {
        guard index + words.count <= tokens.count else { return false }
        return Array(tokens[index..<(index + words.count)]) == words
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func add(_ instrument: String, to analysis: inout Analysis) {
        if !analysis.instruments.contains(instrument) { analysis.instruments.append(instrument) }
    }

    /// Voices in S, A, T, B order, keeping divided parts (SAATB).
    private static func ordered(_ voices: [Voice]) -> [Voice] {
        Voice.allCases.flatMap { voice in voices.filter { $0 == voice } }
    }
}
