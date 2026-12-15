import Foundation

enum ConfigAccess: String {
    case hidden
    case readonly
    case readwrite
}

enum ConfigRisk: String {
    case normal
    case sensitive
    case destructive
}

/// One addressable setting. Fields are plain values carrying their metadata
/// plus a reader and an optional writer; the factories below cover the field
/// kinds the registry uses (UserDefaults-backed, read-only, hidden,
/// write-only secret, unavailable-on-this-device).
@MainActor
final class ConfigField {
    let path: String
    let displayName: String
    let description: String
    let schema: ConfigSchema
    let access: ConfigAccess
    let risk: ConfigRisk
    let revertable: Bool
    /// Non-nil when the feature does not exist on this device.
    let unavailableReason: String?
    /// Why a read-only field refuses writes, when there is more to say than "read-only".
    let readOnlyNote: String?

    private let reader: @MainActor () throws -> ConfigValue
    private let writer: (@MainActor (ConfigValue) throws -> Void)?

    init(path: String, name: String, description: String, schema: ConfigSchema,
         access: ConfigAccess = .readwrite, risk: ConfigRisk = .normal, revertable: Bool = true,
         unavailableReason: String? = nil, readOnlyNote: String? = nil,
         read: @escaping @MainActor () throws -> ConfigValue,
         write: (@MainActor (ConfigValue) throws -> Void)? = nil) {
        self.path = path
        self.displayName = name
        self.description = description
        self.schema = schema
        self.access = access
        self.risk = risk
        self.revertable = access == .readwrite && unavailableReason == nil && revertable
        self.unavailableReason = unavailableReason
        self.readOnlyNote = readOnlyNote
        self.reader = read
        self.writer = write
    }

    /// The first path segment, used for audit scoping.
    var scope: String { String(path.split(separator: ".", maxSplits: 1).first ?? "") }

    /// The `permission_denied` reason for a write to a field that is not `readwrite`.
    var writeDeniedReason: String {
        switch access {
        case .hidden: return "\(path) is hidden and cannot be read or written through senko-config"
        case .readonly: return readOnlyNote ?? "\(path) is read-only"
        case .readwrite: return ""
        }
    }

    func read() throws -> ConfigValue {
        if let unavailableReason { throw ConfigError.featureUnavailable(unavailableReason) }
        if access == .hidden { throw ConfigError.permissionDenied("\(path) is not exposed to senko-config") }
        return try reader()
    }

    /// Writes an already validated value.
    func write(_ value: ConfigValue) throws {
        if let unavailableReason { throw ConfigError.featureUnavailable(unavailableReason) }
        switch access {
        case .hidden: throw ConfigError.permissionDenied("\(path) is not exposed to senko-config")
        case .readonly: throw ConfigError.permissionDenied(writeDeniedReason)
        case .readwrite: break
        }
        guard let writer else { throw ConfigError.permissionDenied("\(path) is read-only") }
        try writer(value)
    }

    /// Wraps this field as unavailable on this device: reads and writes answer
    /// `feature_unavailable` and the description says why.
    func unavailable(_ reason: String) -> ConfigField {
        ConfigField(path: path, name: displayName,
                    description: description + " (Unavailable on this device: \(reason))",
                    schema: schema, access: access, risk: risk, revertable: false,
                    unavailableReason: reason, readOnlyNote: readOnlyNote, read: reader, write: writer)
    }
}

// MARK: - Factories

extension ConfigField {
    private static var defaults: UserDefaults { .standard }

    static func bool(_ path: String, _ name: String, _ description: String, key: String, default fallback: Bool,
                     risk: ConfigRisk = .normal) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: .bool, risk: risk,
                    read: { .bool(defaults.object(forKey: key) as? Bool ?? fallback) },
                    write: { defaults.set($0.boolValue ?? fallback, forKey: key) })
    }

    static func int(_ path: String, _ name: String, _ description: String, key: String, default fallback: Int,
                    min: Int?, max: Int?, risk: ConfigRisk = .normal) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: .int(min: min, max: max), risk: risk,
                    read: { .int((defaults.object(forKey: key) as? NSNumber)?.intValue ?? fallback) },
                    write: { defaults.set($0.intValue ?? fallback, forKey: key) })
    }

    static func double(_ path: String, _ name: String, _ description: String, key: String, default fallback: Double,
                       min: Double?, max: Double?, risk: ConfigRisk = .normal) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: .double(min: min, max: max), risk: risk,
                    read: { .double((defaults.object(forKey: key) as? NSNumber)?.doubleValue ?? fallback) },
                    write: { defaults.set($0.doubleValue ?? fallback, forKey: key) })
    }

    static func string(_ path: String, _ name: String, _ description: String, key: String, default fallback: String,
                       maxLength: Int?, risk: ConfigRisk = .normal) -> ConfigField {
        ConfigField(path: path, name: name, description: description,
                    schema: .string(maxLength: maxLength, regex: nil), risk: risk,
                    read: { .string(defaults.string(forKey: key) ?? fallback) },
                    write: { defaults.set($0.stringValue ?? fallback, forKey: key) })
    }

    /// A string enum stored as its raw string. An unknown stored value reads as the default.
    static func choice(_ path: String, _ name: String, _ description: String, key: String, cases: [String],
                       default fallback: String, risk: ConfigRisk = .normal) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: .oneOf(cases), risk: risk,
                    read: {
                        let stored = defaults.string(forKey: key)
                        return .string(stored.flatMap { cases.contains($0) ? $0 : nil } ?? fallback)
                    },
                    write: { defaults.set($0.stringValue ?? fallback, forKey: key) })
    }

    /// An enum stored as an Int index into `cases`, exposed as the case name.
    /// An out-of-range index reads as `cases[defaultIndex]`.
    static func indexedChoice(_ path: String, _ name: String, _ description: String, key: String,
                              cases: [String], defaultIndex: Int = 0, risk: ConfigRisk = .normal) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: .oneOf(cases), risk: risk,
                    read: {
                        let index = (defaults.object(forKey: key) as? NSNumber)?.intValue ?? defaultIndex
                        return .string(cases.indices.contains(index) ? cases[index] : cases[defaultIndex])
                    },
                    write: { value in
                        guard let s = value.stringValue, let index = cases.firstIndex(of: s) else {
                            throw ConfigError.invalidValue("must be one of: " + cases.joined(separator: ", "))
                        }
                        defaults.set(index, forKey: key)
                    })
    }

    static func readOnly(_ path: String, _ name: String, _ description: String, schema: ConfigSchema,
                         risk: ConfigRisk = .normal, note: String? = nil,
                         read: @escaping @MainActor () throws -> ConfigValue) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: schema, access: .readonly,
                    risk: risk, revertable: false, readOnlyNote: note, read: read)
    }

    /// Registered only so callers get `permission_denied` rather than `unknown_path`.
    static func hidden(_ path: String, _ name: String) -> ConfigField {
        ConfigField(path: path, name: name, description: "Not available through senko-config.", schema: .json,
                    access: .hidden, risk: .sensitive, revertable: false,
                    read: { throw ConfigError.permissionDenied("\(path) is not exposed to senko-config") })
    }

    /// Write-only secret: any read fails, writes go to `write`, never revertable.
    static func secret(_ path: String, _ name: String, _ description: String,
                       write: @escaping @MainActor (String) throws -> Void) -> ConfigField {
        ConfigField(path: path, name: name, description: description, schema: .string(max: 4096),
                    risk: .sensitive, revertable: false,
                    read: { throw ConfigError.permissionDenied("\(path) is write-only; secrets are never read back") },
                    write: { try write($0.stringValue ?? "") })
    }
}
