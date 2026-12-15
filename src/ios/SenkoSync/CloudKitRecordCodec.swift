import CloudKit
import Foundation

private let codecLogger = AppLogger(category: "iCloud")

// The CloudKit wire contract (icloud-sync spec §3.2–§3.3): container, zones,
// record names, and the PortableRecord <-> CKRecord mapping. Every older and
// newer build reads and writes exactly this shape, so nothing here may change
// a key, a value type or a zone. All helpers are pure and nonisolated, so the
// poll can decode off the main actor.

extension ICloudSharedZoneTransport {
    // MARK: - Container and zones

    nonisolated static let containerIdentifier = "iCloud.com.usesenko.app"
    nonisolated static let sharedZoneName = "senko-shared"
    nonisolated static let devicesZoneName = "senko-devices"
    nonisolated static let secretsZoneName = "senko-secrets"
    /// Pre-rename zones. Never read or written; listed so the UI can delete them.
    nonisolated static let legacyZoneNames = ["minis-shared", "minis-devices", "minis-secrets"]

    nonisolated static var zoneNames: [String] { [sharedZoneName, devicesZoneName, secretsZoneName] }

    /// Zone of every record type the transport sends. A type missing here is
    /// dropped from a send.
    nonisolated static let zoneByRecordType: [String: String] = {
        var map: [String: String] = [:]
        for t in ["SessionV2", "MessageV2", "CompactMarkerV2", "SessionFileV2", "FolderV2", "SkillV2", "SoulV2",
                  "MemoryGlobalV2", "MemoryDailyV2"] { map[t] = sharedZoneName }
        map["SyncDeviceV2"] = devicesZoneName
        for t in ["ProviderConfigV2", "EnvVarV2", "EnvVarItem", "ProviderInstanceV3", "ProviderModelEntryV3",
                  "ProviderModelGroupV3", "ProviderThinkingRuleV3", "MCPServersV2", "MCPServerItem"] {
            map[t] = secretsZoneName
        }
        return map
    }()

    nonisolated static func zoneName(forRecordType recordType: String) -> String? {
        zoneByRecordType[recordType]
    }

