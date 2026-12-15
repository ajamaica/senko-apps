import CloudKit
import XCTest
@testable import Senko

/// The CKRecord value encoding and decoding every shipped build relies on:
/// value types per field kind, null removal, schema metadata keys, the asset
/// key convention, the reserved oversize path, id splitting, the LWW clock
/// fallback and the known/unknown field split
/// (icloud-sync spec §3.1–§3.2; scenarios 1–3).
@MainActor
final class SyncRecordCodecCharacterizationTests: XCTestCase {
    typealias T = ICloudSharedZoneTransport

    override func setUp() {
        SyncedTypesBootstrap.registerAll()
    }

    private func encode(_ p: PortableRecord, onto r: CKRecord? = nil) -> CKRecord {
        let record = r ?? CKWire.record(p.id.type, p.id.id, zone: T.zoneName(forRecordType: p.id.type) ?? "senko-shared")
        T.encode(p, onto: record)
        return record
    }

    // MARK: - Encode

    func testValueKindsOnTheWire() {
        let p = PortableRecord(
            id: SyncRecordID(type: "SessionV2", id: "s1"),
            fields: [
                "title": .string("Hi"), "memoryEnabled": .int(1), "ratio": .double(0.5), "flag": .bool(true),
                "flagOff": .bool(false), "createdAt": .date(Date(timeIntervalSince1970: 100)),
                "blob": .data(Data([1, 2])), "partsJson": .json("[]"), "folderId": .null,
            ],
            updatedAt: Date())
        let r = encode(p)
        XCTAssertEqual(CKWire.shape(r), [
            "blob=data", "createdAt=date", "flag=int", "flagOff=int", "memoryEnabled=int", "partsJson=string",
            "ratio=double", "syncSchemaVersion=int", "title=string",
        ])
        XCTAssertEqual(r["flag"] as? Int, 1)
        XCTAssertEqual(r["flagOff"] as? Int, 0)
        XCTAssertEqual(r["syncSchemaVersion"] as? Int, 1)
        XCTAssertNil(r["syncMinimumCompatibleVersion"])
        XCTAssertEqual(r["partsJson"] as? String, "[]")
    }

    func testNullRemovesAnExistingKeyAndSchemaMetadataWhenSet() {
        let existing = CKWire.record("SessionV2", "s1")
        existing["folderId"] = "f1" as CKRecordValue
        let p = PortableRecord(id: SyncRecordID(type: "SessionV2", id: "s1"), fields: ["folderId": .null],
                               schemaVersion: 3, minimumCompatibleVersion: 2, updatedAt: Date())
        let r = encode(p, onto: existing)
        XCTAssertNil(r["folderId"])
        XCTAssertEqual(r["syncSchemaVersion"] as? Int, 3)
        XCTAssertEqual(r["syncMinimumCompatibleVersion"] as? Int, 2)
    }

    func testAssetConvention() {
        let file = SyncTempFile.make(bytes: 12, name: "a.txt")
        let p = PortableRecord(
            id: SyncRecordID(type: "SessionFileV2", id: "s1:workspace/a.txt"),
            fields: ["sessionId": .string("s1"), "relativePath": .string("workspace/a.txt"), "fileSize": .int(12)],
            assets: ["asset": PortableAsset(key: "asset", fileURL: file, size: 12, mimeType: "text/plain")],
            updatedAt: Date())
        let r = encode(p)
        XCTAssertEqual(CKWire.shape(r), ["asset=asset", "asset_mime=string", "asset_size=int", "fileSize=int",
                                        "relativePath=string", "sessionId=string", "syncSchemaVersion=int"])
        XCTAssertEqual(r["asset_size"] as? Int, 12)
        XCTAssertEqual(r["asset_mime"] as? String, "text/plain")
        XCTAssertEqual((r["asset"] as? CKAsset)?.fileURL, file)

        let noMime = PortableRecord(id: SyncRecordID(type: "SkillV2", id: "k"), fields: [:],
                                    assets: ["bundleAsset": PortableAsset(key: "bundleAsset", fileURL: file, size: 12, mimeType: nil)],
                                    updatedAt: Date())
        XCTAssertEqual(CKWire.shape(encode(noMime)), ["bundleAsset=asset", "bundleAsset_size=int", "syncSchemaVersion=int"])
    }

