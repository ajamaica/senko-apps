import Foundation

/// The established plain-text projection used by search and background summaries.
/// This deliberately preserves the observed lightweight Markdown conventions.
enum MarkdownStripper {
    private static func expression(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
    }

    private static let fences = expression(#"```.*?```"#)
    private static let images = expression(#"!\[([^\]]*)\]\([^)]*\)"#)
    private static let links = expression(#"!?\[([^\]]*)\]\(([^)]*)\)"#)
    private static let autolinks = expression(#"<(https?://[^>\s]+)>"#)
    private static let inline: [NSRegularExpression] = [
        expression(#"\*\*(.+?)\*\*"#), expression(#"__(.+?)__"#),
        expression(#"\*([^*]+)\*"#), expression(#"(?<!\w)_([^_]+)_(?!\w)"#),
        expression(#"~~(.+?)~~"#), expression(#"`([^`]*)`"#),
    ]
    private static let leaders: [NSRegularExpression] = [
        expression(#"^#{1,6}\s+"#), expression(#"^>\s*"#),
        expression(#"^[-*+]\s+"#), expression(#"^\d+[.):]\s+"#),
    ]
    private static let remnants = expression(#"[*_~`]{2,}"#)
    private static let repeatedSpaces = expression(#" {2,}"#)

    static func plainText(_ markdown: String) -> String {
        var text = replace(markdown, using: fences, with: " ")
        text = replace(text, using: images, with: "$1")
        let original = text as NSString
        let linked = NSMutableString(string: text)
        for match in links.matches(in: text, range: NSRange(location: 0, length: original.length)).reversed() {
            let label = original.substring(with: match.range(at: 1))
            let destination = original.substring(with: match.range(at: 2))
            let fallback = destination.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            linked.replaceCharacters(in: match.range, with: label.isEmpty ? fallback : label)
        }
        text = replace(linked as String, using: autolinks, with: "$1")
        for rule in inline { text = replace(text, using: rule, with: "$1") }

        var lines: [String] = []
        for raw in text.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.allSatisfy({ "-=*_ ".contains($0) }) { continue }
            if line.hasPrefix("|") || (line.contains("|") && line.hasSuffix("|")) { continue }
            if line.contains("|"), line.allSatisfy({ "-:|".contains($0) || $0.isWhitespace }) { continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { continue }
            for rule in leaders { line = replace(line, using: rule, with: "") }
            line = replace(line, using: remnants, with: "").trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { lines.append(line) }
        }
        return replace(lines.joined(separator: " "), using: repeatedSpaces, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replace(_ text: String, using regex: NSRegularExpression, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: template)
    }
}
