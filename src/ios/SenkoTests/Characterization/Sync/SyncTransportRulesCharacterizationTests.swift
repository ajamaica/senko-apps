import CloudKit
import XCTest
@testable import Senko

/// Transport rules that need no CloudKit account: zone names and map,
/// record-name validity, the outbound builder, batch cutting, the CKError
/// outcome table, the recent-window poll cutoff and anchoring (fake clock and
/// a private defaults suite) and the failure backoff
/// (icloud-sync spec §3.2–§3.3, §4.2–§4.7; scenarios 4–8).
@MainActor
final class SyncTransportRulesCharacterizationTests: XCTestCase {
    typealias T = ICloudSharedZoneTransport

    // MARK: - Names and zones (scenario 5)

    func testContainerAndZoneNames() {
        XCTAssertEqual(T.containerIdentifier, "iCloud.com.usesenko.app")
        XCTAssertEqual(T.sharedZoneName, "senko-shared")
        XCTAssertEqual(T.devicesZoneName, "senko-devices")
        XCTAssertEqual(T.secretsZoneName, "senko-secrets")
        XCTAssertEqual(T.legacyZoneNames, ["minis-shared", "minis-devices", "minis-secrets"])
    }

    func testZoneMap() {
        let shared = ["SessionV2", "MessageV2", "CompactMarkerV2", "SessionFileV2", "FolderV2", "SkillV2",
                      "SoulV2", "MemoryGlobalV2", "MemoryDailyV2"]
        let secrets = ["ProviderConfigV2", "EnvVarV2", "EnvVarItem", "ProviderInstanceV3", "ProviderModelEntryV3",
                       "ProviderModelGroupV3", "ProviderThinkingRuleV3", "MCPServersV2", "MCPServerItem"]
        for t in shared { XCTAssertEqual(T.zoneName(forRecordType: t), "senko-shared", t) }
        for t in secrets { XCTAssertEqual(T.zoneName(forRecordType: t), "senko-secrets", t) }
        XCTAssertEqual(T.zoneName(forRecordType: "SyncDeviceV2"), "senko-devices")
        for t in ["Session", "Message", "Unknown", "SessionV3", ""] { XCTAssertNil(T.zoneName(forRecordType: t), t) }
    }

    // MARK: - Record-name validator (scenario 4)

    func testRecordNameValidatorTable() {
        let cjk85 = String(repeating: "文", count: 85)   // 255 UTF-8 bytes
        let cases: [(String, Bool, String)] = [
            ("", false, "empty"),
            (String(repeating: "a", count: 255), true, "255 bytes"),
            (String(repeating: "a", count: 256), false, "256 bytes"),
            (cjk85, true, "85 CJK = 255 bytes"),
            (cjk85 + "文", false, "86 CJK = 258 bytes"),
            ("_x", false, "leading underscore"),
            ("T:", false, "trailing colon"),
            ("T:a\u{0}b", false, "NUL"),
            ("T:a\tb", false, "tab"),
            ("T:a\u{7F}b", false, "DEL"),
            ("T:a\u{1F}b", false, "unit separator"),
            ("SessionFileV2:s1:workspace/a b/c.txt", true, "slash and space"),
            ("SessionFileV2:s1:workspace/👨‍👩‍👧‍👦.png", true, "emoji"),
            ("MessageV2:x_", true, "trailing underscore"),
            ("T:a\u{80}b", true, "C1 control is allowed"),
        ]
        for (name, ok, label) in cases {
            XCTAssertEqual(T.isValidCKRecordName(name), ok, label)
        }
    }

    func testEscapeForLog() {
        XCTAssertEqual(T.escapeForLog("T:a\u{0}\"\\é"), "\"T:a\\u0000\\u0022\\u005C\\u00E9\"")
        let long = String(repeating: "x", count: 70)
        XCTAssertEqual(T.escapeForLog(long), "\"" + String(repeating: "x", count: 64) + "\\u2026\"")
    }

    func testParseRecordNameSplitsOnFirstColon() {
        XCTAssertEqual(T.parseRecordName("SessionFileV2:s1:workspace/a:b.txt"),
                       SyncRecordID(type: "SessionFileV2", id: "s1:workspace/a:b.txt"))
        XCTAssertEqual(T.parseRecordName("nocolon"), SyncRecordID(type: "Unknown", id: "nocolon"))
        XCTAssertEqual(SyncRecordID(type: "MessageV2", id: "m:1").description, "MessageV2:m:1")
    }

    // MARK: - Outbound builder (scenarios 3, 5)

