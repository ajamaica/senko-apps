import Foundation

// Compatibility behavior is frozen in docs/cleanroom/ios/voice-text-independent.md.
enum VoiceTextSanitizer {
    static func sanitize(_ text: String) -> String {
        var value = rewrite(text, pattern: "(?s)```.*?```") { _ in "" }
        value = rewrite(value, pattern: #"!?\[([^\]]*)\]\(([^)]+)\)"#) { groups in
            let label = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? linkDescription(groups[2]) : label
        }
        value = rewrite(value, pattern: #"https?://[^\s<>|]+"#) { linkDescription($0[0]) }

        // Paired delimiters disappear before underscore boundaries are evaluated.
        for pattern in [#"`([^`]+)`"#, #"\*\*([^*]*)\*\*"#, #"\*([^*]*)\*"#, #"~~([^~]*)~~"#] {
            value = rewrite(value, pattern: pattern) { $0[1] }
        }
        value = rewrite(value, pattern: #"(?<!\w)(_+)(.*?)\1(?!\w)"#) { $0[2] }
        value = rewrite(value, pattern: #"(?m)^ *(?:#{1,6}\s+|[-+*]\s+|\d+[.)]\s+|>\s*)"#) { _ in "" }
        value = rewrite(value, pattern: #"(?m)^\s*(?:\|[ :|\-]*\||\|?[ :\-]+\|[ :|\-]+)[\t ]*$"#) { _ in " " }
        value = rewrite(value, pattern: #"(?m)^ *[-|]{3,} *$"#) { _ in " " }
        value = rewrite(value, pattern: #"(?<!\w)_+|_+(?!\w)"#) { _ in "" }
        value = rewrite(value, pattern: #"[*`~]"#) { _ in "" }

        var spoken = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            let code = scalar.value
            let separator = code == 0x7C || code == 0x20E3 || symbolRanges.contains { $0.contains(code) }
            spoken.append(separator ? " " : scalar)
        }
        value = rewrite(String(spoken), pattern: #"[ \t]{2,}"#) { _ in " " }
        let padding = CharacterSet(charactersIn: " \t")
        value = value.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: padding) }
            .joined(separator: "\n")
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let symbolRanges: [ClosedRange<UInt32>] = [
        0x200B...0x200F, 0x2190...0x21FF, 0x2300...0x23FF,
        0x2460...0x27BF, 0x2B00...0x2BFF, 0xFE00...0xFE0F,
        0x1F000...0x1FAFF, 0xE0000...0xE007F,
    ]

    private static func linkDescription(_ address: String) -> String {
        guard var host = URL(string: address)?.host, !host.isEmpty else { return "链接" }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host + " 的链接"
    }

    private static func rewrite(_ input: String, pattern: String, replacement: ([String]) -> String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return input }
        let buffer = input as NSString
        let matches = expression.matches(in: input, range: NSRange(location: 0, length: buffer.length))
        var output = "", cursor = 0
        for match in matches {
            output += buffer.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let captures = (0..<match.numberOfRanges).map { index in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : buffer.substring(with: range)
            }
            output += replacement(captures)
            cursor = NSMaxRange(match.range)
        }
        output += buffer.substring(from: cursor)
        return output
    }
}
