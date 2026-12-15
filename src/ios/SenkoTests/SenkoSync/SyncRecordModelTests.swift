import Foundation
import XCTest
@testable import Senko

/// Clean-room record model, registry, upload policy and tombstone manager
/// (icloud-sync spec §3.1, §3.4, §6.1, §7.1).
final class SyncRecordModelTests: XCTestCase {

    // MARK: - SyncRecordID

    func testRecordIdParsesOnFirstColonOnly() {
        XCTAssertEqual(SyncRecordID(recordName: "SessionFileV2:s1:workspace/a:b.txt"),
                       SyncRecordID(type: "SessionFileV2", id: "s1:workspace/a:b.txt"))
        XCTAssertEqual(SyncRecordID(recordName: "MessageV2:"), SyncRecordID(type: "MessageV2", id: ""))
        XCTAssertEqual(SyncRecordID(recordName: ":x"), SyncRecordID(type: "", id: "x"))
        XCTAssertNil(SyncRecordID(recordName: "nocolon"))
        XCTAssertNil(SyncRecordID(recordName: ""))
    }

    func testRecordIdTextFormRoundTrips() {
        let ids = [SyncRecordID(type: "SessionV2", id: "a"), SyncRecordID(type: "SessionFileV2", id: "s:workspace/x:y"),
                   SyncRecordID(type: "MemoryDailyV2", id: "2026-10-22"), SyncRecordID(type: "SkillV2", id: "文👍")]
        for id in ids {
            XCTAssertEqual(id.description, "\(id.type):\(id.id)")
            XCTAssertEqual(id.recordName, id.description)
            XCTAssertEqual(SyncRecordID(recordName: id.recordName), id)
        }
    }

    // MARK: - Field value accessors (no traps on odd input)

    func testIntValueNeverTraps() {
        XCTAssertEqual(PortableFieldValue.int(7).intValue, 7)
        XCTAssertEqual(PortableFieldValue.bool(true).intValue, 1)
        XCTAssertEqual(PortableFieldValue.bool(false).intValue, 0)
        XCTAssertEqual(PortableFieldValue.double(4.0).intValue, 4)
        XCTAssertNil(PortableFieldValue.double(4.5).intValue, "non-integral double is the wrong kind")
        XCTAssertNil(PortableFieldValue.double(.nan).intValue)
        XCTAssertNil(PortableFieldValue.double(.infinity).intValue)
        XCTAssertNil(PortableFieldValue.double(1e30).intValue)
        XCTAssertNil(PortableFieldValue.string("5").intValue)
        XCTAssertNil(PortableFieldValue.null.intValue)
    }

    func testOtherAccessors() {
        let d = Date(timeIntervalSince1970: 5)
        XCTAssertEqual(PortableFieldValue.string("a").stringValue, "a")
        XCTAssertEqual(PortableFieldValue.json("[]").stringValue, "[]")
        XCTAssertNil(PortableFieldValue.int(1).stringValue)
        XCTAssertEqual(PortableFieldValue.int(0).boolValue, false)
        XCTAssertEqual(PortableFieldValue.int(2).boolValue, true)
        XCTAssertEqual(PortableFieldValue.int(3).doubleValue, 3)
        XCTAssertEqual(PortableFieldValue.date(d).dateValue, d)
        XCTAssertNil(PortableFieldValue.double(5).dateValue, "a number is not a date")
        XCTAssertEqual(PortableFieldValue.data(Data([1])).dataValue, Data([1]))
        XCTAssertTrue(PortableFieldValue.null.isNull)
        XCTAssertFalse(PortableFieldValue.string("").isNull)
    }

    func testRecordLWWClockPrefersUpdatedAtField() {
        let field = Date(timeIntervalSince1970: 10), built = Date(timeIntervalSince1970: 20)
        var p = PortableRecord(id: SyncRecordID(type: "SessionV2", id: "s"), fields: ["updatedAt": .date(field)], updatedAt: built)
        XCTAssertEqual(p.lwwClock, field)
        p.fields["updatedAt"] = .string("not a date")
        XCTAssertEqual(p.lwwClock, built, "wrong kind falls back to the record clock")
        p.fields["updatedAt"] = nil
        XCTAssertEqual(p.lwwClock, built)
        XCTAssertEqual(p.schemaVersion, 1)
        XCTAssertNil(p.minimumCompatibleVersion)
    }

    // MARK: - Debug JSON form

    func testFieldValueJSONRoundTripKeepsKinds() throws {
        let values: [PortableFieldValue] = [
            .null, .string("x"), .int(Int.max), .int(-3), .double(2.0), .double(-0.25), .bool(false),
            .date(Date(timeIntervalSinceReferenceDate: 123.5)), .data(Data([0, 255])), .data(Data()), .json("{\"a\":1}"),
        ]
        for v in values {
            let back = try JSONDecoder().decode(PortableFieldValue.self, from: JSONEncoder().encode(v))
            XCTAssertEqual(back, v, "\(v)")
        }
    }