    func testOutboundSkipsUnmappedDuplicateAndInvalidNames() {
        func p(_ type: String, _ id: String) -> PortableRecord {
            PortableRecord(id: SyncRecordID(type: type, id: id), fields: ["title": .string(id)], updatedAt: Date())
        }
        let batch = SyncOutboundBatch(
            records: [p("SessionV2", "a"), p("SessionV2", "a"), p("Session", "b"), p("SessionV2", ""),
                      p("SyncDeviceV2", "d1"), p("ProviderInstanceV3", "i1")],
            deletes: [SyncRecordID(type: "MessageV2", id: "m1"), SyncRecordID(type: "Message", id: "m2"),
                      SyncRecordID(type: "MessageV2", id: "")])
        let built = T.buildOutbound(batch, cache: [:])
        XCTAssertEqual(built.records.map { "\($0.recordID.recordName)@\($0.recordID.zoneID.zoneName)" },
                       ["SessionV2:a@senko-shared", "SyncDeviceV2:d1@senko-devices", "ProviderInstanceV3:i1@senko-secrets"])
        XCTAssertEqual(built.records.map(\.recordType), ["SessionV2", "SyncDeviceV2", "ProviderInstanceV3"])
        XCTAssertEqual(built.saveIDs.map(\.recordName), built.records.map(\.recordID.recordName))
        XCTAssertEqual(built.deletes.map { "\($0.recordName)@\($0.zoneID.zoneName)" }, ["MessageV2:m1@senko-shared"])
        XCTAssertEqual(built.records.first?.recordChangeTag, nil)
    }

    func testOutboundReusesCachedServerCopyAndKeepsUnknownFields() {
        let cached = CKWire.record("SessionV2", "s1")
        cached["futureField"] = "from a newer build" as CKRecordValue
        cached["title"] = "server title" as CKRecordValue
        cached["pinnedAt"] = Date(timeIntervalSince1970: 5) as CKRecordValue
        let local = PortableRecord(id: SyncRecordID(type: "SessionV2", id: "s1"),
                                   fields: ["title": .string("local title"), "pinnedAt": .null],
                                   updatedAt: Date())
        let built = T.buildOutbound(SyncOutboundBatch(records: [local], deletes: []), cache: [cached.recordID: cached])
        let out = built.records[0]
        XCTAssertTrue(out === cached, "the cached server copy is the record that is sent")
        XCTAssertEqual(out["futureField"] as? String, "from a newer build")
        XCTAssertEqual(out["title"] as? String, "local title")
        XCTAssertNil(out["pinnedAt"], "a null field is removed")
        XCTAssertEqual(out["syncSchemaVersion"] as? Int, 1)
    }

    // MARK: - Batch cutter (scenario 6)

    private func small(_ n: Int, prefix: String = "m") -> [CKRecord] {
        (0..<n).map { CKWire.record("MessageV2", "\(prefix)\($0)") }
    }

    private func withAsset(_ id: String, size: Int?) -> CKRecord {
        let r = CKWire.record("SessionFileV2", id)
        r["asset"] = CKAsset(fileURL: URL(fileURLWithPath: "/dev/null"))
        if let size { r["asset_size"] = size as CKRecordValue }
        return r
    }

    func testBatchLimits() {
        XCTAssertEqual(T.maxBatchRecords, 200)
        XCTAssertEqual(T.maxBatchBytes, 8_388_608)
    }

    func testThreeHundredSmallRecordsCutTwoHundredThenHundred() {
        let first = T.cutBatch(records: small(300), deletes: [])
        XCTAssertEqual(first.records.count, 200)
        XCTAssertEqual(first.overflowRecords.count, 100)
        XCTAssertEqual(first.records.first?.recordID.recordName, "MessageV2:m0")
        XCTAssertEqual(first.overflowRecords.first?.recordID.recordName, "MessageV2:m200")
        let second = T.cutBatch(records: first.overflowRecords, deletes: [])
        XCTAssertEqual(second.records.count, 100)
        XCTAssertTrue(second.overflowRecords.isEmpty)
    }

