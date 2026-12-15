import Foundation

/// A row in the composer's `/` menu: a built-in command, an installed skill
/// or a configured MCP server. Skill and MCP rows only fill the composer with
/// "/<title> " — the model reads the skill or calls the server after sending.
struct SlashCommand: Identifiable {
    let id: String
    let icon: String
    let title: String
    let subtitle: String
    let isSkill: Bool
    let isMCP: Bool

    init(id: String, icon: String, title: String, subtitle: String, isSkill: Bool = false, isMCP: Bool = false) {
        self.id = id
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.isSkill = isSkill
        self.isMCP = isMCP
    }
}

/// Which commands the `/` menu lists, in which order.
enum SlashCatalog {
    static let builtins: [SlashCommand] = [
        SlashCommand(id: "clear", icon: "trash", title: "Clear", subtitle: "Clear all messages in this session"),
        SlashCommand(id: "compact", icon: "arrow.down.right.and.arrow.up.left", title: "Compact",
                     subtitle: "Compress conversation history into summary"),
        SlashCommand(id: "memory", icon: "brain.head.profile", title: "Memory",
                     subtitle: "Toggle memory writes on/off (reads unaffected)"),
        SlashCommand(id: "thinking", icon: "lightbulb", title: "Thinking", subtitle: "Toggle deep thinking mode on/off"),
    ]

    /// With no filter the menu shows at most this many rows.
    static let unfilteredLimit = 100

    struct Skill {
        let id: String
        let name: String
        let description: String
        let version: String
    }

    struct Server {
        let id: String
        let note: String?
        let isSTDIO: Bool
    }

    /// The built-in command a typed line runs ("/memory", any case, surrounding
    /// whitespace ignored). Skills and servers never run from a typed line.
    static func builtin(typed line: String) -> SlashCommand? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let name = trimmed.dropFirst().lowercased()
        return builtins.first { $0.title.lowercased() == name }
    }

    /// The rows for `filter` (the text typed after "/").
    ///
    /// Unfiltered: built-ins in their fixed order, then skills, then servers,
    /// each of those two groups most recently used first (never used: by name).
    /// Filtered: every row whose title contains the filter, ignoring case, in
    /// catalogue order (built-ins, skills by name, servers by id).
    static func rows(filter: String, memoryEnabled: Bool, skills: [Skill], servers: [Server],
                     usage: [String: Double]) -> [SlashCommand] {
        let commands = builtins.map { $0.id == "memory" ? memoryRow(enabled: memoryEnabled, base: $0) : $0 }
        let skillRows = skills.sorted { byName($0.name, $1.name) }.map(row(for:))
        let serverRows = servers.sorted { byName($0.id, $1.id) }.map(row(for:))
        let needle = filter.lowercased()
        guard needle.isEmpty else {
            return (commands + skillRows + serverRows).filter { $0.title.lowercased().contains(needle) }
        }
        let recentFirst = { (rows: [SlashCommand]) in
            rows.sorted { a, b in
                let used = (usage[a.id] ?? 0, usage[b.id] ?? 0)
                return used.0 != used.1 ? used.0 > used.1 : byName(a.title, b.title)
            }
        }
        return Array((commands + recentFirst(skillRows) + recentFirst(serverRows)).prefix(unfilteredLimit))
    }

    /// A skill description, minus a leftover YAML block-scalar marker (`>-`,
    /// `|+`, `>2`, a bare `|`…) that older skill imports stored as the text.
    static func skillSubtitle(description: String, version: String) -> String {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let isMarker = text.first.map { "|>".contains($0) } == true
            && text.dropFirst().allSatisfy { $0 == "-" || $0 == "+" || $0.isNumber }
        return text.isEmpty || isMarker ? "Skill · v\(version)" : text
    }

    static func serverSubtitle(note: String?, isSTDIO: Bool) -> String {
        let text = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "MCP · \(isSTDIO ? "STDIO" : "HTTP")" : text
    }

    private static func memoryRow(enabled: Bool, base: SlashCommand) -> SlashCommand {
        SlashCommand(id: base.id, icon: base.icon, title: base.title,
                     subtitle: "Writes \(enabled ? "on" : "off") — tap to toggle")
    }

    private static func row(for skill: Skill) -> SlashCommand {
        SlashCommand(id: "skill:\(skill.id)", icon: "puzzlepiece.extension", title: skill.name,
                     subtitle: skillSubtitle(description: skill.description, version: skill.version), isSkill: true)
    }

    private static func row(for server: Server) -> SlashCommand {
        SlashCommand(id: "mcp:\(server.id)", icon: "wrench.and.screwdriver", title: server.id,
                     subtitle: serverSubtitle(note: server.note, isSTDIO: server.isSTDIO), isMCP: true)
    }

    private static func byName(_ a: String, _ b: String) -> Bool {
        a.localizedCaseInsensitiveCompare(b) == .orderedAscending
    }
}

