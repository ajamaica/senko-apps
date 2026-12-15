import CloudKit
import Foundation
import XCTest
@testable import Senko

// MARK: - Pure rules

/// The hydrators' pure rules: the daily-log codec and its stable conflict
/// keys (R7), the provider member envelope, entry identity, id checks and
/// the record readers (icloud-sync spec §3.4, §6; scenarios 1, 11, 12).
final class SyncHydratorRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func rec(_ type: String, _ id: String, _ fields: [String: PortableFieldValue]) -> PortableRecord {
        PortableRecord(id: SyncRecordID(type: type, id: id), fields: fields, updatedAt: t0)
    }

    // MARK: Daily log

    func testDailyLogParseDropsPreambleAndEmptyBodies() {
        let log = MemoryDailyLog(text: "preamble\n<!-- 09 -->\n  a  \n\n<!-- 10 -->\n\n<!-- 11 -->\r\nb\nc\n")
        XCTAssertEqual(log.blocks.map(\.timestamp), ["09", "11"])
        XCTAssertEqual(log.blocks.map(\.content), ["a", "b\nc"])
        XCTAssertEqual(log.entries, ["09": "a", "11": "b\nc"])
    }

    func testDailyLogDuplicateTimestampsGetStableKeys() {
        let text = "<!-- 09 -->\nlocal\n\n<!-- 09 -->\nremote\n"
        let a = MemoryDailyLog(text: text)
        let b = MemoryDailyLog(text: text)
        XCTAssertEqual(a.entries.count, 2)
        XCTAssertEqual(a.entries, b.entries, "same keys on every parse")
        let n = MemoryDailyLog.conflictSuffix("remote")
        XCTAssertEqual(a.entries["09#\(n)"], "remote")
        XCTAssertLessThan(n, 100_000_000)
        XCTAssertEqual(n, MemoryDailyLog.conflictSuffix("remote"), "digest is deterministic")
        XCTAssertNotEqual(n, MemoryDailyLog.conflictSuffix("remote "))
    }

    func testDailyLogConflictDigestGolden() {
        // First 8 bytes of SHA-256("remote") big-endian, mod 10^8 (computed
        // with `shasum -a 256`). Pinned so the key never drifts between builds.
        XCTAssertEqual(MemoryDailyLog.conflictSuffix("remote"), 38_304_619)
    }

    func testDailyLogUnionRules() {
        var log = MemoryDailyLog(text: "<!-- 09 -->\nlocal\n")
        XCTAssertEqual(log.union([("09", "local")]), 0, "same timestamp + content: no-op")
        XCTAssertEqual(log.union([("10", "new")]), 1, "new timestamp added")
        XCTAssertEqual(log.union([("09", "remote")]), 1, "conflict kept under a suffix")
        XCTAssertEqual(log.union([("09", "remote")]), 0, "re-merge of the same conflict is a no-op")
        XCTAssertEqual(log.union([("09#\(MemoryDailyLog.conflictSuffix("remote"))", "remote")]), 0,
                       "a suffixed key from a peer with the same content is the same entry")
        XCTAssertEqual(log.entries.count, 3)
    }

    func testDailyLogSerializationIsNewestFirstWithPlainMarkers() {
        var log = MemoryDailyLog(text: "<!-- 2001-02-03 09:00:00 -->\nlocal\n")
        _ = log.union([("2001-02-03 09:00:00", "remote"), ("2001-02-03 11:00:00", "c")])
        XCTAssertEqual(log.serialized,
                       "<!-- 2001-02-03 11:00:00 -->\nc\n\n<!-- 2001-02-03 09:00:00 -->\nremote\n\n<!-- 2001-02-03 09:00:00 -->\nlocal\n")
        var reread = MemoryDailyLog(text: log.serialized)
        XCTAssertEqual(Set(reread.entries.values), Set(log.entries.values), "round trip keeps every entry")
        XCTAssertEqual(reread.union([("2001-02-03 09:00:00", "local"), ("2001-02-03 09:00:00", "remote")]), 0,
                       "re-merging either copy after a rewrite adds nothing")
    }

    func testDailyLogRemoteEntriesFiltering() {
        XCTAssertNil(MemoryDailyLog.remoteEntries("{}"))
        XCTAssertNil(MemoryDailyLog.remoteEntries("not json"))
        let got = MemoryDailyLog.remoteEntries(#"[{"timestamp":"09","content":" a "},{"timestamp":"10"},{"timestamp":"x\ny","content":"b"},{"timestamp":"t -->","content":"c"},{"timestamp":"11","content":"  "},7]"#)
        XCTAssertEqual(got?.map(\.timestamp), ["09"])
        XCTAssertEqual(got?.map(\.content), ["a"])
    }

    func testDailyLogEntriesJSONIsFileOrder() throws {
        let log = MemoryDailyLog(text: "<!-- 10 -->\nb\n\n<!-- 09 -->\na\n")
        let array = try XCTUnwrap(CharJSON.any(log.entriesJSON) as? [[String: String]])
        XCTAssertEqual(array, [["timestamp": "10", "content": "b"], ["timestamp": "09", "content": "a"]])
        XCTAssertEqual(MemoryDailyLog().entriesJSON, "[]")
    }

    // MARK: Provider member envelope

    func testMemberEnvelopeWireShape() {
        typealias P = ProviderRecordHydrators
        XCTAssertEqual(P.memberEnvelope(added: [:], removed: [:]), "{}")
        let a = Date(timeIntervalSince1970: 100), r = Date(timeIntervalSince1970: 200.5)
        XCTAssertEqual(P.memberEnvelope(added: ["p/m": a], removed: [:]), #"{"added":{"p\/m":100},"removed":{}}"#)
        XCTAssertEqual(P.memberEnvelope(added: ["b": a, "a": a], removed: ["c": r]),
                       #"{"added":{"a":100,"b":100},"removed":{"c":200.5}}"#)
    }

    func testMemberEnvelopeDecoding() {
        typealias P = ProviderRecordHydrators
        let empty = P.decodeMemberEnvelope(nil)
        XCTAssertTrue(empty.added.isEmpty && empty.removed.isEmpty)
        XCTAssertTrue(P.decodeMemberEnvelope("{}").added.isEmpty)
        XCTAssertTrue(P.decodeMemberEnvelope("[1]").removed.isEmpty)
        let full = P.decodeMemberEnvelope(#"{"added":{"x":10,"bad":"s","flag":true},"removed":{"y":20}}"#)
        XCTAssertEqual(full.added, ["x": Date(timeIntervalSince1970: 10)], "non-numeric times are skipped")
        XCTAssertEqual(full.removed, ["y": Date(timeIntervalSince1970: 20)])
        let bare = P.decodeMemberEnvelope(#"{"z":30}"#)
        XCTAssertEqual(bare.removed, ["z": Date(timeIntervalSince1970: 30)], "a bare map reads as removed")
        XCTAssertTrue(bare.added.isEmpty)
        let built = P.memberEnvelope(added: ["a": Date(timeIntervalSince1970: 1)], removed: ["b": Date(timeIntervalSince1970: 2)])
        XCTAssertEqual(P.decodeMemberEnvelope(built).added.keys.sorted(), ["a"])
        XCTAssertEqual(P.decodeMemberEnvelope(built).removed.keys.sorted(), ["b"])
    }

    // MARK: Entry identity

    func testEntryCanonicalIdTable() {
        typealias P = ProviderRecordHydrators
        XCTAssertEqual(P.canonicalEntryId(recordId: "i/m", providerInstanceId: "other", baseModelJson: #"{"id":"x"}"#), "i/m")
        XCTAssertEqual(P.canonicalEntryId(recordId: "uuid-1", providerInstanceId: "i", baseModelJson: #"{"id":"m"}"#), "i/m")
        XCTAssertEqual(P.canonicalEntryId(recordId: "uuid-1", providerInstanceId: "", baseModelJson: #"{"id":"m"}"#), "uuid-1")
        XCTAssertEqual(P.canonicalEntryId(recordId: "uuid-1", providerInstanceId: "i", baseModelJson: #"{"id":""}"#), "uuid-1")
        XCTAssertEqual(P.canonicalEntryId(recordId: "uuid-1", providerInstanceId: "i", baseModelJson: "garbage"), "uuid-1")
        XCTAssertEqual(P.aliasPairs(recordId: "uuid-1", legacyUuid: "old", canonical: "i/m"), ["uuid-1": "i/m", "old": "i/m"])
        XCTAssertEqual(P.aliasPairs(recordId: "i/m", legacyUuid: nil, canonical: "i/m"), [:])
        XCTAssertEqual(P.aliasPairs(recordId: "uuid-1", legacyUuid: nil, canonical: "uuid-1"), [:], "no composite, nothing to learn")
    }

    // MARK: Ids and readers

    func testPathSafetyTables() {
        for bad in ["", ".", "..", "a/b", "a\\b", "a\0b"] { XCTAssertFalse(HydratorIDs.isPathSafe(bad), bad) }
        for good in ["abc", "char-sync-1", "F00D_1", "名前"] { XCTAssertTrue(HydratorIDs.isPathSafe(good), good) }
        for good in ["workspace/a.txt", "attachments/x/y.png", "browser/b", "offloads/o"] {
            XCTAssertTrue(HydratorIDs.isSyncedRelativePath(good), good)
        }
        for bad in ["workspace", "workspace/", "workspace/../../x", "other/a.txt", "/workspace/a", "workspace//a", "workspace/./a"] {
            XCTAssertFalse(HydratorIDs.isSyncedRelativePath(bad), bad)
        }
        XCTAssertTrue(HydratorIDs.isDayKey("2026-10-24"))
        for bad in ["2026-1-24", "../x", "2026/10/24", "２０２６-10-24", "2026-10-24.md"] { XCTAssertFalse(HydratorIDs.isDayKey(bad), bad) }
    }

    @MainActor
    func testEnvVarReader() {
        let ok = StoreRecordHydrators.inboundEnvVar(rec("EnvVarItem", "e", ["entryId": .string("e"), "key": .string("API_KEY"),
                                                                          "valueB64": .string(Data("v".utf8).base64EncodedString()),
                                                                          "updatedAt": .date(t0)]), now: t0)
        XCTAssertEqual(ok, .init(id: "e", key: "API_KEY", value: "v", note: "", createdAt: t0, updatedAt: t0))
        let badBase64 = StoreRecordHydrators.inboundEnvVar(rec("EnvVarItem", "e", ["entryId": .string("e"), "key": .string("K"),
                                                                                 "valueB64": .string("%%%")]))
        XCTAssertEqual(badBase64?.value, "", "invalid base64 → empty (local value kept)")
        let notUTF8 = StoreRecordHydrators.inboundEnvVar(rec("EnvVarItem", "e", ["entryId": .string("e"), "key": .string("K"),
                                                                               "valueB64": .string(Data([0xFF, 0xFE]).base64EncodedString())]))
        XCTAssertEqual(notUTF8?.value, "")
        XCTAssertNil(StoreRecordHydrators.inboundEnvVar(rec("EnvVarItem", "e", ["key": .string("K")])), "no entryId")
        XCTAssertNil(StoreRecordHydrators.inboundEnvVar(rec("EnvVarItem", "e", ["entryId": .string("e")])), "no key")
        XCTAssertNil(StoreRecordHydrators.inboundEnvVar(rec("EnvVarItem", "e", ["entryId": .string("e"), "key": .string("A=B; rm")])),
                     "a key the store never accepts is refused")
    }

    @MainActor
    func testSessionReaderDefaultsAndFolderPresence() throws {
        let bare = try XCTUnwrap(ChatRecordHydrators.inboundSession(rec("SessionV2", "s", ["sessionId": .string("s")]), now: t0))
        XCTAssertEqual(bare.session.modelId, "unknown")
        XCTAssertEqual(bare.session.createdAt, t0)
        XCTAssertTrue(bare.memoryEnabled)
        XCTAssertFalse(bare.hasFolderField)
        let nulled = try XCTUnwrap(ChatRecordHydrators.inboundSession(rec("SessionV2", "s", ["sessionId": .string("s"), "folderId": .null,
                                                                                             "memoryEnabled": .int(0)])))
        XCTAssertTrue(nulled.hasFolderField)
        XCTAssertNil(nulled.folderId)
        XCTAssertFalse(nulled.memoryEnabled)
        let wrongKind = try XCTUnwrap(ChatRecordHydrators.inboundSession(rec("SessionV2", "s", ["sessionId": .string("s"), "folderId": .int(3)])))
        XCTAssertFalse(wrongKind.hasFolderField, "a folderId of another kind is not an ungroup")
        XCTAssertNil(ChatRecordHydrators.inboundSession(rec("SessionV2", "x", ["sessionId": .string("../x")])), "unsafe id refused")
    }

    @MainActor
    func testMarkerAndFolderReaders() throws {
        let m = try XCTUnwrap(ChatRecordHydrators.inboundMarker(rec("CompactMarkerV2", "m", ["markerId": .string("m"), "sessionId": .string("s")]), now: t0))
        XCTAssertEqual(m.summary, "")
        XCTAssertEqual(m.version, 1)
        XCTAssertEqual(m.createdAt, t0)
        XCTAssertNil(ChatRecordHydrators.inboundMarker(rec("CompactMarkerV2", "m", ["markerId": .string("m")])))
        let f = try XCTUnwrap(ChatRecordHydrators.inboundFolder(rec("FolderV2", "f", ["folderId": .string("f"), "name": .string("N")]), now: t0))
        XCTAssertEqual(f.origin, "manual")
        XCTAssertEqual(f.sortIndex, 0)
        XCTAssertEqual(f.updatedAt, t0, "clock falls back to the record clock")
        XCTAssertNil(ChatRecordHydrators.inboundFolder(rec("FolderV2", "f", ["folderId": .string("f"), "name": .string("")])))
    }

    func testDeviceReader() throws {
        let d = try XCTUnwrap(StoreRecordHydrators.inboundDevice(rec("SyncDeviceV2", "d", ["deviceId": .string("d"),
                                                                                         "uploadTypes": .string(",skills,,memory")]), now: t0))
        XCTAssertEqual(d.deviceName, "Unknown")
        XCTAssertEqual(d.zoneName, "senko-devices")
        XCTAssertEqual(d.lastSeen, t0)
        XCTAssertEqual(d.uploadTypes, ["skills", "memory"])
        XCTAssertNil(StoreRecordHydrators.inboundDevice(rec("SyncDeviceV2", "d", [:])))
    }

    func testLegacyMCPDecomposition() {
        let json = #"{"mcpServers":{"b":{"url":"https://x/y","updatedAt":200,"createdAt":100},"a":{"command":"run"},"bad":5,"":{}}}"#
        let got = StoreRecordHydrators.legacyMCPServers(json, recordClock: t0)
        XCTAssertEqual(got.map(\.name), ["a", "b"])
        XCTAssertEqual(got[0].entryJson, #"{"command":"run"}"#)
        XCTAssertEqual(got[0].createdAt, t0)
        XCTAssertEqual(got[0].updatedAt, t0)
        XCTAssertEqual(got[1].entryJson, #"{"createdAt":100,"updatedAt":200,"url":"https://x/y"}"#, "sorted keys, slashes unescaped")
        XCTAssertEqual(got[1].createdAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(got[1].updatedAt, Date(timeIntervalSince1970: 200))
        XCTAssertTrue(StoreRecordHydrators.legacyMCPServers("[]", recordClock: t0).isEmpty)
    }

    func testProviderV3KillSwitch() {
        let snapshot = SyncDefaultsSnapshot(keys: [ProviderV3Bootstrap.enabledKey])
        defer { snapshot.restore() }
        snapshot.clear()
        XCTAssertTrue(ProviderV3Bootstrap.isEnabled, "absent → on")
        ProviderV3Bootstrap.setEnabled(false)
        XCTAssertFalse(ProviderV3Bootstrap.isEnabled)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "cloudSync.providerV3.enabled") as? Bool, false)
        ProviderV3Bootstrap.setEnabled(true)
        XCTAssertTrue(ProviderV3Bootstrap.isEnabled)
    }

    // MARK: Session file apply

    func testSessionFileApplyKeepsNewerLocalAndStampsCopyTime() throws {
        let dir = CharTemp.directory("hydr-file")
        let source = dir.appendingPathComponent("remote.bin")
        try Data("remote".utf8).write(to: source)
        try FileManager.default.setAttributes([.modificationDate: t0], ofItemAtPath: source.path)
        let target = dir.appendingPathComponent("s/workspace/a.txt")

        XCTAssertTrue(ChatRecordHydrators.applySessionFile(from: source, to: target, remoteClock: t0))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "remote")
        let stamped = try XCTUnwrap(HydratorFiles.mtime(target))
        XCTAssertGreaterThan(stamped, Date().addingTimeInterval(-60), "mtime is the copy time, not the asset's")

        try Data("local".utf8).write(to: target)
        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: target.path)
        XCTAssertFalse(ChatRecordHydrators.applySessionFile(from: source, to: target, remoteClock: now.addingTimeInterval(-5.5)))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "local")
        XCTAssertTrue(ChatRecordHydrators.applySessionFile(from: source, to: target, remoteClock: now.addingTimeInterval(-5)))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "remote", "exactly 5 s newer is within the slack")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
        XCTAssertEqual(leftovers, ["a.txt"], "no staged temp files left behind")

        let missing = dir.appendingPathComponent("nope.bin")
        XCTAssertFalse(ChatRecordHydrators.applySessionFile(from: missing, to: target, remoteClock: now))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "remote", "a failed copy leaves the file in place")
    }

    func testSessionFileBuilderRefusesUnsafeIds() {
        let base = CharTemp.directory("hydr-build")
        XCTAssertNil(ChatRecordHydrators.buildSessionFile(id: "nocolon", base: base, maxBytes: 10))
        XCTAssertNil(ChatRecordHydrators.buildSessionFile(id: "../x:workspace/a", base: base, maxBytes: 10))
        XCTAssertNil(ChatRecordHydrators.buildSessionFile(id: "s:workspace/../../a", base: base, maxBytes: 10))
        XCTAssertNil(ChatRecordHydrators.buildSessionFile(id: "s:workspace/missing.txt", base: base, maxBytes: 10))
    }
}

// MARK: - Provider builders (wire goldens)

/// Provider v3 builders from raw database rows to the CKRecord a peer
/// receives (icloud-sync spec §3.4, §6.9; scenario 1).
@MainActor
final class SyncProviderBuilderGoldenTests: XCTestCase {
    typealias T = ICloudSharedZoneTransport
    typealias P = ProviderRecordHydrators

    override func setUp() async throws {
        SyncedTypesBootstrap.registerAll()
    }

    private func wire(_ p: PortableRecord) throws -> CKRecord {
        try XCTUnwrap(T.buildOutbound(SyncOutboundBatch(records: [p], deletes: []), cache: [:]).records.first)
    }

    func testInstanceGolden() throws {
        let row: [String: Any] = ["id": "i1", "label": "Mine", "provider_type": "openAI", "credential_type": Optional<String>.none as Any,
                                  "custom_base_url": Optional<String>.none as Any, "append_v1_suffix": false,
                                  "image_endpoint_mode": "auto", "image_endpoint_resolved": Optional<String>.none as Any,
                                  "is_enabled": true, "sort_order": 3, "secret_blob": Optional<String>.none as Any,
                                  "secret_kind": Optional<String>.none as Any, "secret_updated_at": Optional<Double>.none as Any,
                                  "created_at": 100.0, "updated_at": 200.0, "extras_json": Optional<String>.none as Any,
                                  "custom_user_agent": "UA", "azure_mode": true]
        let r = try wire(P.buildInstance(id: "i1", row: P.Row(values: row)))
        XCTAssertEqual(r.recordID.recordName, "ProviderInstanceV3:i1")
        XCTAssertEqual(r.recordID.zoneID.zoneName, "senko-secrets")
        XCTAssertEqual(CKWire.shape(r), ["appendV1Suffix=int", "azureMode=int", "createdAt=date", "customUserAgent=string",
                                         "imageEndpointMode=string", "isEnabled=int", "label=string", "providerType=string",
                                         "sortOrder=int", "syncSchemaVersion=int", "updatedAt=date"],
                       "no id field; nil optionals absent")
        XCTAssertEqual(r["appendV1Suffix"] as? Int, 0)
        XCTAssertEqual(r["azureMode"] as? Int, 1)
        XCTAssertEqual(r["updatedAt"] as? Date, Date(timeIntervalSince1970: 200))
    }

    func testInstanceDefaultsAndNonFiniteDates() throws {
        let p = P.buildInstance(id: "i2", row: P.Row(values: ["created_at": Double.infinity, "secret_updated_at": Double.nan]))
        XCTAssertEqual(p.int("appendV1Suffix"), 1)
        XCTAssertEqual(p.int("isEnabled"), 1)
        XCTAssertEqual(p.int("azureMode"), 0)
        XCTAssertEqual(p.date("createdAt"), Date(timeIntervalSince1970: 0), "non-finite → epoch")
        XCTAssertEqual(p.date("updatedAt"), Date(timeIntervalSince1970: 0), "missing → epoch")
        XCTAssertEqual(p.date("secretUpdatedAt"), Date(timeIntervalSince1970: 0))
    }

    func testEntryGolden() throws {
        let row: [String: Any] = ["id": "uuid-9", "provider_instance_id": "i1", "base_model_json": #"{"id":"m"}"#,
                                  "overrides_json": Optional<String>.none as Any, "is_custom": true, "is_hidden": false,
                                  "user_modified_at": 50.0, "sort_order": 1, "updated_at": 60.0,
                                  "extras_json": Optional<String>.none as Any]
        let r = try wire(P.buildEntry(id: "uuid-9", row: P.Row(values: row)))
        XCTAssertEqual(r.recordID.recordName, "ProviderModelEntryV3:uuid-9")
        XCTAssertEqual(CKWire.shape(r), ["baseModelJson=string", "isCustom=int", "isHidden=int", "providerInstanceId=string",
                                         "sortOrder=int", "syncSchemaVersion=int", "updatedAt=date", "userModifiedAt=date"],
                       "legacyUuid stays absent (no uuid column, providers R12)")
    }

    func testGroupGoldenCarriesTheEnvelope() throws {
        let row: [String: Any] = ["id": "g1", "name": "Coding", "strategy": "fallback", "fallback_strategy": "limited",
                                  "default_thinking_level": Optional<String>.none as Any, "context_limit_tokens": 8000,
                                  "context_limit_remembered": Optional<Int>.none as Any, "member_entry_ids_json": #"["i1/m"]"#,
                                  "sort_order": 0, "updated_at": 70.0, "extras_json": Optional<String>.none as Any,
                                  "removed_members_json": #"{"x":5}"#, "added_members_json": #"{"i1/m":4}"#]
        let r = try wire(P.buildGroup(id: "g1", row: P.Row(values: row)))
        XCTAssertEqual(CKWire.shape(r), ["contextLimitTokens=int", "fallbackStrategy=string", "memberEntryIdsJson=string",
                                         "name=string", "removedMembersJson=string", "sortOrder=int", "strategy=string",
                                         "syncSchemaVersion=int", "updatedAt=date"])
        XCTAssertEqual(r["removedMembersJson"] as? String, #"{"added":{"i1\/m":4},"removed":{"x":5}}"#)
        let empty = P.buildGroup(id: "g2", row: P.Row(values: ["removed_members_json": "{}", "added_members_json": "{}"]))
        XCTAssertEqual(empty.string("removedMembersJson"), "{}")
    }

    func testThinkingRuleGolden() throws {
        let row: [String: Any] = ["id": "r1", "instance_id": "i1", "sort_order": 2, "scope_kind": "modelPattern",
                                  "scope_pattern": "gpt-*", "wire_format_json": #"{"k":1}"#, "label": "L",
                                  "created_at": 1.0, "updated_at": 2.0]
        let r = try wire(P.buildThinkingRule(id: "r1", row: P.Row(values: row)))
        XCTAssertEqual(r.recordID.zoneID.zoneName, "senko-secrets")
        XCTAssertEqual(CKWire.shape(r), ["createdAt=date", "instanceId=string", "label=string", "scopeKind=string",
                                         "scopePattern=string", "sortOrder=int", "syncSchemaVersion=int", "updatedAt=date",
                                         "wireFormatJson=string"])
        XCTAssertEqual(r["wireFormatJson"] as? String, #"{"k":1}"#, "opaque passthrough")
    }
}

// MARK: - Merges through the registry

/// Merge rules driven through `SyncCoreHydrators.shared`, against the app's
/// own stores with fresh ids (icloud-sync spec §6; scenario 11). Covers the
/// guards the characterization suite doesn't: pending local uploads, record
/// tombstones, unsafe ids, the provider kill switch and the provider v3 DB
/// path.
@MainActor
final class SyncHydratorMergeTests: XCTestCase {
    private var snapshot: SyncDefaultsSnapshot!
    private var sessions: [String] = []
    private var envIds: [String] = []
    private var mcpNames: [String] = []
    private var memoryFiles: [URL: Data?] = [:]
    private var zoneBefore = ""
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private var h: SyncCoreHydrators { SyncCoreHydrators.shared }
    private var store: ChatStore { ChatStore.shared }

    override func setUp() async throws {
        snapshot = SyncDefaultsSnapshot(keys: UploadPolicy.Category.allCases.map(\.defaultsKey) + [ProviderV3Bootstrap.enabledKey,
                                                                                               "cloudSync.v2.enabled"])
        for c in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(c, true) }
        UserDefaults.standard.set(false, forKey: "cloudSync.v2.enabled")
        SyncedTypesBootstrap.registerAll()
        // A fresh install's first schema pass skips sync_dirty_records.priority /
        // created_at and sync_devices.upload_types (pinned quirk, see
        // ChatStoreSchemaMigrationTests); a clean simulator's host app has only
        // opened the shared DB once, so give it the second pass.
        await store.reloadDatabase()
        await ChatStoreSyncHydrators.registerAll()
        zoneBefore = await store.syncZoneName
    }

    override func tearDown() async throws {
        for id in sessions {
            await store.deleteSessionLocalOnly(id)
            try? FileManager.default.removeItem(at: CharDB.senkoBase.appendingPathComponent(id))
        }
        for id in envIds {
            EnvVarStore.shared.applyRemoteDeletion(id: id)
            await store.clearDirtyRecord(recordName: "EnvVarItem:\(id)")
        }
        for name in mcpNames {
            MCPStore.shared.applyRemoteServerDeletion(name: name)
            await store.clearDirtyRecord(recordName: "MCPServerItem:\(name)")
        }
        for (url, data) in memoryFiles {
            if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
        }
        await store.setSyncZoneName(zoneBefore)
        snapshot.restore()
    }

    private func rec(_ type: String, _ id: String, _ fields: [String: PortableFieldValue],
                     assets: [String: PortableAsset] = [:]) -> PortableRecord {
        PortableRecord(id: SyncRecordID(type: type, id: id), fields: fields, assets: assets, updatedAt: t0)
    }

    // MARK: Env vars

    private func envRecord(_ id: String, key: String, value: String, at: TimeInterval) -> PortableRecord {
        rec("EnvVarItem", id, ["entryId": .string(id), "key": .string(key),
                               "valueB64": .string(Data(value.utf8).base64EncodedString()),
                               "updatedAt": .date(t0.addingTimeInterval(at))])
    }

    func testEnvVarPendingUploadWins() async {
        let id = "s4-env-\(UUID().uuidString)"
        envIds.append(id)
        let key = "S4_\(UUID().uuidString.prefix(8).replacingOccurrences(of: "-", with: "_"))"
        await store.setSyncZoneName("device-s4-test")
        await store.markDirty(recordType: "EnvVarItem", recordId: id)
        let pending = await store.hasPendingUpsert(recordType: "EnvVarItem", recordId: id)
        XCTAssertTrue(pending)
        await h.mergeRemote(envRecord(id, key: key, value: "remote", at: 0))
        XCTAssertNil(EnvVarStore.shared.entry(id: id), "a pending local upload keeps the inbound copy out")

        await store.clearDirtyRecord(recordName: "EnvVarItem:\(id)")
        await h.mergeRemote(envRecord(id, key: key, value: "remote", at: 0))
        XCTAssertEqual(EnvVarStore.shared.entry(id: id)?.key, key)
        XCTAssertEqual(EnvVarStore.loadValueSync(forKey: key), "remote")

        await store.markDirty(recordType: "EnvVarItem", recordId: id, operation: "delete")
        let afterDelete = await store.hasPendingUpsert(recordType: "EnvVarItem", recordId: id)
        XCTAssertFalse(afterDelete, "a queued delete is not a pending upsert")
    }

    func testEnvVarTombstoneEdge() async {
        let id = "s4-env-\(UUID().uuidString)"
        envIds.append(id)
        await store.recordDeletedRecordTombstone(type: "EnvVarItem", id: id, at: t0)
        await h.mergeRemote(envRecord(id, key: "S4_TOMB", value: "v", at: 5))
        XCTAssertNil(EnvVarStore.shared.entry(id: id), "≤ deleted_at + 5 s is the deleted copy echoing")
        await h.mergeRemote(envRecord(id, key: "S4_TOMB", value: "v", at: 6))
        XCTAssertNotNil(EnvVarStore.shared.entry(id: id))
        await h.applyRemoteDeletion(SyncRecordID(type: "EnvVarItem", id: id))
        XCTAssertNil(EnvVarStore.shared.entry(id: id))
    }

    // MARK: MCP

    func testMCPItemAndLegacyGuards() async {
        let name = "s4-mcp-\(UUID().uuidString.prefix(8))"
        mcpNames.append(name)
        let entry = #"{"url":"https://example.com/mcp"}"#
        await store.recordDeletedRecordTombstone(type: "MCPServerItem", id: name, at: t0)
        let legacy = #"{"mcpServers":{"\#(name)":{"url":"https://example.com/mcp","updatedAt":\#(t0.timeIntervalSince1970 + 1)}}}"#
        await h.mergeRemote(rec("MCPServersV2", "mcp-servers", ["serversJson": .string(legacy), "updatedAt": .date(t0)]))
        XCTAssertFalse(MCPStore.shared.servers.contains { $0.id == name }, "the legacy record can't revive a deleted server")

        await h.mergeRemote(rec("MCPServerItem", name, ["serverName": .string(name), "entryJson": .string(entry),
                                                       "updatedAt": .date(t0.addingTimeInterval(4))]))
        XCTAssertFalse(MCPStore.shared.servers.contains { $0.id == name })

        await store.setSyncZoneName("device-s4-test")
        await store.markDirty(recordType: "MCPServerItem", recordId: name)
        await h.mergeRemote(rec("MCPServerItem", name, ["serverName": .string(name), "entryJson": .string(entry),
                                                       "updatedAt": .date(t0.addingTimeInterval(60))]))
        XCTAssertFalse(MCPStore.shared.servers.contains { $0.id == name }, "pending local upload wins")
        await store.clearDirtyRecord(recordName: "MCPServerItem:\(name)")
        await h.mergeRemote(rec("MCPServerItem", name, ["serverName": .string(name), "entryJson": .string(entry),
                                                       "updatedAt": .date(t0.addingTimeInterval(60))]))
        XCTAssertTrue(MCPStore.shared.servers.contains { $0.id == name })
        await h.applyRemoteDeletion(SyncRecordID(type: "MCPServerItem", id: name))
        XCTAssertFalse(MCPStore.shared.servers.contains { $0.id == name })
    }

    // MARK: Unsafe ids

    func testUnsafeIdsNeverTouchTheFileSystem() async throws {
        let escapee = "s4-escape-\(UUID().uuidString)"
        await h.mergeRemote(rec("SessionV2", "../\(escapee)", ["sessionId": .string("../\(escapee)")]))
        let inserted = await store.getSession("../\(escapee)")
        XCTAssertNil(inserted)

        let sid = "char-sync-\(UUID().uuidString)"
        sessions.append(sid)
        let remote = SyncTempFile.make(bytes: 3, name: "r.txt")
        for path in ["workspace/../../\(escapee).txt", "other/\(escapee).txt"] {
            await h.mergeRemote(rec("SessionFileV2", "\(sid):\(path)",
                                    ["sessionId": .string(sid), "relativePath": .string(path), "updatedAt": .date(t0)],
                                    assets: ["asset": PortableAsset(key: "asset", fileURL: remote, size: 3, mimeType: nil)]))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: CharDB.senkoChat.appendingPathComponent("\(escapee).txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: CharDB.senkoBase.appendingPathComponent("\(sid)/other").path))

        await h.mergeRemote(rec("SkillV2", "../\(escapee)", ["skillId": .string("../\(escapee)"), "bodyText": .string("x")]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SenkoPaths.skills.deletingLastPathComponent()
            .appendingPathComponent(escapee).path))

        await h.mergeRemote(rec("MemoryDailyV2", "../\(escapee)", ["dateKey": .string("../\(escapee)"),
                                                                   "entriesJson": .string(#"[{"timestamp":"t","content":"c"}]"#)]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AIChatViewModel.senkoMemoryPersistentDir.deletingLastPathComponent()
            .appendingPathComponent("\(escapee).md").path))
    }

    // MARK: Skills

    func testSkillTombstoneRefusesInbound() async {
        let id = "s4-skill-\(UUID().uuidString.prefix(8).lowercased())"
        await store.recordDeletedRecordTombstone(type: "Skill", id: id, at: t0)
        await h.mergeRemote(rec("SkillV2", id, ["skillId": .string(id), "bodyText": .string("---\nname: \(id)\n---\nbody"),
                                               "updatedAt": .date(t0.addingTimeInterval(2))]))
        XCTAssertFalse(SkillStore.shared.skills.contains { $0.id == id })
        XCTAssertFalse(FileManager.default.fileExists(atPath: SkillStore.shared.skillDirectoryURL(for: id).path))
    }

    // MARK: Memory

    private func memoryURL(_ name: String) -> URL {
        let url = AIChatViewModel.senkoMemoryPersistentDir.appendingPathComponent(name)
        if memoryFiles.index(forKey: url) == nil { memoryFiles[url] = try? Data(contentsOf: url) }
        return url
    }

    func testMemoryDailyEmptyUnionWritesNothing() async {
        let url = memoryURL("2001-02-04.md")
        try? FileManager.default.removeItem(at: url)
        await h.mergeRemote(rec("MemoryDailyV2", "2001-02-04", ["dateKey": .string("2001-02-04"), "entriesJson": .string("[]")]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "nothing to write → no empty file")
    }

    func testMemoryNotificationOnlyWhenWritten() async throws {
        let url = memoryURL("2001-02-05.md")
        try? FileManager.default.removeItem(at: url)
        let posts = PostCounter()
        let token = NotificationCenter.default.addObserver(forName: .memoryFilesDidChange, object: nil, queue: nil) { _ in posts.bump() }
        defer { NotificationCenter.default.removeObserver(token) }
        let record = rec("MemoryDailyV2", "2001-02-05", ["dateKey": .string("2001-02-05"),
                                                         "entriesJson": .string(#"[{"timestamp":"2001-02-05 09:00:00","content":"a"}]"#)])
        await h.mergeRemote(record)
        await h.mergeRemote(record)
        XCTAssertEqual(posts.value, 1)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "<!-- 2001-02-05 09:00:00 -->\na\n")
    }

    // MARK: Messages

    func testMessageRequiredFieldsAndCreatedAtClock() async {
        let sid = "char-sync-\(UUID().uuidString)"
        sessions.append(sid)
        await h.mergeRemote(rec("SessionV2", sid, ["sessionId": .string(sid)]))
        let mid = "s4-msg-\(UUID().uuidString)"
        func m(_ text: String, created: TimeInterval, updated: TimeInterval?) -> PortableRecord {
            let parts = String(decoding: try! JSONEncoder().encode([ContentPart.text(text)]), as: UTF8.self)
            var f: [String: PortableFieldValue] = ["messageId": .string(mid), "sessionId": .string(sid), "role": .string("user"),
                                                   "partsJson": .string(parts),
                                                   "createdAt": .date(t0.addingTimeInterval(created))]
            if let updated { f["updatedAt"] = .date(t0.addingTimeInterval(updated)) }
            return rec("MessageV2", mid, f)
        }
        var missingRole = m("x", created: 0, updated: nil)
        missingRole.fields["role"] = nil
        await h.mergeRemote(missingRole)
        var got = await store.loadSingleMessage(id: mid)
        XCTAssertNil(got, "role is required")

        await h.mergeRemote(m("one", created: 10, updated: nil))
        got = await store.loadSingleMessage(id: mid)
        XCTAssertNotNil(got)
        let clock = await store.messageUpdatedAt(id: mid)
        XCTAssertEqual(clock, t0.addingTimeInterval(10), "no updatedAt → compared and stored on createdAt")
        await h.mergeRemote(m("two", created: 10, updated: 20))
        let newer = await store.messageUpdatedAt(id: mid)
        XCTAssertEqual(newer, t0.addingTimeInterval(20))
        await h.applyRemoteDeletion(SyncRecordID(type: "MessageV2", id: mid))
        got = await store.loadSingleMessage(id: mid)
        XCTAssertNil(got)
    }

    // MARK: Provider kill switch

    func testProviderConfigV2IsDroppedWhileV3IsOn() async throws {
        let instanceId = "s4-inst-\(UUID().uuidString)"
        defer { ProviderKeychainHelper.deleteAPIKey(instanceId: instanceId) }
        let secrets = #"[{"instanceId":"\#(instanceId)","apiKey":"\#(Data("sk-s4".utf8).base64EncodedString())","updatedAt":1}]"#
        let record = rec("ProviderConfigV2", "provider-config", ["configJson": .string("not json"), "secretsJson": .string(secrets)])

        ProviderV3Bootstrap.setEnabled(true)
        await h.mergeRemote(record)
        XCTAssertNil(ProviderKeychainHelper.loadAPIKey(instanceId: instanceId), "v3 on: the whole-file record is ignored")

        ProviderV3Bootstrap.setEnabled(false)
        await h.mergeRemote(record)
        XCTAssertEqual(ProviderKeychainHelper.loadAPIKey(instanceId: instanceId), "sk-s4",
                       "v3 off: merged (decode fails) and secrets still imported")
    }

    // MARK: Provider v3 database path

    func testProviderV3EntryIdentityAliasAndDualDelete() async throws {
        guard let db = ProviderConfigStore.shared.db else { throw XCTSkip("provider database not open in this host") }
        let hydrators = SyncCoreHydrators()
        let refresher = ProviderSyncRefresher(apply: { _ in })
        ProviderRecordHydrators.register(into: hydrators, store: store, refresher: refresher)
        let instanceId = "s4-inst-\(UUID().uuidString)"
        addTeardownBlock { await db.deleteInstanceRow(id: instanceId) }

        await store.recordDeletedRecordTombstone(type: "ProviderInstanceV3", id: instanceId, at: t0)
        let instance = rec("ProviderInstanceV3", instanceId, ["label": .string("S4"), "providerType": .string("openAI"),
                                                              "updatedAt": .date(t0.addingTimeInterval(3))])
        await hydrators.mergeRemote(instance)
        var row = await db.syncRecord(.instance, id: instanceId)
        XCTAssertNil(row, "tombstoned instance refused")

        var later = instance
        later.fields["updatedAt"] = .date(t0.addingTimeInterval(10))
        await hydrators.mergeRemote(later)
        row = await db.syncRecord(.instance, id: instanceId)
        XCTAssertEqual(row?.string("label"), "S4")
        XCTAssertEqual(row?.int("appendV1Suffix"), 1, "absent appendV1Suffix defaults to 1")

        let uuid = UUID().uuidString
        let composite = "\(instanceId)/s4-model"
        await hydrators.mergeRemote(rec("ProviderModelEntryV3", uuid, ["providerInstanceId": .string(instanceId),
                                                                      "baseModelJson": .string(#"{"id":"s4-model","name":"S4"}"#),
                                                                      "updatedAt": .date(t0.addingTimeInterval(11))]))
        let underComposite = await db.syncRecord(.entry, id: composite)
        let underUuid = await db.syncRecord(.entry, id: uuid)
        XCTAssertNotNil(underComposite, "row upserted under <instance>/<modelId>")
        XCTAssertNil(underUuid)
        XCTAssertEqual(ProviderConfigStore.shared.canonicalEntryId(forLegacy: uuid), composite, "uuid alias learned")

        await hydrators.applyRemoteDeletion(SyncRecordID(type: "ProviderModelEntryV3", id: uuid))
        let gone = await db.syncRecord(.entry, id: composite)
        XCTAssertNil(gone, "a delete by uuid also removes the canonical row")

        await hydrators.mergeRemote(rec("ProviderThinkingRuleV3", "s4-rule-\(UUID().uuidString)",
                                        ["instanceId": .string("s4-missing-\(UUID().uuidString)"), "label": .string("x")]))
        XCTAssertGreaterThanOrEqual(refresher.requestCount, 3, "instance, entry and delete each ask for a refresh")
        await refresher.settle()
        XCTAssertEqual(refresher.appliedCount, 1, "the burst is coalesced into one refresh")
    }
}