    func testByteBudget() {
        let five = 5 * 1_048_576
        let assets = (0..<3).map { withAsset("f\($0)", size: five) }
        let cut = T.cutBatch(records: assets, deletes: [])
        XCTAssertEqual(cut.records.count, 2, "second asset admitted while budget > 0, third refused")
        XCTAssertEqual(cut.overflowRecords.map(\.recordID.recordName), ["SessionFileV2:f2"])
        XCTAssertEqual(cut.remainingBudget, 8_388_608 - 2 * (five + 4096 + 0))

        let huge = T.cutBatch(records: [withAsset("big", size: 20 * 1_048_576), withAsset("next", size: 1)], deletes: [])
        XCTAssertEqual(huge.records.map(\.recordID.recordName), ["SessionFileV2:big"], "first record always admitted")
        XCTAssertEqual(huge.overflowRecords.count, 1)
    }

    func testDeletesFirst() {
        let dels = (0..<250).map { CKRecord.ID(recordName: "MessageV2:d\($0)", zoneID: CKRecordZone.ID(zoneName: "senko-shared")) }
        let first = T.cutBatch(records: small(10), deletes: dels)
        XCTAssertEqual(first.deletes.count, 200)
        XCTAssertEqual(first.records.count, 0)
        XCTAssertEqual(first.overflowDeletes.count, 50)
        XCTAssertEqual(first.overflowRecords.count, 10)
        let second = T.cutBatch(records: first.overflowRecords, deletes: first.overflowDeletes)
        XCTAssertEqual(second.deletes.count, 50)
        XCTAssertEqual(second.records.count, 10)
    }

    func testSizeEstimate() {
        XCTAssertEqual(T.estimatedRecordBytes(withAsset("x", size: nil)), 4096 + 750_000, "missing _size counts 750,000")
        XCTAssertEqual(T.estimatedRecordBytes(withAsset("x", size: 10)), 4096 + 10)
        let r = CKWire.record("MessageV2", "m")
        r["partsJson"] = "héllo" as CKRecordValue        // 6 UTF-8 bytes
        r["blob"] = Data(count: 7) as CKRecordValue
        r["sortOrder"] = 3 as CKRecordValue               // numbers are free
        r["createdAt"] = Date() as CKRecordValue
        XCTAssertEqual(T.estimatedRecordBytes(r), 4096 + 6 + 7)
    }

    // MARK: - Outcome table (scenario 7)

    func testFailedSaveDispositionTable() {
        typealias D = T.FailedSaveDisposition
        let transient: [CKError.Code] = [.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited,
                                         .zoneBusy, .resultsTruncated, .changeTokenExpired, .partialFailure,
                                         .internalError, .zoneNotFound, .userDeletedZone]
        for code in transient {
            XCTAssertTrue(T.isTransientCKErrorCode(code), "\(code.rawValue)")
            XCTAssertEqual(T.failedSaveDisposition(code: code, serverRecordDecodes: false,
                                                   unknownItemRecreateAlreadyAttempted: false), D.transientRetry)
        }
        XCTAssertEqual(T.failedSaveDisposition(code: .serverRecordChanged, serverRecordDecodes: true,
                                               unknownItemRecreateAlreadyAttempted: false), .conflictRetry)
        XCTAssertEqual(T.failedSaveDisposition(code: .serverRecordChanged, serverRecordDecodes: false,
                                               unknownItemRecreateAlreadyAttempted: false), .permanent,
                       "a conflict whose server copy doesn't decode is permanent")
        XCTAssertEqual(T.failedSaveDisposition(code: .unknownItem, serverRecordDecodes: false,
                                               unknownItemRecreateAlreadyAttempted: false), .recreateFresh)
        XCTAssertEqual(T.failedSaveDisposition(code: .unknownItem, serverRecordDecodes: false,
                                               unknownItemRecreateAlreadyAttempted: true), .permanent)
        for code: CKError.Code in [.permissionFailure, .quotaExceeded, .invalidArguments, .limitExceeded,
                                   .notAuthenticated, .badContainer, .assetFileNotFound] {
            XCTAssertFalse(T.isTransientCKErrorCode(code))
            XCTAssertEqual(T.failedSaveDisposition(code: code, serverRecordDecodes: true,
                                                   unknownItemRecreateAlreadyAttempted: false), .permanent, "\(code.rawValue)")
        }
    }

    func testEngineErrorsThatDropUnsentSaves() {
        let drop: [CKError.Code] = [.requestRateLimited, .serviceUnavailable, .zoneBusy, .networkUnavailable, .networkFailure]
        for c in drop { XCTAssertTrue(T.dropsUnsentSavesOnEngineError(c), "\(c.rawValue)") }
        for c: CKError.Code in [.partialFailure, .internalError, .zoneNotFound, .unknownItem, .serverRecordChanged] {
            XCTAssertFalse(T.dropsUnsentSavesOnEngineError(c), "\(c.rawValue)")
        }
    }

