import Foundation

enum ScoreSort: String, CaseIterable, Identifiable {
    case recent, title, composer, catalogue, dateAdded, recentlyOpened

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recent: return "Recently Opened or Added"
        case .title: return "Title"
        case .composer: return "Composer"
        case .catalogue: return "Catalogue Number"
        case .dateAdded: return "Date Added"
        case .recentlyOpened: return "Recently Opened"
        }
    }
}

enum FacetKind: String, CaseIterable, Identifiable, Hashable {
    case composer, genre, category, tag

    var id: String { rawValue }

    var label: String {
        switch self {
        case .composer: return "Composer"
        case .genre: return "Genre"
        case .category: return "Category"
        case .tag: return "Tag"
        }
    }

    var pluralLabel: String {
        switch self {
        case .composer: return "Composers"
        case .genre: return "Genres"
        case .category: return "Categories"
        case .tag: return "Tags"
        }
    }

    var systemImage: String {
        switch self {
        case .composer: return "person.2"
        case .genre: return "square.grid.2x2"
        case .category: return "pianokeys"
        case .tag: return "tag"
        }
    }
}

struct Facet: Hashable {
    let kind: FacetKind
    let value: String
}

struct FacetValue: Identifiable, Equatable {
    let value: String
    let count: Int
    var id: String { value }
}

/// Searching, filtering and sorting of scores. Kept free of UI so it can be tested.
enum LibraryFilter {
    static func apply(_ scores: [Score], search: String, facet: Facet?, sort: ScoreSort) -> [Score] {
        var result = scores
        if let facet {
            result = result.filter { matches($0, facet: facet) }
        }
        if !search.trimmed.isEmpty {
            result = result.filter { matches($0, search: search) }
        }
        return sorted(result, by: sort)
    }

    /// One score per PDF. Adding your own score to a group makes a group copy of the
    /// same file; outside the group's own view, only one of them is shown (your own
    /// copy when there is one). Scores without a content hash are always kept.
    static func uniqueByFile(_ scores: [Score]) -> [Score] {
        var chosen: [String: Score] = [:]
        var order: [String] = []
        var result: [Score] = []
        for score in scores {
            let hash = score.contentHash
            guard !hash.isEmpty else {
                result.append(score)
                continue
            }
            if let existing = chosen[hash] {
                if !existing.isPersonal && score.isPersonal { chosen[hash] = score }
            } else {
                chosen[hash] = score
                order.append(hash)
            }
        }
        return order.compactMap { chosen[$0] } + result
    }

    /// Every word in the search must appear in at least one field.
    /// Case and accents are ignored, so "faure" finds "Fauré".
    static func matches(_ score: Score, search: String) -> Bool {
        let tokens = search.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return true }
        let category = ScoreCategory.derive(scoring: score.scoring, genre: score.genre)?.label ?? ""
        let fields = [
            score.displayTitle, score.composer, score.catalogueNumber, score.scoring, category,
            score.key, score.genre, score.notes, score.originalFileName,
        ] + score.tags + Array(score.extraFields.values)
        let matchesScore = tokens.allSatisfy { token in
            fields.contains { $0.range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        return matchesScore || !matchingContents(score, search: search).isEmpty
    }

    /// Pieces inside a collection that match a search: every word must appear in
    /// the piece's title, composer, arranger or catalogue number.
    static func matchingContents(_ score: Score, search: String) -> [ContentsItem] {
        guard score.isCollection else { return [] }
        let tokens = search.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return [] }
        return score.contents.filter { item in
            let fields = [item.title, item.composer, item.arranger, item.catalogueNumber]
            return tokens.allSatisfy { token in
                fields.contains { $0.range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
    }

    /// Pieces inside a collection that belong under a facet (a composer or genre).
    static func matchingContents(_ score: Score, facet: Facet) -> [ContentsItem] {
        guard score.isCollection else { return [] }
        return score.contents.filter { item in
            switch facet.kind {
            case .composer:
                return [item.composer, item.arranger].contains { same(ComposerNames.normalized($0), facet.value) }
            case .genre:
                return same(GenreNames.normalized(item.genre, title: item.title), facet.value)
            case .category, .tag:
                return false
            }
        }
    }

    static func matches(_ score: Score, facet: Facet) -> Bool {
        values(of: facet.kind, for: score).contains { value in
            same(value, facet.value)
                || (facet.kind == .composer && ComposerNames.isVariant(value, of: facet.value))
        }
    }

    static func sorted(_ scores: [Score], by sort: ScoreSort) -> [Score] {
        switch sort {
        case .title:
            return scores.sorted { compare($0.displayTitle, $1.displayTitle) }
        case .composer:
            return scores.sorted { a, b in
                if a.composer.isEmpty != b.composer.isEmpty { return !a.composer.isEmpty }
                if !same(a.composer, b.composer) { return compare(a.composer, b.composer) }
                return compare(a.displayTitle, b.displayTitle)
            }
        case .catalogue:
            return scores.sorted { a, b in
                if a.catalogueNumber.isEmpty != b.catalogueNumber.isEmpty { return !a.catalogueNumber.isEmpty }
                if !same(a.catalogueNumber, b.catalogueNumber) { return compare(a.catalogueNumber, b.catalogueNumber) }
                return compare(a.displayTitle, b.displayTitle)
            }
        case .recent:
            // Whichever is later: when it was added or last opened. A new import
            // comes first, then whatever you've been playing.
            return scores.sorted { max($0.dateAdded, $0.lastOpened ?? .distantPast) > max($1.dateAdded, $1.lastOpened ?? .distantPast) }
        case .dateAdded:
            return scores.sorted { $0.dateAdded > $1.dateAdded }
        case .recentlyOpened:
            return scores.sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) }
        }
    }

    /// Distinct values for a facet with how many scores have each, alphabetical.
    static func facetValues(_ kind: FacetKind, in scores: [Score]) -> [FacetValue] {
        var counts: [String: Int] = [:]
        var display: [String: String] = [:]
        // Variants of one composer's name are listed once, under the fullest form.
        let merged = kind == .composer
            ? ComposerNames.mergedNames(scores.flatMap { values(of: .composer, for: $0) }) : [:]
        for score in scores {
            for value in Set(values(of: kind, for: score).map { merged[$0] ?? $0 }) {
                let key = value.lowercased()
                counts[key, default: 0] += 1
                if display[key] == nil { display[key] = value }
            }
        }
        return counts.keys
            .map { FacetValue(value: display[$0] ?? $0, count: counts[$0] ?? 0) }
            .sorted { compare($0.value, $1.value) }
    }

    static func values(of kind: FacetKind, for score: Score) -> [String] {
        let raw: [String]
        switch kind {
        case .composer:
            // A collection is also listed under each composer and arranger inside it.
            raw = [ComposerNames.normalized(score.composer)]
                + score.contents.flatMap { [ComposerNames.normalized($0.composer), ComposerNames.normalized($0.arranger)] }
                + [score.extraFields[LabelConsistency.arrangerField].map(ComposerNames.normalized) ?? ""]
        case .genre:
            raw = [GenreNames.normalized(score.genre, title: score.title)]
                + score.contents.map { GenreNames.normalized($0.genre, title: $0.title) }
        case .category:
            raw = [ScoreCategory.derive(scoring: score.scoring, genre: score.genre)?.label ?? ""]
        case .tag: raw = score.tags
        }
        var seen = Set<String>()
        return raw.map(\.trimmed).filter { !$0.isEmpty && !["Various"].contains($0) && seen.insert($0.lowercased()).inserted }
    }

    private static func compare(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
