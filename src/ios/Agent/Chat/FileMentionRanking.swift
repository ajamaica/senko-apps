import Foundation

// Behavior was frozen through public native observations before replacement.
// See docs/cleanroom/ios/file-mention-ranking-independent.md.
struct FileMentionEntry: Identifiable, Equatable, Hashable {
    enum Scope: Int, Comparable {
        case skills
        case attachments
        case mount
        case shared
        case workspace
        case memory

        static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }

        var displayLabel: String {
            switch self {
            case .skills: return "skills"
            case .attachments: return "attachments"
            case .mount: return "mount"
            case .shared: return "shared"
            case .workspace: return "workspace"
            case .memory: return "memory"
            }
        }

        var rankBoost: Int { (6 - rawValue) * 100 }
    }

    let linuxPath: String
    let scope: Scope
    let mountName: String?
    let modifiedAt: Date
    let isDirectory: Bool

    var id: String { linuxPath }
    var basename: String { (linuxPath as NSString).lastPathComponent }
    var displayPath: String {
        let home = "/var/senko/"
        return linuxPath.hasPrefix(home) ? String(linuxPath.dropFirst(home.count)) : linuxPath
    }
}

enum FileMentionRanking {
    static func isScopeRoot(_ entry: FileMentionEntry) -> Bool {
        guard entry.isDirectory else { return false }
        for prefix in ["/var/senko/skills/", "/var/senko/mounts/", "/var/senko/shared/"] {
            if entry.linuxPath.hasPrefix(prefix) {
                let leaf = entry.linuxPath.dropFirst(prefix.count)
                return !leaf.isEmpty && !leaf.contains("/")
            }
        }
        return false
    }

    static func rank(_ entries: [FileMentionEntry], query: String, limit: Int, now: Date) -> [FileMentionEntry] {
        guard limit > 0 else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if needle.isEmpty { return Array(entries.prefix(limit)) }

        let candidates = entries.enumerated().compactMap { position, entry -> Candidate? in
            let match = relevance(entry, needle: needle)
            guard match > 0 else { return nil }
            let age = max(0, now.timeIntervalSince(entry.modifiedAt))
            let remaining = max(0, 1 - age / (56 * 86_400))
            let bonus = entry.scope.rankBoost + (isScopeRoot(entry) ? 50 : 0) + Int(80 * remaining)
            return Candidate(entry: entry, position: position, match: match,
                             bonus: bonus, pathLength: entry.linuxPath.count)
        }
        return candidates.sorted(by: precedes).prefix(limit).map(\.entry)
    }

    private struct Candidate {
        let entry: FileMentionEntry
        let position: Int
        let match: Int
        let bonus: Int
        let pathLength: Int
    }

    private static func precedes(_ first: Candidate, _ second: Candidate) -> Bool {
        if first.match != second.match { return first.match > second.match }
        if first.bonus != second.bonus { return first.bonus > second.bonus }
        if first.entry.modifiedAt != second.entry.modifiedAt {
            return first.entry.modifiedAt > second.entry.modifiedAt
        }
        if first.pathLength != second.pathLength { return first.pathLength < second.pathLength }
        return first.position < second.position
    }

    private static func relevance(_ entry: FileMentionEntry, needle: String) -> Int {
        let name = entry.basename.lowercased()
        if name == needle { return 6 }
        if (name as NSString).deletingPathExtension == needle { return 5 }
        if name.hasPrefix(needle) { return 4 }
        if [" ", "-", "_", "."].contains(where: { name.contains($0 + needle) }) { return 3 }
        if name.contains(needle) { return 2 }
        return entry.linuxPath.lowercased().contains(needle) ? 1 : 0
    }
}
