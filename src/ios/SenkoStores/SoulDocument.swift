import Foundation

/// The assistant identity fields kept in `SOUL.md` frontmatter.
struct SoulMetadata: Equatable {
    var name: String
    /// Legacy field: read and kept in memory, never written or shown.
    var emoji: String
    var style: String
    var lang: String
    /// An emoji, a `data:image/png;base64,…` URI, or empty for the default mark.
    var icon: String

    init(name: String = "Senko", emoji: String = "", style: String = "", lang: String = "auto", icon: String = "") {
        self.name = name
        self.emoji = emoji
        self.style = style
        self.lang = lang
        self.icon = icon
    }

    static let `default` = SoulMetadata()

    /// What to draw for a text icon: the icon, or the Senko mark when there is none.
    var displayIcon: String { icon.isEmpty ? "✨" : icon }
}

/// A whole `SOUL.md`: frontmatter fields and the personality body.
struct SoulFile: Equatable {
    var metadata: SoulMetadata
    var body: String
}

/// Whether a personality body fits the shared token budget.
enum SoulBodyLimitCheck: Equatable {
    case ok
    case overLimit(count: Int, cap: Int)

    var isOverLimit: Bool {
        if case .overLimit = self { return true }
        return false
    }
}

/// Reads and writes the `SOUL.md` format. The written bytes match Android's
/// `SoulStore.kt`, so either platform can read what the other wrote.
enum SoulMDParser {
    private static let fence = "---"

    static func parse(_ text: String) -> SoulFile {
        // Work on scalars: "\r\n" is a single Character, so a Character-level
        // trim would miss a CRLF-led file.
        let stripped = String(String.UnicodeScalarView(text.unicodeScalars.drop { $0 == "\r" || $0 == "\n" }))
        let fallback = SoulFile(metadata: .default, body: stripped)
        guard stripped.hasPrefix(fence) else { return fallback }
        let lines = stripped.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)) }
        guard lines.first.map(trim) == fence,
              let close = lines.indices.dropFirst().first(where: { trim(lines[$0]) == fence }) else { return fallback }

        var metadata = SoulMetadata.default
        for line in lines[1..<close] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = trim(String(line[..<colon])).lowercased()
            let value = unquoted(trim(String(line[line.index(after: colon)...])))
            switch key {
            case "name": if !value.isEmpty { metadata.name = value }
            case "emoji": metadata.emoji = value
            case "icon": metadata.icon = value
            case "style": metadata.style = value
            case "lang": if !value.isEmpty { metadata.lang = value }
            default: break
            }
        }
        let rest = lines[(close + 1)...].joined(separator: "\n")
        let body = String(String.UnicodeScalarView(rest.unicodeScalars.drop { $0 == "\r" || $0 == "\n" }))
        return SoulFile(metadata: metadata, body: body)
    }

    static func serialize(_ file: SoulFile) -> String {
        let m = file.metadata
        var out = "\(fence)\n"
        out += "name: \"\(escaped(m.name))\"\n"
        if !m.icon.isEmpty { out += "icon: \"\(escaped(m.icon))\"\n" }
        out += "style: \"\(escaped(m.style))\"\n"
        out += "lang: \"\(escaped(m.lang))\"\n"
        out += "\(fence)\n\n"
        out += file.body
        if !out.hasSuffix("\n") { out += "\n" }
        return out
    }

    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Drops one pair of surrounding double quotes. Escapes are left as they
    /// are, matching Android (see the session-stores spec, risk R6).
    private static func unquoted(_ s: String) -> String {
        guard s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") else { return s }
        return String(s.dropFirst().dropLast())
    }

    private static func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
