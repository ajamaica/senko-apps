import Foundation

private let uploadPolicyLogger = AppLogger(category: "iCloud")

/// The user's per-category sync switches, the session-file size cap and the
/// custom device name (icloud-sync spec §7.1). All state lives in
/// `UserDefaults.standard` under the keys below; they are shared with every
/// shipped build, so never rename them.
///
/// A switched-off category is refused at mark time (the ledger writes no row),
/// is not applied inbound and is skipped by the zone re-seed. Turning a
/// category off never deletes cloud data and never pulls it back.
enum UploadPolicy {
    enum Category: String, CaseIterable, Sendable {
        case chatSessions
        case sessionFiles
        case skills
        case providers
        case envVars
        case memory
        // R6 (user decision): MCP servers and Soul get their own switches.
        // Appended last so the comma-joined `uploadTypes` older peers read
        // keeps its order; both default on like every category.
        case mcpServers
        case soul

        /// `cloudSync.v2.upload.<rawValue>`.
        var defaultsKey: String { "cloudSync.v2.upload.\(rawValue)" }

        var displayName: String {
            switch self {
            case .chatSessions: return String(localized: "Chat Sessions")
            case .sessionFiles: return String(localized: "Session Files")
            case .skills: return String(localized: "Skills")
            case .providers: return String(localized: "Providers")
            case .envVars: return String(localized: "Environments")
            case .memory: return String(localized: "Memory Files")
            case .mcpServers: return String(localized: "MCP Servers")
            case .soul: return String(localized: "Soul")
            }
        }

        /// SF Symbol for the settings row.
        var systemImage: String {
            switch self {
            case .chatSessions: return "bubble.left.and.bubble.right"
            case .sessionFiles: return "doc"
            case .skills: return "puzzlepiece"
            case .providers: return "link"
            case .envVars: return "rectangle.stack"
            case .memory: return "brain"
            case .mcpServers: return "point.3.connected.trianglepath.dotted"
            case .soul: return "person.crop.circle"
            }
        }

        /// Caller (ledger) names and stored/CloudKit names this switch covers.
        var recordTypes: Set<String> {
            switch self {
            case .chatSessions:
                return ["Session", "SessionV2", "Message", "MessageV2", "CompactMarker", "CompactMarkerV2",
                        "Folder", "FolderV2"]
            case .sessionFiles:
                return ["SessionFile", "SessionFileV2"]
            case .skills:
                return ["Skill", "SkillV2"]
            case .providers:
                return ["ProviderConfig", "ProviderConfigV2", "ProviderInstanceV3", "ProviderModelEntryV3",
                        "ProviderModelGroupV3", "ProviderThinkingRuleV3"]
            case .envVars:
                // `EnvVarItem` is the current env-var schema; older builds left
                // it uncovered, so the Environments switch did not stop env-var
                // sync (R6). Covered here so the switch does what it says.
                return ["EnvVar", "EnvVarV2", "EnvVarItem"]
            case .memory:
                return ["MemoryGlobalV2", "MemoryDailyV2"]
            case .mcpServers:
                return ["MCPServerItem", "MCPServersV2"]
            case .soul:
                return ["Soul", "SoulV2"]
            }
        }

        /// The category that governs `recordType`, if any.
        static func covering(_ recordType: String) -> Category? {
            allCases.first { $0.recordTypes.contains(recordType) }
        }
    }

    // MARK: - Category switches

    /// Whether `category` uploads. An absent key reads as on and is persisted
    /// as on, so the settings UI and the device record agree from the start.
    static func isEnabled(_ category: Category) -> Bool {
        let defaults = UserDefaults.standard
        let key = category.defaultsKey
        guard defaults.object(forKey: key) != nil else {
            defaults.set(true, forKey: key)
            return true
        }
        return defaults.bool(forKey: key)
    }

    static func setEnabled(_ category: Category, _ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: category.defaultsKey)
    }

    /// Whether records of `recordType` (caller or stored name) may be queued,
    /// sent and applied inbound. The device record always passes. A type no
    /// category covers (anything unknown) is allowed.
    static func allowsRecordType(_ recordType: String) -> Bool {
        if recordType == "SyncDevice" || recordType == "SyncDeviceV2" { return true }
        guard let category = Category.covering(recordType) else {
            uploadPolicyLogger.debug("[UploadPolicy] no category covers type=\(recordType); allowed")
            return true
        }
        return isEnabled(category)
    }

    /// Enabled categories' raw values joined by `,` in declaration order; the
    /// `uploadTypes` field of this device's `SyncDeviceV2` record.
    static func currentUploadTypesString() -> String {
        Category.allCases.filter { isEnabled($0) }.map(\.rawValue).joined(separator: ",")
    }

    // MARK: - Session-file size cap

    static let maxFileSizeKey = "cloudSync.v2.upload.maxFileSize"
    static let defaultMaxFileSizeBytes = 1_048_576

    /// Largest session file this device uploads. Absent, zero or negative
    /// reads as 1 MiB.
    static var maxFileSizeBytes: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: maxFileSizeKey)
            return stored > 0 ? stored : defaultMaxFileSizeBytes
        }
        set { UserDefaults.standard.set(newValue, forKey: maxFileSizeKey) }
    }

    // MARK: - Device name

    static let customDeviceNameKey = "cloudSync.v2.deviceName"

    /// The user's name for this device, or nil for the system name. Setting
    /// nil, empty or whitespace-only removes the key.
    static var customDeviceName: String? {
        get {
            guard let name = UserDefaults.standard.string(forKey: customDeviceNameKey),
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return name
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: customDeviceNameKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: customDeviceNameKey)
            }
        }
    }
}
