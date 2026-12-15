import Foundation

/// Type tags of the `{"t","v","d"}` envelopes in `data/*.jsonl`. Wire values.
enum BackupRecordType: String, Sendable {
    case session = "SessionV2"
    case message = "MessageV2"
    case compactMarker = "CompactMarkerV2"
    case folder = "FolderV2"
    case skill = "SkillV2"
    case thinkingRule = "ThinkingRuleV1"
    case voiceConfusion = "VoiceConfusion"
    case voiceVocabulary = "VoiceVocabulary"
}

/// One JSONL line: `t` names the record type, `v` its version, `d` the payload.
struct BackupEnvelope<Payload: Encodable>: Encodable {
    let t: String
    let v: Int
    let d: Payload
}

/// A line as read back, with the payload left undecoded until `t` says what it is.
struct BackupRawEnvelope: Decodable {
    let t: String?
    let v: Int?
    let d: BackupJSONValue?

    /// Decodes the payload as `T` with the package date rules.
    func payload<T: Decodable>(_ type: T.Type) throws -> T {
        guard let d else { throw BackupError.unreadablePackage("record without payload") }
        let data = try JSONEncoder().encode(d)
        return try BackupJSON.decode(type, from: data)
    }
}

// MARK: - Chats

/// `SessionV2`. iOS nests the session under `session` with the two extras beside
/// it; Android writes everything flat. The reader accepts both.
struct BackupSessionRecord: Codable {
    var session: ChatSession
    var memoryEnabled: Bool
    var modelBinding: String?

    init(session: ChatSession, memoryEnabled: Bool, modelBinding: String?) {
        self.session = session
        self.memoryEnabled = memoryEnabled
        self.modelBinding = modelBinding
    }

    private enum CodingKeys: String, CodingKey { case session, memoryEnabled, modelBinding }

    /// `documentRef` as the JSON text other writers use, or as a nested object.
    private static func documentRef(_ fields: KeyedDecodingContainer<BackupAnyKey>) -> DocumentRef? {
        if let text = fields.lenient(String.self, "documentRef") { return DocumentRef(json: text) }
        return fields.lenient(DocumentRef.self, "documentRef")
    }

    init(from decoder: Decoder) throws {
        let outer = try decoder.container(keyedBy: BackupAnyKey.self)
        let fields: KeyedDecodingContainer<BackupAnyKey>
        if outer.contains(BackupAnyKey("session")),
           let nested = try? outer.nestedContainer(keyedBy: BackupAnyKey.self, forKey: BackupAnyKey("session")) {
            fields = nested
        } else {
            fields = outer
        }
        guard let id = fields.lenient(String.self, "id"), !id.isEmpty else {
            throw BackupError.unreadablePackage("session without id")
        }
        let updatedAt = fields.lenientDate("updatedAt") ?? Date(timeIntervalSince1970: 0)
        session = ChatSession(
            id: id,
            title: fields.lenient(String.self, "title"),
            category: fields.lenient(String.self, "category"),
            modelId: fields.lenient(String.self, "modelId") ?? "",
            createdAt: fields.lenientDate("createdAt") ?? updatedAt,
            updatedAt: updatedAt,
            lastMessage: fields.lenient(String.self, "lastMessage"),
            source: fields.lenient(String.self, "source"),
            lastSyncedAt: nil,
            remoteDeviceId: nil,
            remoteDeviceName: nil,
            pinnedAt: fields.lenientDate("pinnedAt"),
            folderId: fields.lenient(String.self, "folderId"),
            documentRef: Self.documentRef(fields))
        memoryEnabled = outer.lenient(Bool.self, "memoryEnabled") ?? fields.lenient(Bool.self, "memoryEnabled") ?? true
        modelBinding = outer.lenient(String.self, "modelBinding") ?? fields.lenient(String.self, "modelBinding")
    }
}

/// `MessageV2`: the stored message minus its device-local error field. Parts
/// are carried as raw JSON so kinds this build doesn't model survive.
struct BackupMessageRecord: Codable {
    var id: String
    var sessionId: String
    var role: String
    var parts: BackupJSONValue
    var createdAt: Date
    var tokenUsage: StoredTokenUsage?
    var reasoningContent: String?
    var streamInterruptCount: Int
    var sortOrder: Int
    var modelId: String?
    var modelDisplayName: String?
    var providerType: String?
    var providerInstanceId: String?

    init(_ message: RawMessage) throws {
        id = message.id
        sessionId = message.sessionId
        role = message.role.rawValue
        parts = try JSONDecoder().decode(BackupJSONValue.self, from: JSONEncoder().encode(message.parts))
        createdAt = message.createdAt
        tokenUsage = message.tokenUsage
        reasoningContent = message.reasoningContent
        streamInterruptCount = message.streamInterruptCount
        sortOrder = message.sortOrder
        modelId = message.modelId
        modelDisplayName = message.modelDisplayName
        providerType = message.providerType
        providerInstanceId = message.providerInstanceId
    }

