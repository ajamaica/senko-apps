import CloudKit
import Foundation
import XCTest
@testable import Senko

/// Saves the listed `UserDefaults.standard` keys (or prefixes) and puts them
/// back afterwards, so sync suites can exercise the real keys the shipped app
/// reads without leaving the simulator's settings changed.
final class SyncDefaultsSnapshot {
    private let keys: [String]
    private let prefixes: [String]
    private var saved: [String: Any] = [:]

    init(keys: [String], prefixes: [String] = []) {
        self.keys = keys
        self.prefixes = prefixes
        let ud = UserDefaults.standard
        for key in allKeys() { saved[key] = ud.object(forKey: key) }
    }

    private func allKeys() -> [String] {
        let present = UserDefaults.standard.dictionaryRepresentation().keys
        return keys + present.filter { k in prefixes.contains { k.hasPrefix($0) } }
    }

    func clear() {
        for key in allKeys() { UserDefaults.standard.removeObject(forKey: key) }
    }

    func restore() {
        let ud = UserDefaults.standard
        for key in allKeys() where saved[key] == nil { ud.removeObject(forKey: key) }
        for (key, value) in saved { ud.set(value, forKey: key) }
    }
}

/// Observations of a CKRecord in wire terms: each key with the CloudKit value
/// class a peer device would decode.
enum CKWire {
    static func kind(_ value: Any?) -> String {
        switch value {
        case nil: return "absent"
        case is CKAsset: return "asset"
        case is Date: return "date"
        case is Data: return "data"
        case let n as NSNumber:
            return CFNumberIsFloatType(n) ? "double" : "int"
        case is String: return "string"
        default: return "other:\(type(of: value!))"
        }
    }

    /// "key=kind" for every key on the record, sorted.
    static func shape(_ record: CKRecord) -> [String] {
        record.allKeys().sorted().map { "\($0)=\(kind(record[$0]))" }
    }

    static func record(_ type: String, _ id: String, zone: String = "senko-shared") -> CKRecord {
        CKRecord(recordType: type,
                 recordID: CKRecord.ID(recordName: "\(type):\(id)", zoneID: CKRecordZone.ID(zoneName: zone)))
    }
}

/// A unique temporary file of `bytes` bytes.
enum SyncTempFile {
    static func make(bytes: Int, name: String = "blob.bin") -> URL {
        let dir = CharTemp.directory("sync")
        let url = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 0x61, count: bytes))
        return url
    }
}

extension CharDB {
    /// `ChatStore.shared.senkoBaseURL`: per-session file roots.
    static var senkoBase: URL { senkoChat.appendingPathComponent("senko", isDirectory: true) }
}
