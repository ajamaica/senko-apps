import Foundation

// MARK: - Tolerant tool-argument parsing

/// Parses a tool call's streamed argument string into an object.
///
/// Strict JSON first. When that fails, it retries once after fixing the two
/// slips models make most often when they put file contents (CSS, HTML, code)
/// inside a JSON string, both of which Foundation rejects outright:
///
/// - raw control characters (a literal newline or tab) inside a string, which
///   become `\n`, `\t`, or `\u00XX`;
/// - escapes JSON doesn't define, such as `\'` in `url(\'…\')`. `\'` becomes
///   `'`; any other unknown `\x` keeps its backslash as a literal `\\x`.
///
/// Both fixes only touch text inside strings and never add or remove
/// structure, so a call that was cut short still fails to parse here and is
/// still caught by the truncation guard downstream.
enum ToolArgumentsJSON {
    static func object(_ raw: String) -> [String: Any]? {
        if let strict = parse(raw) { return strict }
        let fixed = sanitized(raw)
        guard fixed != raw else { return nil }
        return parse(fixed)
    }

    private static func parse(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    static func sanitized(_ raw: String) -> String {
        var out = String.UnicodeScalarView()
        out.reserveCapacity(raw.unicodeScalars.count)
        var inString = false
        var escaping = false
        for scalar in raw.unicodeScalars {
            if !inString {
                if scalar == "\"" { inString = true }
                out.append(scalar)
                continue
            }
            if escaping {
                escaping = false
                switch scalar {
                case "\"", "\\", "/", "b", "f", "n", "r", "t", "u":
                    out.append("\\"); out.append(scalar)
                case "'":
                    out.append(scalar)
                default:
                    out.append(contentsOf: "\\\\".unicodeScalars)
                    appendEscapingControl(scalar, to: &out)
                }
                continue
            }
            switch scalar {
            case "\\": escaping = true
            case "\"": inString = false; out.append(scalar)
            default: appendEscapingControl(scalar, to: &out)
            }
        }
        if escaping { out.append("\\") }
        return String(out)
    }

    private static func appendEscapingControl(_ scalar: Unicode.Scalar, to out: inout String.UnicodeScalarView) {
        guard scalar.value < 0x20 else { out.append(scalar); return }
        switch scalar {
        case "\n": out.append(contentsOf: "\\n".unicodeScalars)
        case "\r": out.append(contentsOf: "\\r".unicodeScalars)
        case "\t": out.append(contentsOf: "\\t".unicodeScalars)
        default: out.append(contentsOf: String(format: "\\u%04x", scalar.value).unicodeScalars)
        }
    }
}