    private enum CodingKeys: String, CodingKey {
        case id, sessionId, role, parts, createdAt, tokenUsage, reasoningContent, streamInterruptCount, sortOrder
        case modelId, modelDisplayName, providerType, providerInstanceId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BackupAnyKey.self)
        guard let id = c.lenient(String.self, "id"), let sessionId = c.lenient(String.self, "sessionId") else {
            throw BackupError.unreadablePackage("message without id")
        }
        self.id = id
        self.sessionId = sessionId
        role = c.lenient(String.self, "role") ?? "user"
        parts = c.lenient(BackupJSONValue.self, "parts") ?? .array([])
        createdAt = c.lenientDate("createdAt") ?? Date(timeIntervalSince1970: 0)
        tokenUsage = c.lenient(StoredTokenUsage.self, "tokenUsage")
        reasoningContent = c.lenient(String.self, "reasoningContent")
        streamInterruptCount = c.lenientInt64("streamInterruptCount").map(Int.init) ?? 0
        sortOrder = c.lenientInt64("sortOrder").map(Int.init) ?? 0
        modelId = c.lenient(String.self, "modelId")
        modelDisplayName = c.lenient(String.self, "modelDisplayName")
        providerType = c.lenient(String.self, "providerType")
        providerInstanceId = c.lenient(String.self, "providerInstanceId")
    }
}

/// `CompactMarkerV2`, read leniently so markers from before newer fields decode.
enum BackupCompactMarkerCoding {
    static func decode(_ envelope: BackupRawEnvelope) throws -> CompactMarker {
        guard let d = envelope.d else { throw BackupError.unreadablePackage("marker without payload") }
        let fields = try BackupJSON.decode(LenientMarker.self, from: JSONEncoder().encode(d))
        return fields.marker
    }

    private struct LenientMarker: Decodable {
        let marker: CompactMarker

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            guard let id = c.lenient(String.self, "id"), let sessionId = c.lenient(String.self, "sessionId") else {
                throw BackupError.unreadablePackage("marker without id")
            }
            marker = CompactMarker(
                id: id, sessionId: sessionId,
                summary: c.lenient(String.self, "summary") ?? "",
                firstKeptSortOrder: c.lenientInt64("firstKeptSortOrder").map(Int.init) ?? 0,
                compactedCount: c.lenientInt64("compactedCount").map(Int.init) ?? 0,
                createdAt: c.lenientDate("createdAt") ?? Date(timeIntervalSince1970: 0),
                uiBoundarySortOrder: c.lenientInt64("uiBoundarySortOrder").map(Int.init),
                boundaryMessageId: c.lenient(String.self, "boundaryMessageId"),
                firstKeptMessageId: c.lenient(String.self, "firstKeptMessageId"),
                lastCompactedMessageId: c.lenient(String.self, "lastCompactedMessageId"),
                version: c.lenientInt64("version").map(Int.init) ?? 1)
        }
    }
}

/// `FolderV2`. iOS names the description `desc`, Android `description`.
enum BackupFolderCoding {
    static func decode(_ envelope: BackupRawEnvelope) throws -> ChatFolder {
        guard let d = envelope.d else { throw BackupError.unreadablePackage("folder without payload") }
        return try BackupJSON.decode(LenientFolder.self, from: JSONEncoder().encode(d)).folder
    }

    private struct LenientFolder: Decodable {
        let folder: ChatFolder

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            guard let id = c.lenient(String.self, "id") else { throw BackupError.unreadablePackage("folder without id") }
            let updatedAt = c.lenientDate("updatedAt") ?? Date(timeIntervalSince1970: 0)
            folder = ChatFolder(
                id: id,
                name: c.lenient(String.self, "name") ?? "",
                icon: c.lenient(String.self, "icon"),
                color: c.lenient(String.self, "color"),
                origin: c.lenient(String.self, "origin") ?? "manual",
                sortIndex: c.lenientInt64("sortIndex").map(Int.init) ?? 0,
                pinnedAt: c.lenientDate("pinnedAt"),
                desc: c.lenient(String.self, "desc") ?? c.lenient(String.self, "description"),
                createdAt: c.lenientDate("createdAt") ?? updatedAt,
                updatedAt: updatedAt)
        }
    }
}

// MARK: - Skills, providers, voice

/// `SkillV2`.
struct BackupSkillRecord: Codable, Equatable {
    var id: String
    var name: String
    var description: String
    var version: String
    var isEnabled: Bool
    var installedAt: Date
    var updatedAt: Date
    var body: String
    var sourceURL: String?

