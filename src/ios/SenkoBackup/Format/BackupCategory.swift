import Foundation

/// One user-selectable slice of a backup. The raw value is a manifest key and
/// part of the on-disk format, shared with Android: never rename a case's value.
enum BackupCategory: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case chats
    case sharedFiles = "shared_files"
    case skills
    case memory
    case providers
    case mcpServers = "mcp_servers"
    case voiceCorrections = "voice_corrections"
    case environmentVariables = "environment_variables"

    var id: String { rawValue }

    /// The order an export walks the categories in.
    static let exportOrder: [BackupCategory] = [
        .chats, .sharedFiles, .skills, .memory, .providers, .mcpServers, .environmentVariables, .voiceCorrections,
    ]

    /// The order a restore applies them in. Environment variables follow
    /// providers so their values are already back in the Keychain, and MCP
    /// comes after both.
    static let restoreOrder: [BackupCategory] = [
        .chats, .sharedFiles, .skills, .memory, .providers, .environmentVariables, .mcpServers, .voiceCorrections,
    ]

    /// What new exports write and the Backup tab offers. Voice corrections only
    /// restore, from packages that already carry them.
    static let backupable: [BackupCategory] = exportOrder.filter { $0 != .voiceCorrections }

    /// Categories whose content includes a file tree (and so a per-file cap).
    var carriesFiles: Bool {
        switch self {
        case .chats, .sharedFiles, .skills: return true
        default: return false
        }
    }

    /// The first component of this category's logical paths in `files.index.jsonl`.
    var filePrefix: String? {
        switch self {
        case .chats: return "chats"
        case .sharedFiles: return "shared"
        case .skills: return "skills"
        default: return nil
        }
    }

    /// Parses a manifest key; nil for a category from a newer build.
    static func fromKey(_ key: String) -> BackupCategory? { BackupCategory(rawValue: key) }
}
