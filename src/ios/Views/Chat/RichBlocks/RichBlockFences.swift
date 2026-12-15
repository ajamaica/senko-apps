import Foundation

/// Rewrites rich-block fences a model wrote on one line (```` ```score {…}``` ````, which markdown reads as inline
/// code) or with the closing fence glued to the JSON into proper fenced blocks, only for registered fence
/// languages and only outside other fenced code. Idempotent. Contract: src/shared/blocks/README.md ("Fence repair").
enum RichBlockFences {
    /// Registered fence languages (lower case).
    static var registeredLanguages: Set<String> { Set(RichBlockRegistry.renderers.map { $0.language }) }

    static func repair(_ text: String, languages: Set<String> = registeredLanguages) -> String {
        guard text.contains("```") else { return text }
        var out: [String] = []
        var other: String?  // marker of an open fence of another language
        var rich = false  // inside an open registered fence
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let body = String(line.drop { $0 == " " || $0 == "\t" })
            let indent = String(line.prefix(line.count - body.count))
            if let open = other {
                let t = trimmedEnd(body)
                if t.count >= open.count, let c = open.first, t.allSatisfy({ $0 == c }) { other = nil }
                out.append(line)
                continue
            }
            if rich {
                let t = trimmedEnd(body)
                if t.hasPrefix("```") && t.allSatisfy({ $0 == "`" }) {
                    rich = false
                    out.append(line)
                } else if t.hasSuffix("```") {
                    out.append(indent + trimmedEnd(String(t.dropLast(3))))
                    out.append(indent + "```")
                    rich = false
                } else {
                    out.append(line)
                }
                continue
            }
            guard let marker = fenceMarker(body) else {
                out.append(line)
                continue
            }
            let info = String(body.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            let word = String(info.prefix { !$0.isWhitespace && $0 != "{" && $0 != "[" })
            guard marker.first == "`", languages.contains(word.lowercased()) else {
                // As in CommonMark, a backtick line whose info string has a backtick is text, not a fence.
                if !(marker.first == "`" && info.contains("`")) { other = marker }
                out.append(line)
                continue
            }
            let rest = String(info.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty {
                out.append(line)
                rich = true
            } else if rest.hasSuffix("```") && rest.count > 3 {
                out.append(indent + "```" + word)
                out.append(indent + trimmedEnd(String(rest.dropLast(3))))
                out.append(indent + "```")
            } else if rest.hasPrefix("{") || rest.hasPrefix("[") {
                out.append(indent + "```" + word)
                out.append(indent + rest)
                rich = true
            } else {
                out.append(line)
                rich = true
            }
        }
        return out.joined(separator: "\n")
    }

    /// A run of 3 or more backticks or tildes at the start of `s`, or nil.
    private static func fenceMarker(_ s: String) -> String? {
        guard let c = s.first, c == "`" || c == "~" else { return nil }
        let run = s.prefix { $0 == c }
        return run.count >= 3 ? String(run) : nil
    }

    private static func trimmedEnd(_ s: String) -> String {
        var t = Substring(s)
        while let last = t.last, last.isWhitespace { t = t.dropLast() }
        return String(t)
    }
}