    func testMalformedJSONThrowsInsteadOfCrashing() {
        let bad = [
            "{\"t\":\"data\",\"v\":\"***\"}",      // invalid base64
            "{\"t\":\"nope\",\"v\":1}",           // unknown tag
            "{\"t\":\"int\",\"v\":\"1\"}",        // wrong JSON type
            "{\"t\":\"int\"}",                    // missing value
            "{\"t\":\"int\",\"v\":1e30}",         // out of Int range
            "{\"v\":1}",                          // missing tag
        ]
        for text in bad {
            XCTAssertThrowsError(try JSONDecoder().decode(PortableFieldValue.self, from: Data(text.utf8)), text)
        }
        XCTAssertEqual(try? JSONDecoder().decode(PortableFieldValue.self, from: Data("{\"t\":\"null\",\"v\":5}".utf8)),
                       .null, "null ignores a stray value")
    }

    // MARK: - Registry

    func testRegistryFirstRegistrationWinsAndUnknownTypesAreAbsent() {
        let r = SyncableTypeRegistry()
        XCTAssertNil(r.metadata(for: "SessionV2"))
        XCTAssertTrue(r.allRecordTypes.isEmpty)
        r.register(SyncableTypeMetadata(recordType: "X", fields: [SyncFieldDescriptor("a", .string)],
                                        scope: .global, conflictPolicy: .alwaysAccept))
        r.register(SyncableTypeMetadata(recordType: "X", fields: [SyncFieldDescriptor("b", .int)],
                                        scope: .perObject, conflictPolicy: .serverWins, version: 9))
        XCTAssertEqual(r.declaredKeys(for: "X"), ["a"])
        XCTAssertEqual(r.metadata(for: "X")?.version, 1)
        XCTAssertEqual(r.declaredKeys(for: "Y"), [])
        XCTAssertFalse(r.isRegistered("Y"))
    }

    func testBootstrapIsIdempotentAndCoversEveryUploadableType() {
        let r = SyncableTypeRegistry()
        SyncedTypesBootstrap.registerAll(into: r)
        SyncedTypesBootstrap.registerAll(into: r)
        XCTAssertEqual(r.allRecordTypes.count, 19)
        XCTAssertEqual(r.allRecordTypes, r.allRecordTypes.sorted())
        // Every type a send can read is declared, so nothing uploadable is
        // decoded as "unregistered" on the receiving side.
        for t in SyncRecordTypes.uploadable { XCTAssertTrue(r.isRegistered(t), t) }
        for t in r.allRecordTypes {
            let m = r.metadata(for: t)!
            XCTAssertEqual(m.version, 1, "R1: schema version stays 1 (\(t))")
            XCTAssertNil(m.minimumCompatibleVersion, "R1: no minimum compatible version (\(t))")
            XCTAssertEqual(m.declaredKeys.count, m.fieldKinds.count, "no duplicate keys in \(t)")
            XCTAssertFalse(m.declaredKeys.contains("syncSchemaVersion"))
            XCTAssertFalse(m.declaredKeys.contains("syncMinimumCompatibleVersion"))
        }
    }

    func testConflictPolicyTags() {
        let r = SyncableTypeRegistry()
        SyncedTypesBootstrap.registerAll(into: r)
        XCTAssertEqual(r.metadata(for: "CompactMarkerV2")?.conflictPolicy, .alwaysAccept)
        XCTAssertEqual(r.metadata(for: "SyncDeviceV2")?.conflictPolicy, .alwaysAccept)
        XCTAssertEqual(r.metadata(for: "SessionFileV2")?.conflictPolicy, .serverWins)
        for t in r.allRecordTypes where !["CompactMarkerV2", "SyncDeviceV2", "SessionFileV2"].contains(t) {
            XCTAssertEqual(r.metadata(for: t)?.lwwDateField, "updatedAt", t)
            XCTAssertEqual(r.metadata(for: t)?.field("updatedAt")?.kind, .date, t)
        }
        XCTAssertNil(r.metadata(for: "CompactMarkerV2")?.lwwDateField, "markers have no updatedAt")
    }

    // MARK: - Upload policy

    private var saved: [DefaultsKeySnapshot] = []

    private func snapshotPolicy() {
        saved = (UploadPolicy.Category.allCases.map(\.defaultsKey)
                 + [UploadPolicy.maxFileSizeKey, UploadPolicy.customDeviceNameKey]).map(DefaultsKeySnapshot.init)
    }

    override func tearDown() {
        saved.forEach { $0.restore() }
        saved = []
        super.tearDown()
    }