    func testReservedOversizePath() {
        let file = SyncTempFile.make(bytes: 4)
        func p(_ inline: Int, asset: Bool) -> PortableRecord {
            PortableRecord(id: SyncRecordID(type: "MessageV2", id: "m"),
                           fields: ["partsJson": .string("[…]"), "partsJson_inlineSize": .int(inline)],
                           assets: asset ? ["partsJson": PortableAsset(key: "partsJson", fileURL: file, size: 4, mimeType: nil)] : [:],
                           updatedAt: Date())
        }
        XCTAssertEqual(CKWire.shape(encode(p(750_001, asset: true))),
                       ["partsJsonAsset=asset", "partsJson_inlineSize=int", "syncSchemaVersion=int"])
        XCTAssertEqual(CKWire.shape(encode(p(750_000, asset: true))),
                       ["partsJson=string", "partsJson_inlineSize=int", "syncSchemaVersion=int"], "threshold is strict >")
        XCTAssertEqual(CKWire.shape(encode(p(900_000, asset: false))),
                       ["partsJson=string", "partsJson_inlineSize=int", "syncSchemaVersion=int"], "no file: stays inline")
    }

    // MARK: - Decode

    func testOldBuildSessionDecodes() throws {
        let r = CKWire.record("SessionV2", "s1")
        r["sessionId"] = "s1" as CKRecordValue
        r["modelId"] = "gpt" as CKRecordValue
        r["createdAt"] = Date(timeIntervalSince1970: 10) as CKRecordValue
        r["updatedAt"] = Date(timeIntervalSince1970: 20) as CKRecordValue
        r["memoryEnabled"] = 1 as CKRecordValue
        r["syncSchemaVersion"] = 1 as CKRecordValue
        r["futureField"] = "x" as CKRecordValue
        r["futureCount"] = 7 as CKRecordValue
        let p = try XCTUnwrap(T.decode(r))
        XCTAssertEqual(p.id, SyncRecordID(type: "SessionV2", id: "s1"))
        XCTAssertEqual(p.fields.keys.sorted(), ["createdAt", "memoryEnabled", "modelId", "sessionId", "updatedAt"])
        XCTAssertEqual(p.fields["memoryEnabled"], .int(1))
        XCTAssertEqual(p.fields["createdAt"], .date(Date(timeIntervalSince1970: 10)))
        XCTAssertEqual(p.unknownFields, ["futureField": .string("x"), "futureCount": .int(7)])
        XCTAssertEqual(p.updatedAt, Date(timeIntervalSince1970: 20))
        XCTAssertEqual(p.schemaVersion, 1)
        XCTAssertNil(p.minimumCompatibleVersion)
        XCTAssertTrue(p.assets.isEmpty)
    }

    func testValueKindsDecode() throws {
        let r = CKWire.record("MessageV2", "m1")
        r["sortOrder"] = 3 as CKRecordValue
        r["role"] = "user" as CKRecordValue
        r["ratio"] = 2.5 as CKRecordValue
        r["whole"] = 4.0 as CKRecordValue
        r["bytes"] = Data([9]) as CKRecordValue
        r["syncMinimumCompatibleVersion"] = 2 as CKRecordValue
        r["syncSchemaVersion"] = 5 as CKRecordValue
        let p = try XCTUnwrap(T.decode(r))
        XCTAssertEqual(p.fields["sortOrder"], .int(3))
        XCTAssertEqual(p.fields["role"], .string("user"))
        XCTAssertEqual(p.unknownFields["ratio"], .double(2.5))
        XCTAssertEqual(p.unknownFields["whole"], .int(4), "an integral number decodes as int")
        XCTAssertEqual(p.unknownFields["bytes"], .data(Data([9])))
        XCTAssertEqual(p.schemaVersion, 5)
        XCTAssertEqual(p.minimumCompatibleVersion, 2)
        XCTAssertNil(p.fields["syncSchemaVersion"])
        XCTAssertNil(p.unknownFields["syncMinimumCompatibleVersion"])
    }