    func testConflictRetryKeepsServerOnlyKeysAndOverlaysLocal() {
        let server = CKWire.record("SessionV2", "s1")
        server["futureField"] = "keep" as CKRecordValue
        server["title"] = "server" as CKRecordValue
        server["modelId"] = "server-model" as CKRecordValue
        let failed = CKWire.record("SessionV2", "s1")
        failed["title"] = "local" as CKRecordValue
        failed["syncSchemaVersion"] = 1 as CKRecordValue
        let merged = T.conflictRetryRecord(server: server, overlaying: failed)
        XCTAssertTrue(merged === server)
        XCTAssertEqual(CKWire.shape(merged), ["futureField=string", "modelId=string", "syncSchemaVersion=int", "title=string"])
        XCTAssertEqual(merged["title"] as? String, "local")
        XCTAssertEqual(merged["futureField"] as? String, "keep")
        XCTAssertEqual(merged["modelId"] as? String, "server-model")
    }

    func testFreshRecreateCopiesEveryKey() {
        let failed = CKWire.record("SyncDeviceV2", "d1", zone: "senko-devices")
        failed["deviceName"] = "Phone" as CKRecordValue
        failed["appVersion"] = 42 as CKRecordValue
        let fresh = T.freshRecreateRecord(from: failed)
        XCTAssertFalse(fresh === failed)
        XCTAssertEqual(fresh.recordID, failed.recordID)
        XCTAssertEqual(fresh.recordType, "SyncDeviceV2")
        XCTAssertNil(fresh.recordChangeTag)
        XCTAssertEqual(CKWire.shape(fresh), ["appVersion=int", "deviceName=string"])
    }

    // MARK: - Poll plan, cutoff, anchoring, backoff (scenario 8)

    func testPollPlanOrder() {
        XCTAssertEqual(T.recentPollPlan.map { "\($0.0)/\($0.1)" }, [
            "SessionV2/createdAt", "MessageV2/createdAt", "CompactMarkerV2/createdAt", "SessionFileV2/updatedAt",
            "FolderV2/updatedAt", "SkillV2/updatedAt", "ProviderConfigV2/updatedAt", "ProviderInstanceV3/updatedAt",
            "ProviderModelEntryV3/updatedAt", "ProviderModelGroupV3/updatedAt", "ProviderThinkingRuleV3/updatedAt",
            "MCPServersV2/updatedAt", "MCPServerItem/updatedAt", "EnvVarItem/updatedAt", "SoulV2/updatedAt",
            "MemoryGlobalV2/updatedAt", "MemoryDailyV2/updatedAt",
        ])
    }

