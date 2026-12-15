import Foundation

/// JSON conventions shared by every member a package carries.
///
/// Writers: keys sorted, `/` left unescaped, dates as whole-second UTC ISO-8601
/// (`2026-08-23T12:59:00Z`, what Android writes too) and nil optionals omitted.
/// Readers are lenient about dates: ISO-8601 with or without fractional
/// seconds, or a bare number (Android once wrote epoch milliseconds).
enum BackupJSON {
    static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty
            ? [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
            : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatDate(date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                if let date = parseDate(text) { return date }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable date \(text)")
            }
            return dateFromNumber(try container.decode(Double.self))
        }
        return decoder
    }

    /// `2026-08-23T12:59:00Z`: whole seconds, always UTC, locale independent.
    static func formatDate(_ date: Date) -> String {
        let whole = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
        return whole.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(secondsFromGMT: 0)!))
    }

    static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let date = try? Date.ISO8601FormatStyle().parse(trimmed) { return date }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(trimmed) { return date }
        if let number = Double(trimmed) { return dateFromNumber(number) }
        return nil
    }

    /// Numbers above 10^11 can only be milliseconds (that many seconds is the year 5138).
    static func dateFromNumber(_ value: Double) -> Date {
        value > 100_000_000_000 ? Date(timeIntervalSince1970: value / 1000) : Date(timeIntervalSince1970: value)
    }

    static func encode<T: Encodable>(_ value: T, pretty: Bool = false) throws -> Data {
        try encoder(pretty: pretty).encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder().decode(type, from: data)
    }
}

/// Any JSON value, kept exactly as read so it can be written back out without a
/// schema (message parts of kinds this build doesn't model, for instance).
enum BackupJSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([BackupJSONValue])
    case object([String: BackupJSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([BackupJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: BackupJSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    subscript(key: String) -> BackupJSONValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var stringValue: String? {
        switch self {
        case .string(let text): return text
        case .integer(let value): return String(value)
        case .number(let value): return String(value)
        case .bool(let value): return String(value)
        default: return nil
        }
    }

    var isNull: Bool { if case .null = self { return true } else { return false } }
}

/// A coding key built from any string, for hand-written tolerant decoders.
struct BackupAnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

extension KeyedDecodingContainer where Key == BackupAnyKey {
    /// The value under `key`, or nil when it is absent, null or the wrong type.
    func lenient<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        (try? decodeIfPresent(type, forKey: BackupAnyKey(key))) ?? nil
    }

    /// Integers that some writers emit as numbers with a fractional part or as strings.
    func lenientInt64(_ key: String) -> Int64? {
        if let value = lenient(Int64.self, key) { return value }
        if let value = lenient(Double.self, key) { return Int64(value) }
        if let text = lenient(String.self, key) { return Int64(text) }
        return nil
    }

    func lenientDate(_ key: String) -> Date? {
        if let text = lenient(String.self, key) { return BackupJSON.parseDate(text) }
        if let number = lenient(Double.self, key) { return BackupJSON.dateFromNumber(number) }
        return nil
    }
}
