import Foundation
@testable import Senko

/// Independently reconstructed reference fixture for composer-menu regression tests.
enum LegacyComposerMenus {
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

    typealias Row = (id: String, icon: String, title: String, subtitle: String, isSkill: Bool, isMCP: Bool)

    private static func ordered(_ rows: [Row], usage: [String: Double]) -> [Row] {
        rows.sorted { left, right in
            let a = usage[left.id, default: 0], b = usage[right.id, default: 0]
            if a != b { return a > b }
            return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
        }
    }

    private static func skillSubtitle(_ skill: Skill) -> String {
        let text = skill.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let marker = (text.first == "|" || text.first == ">") && text.dropFirst().allSatisfy {
            $0.isNumber || $0 == "+" || $0 == "-"
        }
        return text.isEmpty || marker ? "Skill · v" + skill.version : text
    }

    static func rows(memoryEnabled: Bool, skills: [Skill], servers: [Server], filter rawFilter: String,
                     usage: [String: Double]) -> [Row] {
        var catalog: [Row] = [
            ("clear", "trash", "Clear", "Clear all messages in this session", false, false),
            ("compact", "arrow.down.right.and.arrow.up.left", "Compact", "Compress conversation history into summary", false, false),
            ("memory", "brain.head.profile", "Memory", "Writes " + (memoryEnabled ? "on" : "off") + " — tap to toggle", false, false),
            ("thinking", "lightbulb", "Thinking", "Toggle deep thinking mode on/off", false, false),
        ]
        let skillRows: [Row] = skills.map {
            ("skill:" + $0.id, "puzzlepiece.extension", $0.name, skillSubtitle($0), true, false)
        }
        let serverRows: [Row] = servers.map { server in
            let note = (server.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = note.isEmpty ? "MCP · " + (server.isSTDIO ? "STDIO" : "HTTP") : note
            return ("mcp:" + server.id, "wrench.and.screwdriver", server.id, detail, false, true)
        }
        let ranking = rawFilter.isEmpty ? usage : [:]
        catalog.append(contentsOf: ordered(skillRows, usage: ranking))
        catalog.append(contentsOf: ordered(serverRows, usage: ranking))
        guard !rawFilter.isEmpty else { return Array(catalog.prefix(100)) }
        let needle = rawFilter.lowercased()
        return catalog.filter { $0.title.lowercased().contains(needle) }
    }

    static func recording(_ id: String, at now: Double, in old: [String: Double]) -> [String: Double] {
        var updated = old
        updated[id] = now
        guard updated.count > 200 else { return updated }
        return Dictionary(uniqueKeysWithValues: updated.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) })
    }

    static func up(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return index }
        return index <= 0 ? count - 1 : index - 1
    }

    static func down(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return index }
        return index >= count - 1 ? 0 : index + 1
    }

    static func refiltered(_ index: Int, count: Int) -> Int {
        if count == 0 { return -1 }
        return index < 0 || index >= count ? 0 : index
    }
}