    init(id: String, name: String, description: String, version: String, isEnabled: Bool,
         installedAt: Date, updatedAt: Date, body: String, sourceURL: String?) {
        self.id = id
        self.name = name
        self.description = description
        self.version = version
        self.isEnabled = isEnabled
        self.installedAt = installedAt
        self.updatedAt = updatedAt
        self.body = body
        self.sourceURL = sourceURL
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, version, isEnabled, installedAt, updatedAt, body, sourceURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BackupAnyKey.self)
        guard let id = c.lenient(String.self, "id"), !id.isEmpty else {
            throw BackupError.unreadablePackage("skill without id")
        }
        self.id = id
        name = c.lenient(String.self, "name") ?? id
        description = c.lenient(String.self, "description") ?? ""
        version = c.lenient(String.self, "version") ?? "1.0.0"
        isEnabled = c.lenient(Bool.self, "isEnabled") ?? true
        updatedAt = c.lenientDate("updatedAt") ?? Date(timeIntervalSince1970: 0)
        installedAt = c.lenientDate("installedAt") ?? updatedAt
        body = c.lenient(String.self, "body") ?? ""
        sourceURL = c.lenient(String.self, "sourceURL")
    }

    /// The SKILL.md text to hand the skill store. A body that already carries
    /// its frontmatter is used as is; otherwise the record's fields rebuild it.
    var skillMarkdown: String {
        if body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("---") { return body }
        func scalar(_ value: String) -> String {
            let flat = value.replacingOccurrences(of: "\n", with: " ")
            return flat.contains(":") || flat.hasPrefix("\"") ? "\"" + flat.replacingOccurrences(of: "\"", with: "\\\"") + "\"" : flat
        }
        return "---\nname: \(scalar(name))\ndescription: \(scalar(description))\nversion: \(scalar(version))\n---\n\n\(body)"
    }
}

/// `ThinkingRuleV1`. `wireFormatJson` is opaque: carried byte for byte.
struct BackupThinkingRuleRecord: Codable, Equatable {
    var id: String
    var instanceId: String
    var sortOrder: Int
    var scopeKind: String
    var scopePattern: String?
    var wireFormatJson: String
    var echoField: String?
    var echoTiming: String?
    var label: String
    var createdAt: Date
    var updatedAt: Date

    init(id: String, instanceId: String, sortOrder: Int, scopeKind: String, scopePattern: String?,
         wireFormatJson: String, echoField: String?, echoTiming: String?, label: String,
         createdAt: Date, updatedAt: Date) {
        self.id = id
        self.instanceId = instanceId
        self.sortOrder = sortOrder
        self.scopeKind = scopeKind
        self.scopePattern = scopePattern
        self.wireFormatJson = wireFormatJson
        self.echoField = echoField
        self.echoTiming = echoTiming
        self.label = label
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// From a provider DB row (`thinkingRuleRow`), whose times are epoch seconds.
    init?(row: [String: Any]) {
        guard let id = row["id"] as? String, let instanceId = row["instance_id"] as? String,
              let json = row["wire_format_json"] as? String else { return nil }
        func optional(_ key: String) -> String? {
            guard let text = row[key] as? String, !text.isEmpty else { return nil }
            return text
        }
        self.init(id: id, instanceId: instanceId, sortOrder: (row["sort_order"] as? Int) ?? 0,
                  scopeKind: (row["scope_kind"] as? String) ?? "all", scopePattern: optional("scope_pattern"),
                  wireFormatJson: json, echoField: optional("echo_field"), echoTiming: optional("echo_timing"),
                  label: (row["label"] as? String) ?? "",
                  createdAt: Date(timeIntervalSince1970: (row["created_at"] as? Double) ?? 0),
                  updatedAt: Date(timeIntervalSince1970: (row["updated_at"] as? Double) ?? 0))
    }

    private enum CodingKeys: String, CodingKey {
        case id, instanceId, sortOrder, scopeKind, scopePattern, wireFormatJson, echoField, echoTiming, label
        case createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BackupAnyKey.self)
        guard let id = c.lenient(String.self, "id"), let instanceId = c.lenient(String.self, "instanceId"),
              let json = c.lenient(String.self, "wireFormatJson") else {
            throw BackupError.unreadablePackage("thinking rule without id")
        }
        self.id = id
        self.instanceId = instanceId
        wireFormatJson = json
        sortOrder = c.lenientInt64("sortOrder").map(Int.init) ?? 0
        scopeKind = c.lenient(String.self, "scopeKind") ?? "all"
        scopePattern = c.lenient(String.self, "scopePattern")
        echoField = c.lenient(String.self, "echoField")
        echoTiming = c.lenient(String.self, "echoTiming")
        label = c.lenient(String.self, "label") ?? ""
        updatedAt = c.lenientDate("updatedAt") ?? Date(timeIntervalSince1970: 0)
        createdAt = c.lenientDate("createdAt") ?? updatedAt
    }
}