/// When each `/` row was last picked (`[row id: Unix seconds]`), kept in
/// UserDefaults under "chat.slashUsage" and trimmed to the newest 200.
enum SlashUsage {
    static let defaultsKey = "chat.slashUsage"
    static let limit = 200

    static func load(from defaults: UserDefaults = .standard) -> [String: Double] {
        (defaults.dictionary(forKey: defaultsKey) as? [String: Double]) ?? [:]
    }

    static func record(_ id: String, at time: Double, in defaults: UserDefaults = .standard) {
        defaults.set(updated(load(from: defaults), picking: id, at: time), forKey: defaultsKey)
    }

    static func updated(_ usage: [String: Double], picking id: String, at time: Double) -> [String: Double] {
        var next = usage
        next[id] = time
        guard next.count > limit else { return next }
        return Dictionary(uniqueKeysWithValues: next.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) })
    }
}

/// Whether the composer text opens the `/` menu, and with which filter: a
/// single line under 30 characters that starts with "/".
enum SlashTrigger {
    static func filter(for text: String) -> String? {
        guard text.hasPrefix("/"), !text.contains("\n"), text.count < 30 else { return nil }
        return String(text.dropFirst())
    }
}

/// The highlighted row in a composer menu. Up and Down wrap around; an empty
/// list leaves the highlight where it is.
enum MenuCursor {
    static func up(from index: Int, count: Int) -> Int {
        guard count > 0 else { return index }
        return index > 0 ? index - 1 : count - 1
    }

    static func down(from index: Int, count: Int) -> Int {
        guard count > 0 else { return index }
        return index < count - 1 ? index + 1 : 0
    }

    /// The row Return commits: the highlight when it is on a row, else the first.
    static func committed(_ index: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        return (0..<count).contains(index) ? index : 0
    }

    /// After the rows change under an open menu: keep a valid highlight, else
    /// the top row, or none when the list is empty.
    static func kept(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return -1 }
        return (0..<count).contains(index) ? index : 0
    }
}

/// An `@` file mention being typed: the `@`'s UTF-16 offset and the text
/// between it and the caret. Offsets are UTF-16 because the text view
/// reports its caret that way.
struct MentionToken: Equatable {
    let anchor: Int
    let filter: String

    /// The mention the caret sits in, if any. The `@` must start the text or
    /// follow whitespace (so "name@host" is not a mention), and no whitespace
    /// may lie between it and the caret. A caret outside the text is clamped.
    static func at(caret: Int, in text: String) -> MentionToken? {
        // Walks back from the caret only, so long drafts cost no more per keystroke.
        let units = text.utf16
        let end = units.index(units.startIndex, offsetBy: min(max(caret, 0), units.count))
        var cursor = end
        while cursor > units.startIndex {
            let at = units.index(before: cursor)
            if isSpace(units[at]) { return nil }
            if units[at] == atSign {
                guard at == units.startIndex || isSpace(units[units.index(before: at)]) else { return nil }
                let typed = Array(units[units.index(after: at)..<end])
                return MentionToken(anchor: units.distance(from: units.startIndex, to: at),
                                    filter: String(utf16CodeUnits: typed, count: typed.count))
            }
            cursor = at
        }
        return nil
    }

    /// `text` with the mention starting at `anchor` (up to the next whitespace
    /// or the end) replaced by "@<path> ", and the caret placed after that space.
    static func inserting(path: String, at anchor: Int, in text: String) -> (text: String, caret: Int) {
        let units = Array(text.utf16)
        let start = min(anchor, units.count)
        let end = units[start...].dropFirst().firstIndex(where: isSpace) ?? units.count
        let insert = Array("@\(path) ".utf16)
        let joined = Array(units[..<start]) + insert + Array(units[end...])
        return (String(utf16CodeUnits: joined, count: joined.count), start + insert.count)
    }

    private static let atSign = UInt16(UInt8(ascii: "@"))

    private static func isSpace(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }
}
