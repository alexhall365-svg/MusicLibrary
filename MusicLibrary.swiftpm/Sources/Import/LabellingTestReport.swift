import Foundation

/// The result of labelling one PDF in an accuracy test, and the CSV that holds them.
/// The columns match the "correct answers" sheet, so the two can be compared row by row.
struct LabellingTestRow: Sendable, Equatable {
    var fileName: String
    var metadata = ScoreMetadata()
    var confidence: Double?
    var flags: [String] = []
    var scannedForPieces = false
    var labelSeconds = 0.0
    var scanSeconds = 0.0
    var failed = false
}

enum LabellingTestReport {
    static let columns = [
        "File name", "Title", "Composer", "Arranger / editor", "Catalogue", "Category", "Voicing", "Key",
        "Genre", "Part of work", "Collection?", "Contents", "Confidence", "Flags", "Scanned for pieces",
        "Seconds (labels)", "Seconds (piece scan)",
    ]

    static func csv(_ rows: [LabellingTestRow]) -> String {
        var lines = [columns.map(escape).joined(separator: ",")]
        for row in rows {
            let metadata = row.metadata
            let category = ScoreCategory.derive(scoring: metadata.scoring, genre: metadata.genre)?.label ?? ""
            let fields: [String] = row.failed ? [row.fileName, "(couldn't be read)"] + Array(repeating: "", count: columns.count - 2) : [
                row.fileName, metadata.title, metadata.composer, metadata.extra[LabelConsistency.arrangerField] ?? "",
                metadata.catalogueNumber, category, metadata.scoring, metadata.key, metadata.genre,
                metadata.extra[LabelConsistency.partOfField] ?? "", metadata.isCollection ? "Yes" : "No",
                metadata.contents.map(\.summary).joined(separator: "\n"),
                row.confidence.map { String(format: "%.2f", $0) } ?? "", row.flags.joined(separator: "; "),
                row.scannedForPieces ? "Yes" : "No",
                String(format: "%.1f", row.labelSeconds), row.scannedForPieces ? String(format: "%.1f", row.scanSeconds) : "",
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Quotes a CSV field when it holds commas, quotes or line breaks.
    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