    /// R6 fix: the Environments switch covers `EnvVarItem`, the env-var
    /// schema every current build writes.
    func testEnvironmentsSwitchGatesEnvVarItem() {
        snapshotPolicy()
        for c in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(c, true) }
        XCTAssertTrue(UploadPolicy.allowsRecordType("EnvVarItem"))
        UploadPolicy.setEnabled(.envVars, false)
        XCTAssertFalse(UploadPolicy.allowsRecordType("EnvVarItem"))
        XCTAssertFalse(UploadPolicy.allowsRecordType("EnvVarV2"))
        XCTAssertEqual(UploadPolicy.Category.covering("EnvVarItem"), .envVars)
        // R6 (S5): MCP servers and Soul have their own switches.
        XCTAssertEqual(UploadPolicy.Category.covering("MCPServerItem"), .mcpServers)
        XCTAssertEqual(UploadPolicy.Category.covering("MCPServersV2"), .mcpServers)
        XCTAssertEqual(UploadPolicy.Category.covering("SoulV2"), .soul)
    }

    func testCategoriesAreDisjointAndCoverEveryGatedUploadableType() {
        var seen: [String: UploadPolicy.Category] = [:]
        for c in UploadPolicy.Category.allCases {
            XCTAssertFalse(c.displayName.isEmpty)
            XCTAssertFalse(c.systemImage.isEmpty)
            for t in c.recordTypes {
                XCTAssertNil(seen[t], "\(t) in two categories")
                seen[t] = c
            }
        }
        let ungated: Set<String> = ["SyncDeviceV2", "MCPServerItem", "MCPServersV2", "SoulV2"]
        for t in SyncRecordTypes.uploadable where !ungated.contains(t) {
            XCTAssertNotNil(seen[t], "\(t) has no switch")
        }
    }

    func testNonBoolStoredSwitchIsReadNotOverwritten() {
        snapshotPolicy()
        let key = UploadPolicy.Category.skills.defaultsKey
        UserDefaults.standard.set(0, forKey: key)
        XCTAssertFalse(UploadPolicy.isEnabled(.skills))
        UserDefaults.standard.set("NO", forKey: key)
        XCTAssertFalse(UploadPolicy.isEnabled(.skills), "an existing value is respected, not reset to on")
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "NO")
    }

    func testMaxFileSizeHandlesOddStoredValues() {
        snapshotPolicy()
        UserDefaults.standard.set(1e30, forKey: UploadPolicy.maxFileSizeKey)
        XCTAssertGreaterThan(UploadPolicy.maxFileSizeBytes, 0, "huge doubles don't trap")
        UserDefaults.standard.set("abc", forKey: UploadPolicy.maxFileSizeKey)
        XCTAssertEqual(UploadPolicy.maxFileSizeBytes, 1_048_576)
        UserDefaults.standard.set(4_194_304, forKey: UploadPolicy.maxFileSizeKey)
        XCTAssertEqual(UploadPolicy.maxFileSizeBytes, 4_194_304)
    }

    func testCustomDeviceNameTrimsAndClearsWhitespace() {
        snapshotPolicy()
        UploadPolicy.customDeviceName = "  Desk iPad \n"
        XCTAssertEqual(UploadPolicy.customDeviceName, "Desk iPad")
        UploadPolicy.customDeviceName = "   "
        XCTAssertNil(UserDefaults.standard.object(forKey: "cloudSync.v2.deviceName"))
        UserDefaults.standard.set(" ", forKey: "cloudSync.v2.deviceName")
        XCTAssertNil(UploadPolicy.customDeviceName, "a stored blank name reads as none")
    }

    // MARK: - Tombstone manager

    func testRemoteSessionDeletionHardDeletesOnlyExistingSessions() async {
        let fixture = ChatStoreFixture()
        let store = fixture.store
        let tm = await MainActor.run { TombstoneManager(store: store) }
        let missing = await tm.applyRemoteSessionDeletion(sessionId: "nope")
        XCTAssertFalse(missing)
        let empty = await tm.applyRemoteSessionDeletion(sessionId: "")
        XCTAssertFalse(empty)

        let s = await fixture.store.createSession(modelId: "m", title: "t")
        let policy = UploadPolicyOverride()
        defer { policy.restore() }
        await fixture.enableDirtyTracking()
        let deleted = await tm.applyRemoteSessionDeletion(sessionId: s.id)
        XCTAssertTrue(deleted)
        let exists = await fixture.store.sessionExists(id: s.id)
        XCTAssertFalse(exists)
        let dirty = await fixture.store.countDirtyRecords()
        XCTAssertEqual(dirty.total, 0, "an inbound delete queues nothing back")

        let tombstoned = await tm.isTombstoned(sessionId: s.id)
        XCTAssertFalse(tombstoned, "v2 never soft-tombstones")
        let all = await tm.allTombstonedSessionIds()
        XCTAssertTrue(all.isEmpty)
        await fixture.tearDown()
    }
}
