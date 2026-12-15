import Foundation

// Public storage declarations and wire values follow the frozen record contract.
// See docs/cleanroom/ios/chat-records-independent.md for provenance and behavior.
struct SyncDevice: Identifiable {
    let id: String
    var deviceName: String
    var zoneName: String
    var lastSeen: Date
    var osVersion: String
    var uploadTypes: [String]
}

struct ChatSession: Identifiable, Codable, Hashable {
    let id: String
    var title: String?
    var category: String?
    let modelId: String
    let createdAt: Date
    var updatedAt: Date
    var lastMessage: String?
    var source: String?
    var lastSyncedAt: Date?
    var remoteDeviceId: String?
    var remoteDeviceName: String?
    var pinnedAt: Date?
    var folderId: String?
    var documentRef: DocumentRef?

    var isRemote: Bool { remoteDeviceId != nil }
    var isPinned: Bool { pinnedAt != nil }
    var isFiled: Bool { folderId != nil }
}

/// Values of `ChatSession.source` that this app and the Android app write.
enum SessionSource {
    static let nudge = "nudge"
    static let automation = "automation"
    /// Written by the Android app for scheduled runs.
    static let scheduled = "scheduled"

    /// True for sessions Senko started on its own rather than at the person's request.
    static func isProactive(_ source: String?) -> Bool {
        source == nudge || source == automation || source == scheduled
    }
}

extension ChatSession {
    var isProactive: Bool { SessionSource.isProactive(source) }
}

extension ChatSession {
    // A single value defines both equality and hashing. Preview text and original
    // model/creation metadata are deliberately outside the observed identity.
    private struct Comparison: Hashable {
        let id: String
        let title: String?
        let category: String?
        let updated: Date
        let source: String?
        let synced: Date?
        let device: String?
        let deviceName: String?
        let pinned: Date?
        let folder: String?
        let document: DocumentRef?
    }

    private var comparison: Comparison {
        Comparison(id: id, title: title, category: category, updated: updatedAt,
                   source: source, synced: lastSyncedAt, device: remoteDeviceId,
                   deviceName: remoteDeviceName, pinned: pinnedAt, folder: folderId,
                   document: documentRef)
    }

    static func == (lhs: ChatSession, rhs: ChatSession) -> Bool {
        lhs.comparison == rhs.comparison
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(comparison)
    }
}

struct ChatFolder: Identifiable, Codable, Hashable {
    let id: String
    var name: String
    var icon: String?
    var color: String?
    var origin: String
    var sortIndex: Int
    var pinnedAt: Date?
    var desc: String?
    let createdAt: Date
    var updatedAt: Date

    var isPinned: Bool { pinnedAt != nil }

