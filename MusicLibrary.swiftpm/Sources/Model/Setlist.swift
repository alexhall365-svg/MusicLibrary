import Foundation
import SwiftData

@Model
final class Setlist {
    var id: UUID = UUID()
    var name: String = ""
    var notes: String = ""
    var createdAt: Date = Date()
    /// nil for your own setlists, or the Choir Library this list belongs to
    /// (see `CloudLibrary`). Choir lists sync to every member of the choir.
    var cloudLibrary: String?

    @Relationship(deleteRule: .cascade, inverse: \SetlistEntry.setlist)
    var entries: [SetlistEntry]? = []

    init(name: String, cloudLibrary: String? = nil) {
        self.id = UUID()
        self.name = name
        self.cloudLibrary = cloudLibrary
        self.createdAt = Date()
    }

    var orderedEntries: [SetlistEntry] {
        (entries ?? []).sorted { $0.position < $1.position }
    }

    var orderedScores: [Score] {
        orderedEntries.compactMap(\.score)
    }

    /// What to open in the reader: each entry's score and, for a piece, its pages.
    var readerItems: (scores: [Score], ranges: [Range<Int>?]) {
        let entries = orderedEntries.filter { $0.score != nil }
        return (entries.compactMap(\.score), entries.map(\.pageRange))
    }
}

/// One slot in a setlist. The same score can appear more than once.
@Model
final class SetlistEntry {
    var id: UUID = UUID()
    var position: Int = 0
    var score: Score?
    var setlist: Setlist?
    /// For one piece inside a collection: the page it starts on (from 1). Nil for the whole score.
    var startPage: Int?

    init(position: Int, startPage: Int? = nil) {
        self.id = UUID()
        self.position = position
        self.startPage = startPage
    }

    /// The piece this entry plays, when it is one piece of a collection.
    var piece: ContentsItem? {
        guard let startPage, let score else { return nil }
        return score.contents.first { $0.page == startPage }
    }

    /// The pages this entry plays (from 0): one piece of a collection, or nil for all.
    var pageRange: Range<Int>? {
        guard let startPage, let score, startPage > 0 else { return nil }
        let later = score.contents.map(\.page).filter { $0 > startPage }.min()
        let end = min(later.map { $0 - 1 } ?? score.pageCount, score.pageCount)
        return (startPage - 1)..<max(end, startPage)
    }

    /// How the entry is stored in iCloud: the score's ID, plus "#p12" for a piece.
    var syncToken: String? {
        guard let score else { return nil }
        return SetlistToken.make(scoreID: score.id, startPage: startPage)
    }
}

/// "<score id>" or "<score id>#p<page>" in a synced setlist. Older app versions
/// skip tokens they can't read, so pieces simply don't show there.
enum SetlistToken {
    static func make(scoreID: UUID, startPage: Int?) -> String {
        guard let startPage, startPage > 0 else { return scoreID.uuidString }
        return "\(scoreID.uuidString)#p\(startPage)"
    }

    static func parse(_ token: String) -> (scoreID: UUID, startPage: Int?)? {
        let parts = token.components(separatedBy: "#p")
        guard let id = UUID(uuidString: parts[0]) else { return nil }
        let page = parts.count > 1 ? Int(parts[1]) : nil
        return (id, page)
    }
}

/// Something to put in a setlist: a whole score, or one piece of a collection.
struct SetlistPick: Hashable {
    var scoreID: UUID
    var startPage: Int?
}