    nonisolated static func zoneID(_ zoneName: String) -> CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
    }

    // MARK: - Record names

    /// CloudKit's record-name rules as the transport enforces them before
    /// building a record id: 1–255 UTF-8 bytes, no leading `_`, no trailing
    /// `:`, no C0 control character and no DEL.
    nonisolated static func isValidCKRecordName(_ name: String) -> Bool {
        let bytes = name.utf8.count
        guard bytes > 0, bytes <= 255 else { return false }
        guard !name.hasPrefix("_"), !name.hasSuffix(":") else { return false }
        return !name.unicodeScalars.contains { $0.value <= 0x1F || $0.value == 0x7F }
    }

    /// A quoted, log-safe form of `text`: printable ASCII as is, everything
    /// else (and `"` and `\`) as `\uXXXX` UTF-16 escapes, capped at 64 scalars
    /// with a trailing `…` when cut.
    nonisolated static func escapeForLog(_ text: String) -> String {
        var out = "\""
        var count = 0
        for scalar in text.unicodeScalars {
            if count == 64 {
                out += "\\u2026"
                break
            }
            count += 1
            let v = scalar.value
            if v >= 0x20, v <= 0x7E, scalar != "\"", scalar != "\\" {
                out.unicodeScalars.append(scalar)
            } else {
                for unit in String(scalar).utf16 { out += String(format: "\\u%04X", unit) }
            }
        }
        return out + "\""
    }

    /// Splits a record name on its first colon. A name without one maps to
    /// type `Unknown` (used to label outcomes, never to decode).
    nonisolated static func parseRecordName(_ name: String) -> SyncRecordID {
        SyncRecordID(recordName: name) ?? SyncRecordID(type: "Unknown", id: name)
    }

    /// A validated record id in `zoneName`. Invalid names, and any exception
    /// CloudKit raises while building the id, give nil (logged).
    nonisolated static func makeRecordID(recordName: String, zoneName: String) -> CKRecord.ID? {
        guard isValidCKRecordName(recordName) else {
            codecLogger.warning("[iCloud] skipping invalid record name \(escapeForLog(recordName))")
            return nil
        }
        var made: CKRecord.ID?
        var reason: NSString?
        let zone = zoneID(zoneName)
        guard SenkoCatchObjCException({ made = CKRecord.ID(recordName: recordName, zoneID: zone) }, &reason) else {
            codecLogger.error("[iCloud] record id \(escapeForLog(recordName)) raised: \(reason ?? "?")")
            return nil
        }
        return made
    }

    // MARK: - Encode

    nonisolated static let schemaVersionKey = "syncSchemaVersion"
    nonisolated static let minimumCompatibleVersionKey = "syncMinimumCompatibleVersion"
    /// Inline strings above this size travel as `<key>Asset` (reserved path).
    nonisolated static let inlineStringLimit = 750_000

    /// Writes `portable` onto `record` (usually the cached server copy). Only
    /// keys the portable record carries are touched, so fields written by
    /// other builds survive; `.null` removes its key.
    nonisolated static func encode(_ portable: PortableRecord, onto record: CKRecord) {
        for (key, value) in portable.fields {
            set(ckValue(value), forKey: key, on: record)
        }
        for (key, asset) in portable.assets {
            if let inline = portable.fields["\(key)_inlineSize"]?.intValue, portable.fields[key]?.stringValue != nil {
                // Reserved oversize path: the string moves into `<key>Asset`.
                guard inline > inlineStringLimit else { continue }
                set(CKAsset(fileURL: asset.fileURL), forKey: "\(key)Asset", on: record)
                set(nil, forKey: key, on: record)
                continue
            }
            set(CKAsset(fileURL: asset.fileURL), forKey: key, on: record)
            set(NSNumber(value: Int64(clamping: asset.size)), forKey: "\(key)_size", on: record)
            set(asset.mimeType.map { $0 as NSString }, forKey: "\(key)_mime", on: record)
        }
        set(NSNumber(value: Int64(clamping: portable.schemaVersion)), forKey: schemaVersionKey, on: record)
        if let minimum = portable.minimumCompatibleVersion {
            set(NSNumber(value: Int64(clamping: minimum)), forKey: minimumCompatibleVersionKey, on: record)
        }
    }

    nonisolated private static func ckValue(_ value: PortableFieldValue) -> CKRecordValue? {
        switch value {
        case .null: return nil
        case .string(let s), .json(let s): return s as NSString
        case .int(let i): return NSNumber(value: Int64(i))
        case .double(let d): return NSNumber(value: d)
        case .bool(let b): return NSNumber(value: Int64(b ? 1 : 0))
        case .date(let d): return d as NSDate
        case .data(let d): return d as NSData
        }
    }

    /// Sets one key, catching the exception CloudKit raises for a reserved or
    /// malformed key instead of crashing.
    nonisolated private static func set(_ value: CKRecordValue?, forKey key: String, on record: CKRecord) {
        var reason: NSString?
        if !SenkoCatchObjCException({ record[key] = value }, &reason) {
            codecLogger.error("[iCloud] key \(escapeForLog(key)) on \(escapeForLog(record.recordID.recordName)) raised: \(reason ?? "?")")
        }
    }

    // MARK: - Decode

    /// Reads a CKRecord into a portable record. Nil when the name has no colon
    /// or the type is not registered. Keys declared for the type become known
    /// fields, the rest unknown fields; the two schema keys are read into
    /// their own properties. The LWW clock is the `updatedAt` field, else the
    /// server modification date, else `now`.
    nonisolated static func decode(_ record: CKRecord,
                                   registry: SyncableTypeRegistry = .shared,
                                   now: Date = Date()) -> PortableRecord? {
        let name = record.recordID.recordName
        guard let colon = name.firstIndex(of: ":") else { return nil }
        let type = record.recordType
        guard let metadata = registry.metadata(for: type) else { return nil }
        let id = SyncRecordID(type: type, id: String(name[name.index(after: colon)...]))
        let known = metadata.declaredKeys

        var fields: [String: PortableFieldValue] = [:]
        var unknown: [String: PortableFieldValue] = [:]
        var assets: [String: PortableAsset] = [:]
        for key in record.allKeys() where key != schemaVersionKey && key != minimumCompatibleVersionKey {
            guard let raw = record[key] else { continue }
            if let asset = raw as? CKAsset {
                guard let url = asset.fileURL else { continue }
                assets[key] = PortableAsset(key: key, fileURL: url, size: fileSize(url) ?? 0, mimeType: nil)
                continue
            }
            let value = portableValue(raw)
            if known.contains(key) { fields[key] = value } else { unknown[key] = value }
        }
        // Reserved oversize path: `<k>Asset` + `<k>_inlineSize` carry string `k`.
        for (key, asset) in assets where key.hasSuffix("Asset") {
            let base = String(key.dropLast("Asset".count))
            guard !base.isEmpty, record["\(base)_inlineSize"] != nil, fields[base] == nil, unknown[base] == nil,
                  let data = try? Data(contentsOf: asset.fileURL), let text = String(data: data, encoding: .utf8)
            else { continue }
            if known.contains(base) { fields[base] = .string(text) } else { unknown[base] = .string(text) }
        }

        let clock = (record["updatedAt"] as? Date) ?? record.modificationDate ?? now
        return PortableRecord(id: id, fields: fields, assets: assets,
                              schemaVersion: intValue(record[schemaVersionKey]) ?? 1,
                              minimumCompatibleVersion: intValue(record[minimumCompatibleVersionKey]),
                              unknownFields: unknown, updatedAt: clock)
    }

    /// CloudKit value → field value. Integral numbers decode as int; values
    /// with no field kind (references, locations, lists) are stringified.
    nonisolated static func portableValue(_ raw: CKRecordValue) -> PortableFieldValue {
        switch raw {
        case let s as String: return .string(s)
        case let d as Date: return .date(d)
        case let d as Data: return .data(d)
        case let n as NSNumber:
            if CFNumberIsFloatType(n) {
                let d = n.doubleValue
                if let i = Int(exactly: d) { return .int(i) }
                return .double(d)
            }
            if let i = Int(exactly: n.int64Value) { return .int(i) }
            return .double(n.doubleValue)
        default: return .string(String(describing: raw))
        }
    }

    /// An integer CloudKit value, or nil for anything else (including numbers
    /// that are not whole or don't fit).
    nonisolated static func intValue(_ raw: CKRecordValue?) -> Int? {
        guard let n = raw as? NSNumber else { return nil }
        if CFNumberIsFloatType(n) { return Int(exactly: n.doubleValue) }
        return Int(exactly: n.int64Value)
    }

    nonisolated private static func fileSize(_ url: URL) -> Int? {
        guard let n = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber else { return nil }
        return Int(exactly: n.uint64Value)
    }
}