    func testIdSplitsOnFirstColon() throws {
        let r = CKRecord(recordType: "SessionFileV2",
                         recordID: CKRecord.ID(recordName: "SessionFileV2:s1:workspace/a:b.txt",
                                               zoneID: CKRecordZone.ID(zoneName: "senko-shared")))
        XCTAssertEqual(try XCTUnwrap(T.decode(r)).id, SyncRecordID(type: "SessionFileV2", id: "s1:workspace/a:b.txt"))
    }

    func testNameWithoutColonAndUnregisteredTypeAreDropped() {
        let noColon = CKRecord(recordType: "SessionV2",
                               recordID: CKRecord.ID(recordName: "SessionV2", zoneID: CKRecordZone.ID(zoneName: "senko-shared")))
        XCTAssertNil(T.decode(noColon))
        XCTAssertNil(T.decode(CKWire.record("SessionV9", "x")))
    }

    func testClockFallsBackToNowWithoutUpdatedAtOrModificationDate() throws {
        let r = CKWire.record("CompactMarkerV2", "c1")
        r["createdAt"] = Date(timeIntervalSince1970: 1) as CKRecordValue
        let before = Date()
        let p = try XCTUnwrap(T.decode(r))
        XCTAssertGreaterThanOrEqual(p.updatedAt, before, "offline records have no modification date, so: now")
    }

    func testAssetDecodesWithFileSize() throws {
        let file = SyncTempFile.make(bytes: 33)
        let r = CKWire.record("SessionFileV2", "s1:workspace/a.bin")
        r["asset"] = CKAsset(fileURL: file)
        r["asset_size"] = 999 as CKRecordValue
        let p = try XCTUnwrap(T.decode(r))
        XCTAssertEqual(p.assets["asset"], PortableAsset(key: "asset", fileURL: file, size: 33, mimeType: nil),
                       "size comes from the file, MIME is not read back")
    }

    func testRoundTripKeepsDeclaredFields() throws {
        let p = PortableRecord(
            id: SyncRecordID(type: "FolderV2", id: "F1"),
            fields: ["folderId": .string("F1"), "name": .string("Work"), "sortIndex": .int(2),
                     "createdAt": .date(Date(timeIntervalSince1970: 3)), "updatedAt": .date(Date(timeIntervalSince1970: 4))],
            updatedAt: Date(timeIntervalSince1970: 4))
        let back = try XCTUnwrap(T.decode(encode(p)))
        XCTAssertEqual(back.id, p.id)
        XCTAssertEqual(back.fields, p.fields)
        XCTAssertEqual(back.updatedAt, p.updatedAt)
        XCTAssertTrue(back.unknownFields.isEmpty)
    }

    // MARK: - Debug JSON form of field values (§3.1)

    func testFieldValueJSONTags() throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        func j(_ v: PortableFieldValue) throws -> String { String(decoding: try enc.encode(v), as: UTF8.self) }
        XCTAssertEqual(try j(.null), "{\"t\":\"null\"}")
        XCTAssertEqual(try j(.string("a")), "{\"t\":\"string\",\"v\":\"a\"}")
        XCTAssertEqual(try j(.int(2)), "{\"t\":\"int\",\"v\":2}")
        XCTAssertEqual(try j(.double(1.5)), "{\"t\":\"double\",\"v\":1.5}")
        XCTAssertEqual(try j(.bool(true)), "{\"t\":\"bool\",\"v\":true}")
        XCTAssertEqual(try j(.date(Date(timeIntervalSinceReferenceDate: 10))), "{\"t\":\"date\",\"v\":10}")
        XCTAssertEqual(try j(.data(Data([1]))), "{\"t\":\"data\",\"v\":\"AQ==\"}")
        XCTAssertEqual(try j(.json("{}")), "{\"t\":\"json\",\"v\":\"{}\"}")
        let back = try JSONDecoder().decode(PortableFieldValue.self, from: Data("{\"t\":\"json\",\"v\":\"[]\"}".utf8))
        XCTAssertEqual(back, .json("[]"))
    }
}
