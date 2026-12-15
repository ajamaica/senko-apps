import Foundation

struct SyncRecordID: Hashable, Codable, Sendable, CustomStringConvertible {
    let type: String
    let id: String

    init(type: String, id: String) {
        (self.type, self.id) = (type, id)
    }

    init?(recordName: String) {
        guard let boundary = recordName.firstIndex(of: ":") else { return nil }
        self.init(type: String(recordName[..<boundary]), id: String(recordName[recordName.index(after: boundary)...]))
    }

    var recordName: String { type + ":" + id }
    var description: String { recordName }
}

// Cases remain distinct even when their typed accessors expose the same value.
enum PortableFieldValue: Hashable, Sendable {
    case null
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case date(Date)
    case data(Data)
    case json(String)

    var isNull: Bool { self == .null }

    var stringValue: String? {
        switch self {
        case let .string(text), let .json(text): return text
        default: return nil
        }
    }

    var intValue: Int? {
        switch self {
        case let .int(integer): return integer
        case let .bool(flag): return flag ? 1 : 0
        case let .double(number): return Int(exactly: number)
        default: return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case let .double(number): return number
        case let .int(integer): return Double(integer)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case let .bool(flag): return flag
        case let .int(integer): return integer != 0
        default: return nil
        }
    }

    var dateValue: Date? {
        guard case let .date(instant) = self else { return nil }
        return instant
    }

    var dataValue: Data? {
        guard case let .data(bytes) = self else { return nil }
        return bytes
    }
}

extension PortableFieldValue: Codable {
    private enum WireKey: String, CodingKey {
        case tag = "t"
        case value = "v"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: WireKey.self)
        let tag = try fields.decode(String.self, forKey: .tag)
        switch tag {
        case "null": self = .null
        case "string": self = .string(try fields.decode(String.self, forKey: .value))
        case "json": self = .json(try fields.decode(String.self, forKey: .value))
        case "bool": self = .bool(try fields.decode(Bool.self, forKey: .value))
        case "int": self = .int(try fields.decode(Int.self, forKey: .value))
        case "double": self = .double(try fields.decode(Double.self, forKey: .value))
        case "date":
            let seconds = try fields.decode(Double.self, forKey: .value)
            self = .date(Date(timeIntervalSinceReferenceDate: seconds))
        case "data":
            let text = try fields.decode(String.self, forKey: .value)
            guard let bytes = Data(base64Encoded: text) else {
                throw DecodingError.dataCorruptedError(forKey: .value, in: fields, debugDescription: "invalid base64")
            }
            self = .data(bytes)
        default:
            // Retain the diagnostic observed for unrecognized persisted tags.
            throw DecodingError.dataCorruptedError(forKey: .tag, in: fields,
                debugDescription: "Cannot initialize Tag from invalid String value " + tag)
        }
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: WireKey.self)
        let tag: String
        switch self {
        case .null: tag = "null"
        case let .string(text):
            tag = "string"
            try fields.encode(text, forKey: .value)
        case let .json(text):
            tag = "json"
            try fields.encode(text, forKey: .value)
        case let .int(integer):
            tag = "int"
            try fields.encode(integer, forKey: .value)
        case let .double(number):
            tag = "double"
            try fields.encode(number, forKey: .value)
        case let .bool(flag):
            tag = "bool"
            try fields.encode(flag, forKey: .value)
        case let .date(instant):
            tag = "date"
            try fields.encode(instant.timeIntervalSinceReferenceDate, forKey: .value)
        case let .data(bytes):
            tag = "data"
            try fields.encode(bytes.base64EncodedString(), forKey: .value)
        }
        try fields.encode(tag, forKey: .tag)
    }
}

struct PortableAsset: Hashable, Sendable {
    let key: String
    let fileURL: URL
    let size: Int
    let mimeType: String?

    init(key: String, fileURL: URL, size: Int, mimeType: String?) {
        (self.key, self.fileURL, self.size, self.mimeType) = (key, fileURL, size, mimeType)
    }
}

struct PortableRecord: Equatable, Sendable {
    let id: SyncRecordID
    var fields: [String: PortableFieldValue]
    var assets: [String: PortableAsset]
    var schemaVersion: Int
    var minimumCompatibleVersion: Int?
    var unknownFields: [String: PortableFieldValue]
    var updatedAt: Date

    init(id: SyncRecordID,
         fields: [String: PortableFieldValue],
         assets: [String: PortableAsset] = [:],
         schemaVersion: Int = 1,
         minimumCompatibleVersion: Int? = nil,
         unknownFields: [String: PortableFieldValue] = [:],
         updatedAt: Date) {
        (self.id, self.fields, self.assets) = (id, fields, assets)
        (self.schemaVersion, self.minimumCompatibleVersion) = (schemaVersion, minimumCompatibleVersion)
        (self.unknownFields, self.updatedAt) = (unknownFields, updatedAt)
    }

    var recordType: String { id.type }
    func string(_ key: String) -> String? { fields[key]?.stringValue }
    func int(_ key: String) -> Int? { fields[key]?.intValue }
    func double(_ key: String) -> Double? { fields[key]?.doubleValue }
    func bool(_ key: String) -> Bool? { fields[key]?.boolValue }
    func date(_ key: String) -> Date? { fields[key]?.dateValue }
    func data(_ key: String) -> Data? { fields[key]?.dataValue }
    var lwwClock: Date { fields["updatedAt"]?.dateValue ?? updatedAt }
}

struct SyncOutboundBatch: Sendable {
    var records: [PortableRecord]
    var deletes: [SyncRecordID]

    init(records: [PortableRecord] = [], deletes: [SyncRecordID] = []) {
        (self.records, self.deletes) = (records, deletes)
    }

    var isEmpty: Bool { records.isEmpty && deletes.isEmpty }
}

struct SyncInboundBatch: Sendable {
    var records: [PortableRecord]
    var deletes: [SyncRecordID]
    var sourceDeviceId: String?

    init(records: [PortableRecord] = [], deletes: [SyncRecordID] = [], sourceDeviceId: String? = nil) {
        (self.records, self.deletes, self.sourceDeviceId) = (records, deletes, sourceDeviceId)
    }

    var isEmpty: Bool { records.isEmpty && deletes.isEmpty }
}

enum SyncOutcome: Sendable {
    case success(SyncRecordID)
    case conflict(SyncRecordID, serverRecord: PortableRecord)
    case transientFailure(SyncRecordID, retryAfter: TimeInterval?)
    case permanentFailure(SyncRecordID, reason: String)

    var id: SyncRecordID {
        switch self {
        case let .success(key), let .conflict(key, _), let .transientFailure(key, _), let .permanentFailure(key, _):
            return key
        }
    }
}
