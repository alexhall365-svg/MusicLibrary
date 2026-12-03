import Foundation

enum ExchangeError: LocalizedError, Equatable {
    case empty
    case newerVersion(Int)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "There was nothing to import."
        case .newerVersion(let version):
            return "This file uses format version \(version), which is newer than this app understands (\(MetadataExchangeFile.currentVersion)). Please update the app."
        case .invalid(let detail):
            return "This doesn't look like Quire library details. \(detail)"
        }
    }
}

enum MetadataExchangeCodec {
    static func encode(_ file: MetadataExchangeFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(file)
    }

    /// Decodes an exchange file. Also accepts a bare array of entries, and JSON
    /// wrapped in other text (e.g. a chat reply with a ```json code block).
    static func decode(_ data: Data) throws -> MetadataExchangeFile {
        guard !data.isEmpty else { throw ExchangeError.empty }
        var candidates = [data]
        if let text = String(data: data, encoding: .utf8), let inner = extractJSON(from: text), inner != data {
            candidates.append(inner)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var firstError: Error?
        for candidate in candidates {
            do {
                let file = try decoder.decode(MetadataExchangeFile.self, from: candidate)
                return try validated(file)
            } catch let error as ExchangeError {
                throw error
            } catch {
                if firstError == nil { firstError = error }
            }
            if let entries = try? decoder.decode([ExchangeEntry].self, from: candidate) {
                return MetadataExchangeFile(scores: entries, exportedAt: nil)
            }
        }
        // A reply that was cut off part-way: keep every complete score in it.
        if let text = String(data: data, encoding: .utf8) {
            let salvaged = completeEntries(in: text).compactMap { try? decoder.decode(ExchangeEntry.self, from: $0) }
            if !salvaged.isEmpty {
                return MetadataExchangeFile(scores: salvaged, exportedAt: nil)
            }
        }
        throw ExchangeError.invalid(describe(firstError))
    }

    /// The complete JSON objects inside a "scores" list (or a bare list), even when
    /// the text stops in the middle of a later one.
    static func completeEntries(in text: String) -> [Data] {
        let characters = Array(text)
        var start: Int?
        if let range = text.range(of: #""scores"\s*:\s*\["#, options: .regularExpression) {
            start = text.distance(from: text.startIndex, to: range.upperBound)
        } else if let bracket = characters.firstIndex(of: "[") {
            start = bracket + 1
        }
        guard var index = start else { return [] }
        var objects: [Data] = []
        while index < characters.count {
            // Find the next object at the top level of the list.
            while index < characters.count, characters[index] != "{" {
                if characters[index] == "]" { return objects }
                index += 1
            }
            guard index < characters.count else { break }
            var depth = 0
            var inString = false
            var escaped = false
            var end: Int?
            var cursor = index
            while cursor < characters.count {
                let character = characters[cursor]
                if inString {
                    if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
                } else if character == "\"" {
                    inString = true
                } else if character == "{" {
                    depth += 1
                } else if character == "}" {
                    depth -= 1
                    if depth == 0 { end = cursor; break }
                }
                cursor += 1
            }
            guard let end else { break }  // Cut off inside this object.
            objects.append(Data(String(characters[index...end]).utf8))
            index = end + 1
        }
        return objects
    }

    private static func validated(_ file: MetadataExchangeFile) throws -> MetadataExchangeFile {
        if file.version > MetadataExchangeFile.currentVersion {
            throw ExchangeError.newerVersion(file.version)
        }
        return file
    }

    /// The text from the first "{" or "[" to the last matching "}" or "]".
    static func extractJSON(from text: String) -> Data? {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        let closer: Character = text[start] == "{" ? "}" : "]"
        guard let end = text.lastIndex(of: closer), end > start else { return nil }
        return Data(text[start...end].utf8)
    }

    private static func describe(_ error: Error?) -> String {
        guard let error = error as? DecodingError else { return "" }
        switch error {
        case .keyNotFound(let key, _):
            return "Missing \"\(key.stringValue)\"."
        case .dataCorrupted(let context):
            return context.debugDescription
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return "Unexpected value at \(path)."
        @unknown default:
            return ""
        }
    }
}