/// `VoiceConfusion` (legacy category; `lastSeen` is epoch seconds).
struct BackupVoiceConfusionRecord: Codable, Equatable {
    var id: String
    var phoneticKey: String
    var variants: [String]
    var correctedTerm: String
    var locale: String
    var frequency: Int
    var negativeFeedbackCount: Int
    var confidence: Double
    var lastSeen: Double
    var source: String
}

/// `VoiceVocabulary` (legacy category).
struct BackupVoiceVocabularyRecord: Codable, Equatable {
    var id: String
    var term: String
    var phoneticKey: String
    var locale: String
    var posTag: String?
    var frequency: Int
    var distinctDays: Int
    var backgroundRank: Int?
    var lastSeen: Double
    var source: String
}

/// One env var's metadata in `data/env_vars.json`. Values never travel here.
struct BackupEnvVarRecord: Codable, Equatable {
    var id: String
    var key: String
    var createdAt: Date
    var note: String

    init(id: String, key: String, createdAt: Date, note: String) {
        self.id = id
        self.key = key
        self.createdAt = createdAt
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BackupAnyKey.self)
        guard let key = c.lenient(String.self, "key") else { throw BackupError.unreadablePackage("env var without key") }
        self.key = key
        id = c.lenient(String.self, "id") ?? UUID().uuidString
        createdAt = c.lenientDate("createdAt") ?? Date(timeIntervalSince1970: 0)
        note = c.lenient(String.self, "note") ?? ""
    }
}

// MARK: - Indexes

/// One line of `files.index.jsonl` (a bare object, not an envelope).
struct BackupFileIndexEntry: Codable, Equatable, Sendable {
    enum Skip: String, Sendable {
        case size
        case notDownloaded = "not_downloaded"
        case unreadable
    }

    var path: String
    var size: Int64
    var sha256: String?
    var category: String
    var skipped: String?
    var isDirectory: Bool?

    init(path: String, size: Int64, sha256: String?, category: String, skipped: String? = nil, isDirectory: Bool? = nil) {
        self.path = path
        self.size = size
        self.sha256 = sha256
        self.category = category
        self.skipped = skipped
        self.isDirectory = isDirectory
    }

    static func file(_ path: String, size: Int64, sha256: String, category: BackupCategory) -> Self {
        Self(path: path, size: size, sha256: sha256, category: category.rawValue)
    }

    static func directory(_ path: String, category: BackupCategory) -> Self {
        Self(path: path, size: 0, sha256: nil, category: category.rawValue, isDirectory: true)
    }

    static func tombstone(_ path: String, size: Int64, reason: Skip, category: BackupCategory) -> Self {
        Self(path: path, size: size, sha256: nil, category: category.rawValue, skipped: reason.rawValue)
    }

    var skipReason: Skip? { skipped.flatMap(Skip.init(rawValue:)) }
    var isTombstone: Bool { skipped != nil }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BackupAnyKey.self)
        guard let path = c.lenient(String.self, "path") else { throw BackupError.unreadablePackage("index entry without path") }
        self.path = path
        size = c.lenientInt64("size") ?? 0
        sha256 = c.lenient(String.self, "sha256")
        category = c.lenient(String.self, "category") ?? ""
        skipped = c.lenient(String.self, "skipped")
        isDirectory = c.lenient(Bool.self, "isDirectory")
    }
}

/// One line of `blobs.index.jsonl` (human and rescue aid; restore ignores it).
struct BackupBlobIndexEntry: Codable, Equatable {
    var sha256: String
    var size: Int64
    var path: String
    var sessionId: String?
    var mime: String?

    private static let mimeTypes: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "heic": "image/heic", "pdf": "application/pdf",
        "txt": "text/plain", "log": "text/plain", "md": "text/markdown", "json": "application/json",
        "zip": "application/zip", "mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "wav": "audio/wav",
    ]

    static func mime(forPath path: String) -> String? {
        mimeTypes[(path as NSString).pathExtension.lowercased()]
    }
}

/// `rescue.json`: names and sizes only, never content or credentials.
struct BackupRescueIndex: Codable {
    struct Blob: Codable {
        var sha256: String
        var size: Int64
        var category: String
        var sessionId: String?
        var path: String

        private enum CodingKeys: String, CodingKey {
            case sha256, size, category, path
            case sessionId = "session_id"
        }
    }

    struct Session: Codable {
        var id: String
        var title: String?
        var messageCount: Int

        private enum CodingKeys: String, CodingKey {
            case id, title
            case messageCount = "message_count"
        }
    }

    var v = 1
    var snapshotAt: Date?
    var backupId: String
    var blobs: [Blob]
    var sessions: [Session]

    private enum CodingKeys: String, CodingKey {
        case v, blobs, sessions
        case snapshotAt = "snapshot_at"
        case backupId = "backup_id"
    }
}
