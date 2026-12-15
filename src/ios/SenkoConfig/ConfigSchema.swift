import Foundation

/// A failure from a field read, a validation or a write. `description` starts
/// with a stable token (`type_mismatch: …`, `invalid_value: …`, …) that agents
/// and the envelope builders rely on.
enum ConfigError: Error, CustomStringConvertible {
    case typeMismatch(expected: String)
    case invalidValue(String)
    case outOfRange(min: Double?, max: Double?)
    case regexMismatch(String)
    case permissionDenied(String)
    case unknownPath(String)
    case ioError(String)
    case notFound(String)
    case featureUnavailable(String)

    var description: String {
        switch self {
        case .typeMismatch(let expected): return "type_mismatch: expected \(expected)"
        case .invalidValue(let message): return "invalid_value: \(message)"
        case let .outOfRange(min, max):
            var bounds: [String] = []
            if let min { bounds.append("min=\(min)") }
            if let max { bounds.append("max=\(max)") }
            return "out_of_range: " + bounds.joined(separator: ", ")
        case .regexMismatch(let pattern): return "regex_mismatch: must match /\(pattern)/"
        case .permissionDenied(let message): return "permission_denied: \(message)"
        case .unknownPath(let path): return "unknown_path: \(path)"
        case .ioError(let message): return "io_error: \(message)"
        case .notFound(let message): return "not_found: \(message)"
        case .featureUnavailable(let message): return "feature_unavailable: \(message)"
        }
    }

    /// The `write_errors[].error` code for a failure during the apply phase.
    var writeErrorCode: String? {
        switch self {
        case .permissionDenied: return "permission_denied"
        case .unknownPath: return "unknown_path"
        case .typeMismatch, .outOfRange, .regexMismatch: return "validation_failed"
        case .invalidValue(let message):
            return message.range(of: "already exists", options: .caseInsensitive) != nil
                ? "already_exists" : "invalid_value"
        case .ioError: return "io_error"
        case .notFound: return "not_found"
        case .featureUnavailable: return "feature_unavailable"
        }
    }
}

/// The shape a field accepts, used both to validate writes and to render the
/// `schema` string agents read in `topic-help` and `get`.
indirect enum ConfigSchema {
    case bool
    case int(min: Int?, max: Int?)
    case double(min: Double?, max: Double?)
    case string(maxLength: Int?, regex: String?)
    case oneOf([String])
    case path
    case optional(ConfigSchema)
    case array(ConfigSchema)
    case json

    static let plainString = ConfigSchema.string(maxLength: nil, regex: nil)
    static func string(max: Int) -> ConfigSchema { .string(maxLength: max, regex: nil) }

    /// Returns the value to hand to the writer (ints widened for doubles), or
    /// throws the matching `ConfigError`.
    func validate(_ value: ConfigValue) throws -> ConfigValue {
        switch self {
        case .bool:
            guard case .bool = value else { throw ConfigError.typeMismatch(expected: "bool") }
            return value
        case let .int(min, max):
            guard case .int(let i) = value else { throw ConfigError.typeMismatch(expected: "int") }
            if let min, i < min { throw ConfigError.outOfRange(min: Double(min), max: max.map(Double.init)) }
            if let max, i > max { throw ConfigError.outOfRange(min: min.map(Double.init), max: Double(max)) }
            return value
        case let .double(min, max):
            guard let d = value.doubleValue else { throw ConfigError.typeMismatch(expected: "double") }
            if let min, d < min { throw ConfigError.outOfRange(min: min, max: max) }
            if let max, d > max { throw ConfigError.outOfRange(min: min, max: max) }
            return .double(d)
        case let .string(maxLength, regex):
            guard case .string(let s) = value else { throw ConfigError.typeMismatch(expected: "string") }
            if let maxLength, s.count > maxLength {
                throw ConfigError.invalidValue("string longer than \(maxLength) chars")
            }
            if let regex, s.range(of: "^(?:\(regex))$", options: .regularExpression) == nil {
                throw ConfigError.regexMismatch(regex)
            }
            return value
        case .oneOf(let cases):
            guard case .string(let s) = value else { throw ConfigError.typeMismatch(expected: "string") }
            guard cases.contains(s) else {
                throw ConfigError.invalidValue("must be one of: " + cases.joined(separator: ", "))
            }
            return value
        case .path:
            guard case .string = value else { throw ConfigError.typeMismatch(expected: "path") }
            return value
        case .optional(let inner):
            if value.isNull { return value }
            return try inner.validate(value)
        case .array(let element):
            guard case .array(let items) = value else { throw ConfigError.typeMismatch(expected: "array") }
            return .array(try items.map { try element.validate($0) })
        case .json:
            return value
        }
    }

    var helpText: String {
        switch self {
        case .bool: return "bool"
        case let .int(min, max):
            return "int (\(min.map(String.init) ?? "-∞")..\(max.map(String.init) ?? "+∞"))"
        case let .double(min, max):
            return "double (\(min.map { "\($0)" } ?? "-∞")..\(max.map { "\($0)" } ?? "+∞"))"
        case let .string(maxLength, regex):
            var parts = ["string"]
            if let maxLength { parts.append("max \(maxLength) chars") }
            if let regex { parts.append("/\(regex)/") }
            return parts.joined(separator: " ")
        case .oneOf(let cases): return "one of: " + cases.joined(separator: ", ")
        case .path: return "path"
        case .optional(let inner): return inner.helpText + "?"
        case .array(let element): return "[\(element.helpText)]"
        case .json: return "json"
        }
    }

    /// The element schema of an array field (through an optional), for `.append`.
    var arrayElement: ConfigSchema? {
        switch self {
        case .array(let element): return element
        case .optional(let inner): return inner.arrayElement
        default: return nil
        }
    }
}
