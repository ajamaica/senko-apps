import Foundation

/// Where an installed skill came from. Persisted in `skills.import_source`.
enum SkillImportSource: Equatable, Hashable {
    /// Imported from a GitHub link; the link is kept verbatim.
    case url(String)
    /// Pasted, picked from Files, or unpacked from an archive.
    case file
    /// Shipped inside the app.
    case bundled
    /// Written into the skills folder by the agent or the shell, then found on disk.
    case session

    private static let urlPrefix = "url:"

    var dbValue: String {
        switch self {
        case .url(let link): return Self.urlPrefix + link
        case .file: return "file"
        case .bundled: return "bundled"
        case .session: return "session"
        }
    }

    /// Unknown stored values read as `.file`.
    static func fromDB(_ value: String) -> SkillImportSource {
        if value.hasPrefix(urlPrefix) { return .url(String(value.dropFirst(urlPrefix.count))) }
        switch value {
        case "bundled": return .bundled
        case "session": return .session
        default: return .file
        }
    }
}

/// One installed skill as the UI and the prompt see it: the registry row plus
/// the body of its `SKILL.md`.
struct Skill: Identifiable, Equatable {
    let id: String
    var name: String
    var description: String
    var version: String
    var importSource: SkillImportSource
    var isEnabled: Bool
    var installedAt: Date
    var updatedAt: Date
    var body: String
    /// Local usage weight; never synced.
    var useCount: Double

    init(id: String, name: String, description: String, version: String,
         importSource: SkillImportSource = .file, isEnabled: Bool = true,
         installedAt: Date = Date(), updatedAt: Date = Date(), body: String = "", useCount: Double = 0) {
        self.id = id
        self.name = name
        self.description = description
        self.version = version
        self.importSource = importSource
        self.isEnabled = isEnabled
        self.installedAt = installedAt
        self.updatedAt = updatedAt
        self.body = body
        self.useCount = useCount
    }

    /// The GitHub link a URL import came from.
    var sourceURL: String? {
        if case .url(let link) = importSource { return link }
        return nil
    }
}

/// The metadata Senko reads from a `SKILL.md`.
struct SkillDocument: Equatable {
    var name: String
    var description: String
    var version: String
    var body: String
    /// Whether the frontmatter declared a version (as opposed to the default).
    var declaresVersion: Bool = false

    /// The parse found nothing usable: no name and no description.
    var isUnusable: Bool { name == SkillDocument.defaultName && description.isEmpty }

    static let defaultName = "Untitled Skill"
    static let defaultVersion = "1.0.0"

    private static let recognisedKeys: Set<String> = ["name", "description", "version"]

    /// Reads frontmatter (fenced, or a fence-less leading block) and the body.
    static func parse(_ text: String) -> SkillDocument {
        var result = SkillDocument(name: defaultName, description: "", version: defaultVersion, body: text)
        let lines = text.components(separatedBy: "\n")
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let header: ArraySlice<String>
        let closing: Int
        if trimmedText.hasPrefix("---") {
            guard let open = lines.firstIndex(where: { !trimmed($0).isEmpty }),
                  let close = lines[(open + 1)...].firstIndex(where: { trimmed($0) == "---" }) else {
                return result
            }
            header = lines[(open + 1)..<close]
            closing = close
        } else {
            guard let close = lines.firstIndex(where: { trimmed($0) == "---" }),
                  isFenceLessHeader(lines[..<close]) else {
                return result
            }
            header = lines[..<close]
            closing = close
        }

        for (key, value) in pairs(in: Array(header)) where recognisedKeys.contains(key) {
            switch key {
            case "name": if !value.isEmpty { result.name = value }
            case "description": result.description = value
            default:
                if !value.isEmpty {
                    result.version = value
                    result.declaresVersion = true
                }
            }
        }
        result.body = lines[(closing + 1)...].joined(separator: "\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        return result
    }

    private static func trimmed(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func startsIndented(_ line: String) -> Bool {
        line.first.map { $0 == " " || $0 == "\t" } ?? false
    }

    /// The key of a top-level `key:` line, lowercased, or nil.
    private static func keyOf(_ line: String) -> String? {
        guard !startsIndented(line), let colon = line.firstIndex(of: ":") else { return nil }
        let key = line[..<colon]
        guard !key.isEmpty, key.unicodeScalars.allSatisfy({
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }) else { return nil }
        return key.lowercased()
    }

    private static func isFenceLessHeader(_ lines: ArraySlice<String>) -> Bool {
        var sawRecognisedKey = false
        for line in lines where !trimmed(line).isEmpty {
            if startsIndented(line) { continue }
            guard let key = keyOf(line) else { return false }
            if recognisedKeys.contains(key) { sawRecognisedKey = true }
        }
        return sawRecognisedKey
    }

    /// Key/value pairs in order, with `|` and `>` block scalars folded in.
    private static func pairs(in lines: [String]) -> [(String, String)] {
        var out: [(String, String)] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard !startsIndented(line), let colon = line.firstIndex(of: ":") else { continue }
            let key = trimmed(String(line[..<colon])).lowercased()
            var value = trimmed(String(line[line.index(after: colon)...]))
            if let style = value.first, style == "|" || style == ">",
               value.dropFirst().allSatisfy({ $0 == "-" || $0 == "+" || $0.isASCII && $0.isNumber }) {
                var block: [String] = []
                while index < lines.count, trimmed(lines[index]).isEmpty || startsIndented(lines[index]) {
                    block.append(lines[index].trimmingCharacters(in: CharacterSet(charactersIn: " \r")))
                    index += 1
                }
                value = block.joined(separator: style == ">" ? " " : "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            out.append((key, value))
        }
        return out
    }

    /// The id a name maps to: lowercase, split on anything that is not a
    /// letter, digit or hyphen, rejoined with hyphens.
    static func slug(_ name: String) -> String {
        var pieces: [String] = []
        var current = ""
        for character in name.lowercased() {
            let keep = character == "-" || character.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
            if keep {
                current.append(character)
            } else if !current.isEmpty {
                pieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces.joined(separator: "-")
    }

    /// A readable name from a skill link, used when the document has none:
    /// the path without `SKILL.md`, and without GitHub's `blob|tree/<branch>`.
    static func name(fromURL link: String) -> String {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)) else { return "" }
        var parts = url.path.split(separator: "/").map(String.init)
        if parts.last?.lowercased() == "skill.md" { parts.removeLast() }
        if url.host?.lowercased() == "github.com", parts.count >= 4, parts[2] == "blob" || parts[2] == "tree" {
            parts.removeSubrange(2...3)
        }
        return parts.joined(separator: "/")
    }
}
