import Foundation

/// A stamp, a piece of text or a jump link placed on a page.
struct PageMark: Codable, Equatable, Identifiable {
    /// A link jumps to another page when tapped (repeats, D.S., codas).
    enum Kind: String, Codable { case stamp, text, link }

    var id = UUID()
    var kind: Kind
    /// The typed text, or the stamp's symbol.
    var text: String
    /// Centre of the mark in page points (top-left origin).
    var x: Double
    var y: Double
    /// Font size in page points.
    var size: Double
    /// An `InkColor` name.
    var color: String = "black"
    var layer: String = AnnotationLayer.mainID
    /// For a link: the page it jumps to (0-based).
    var target: Int?

    /// What a link shows on the page.
    static func linkTitle(target: Int) -> String { "\u{21AA} p. \(target + 1)" }
}

/// Everything on one page besides the main layer's pen strokes, which stay in
/// their own drawing file: stamps, text and the strokes of any extra layers.
/// Stored as `page-<index>.marks` next to the drawing.
struct PageMarks: Codable, Equatable {
    var items: [PageMark] = []
    /// Strokes of extra layers (PencilKit drawing data), by layer ID.
    var layerDrawings: [String: Data] = [:]

    var isEmpty: Bool { items.isEmpty && layerDrawings.values.allSatisfy(\.isEmpty) }

    static func decode(_ data: Data) -> PageMarks? {
        try? JSONDecoder().decode(PageMarks.self, from: data)
    }

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(self)
    }
}

/// A named set of markings that can be shown or hidden, e.g. "Rehearsal".
struct AnnotationLayer: Codable, Equatable, Identifiable {
    /// The first layer: the markings the app has always had.
    static let mainID = "main"

    var id: String
    var name: String
    var isHidden = false

    static let main = AnnotationLayer(id: mainID, name: "Markings")
}

/// A named page in a score.
struct Bookmark: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// 0-based page.
    var page: Int
}

/// Per-score extras that sync with the markings: layers and bookmarks.
/// Stored as `score.extras` in the score's folder.
struct ScoreExtras: Codable, Equatable {
    var layers: [AnnotationLayer] = [.main]
    var bookmarks: [Bookmark] = []

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        layers = try container.decodeIfPresent([AnnotationLayer].self, forKey: .layers) ?? [.main]
        bookmarks = try container.decodeIfPresent([Bookmark].self, forKey: .bookmarks) ?? []
    }

    /// Bookmarks in page order.
    var sortedBookmarks: [Bookmark] { bookmarks.sorted { ($0.page, $0.name) < ($1.page, $1.name) } }

    mutating func addBookmark(named name: String, page: Int) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        bookmarks.append(Bookmark(name: trimmed.isEmpty ? "Page \(page + 1)" : trimmed, page: page))
    }

    /// The layers in order, always starting with the main one.
    var allLayers: [AnnotationLayer] {
        var result = layers
        if !result.contains(where: { $0.id == AnnotationLayer.mainID }) { result.insert(.main, at: 0) }
        return result
    }

    var hiddenLayerIDs: Set<String> { Set(allLayers.filter(\.isHidden).map(\.id)) }

    var isDefault: Bool { bookmarks.isEmpty && allLayers == [.main] }

    mutating func addLayer(named name: String) -> AnnotationLayer {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let layer = AnnotationLayer(id: UUID().uuidString, name: trimmed.isEmpty ? "Layer \(allLayers.count + 1)" : trimmed)
        layers = allLayers + [layer]
        return layer
    }

    mutating func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        layers = allLayers.map { var layer = $0; if layer.id == id { layer.name = trimmed }; return layer }
    }

    mutating func setHidden(_ id: String, _ hidden: Bool) {
        layers = allLayers.map { var layer = $0; if layer.id == id { layer.isHidden = hidden }; return layer }
    }

    /// The main layer can't be removed.
    mutating func removeLayer(_ id: String) {
        guard id != AnnotationLayer.mainID else { return }
        layers = allLayers.filter { $0.id != id }
    }

    static func decode(_ data: Data) -> ScoreExtras? {
        try? JSONDecoder().decode(ScoreExtras.self, from: data)
    }

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(self)
    }
}

/// Stamps offered in the stamp tool, grouped for the picker.
enum MusicStamps {
    struct Group: Identifiable {
        let name: String
        let stamps: [String]
        var id: String { name }
    }

    /// Dynamics are drawn in bold italic serif, like printed dynamics.
    static let dynamics = ["ppp", "pp", "p", "mp", "mf", "f", "ff", "fff", "sfz", "fp", "cresc.", "dim."]

    static let groups: [Group] = [
        Group(name: "Dynamics", stamps: dynamics),
        Group(name: "Signs", stamps: ["\u{1D110}", "\u{1D112}", "\u{1D113}", ">", "\u{2022}", "\u{2013}", "\u{1D192}", "\u{1D193}", "\u{1D1AA}", "\u{1D1AB}"]),
        Group(name: "Tempo", stamps: ["rit.", "rall.", "accel.", "a tempo", "Tempo I", "\u{2669} ="]),
        Group(name: "Reminders", stamps: ["\u{1F453}", "\u{1F440}", "\u{2713}", "\u{2717}", "?", "!", "breathe", "solo", "tutti", "div.", "unis."]),
        Group(name: "Fingering", stamps: ["0", "1", "2", "3", "4", "5"]),
    ]

    static func isDynamic(_ stamp: String) -> Bool { dynamics.contains(stamp) || ["rit.", "rall.", "accel.", "a tempo"].contains(stamp) }

    static func accessibilityName(_ stamp: String) -> String {
        switch stamp {
        case "\u{1D110}": return "Fermata"
        case "\u{1D112}": return "Breath mark"
        case "\u{1D113}": return "Caesura"
        case ">": return "Accent"
        case "\u{2022}": return "Staccato"
        case "\u{2013}": return "Tenuto"
        case "\u{1D192}": return "Crescendo hairpin"
        case "\u{1D193}": return "Diminuendo hairpin"
        case "\u{1D1AA}": return "Down bow"
        case "\u{1D1AB}": return "Up bow"
        case "\u{1F453}": return "Glasses: watch"
        case "\u{1F440}": return "Eyes: look"
        case "\u{2713}": return "Tick"
        case "\u{2717}": return "Cross"
        case "\u{2669} =": return "Metronome mark"
        default: return stamp
        }
    }
}