    init(
        id: String = UUID().uuidString,
        name: String,
        icon: String? = nil,
        color: String? = nil,
        origin: String = "manual",
        sortIndex: Int = 0,
        pinnedAt: Date? = nil,
        desc: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.origin = origin
        self.sortIndex = sortIndex
        self.pinnedAt = pinnedAt
        self.desc = desc
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

enum MessageRole: String, Codable {
    case user
    case assistant
}

struct MediaRef: Codable, Hashable {
    let id: String
    let relativePath: String
    let mimeType: String
    let originalFileName: String?
    let linuxPath: String?

    init(id: String, relativePath: String, mimeType: String, originalFileName: String?, linuxPath: String? = nil) {
        self.id = id
        self.relativePath = relativePath
        self.mimeType = mimeType
        self.originalFileName = originalFileName
        self.linuxPath = linuxPath
    }
}

struct ToolUse: Codable, Hashable {
    let toolUseId: String
    let name: String
    let input: String
    let description: String?
    let thoughtSignature: String?
}

struct ToolSnapshot: Codable, Hashable {
    enum SnapshotType: String, Codable, Hashable {
        case text
        case image
    }
    let type: SnapshotType
    let text: String?
    let mediaRef: MediaRef?
    let duration: TimeInterval?
}

struct ToolResult: Codable, Hashable {
    let toolUseId: String
    let output: String
    let success: Bool
    let mediaRef: MediaRef?
    let snapshot: ToolSnapshot?
    let pageURL: String?
    let status: String?

    static func truncateURL(_ url: String, maxLength: Int = 512) -> String {
        let budget = max(0, maxLength)
        if url.count <= budget { return url }
        let omission = "…[truncated]…"
        if budget < omission.count { return String(url.prefix(budget)) }
        let side = (budget - omission.count) / 2
        return [String(url.prefix(side)), omission, String(url.suffix(side))].joined()
    }
}

enum ContentPart: Hashable {
    case text(String)
    case mediaRef(MediaRef)
    case toolUse(ToolUse)
    case toolResult(ToolResult)
}

extension ContentPart {
    enum Kind: String, Codable {
        case text
        case mediaRef
        case toolUse
        case toolResult
    }

    var kind: Kind {
        switch self {
        case .text: return .text
        case .mediaRef: return .mediaRef
        case .toolUse: return .toolUse
        case .toolResult: return .toolResult
        }
    }
}

extension ContentPart: Codable {
    private enum WireField: String, CodingKey { case type, value }

    init(from decoder: Decoder) throws {
        let object = try decoder.container(keyedBy: WireField.self)
        switch try object.decode(Kind.self, forKey: .type) {
        case .text: self = .text(try object.decode(String.self, forKey: .value))
        case .mediaRef: self = .mediaRef(try object.decode(MediaRef.self, forKey: .value))
        case .toolUse: self = .toolUse(try object.decode(ToolUse.self, forKey: .value))
        case .toolResult: self = .toolResult(try object.decode(ToolResult.self, forKey: .value))
        }
    }

    func encode(to encoder: Encoder) throws {
        var object = encoder.container(keyedBy: WireField.self)
        try object.encode(kind, forKey: .type)
        switch self {
        case .text(let payload): try object.encode(payload, forKey: .value)
        case .mediaRef(let payload): try object.encode(payload, forKey: .value)
        case .toolUse(let payload): try object.encode(payload, forKey: .value)
        case .toolResult(let payload): try object.encode(payload, forKey: .value)
        }
    }
}

extension Array where Element == ContentPart {
    var consistsOnlyOfToolResults: Bool {
        !isEmpty && allSatisfy { $0.kind == .toolResult }
    }

    var containsToolUse: Bool { contains { $0.kind == .toolUse } }
}

struct CompactMarker: Identifiable, Codable {
    let id: String
    let sessionId: String
    let summary: String
    let firstKeptSortOrder: Int
    let compactedCount: Int
    let createdAt: Date
    let uiBoundarySortOrder: Int?
    let boundaryMessageId: String?
    let firstKeptMessageId: String?
    let lastCompactedMessageId: String?
    var version: Int = 1
}

struct StoredTokenUsage: Codable, Hashable {
    var inputTokens: Int
    var outputTokens: Int
    var cacheCreationTokens: Int
    var cacheReadTokens: Int
    var latestContextTokens: Int?
}

struct RawMessage: Identifiable, Codable, Hashable {
    let id: String
    let sessionId: String
    let role: MessageRole
    let parts: [ContentPart]
    let createdAt: Date
    var tokenUsage: StoredTokenUsage?
    var reasoningContent: String?
    var streamInterruptCount: Int = 0
    var sortOrder: Int = 0
    var errorInfo: String? = nil
    var modelId: String? = nil
    var modelDisplayName: String? = nil
    var providerType: String? = nil
    var providerInstanceId: String? = nil
}

extension RawMessage {
    var isToolResultOnly: Bool { role == .user && parts.consistsOnlyOfToolResults }

    static func isInterruptedTail(role: MessageRole, parts: [ContentPart]) -> Bool {
        switch role {
        case .assistant:
            return parts.containsToolUse
        case .user:
            if parts.consistsOnlyOfToolResults { return true }
            guard parts.count == 1, case .text(let message) = parts[0] else { return false }
            return message.contains("The user stopped the previous response")
        }
    }
}

extension RawMessage {
    // Public compatibility values: existing stored transcripts use both forms.
    static let internalBridgeText = "(Interrupted mid-task by a new user message. Decide based on the new message and overall context whether the prior task should continue — do not forget or abandon it unless the user explicitly says to stop, or the new message makes clear it is no longer needed.)"
    static let internalBridgeTexts: [String] = [
        internalBridgeText,
        "(Interrupted mid-task to handle your new message. Will return to the prior task after.)"
    ]

    static func isInternalBridgeText(_ text: String) -> Bool {
        internalBridgeTexts.contains(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var isInternalBridge: Bool {
        guard role == .assistant, parts.count == 1 else { return false }
        if case .text(let message) = parts[0] { return Self.isInternalBridgeText(message) }
        return false
    }
}
