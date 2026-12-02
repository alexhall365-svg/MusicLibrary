import Foundation

/// What the language model answered, before any checking. Plain values, so the
/// checks can be tested without Apple Intelligence.
struct ModelAnswer: Sendable, Equatable {
    var title = ""
    var composer = ""
    var arranger = ""
    var catalogueNumber = ""
    var partOf = ""
    var category: ScoreCategory?
    var voicing = ""
    var key = ""
    var genre = ""
    var severalPieces = false
    /// 0...1 for the title and composer.
    var confidence = 1.0
    var concern = ""
}

/// Checks a model answer against the page and the reference data, and turns it
/// into library metadata: the voicing read from staff labels wins over a guess,
/// keys need evidence, catalogue numbers must belong to the composer, and names
/// are snapped to their usual spelling.
enum LabelConsistency {
    /// Custom field names used for details that have no field of their own.
    static let arrangerField = "Arranger"
    static let partOfField = "Part of"

    static func suggestion(from answer: ModelAnswer, input: SuggestionInput) -> MetadataSuggestion {
        var flags: [String] = []
        var confidence = min(max(answer.confidence, 0), 1)
        let evidence = evidenceText(for: input)

        var metadata = ScoreMetadata()
        metadata.title = tidyTitle(answer.title)
        metadata.composer = AutoLabelLogic.isPlaceholder(answer.composer) ? "" : answer.composer
        let arranger = tidyArranger(answer.arranger)

        // Snap to a known work when the page supports it.
        if let match = bestCandidate(for: metadata, in: input.candidates) {
            metadata.title = match.work.title
            if metadata.composer.isEmpty { metadata.composer = match.work.composer.name }
            if CatalogueNumbers.strict(answer.catalogueNumber).isEmpty {
                metadata.catalogueNumber = match.work.catalogueNumber
            }
        }
        if metadata.catalogueNumber.isEmpty {
            metadata.catalogueNumber = CatalogueNumbers.strict(answer.catalogueNumber)
        }
        if !metadata.catalogueNumber.isEmpty,
           !catalogue(metadata.catalogueNumber, fits: metadata.composer) {
            flags.append("Catalogue number \(metadata.catalogueNumber) doesn't match the composer")
            metadata.catalogueNumber = ""
        }

        // The usual spelling of a known composer ("Davies, H. Walford" → "Davies, Walford").
        if let canonical = CollectionDetector.canonicalName(ComposerNames.normalized(metadata.composer)) {
            metadata.composer = canonical
        }
        // Composer: a name that appears nowhere on the page is probably a guess.
        let composer = ComposerNames.normalized(metadata.composer)
        if !composer.isEmpty && !["Traditional", "Anonymous", "Various", "Plainsong"].contains(composer) {
            let surname = composer.split(separator: ",").first.map(String.init) ?? composer
            if !mentions(surname, in: evidence) {
                flags.append("Composer not found on the page – please check")
                confidence = min(confidence, 0.6)
            }
        }

        // Voicing: staff labels first, then the model's voicing, then its category.
        let staff = StaffLabels.analyse(lines: input.sections?.staffLabels ?? [])
        if staff.category != nil {
            metadata.scoring = staff.voicing
        } else if !AutoLabelLogic.isPlaceholder(answer.voicing),
                  StaffLabels.analyse(answer.voicing).category != nil {
            metadata.scoring = answer.voicing
        } else if let category = answer.category, category != .other {
            metadata.scoring = category.label
        }

        metadata.genre = AutoLabelLogic.isPlaceholder(answer.genre) ? "" : answer.genre
        if metadata.genre.isEmpty, ScoreCategory.derive(scoring: metadata.scoring) == .organ {
            metadata.genre = "Organ"
        }

        // A key is only kept when the title or text says it ("in F", "D minor").
        let key = answer.key.trimmed
        if !AutoLabelLogic.isPlaceholder(key), keyIsSupported(key, by: evidence + "\n" + metadata.title) {
            metadata.key = tidyKey(key)
        }

        if !arranger.isEmpty, ComposerNames.groupingKey(arranger) != ComposerNames.groupingKey(metadata.composer) {
            metadata.extra[arrangerField] = arranger
        }
        let partOf = answer.partOf.trimmed
        if !AutoLabelLogic.isPlaceholder(partOf), ComposerNames.fold(partOf) != ComposerNames.fold(metadata.title) {
            metadata.extra[partOfField] = partOf
        }

        let concern = answer.concern.trimmed
        if !AutoLabelLogic.isPlaceholder(concern) { flags.insert(concern, at: 0) }

        return MetadataSuggestion(
            metadata: AutoLabelLogic.cleaned(metadata),
            confidence: ["*": confidence],
            flags: flags,
            source: "Apple Intelligence",
            mayBeCollection: answer.severalPieces)
    }