    private func suite() -> UserDefaults {
        let name = "char-sync-poll-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }

    private static let configTypes = ["ProviderInstanceV3", "ProviderModelEntryV3", "ProviderModelGroupV3",
                                      "ProviderThinkingRuleV3", "ProviderConfigV2", "MCPServersV2", "MCPServerItem",
                                      "EnvVarItem", "FolderV2"]

    func testCutoffFirstRunAndAfterARecentPoll() {
        let d = suite()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertEqual(T.recentPollCutoff(for: "MessageV2", now: now, defaults: d), now.addingTimeInterval(-86_400))
        for t in Self.configTypes {
            XCTAssertEqual(T.recentPollCutoff(for: t, now: now, defaults: d), .distantPast, "\(t) unanchored = full history")
        }
        // Last poll 10 minutes ago → last − 300 s.
        d.set(now.timeIntervalSince1970 - 600, forKey: "cloudSync.v2.recentFetchLastAt")
        XCTAssertEqual(T.recentPollCutoff(for: "SessionV2", now: now, defaults: d), now.addingTimeInterval(-900))
        // Last poll 3 days ago → clamped to now − 24 h.
        d.set(now.timeIntervalSince1970 - 3 * 86_400, forKey: "cloudSync.v2.recentFetchLastAt")
        XCTAssertEqual(T.recentPollCutoff(for: "SessionV2", now: now, defaults: d), now.addingTimeInterval(-86_400))
        // Zero or negative last poll counts as never.
        d.set(0.0, forKey: "cloudSync.v2.recentFetchLastAt")
        XCTAssertEqual(T.recentPollCutoff(for: "SessionV2", now: now, defaults: d), now.addingTimeInterval(-86_400))
    }

    func testAnchoredConfigTypeUsesSevenDayOverlap() {
        let d = suite()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        d.set(true, forKey: "cloudSync.v2.configAnchored.FolderV2")
        d.set(now.timeIntervalSince1970 - 600, forKey: "cloudSync.v2.recentFetchLastAt")
        XCTAssertEqual(T.recentPollCutoff(for: "FolderV2", now: now, defaults: d), now.addingTimeInterval(-7 * 86_400))
        XCTAssertEqual(T.recentPollCutoff(for: "ProviderInstanceV3", now: now, defaults: d), .distantPast)
        XCTAssertEqual(T.recentPollCutoff(for: "SessionV2", now: now, defaults: d), now.addingTimeInterval(-900),
                       "high-volume types ignore anchors")
    }

    func testAnchoringNeedsTwoEqualCleanPulls() {
        let d = suite()
        let counts = Dictionary(uniqueKeysWithValues: Self.configTypes.map { ($0, 3) })
        T.applyConfigAnchoring(fetchedByType: counts, failedTypes: [], providerDBReady: true, defaults: d)
        for t in Self.configTypes {
            XCTAssertFalse(d.bool(forKey: "cloudSync.v2.configAnchored.\(t)"), t)
            XCTAssertEqual(d.object(forKey: "cloudSync.v2.configAnchorPendingCount.\(t)") as? Int, 3, t)
        }
        var second = counts
        second["FolderV2"] = 4
        T.applyConfigAnchoring(fetchedByType: second, failedTypes: [], providerDBReady: true, defaults: d)
        XCTAssertFalse(d.bool(forKey: "cloudSync.v2.configAnchored.FolderV2"), "count changed: not anchored")
        XCTAssertEqual(d.object(forKey: "cloudSync.v2.configAnchorPendingCount.FolderV2") as? Int, 4)
        XCTAssertTrue(d.bool(forKey: "cloudSync.v2.configAnchored.MCPServerItem"))
        XCTAssertNil(d.object(forKey: "cloudSync.v2.configAnchorPendingCount.MCPServerItem"), "pending removed on anchor")
        // A type absent from the run counts as 0 fetched.
        let d2 = suite()
        T.applyConfigAnchoring(fetchedByType: [:], failedTypes: [], providerDBReady: true, defaults: d2)
        XCTAssertEqual(d2.object(forKey: "cloudSync.v2.configAnchorPendingCount.EnvVarItem") as? Int, 0)
    }

    func testFailingTypeAndClosedProviderDBNeverAnchor() {
        let d = suite()
        for t in Self.configTypes { d.set(2, forKey: "cloudSync.v2.configAnchorPendingCount.\(t)") }
        let counts = Dictionary(uniqueKeysWithValues: Self.configTypes.map { ($0, 2) })
        T.applyConfigAnchoring(fetchedByType: counts, failedTypes: ["EnvVarItem"], providerDBReady: false, defaults: d)
        let anchored = Self.configTypes.filter { d.bool(forKey: "cloudSync.v2.configAnchored.\($0)") }.sorted()
        XCTAssertEqual(anchored, ["FolderV2", "MCPServerItem", "MCPServersV2"])
        XCTAssertEqual(d.object(forKey: "cloudSync.v2.configAnchorPendingCount.EnvVarItem") as? Int, 2, "failed type untouched")
        XCTAssertEqual(d.object(forKey: "cloudSync.v2.configAnchorPendingCount.ProviderConfigV2") as? Int, 2)
    }

    func testResetProviderConfigAnchors() {
        let snap = SyncDefaultsSnapshot(keys: [], prefixes: ["cloudSync.v2.configAnchor"])
        defer { snap.restore() }
        let ud = UserDefaults.standard
        for t in Self.configTypes {
            ud.set(true, forKey: "cloudSync.v2.configAnchored.\(t)")
            ud.set(1, forKey: "cloudSync.v2.configAnchorPendingCount.\(t)")
        }
        T.resetProviderConfigAnchors()
        let left = Self.configTypes.filter { ud.object(forKey: "cloudSync.v2.configAnchored.\($0)") != nil }.sorted()
        XCTAssertEqual(left, ["EnvVarItem", "FolderV2", "MCPServerItem", "MCPServersV2"])
        let pendingLeft = Self.configTypes.filter { ud.object(forKey: "cloudSync.v2.configAnchorPendingCount.\($0)") != nil }.sorted()
        XCTAssertEqual(pendingLeft, left)
    }

    func testBackoffSequence() {
        XCTAssertEqual((1...7).map { T.fetchBackoff(consecutiveFailures: $0) }, [120, 300, 600, 1200, 1800, 1800, 1800])
    }
}