    // MARK: - Titles and names

    /// Splits dash-joined titles and calms titles typed in capitals.
    static func tidyTitle(_ raw: String) -> String {
        var title = raw.trimmed
        if AutoLabelLogic.isPlaceholder(title) { return "" }
        title = NameCleaning.unjoined(title)
        title = title.replacingOccurrences(of: #"^\d{1,3}\.\s+"#, with: "", options: .regularExpression)
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:"))
        let letters = title.filter(\.isLetter)
        if letters.count > 3 && letters == letters.uppercased() {
            title = title.lowercased().split(separator: " ").enumerated().map { index, word in
                let small: Set<String> = ["a", "an", "and", "the", "of", "in", "on", "to", "for", "my", "de", "la", "le", "et"]
                if index > 0 && small.contains(String(word)) { return String(word) }
                return word.prefix(1).uppercased() + word.dropFirst()
            }.joined(separator: " ")
        }
        return title
    }

    static func tidyArranger(_ raw: String) -> String {
        var text = raw.trimmed
        if AutoLabelLogic.isPlaceholder(text) { return "" }
        text = text.replacingOccurrences(
            of: #"(?i)^(arr(anged)?\.?( by)?|harm(onised|onized)?\.?( by)?|ed(ited)?\.?( by)?|transcr(ibed)?\.?( by)?|adapted( by)?)\s+"#,
            with: "", options: .regularExpression)
        return ComposerNames.normalized(text)
    }

    // MARK: - Reference matches

    private static func bestCandidate(for metadata: ScoreMetadata, in candidates: [ReferenceCatalog.Match]) -> ReferenceCatalog.Match? {
        let titleWords = ReferenceCatalog.words(in: metadata.title)
        guard !titleWords.isEmpty else {
            // No title from the model: only a very strong match will do.
            return candidates.first { $0.composerFound && $0.score >= 0.95 }
        }
        let composer = ComposerNames.normalized(metadata.composer)
        let composerKey = ComposerNames.fold(composer.split(separator: ",").first.map(String.init) ?? "")
        return candidates.first { match in
            let workWords = ([match.work.title] + match.work.otherTitles).map { ReferenceCatalog.words(in: $0) }
            let sameTitle = workWords.contains { words in
                !words.isEmpty && Double(words.intersection(titleWords).count) / Double(max(words.count, titleWords.count)) >= 0.75
            }
            let workComposer = ComposerNames.fold(match.work.composer.surname)
            let sameComposer = composerKey.isEmpty || workComposer == composerKey
                || (match.composerFound && ComposerNames.groupingKey(match.work.composer.surname) == composerKey)
                || ReferenceCatalog.shared.composers(withSurname: composerKey).contains(match.work.composer)
                || match.composerFound && Self.similar(workComposer, composerKey)
            return sameTitle && sameComposer
        }
    }

    /// Spelling variants such as "rachmaninov" and "rachmaninoff": same start, small difference.
    static func similar(_ a: String, _ b: String) -> Bool {
        guard a.count >= 4, b.count >= 4, a.prefix(4) == b.prefix(4) else { return false }
        let x = Array(a), y = Array(b)
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[y.count] <= max(1, min(a.count, b.count) / 4)
    }

    // MARK: - Catalogue numbers

    /// Catalogue prefixes that belong to one composer.
    private static let cataloguePrefixes: [(prefix: String, surname: String)] = [
        ("BWV", "bach"), ("BuxWV", "buxtehude"), ("HWV", "handel"), ("RV", "vivaldi"), ("SWV", "schutz"),
        ("TWV", "telemann"), ("KV", "mozart"), ("K.", "mozart"), ("D.", "schubert"), ("Hob.", "haydn"),
        ("WAB", "bruckner"), ("MWV", "mendelssohn"), ("WWV", "wagner"), ("Z.", "purcell"), ("TrV", "strauss"),
        ("FP", "poulenc"), ("Sz.", "bartok"), ("Wq.", "bach"),
    ]

    static func catalogue(_ number: String, fits composer: String) -> Bool {
        guard let entry = cataloguePrefixes.first(where: { number.hasPrefix($0.prefix + " ") || number == $0.prefix }) else {
            return true  // Op., WoO and others are used by many composers.
        }
        let normalized = ComposerNames.normalized(composer)
        if normalized.isEmpty { return true }
        let surname = ComposerNames.fold(normalized.split(separator: ",").first.map(String.init) ?? normalized)
        return surname.contains(entry.surname)
    }

    // MARK: - Keys

    private static let keyLetterRegex = try! NSRegularExpression(pattern: #"^\s*([A-Ga-g])"#)

    static func keyIsSupported(_ key: String, by text: String) -> Bool {
        let range = NSRange(key.startIndex..., in: key)
        guard let match = keyLetterRegex.firstMatch(in: key, range: range),
              let letterRange = Range(match.range(at: 1), in: key) else { return false }
        let letter = key[letterRange].lowercased()
        let folded = ComposerNames.fold(text)
        let patterns = [
            #"\bin\s+\#(letter)(\s*(flat|sharp|b|#|♭|♯))?(\s*(major|minor))?\b"#,
            #"\b\#(letter)(\s*|-)(flat|sharp|♭|♯)?\s*(major|minor)\b"#,
            #"\b\#(letter)(es|is|s)?-?(dur|moll)\b"#,
        ]
        return patterns.contains { folded.range(of: $0, options: .regularExpression) != nil }
    }

    /// "f major" → "F major", "d MINOR" → "D minor".
    static func tidyKey(_ key: String) -> String {
        let words = key.trimmed.split(separator: " ").map(String.init)
        guard let first = words.first else { return "" }
        let rest = words.dropFirst().map { $0.lowercased() }
        return ([first.prefix(1).uppercased() + first.dropFirst().lowercased()] + rest).joined(separator: " ")
    }

    // MARK: - Evidence

    /// Everything the score itself says: file name, PDF title and author, and page text.
    static func evidenceText(for input: SuggestionInput) -> String {
        var parts = [input.fileName, NameCleaning.cleanFileName(input.fileName)]
        if let title = input.pdfTitle { parts.append(title) }
        if let author = input.pdfAuthor { parts.append(author) }
        if let sections = input.sections {
            parts += sections.heading + sections.footer + sections.other + sections.staffLabels
        }
        if let text = input.extractedText { parts.append(text) }
        return parts.joined(separator: "\n")
    }

    static func mentions(_ surname: String, in text: String) -> Bool {
        let words = ReferenceCatalog.orderedWords(in: surname)
        guard !words.isEmpty else { return false }
        let textWords = ReferenceCatalog.orderedWords(in: text)
        guard textWords.count >= words.count else { return false }
        for start in 0...(textWords.count - words.count) where Array(textWords[start..<(start + words.count)]) == words {
            return true
        }
        // OCR often joins or splits names: fall back on a plain substring check.
        return ComposerNames.fold(text).replacingOccurrences(of: " ", with: "")
            .contains(words.joined())
    }
}
