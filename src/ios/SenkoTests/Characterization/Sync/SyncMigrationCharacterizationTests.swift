import CloudKit
import Foundation
import XCTest
@testable import Senko

/// v1 → v2 history migration bookkeeping: the state file as old builds wrote
/// it, the request/cancel/reset key effects, the gates in `runIfNeeded` that
/// return before any CloudKit work, the v1-delete safeguard decision and the
/// zone classification (icloud-sync spec §2.2, §8; scenario 18).
///
/// The phase runner itself talks to CloudKit and the shared chat store with no
/// injectable seam, so phase transitions and the 5-failure cap are not driven
/// here (gap, see report).
@MainActor
final class SyncMigrationCharacterizationTests: XCTestCase {
    private var snapshot: SyncDefaultsSnapshot!
    private var savedState: Data?
    private let engine = MigrationEngine.shared

    private var stateURL: URL {
        CharDB.senkoChat.appendingPathComponent("cloud-sync-v2/migration-state.json")
    }

    override func setUp() {
        snapshot = SyncDefaultsSnapshot(keys: [
            "cloudSync.v2.migrationRequested", "cloudSync.v2.migrationStatus", "cloudSync.v2.migrationSuspended",
            "cloudSync.v2.migrationCanceledRemaining", "cloudSync.v2.initialBacklogMarked",
            "cloudSync.v2.backlogScanCursorAt", "cloudSync.v2.backlogScanCanceled", "cloudSync.v2.estimatedExtraSessionFiles",
            "cloudSync.v2.pushedCumulative", "cloudSync.v2.enabled",
        ])
        snapshot.clear()
        // Keeps runIfNeeded from bootstrapping the real sync stack.
        UserDefaults.standard.set(false, forKey: "cloudSync.v2.enabled")
        savedState = try? Data(contentsOf: stateURL)
        try? FileManager.default.removeItem(at: stateURL)
    }

    override func tearDown() {
        if let savedState { try? savedState.write(to: stateURL) } else { try? FileManager.default.removeItem(at: stateURL) }
        snapshot.restore()
    }

    private func writeState(_ json: String) throws {
        try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: stateURL)
    }

    private func readState() -> [String: Any]? {
        (try? Data(contentsOf: stateURL)).flatMap(CharJSON.object)
    }

    // MARK: - State file

    static let oldBuildFile = """
    {"status":"in_progress","phase":"v1FullFetch","startedAt":714000000,"lastUpdatedAt":714000100.5,
     "progress":{"v2InitialPush.SessionV2":12,"v2InitialPush.dirtyRemaining":3},"phaseFailureCount":2}
    """

    func testOldBuildStateFileDecodes() throws {
        let s = try JSONDecoder().decode(MigrationState.self, from: Data(Self.oldBuildFile.utf8))
        XCTAssertEqual(s.status, .inProgress)
        XCTAssertEqual(s.phase, .v1FullFetch)
        XCTAssertEqual(s.startedAt, Date(timeIntervalSinceReferenceDate: 714_000_000))
        XCTAssertEqual(s.lastUpdatedAt, Date(timeIntervalSinceReferenceDate: 714_000_100.5))
        XCTAssertEqual(s.progress, ["v2InitialPush.SessionV2": 12, "v2InitialPush.dirtyRemaining": 3])
        XCTAssertNil(s.lastError)
        XCTAssertEqual(s.phaseFailureCount, 2)
    }

    func testRawValues() {
        XCTAssertEqual([MigrationStatus.pending, .inProgress, .completed, .failed].map(\.rawValue),
                       ["pending", "in_progress", "completed", "failed"])
        XCTAssertEqual([MigrationPhase.detect, .v1FullFetch, .v2ZonesCreate, .v2InitialPush, .v1ZoneDelete, .lock, .completed].map(\.rawValue),
                       ["detect", "v1FullFetch", "v2ZonesCreate", "v2InitialPush", "v1ZoneDelete", "lock", "completed"])
    }

    func testEncodedKeys() throws {
        let s = MigrationState(status: .failed, phase: .lock, startedAt: nil,
                               lastUpdatedAt: Date(timeIntervalSinceReferenceDate: 1), progress: [:],
                               lastError: "x", phaseFailureCount: 5)
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try enc.encode(s), as: UTF8.self),
                       #"{"lastError":"x","lastUpdatedAt":1,"phase":"lock","phaseFailureCount":5,"progress":{},"status":"failed"}"#)
    }

    // MARK: - Status and gates

    func testStatusDefaultsToPending() {
        XCTAssertEqual(engine.currentStatus(), .pending)
        UserDefaults.standard.set("bogus", forKey: "cloudSync.v2.migrationStatus")
        XCTAssertEqual(engine.currentStatus(), .pending)
        UserDefaults.standard.set("failed", forKey: "cloudSync.v2.migrationStatus")
        XCTAssertEqual(engine.currentStatus(), .failed)
    }

    func testRunIfNeededIsNoOpWhenNotRequested() async {
        await engine.runIfNeeded()
        XCTAssertNil(readState())
        XCTAssertNil(UserDefaults.standard.object(forKey: "cloudSync.v2.migrationStatus"))
    }

    func testFailedWithoutLegacyWordingNeedsManualRetry() async throws {
        SyncV2Bootstrap.setMigrationRequested(true)
        UserDefaults.standard.set("failed", forKey: "cloudSync.v2.migrationStatus")
        try writeState(#"{"status":"failed","phase":"v1ZoneDelete","lastUpdatedAt":1,"progress":{},"lastError":"boom","phaseFailureCount":5}"#)
        await engine.runIfNeeded()
        XCTAssertEqual(readState()?["phase"] as? String, "v1ZoneDelete")
        XCTAssertEqual(engine.currentStatus(), .failed)
        XCTAssertEqual(engine.lastErrorIfFailed(), "boom")
    }

    func testCompletedIsNoOp() async throws {
        SyncV2Bootstrap.setMigrationRequested(true)
        UserDefaults.standard.set("completed", forKey: "cloudSync.v2.migrationStatus")
        await engine.runIfNeeded()
        XCTAssertNil(readState())
        XCTAssertNil(engine.lastErrorIfFailed())
    }

    // MARK: - Request / cancel / reset

    func testRequestMigrationRewindsAndKeepsCursor() throws {
        let ud = UserDefaults.standard
        ud.set(7, forKey: "cloudSync.v2.migrationCanceledRemaining")
        ud.set(true, forKey: "cloudSync.v2.backlogScanCanceled")
        ud.set(true, forKey: "cloudSync.v2.initialBacklogMarked")
        ud.set(12345.0, forKey: "cloudSync.v2.backlogScanCursorAt")
        for (phase, expect) in [("v1ZoneDelete", "v2InitialPush"), ("lock", "v2InitialPush"), ("completed", "v2InitialPush"),
                                ("v2ZonesCreate", "v2ZonesCreate"), ("detect", "detect")] {
            try writeState(#"{"status":"failed","phase":"\#(phase)","lastUpdatedAt":1,"progress":{"k":1},"lastError":"e","phaseFailureCount":4}"#)
            engine.requestMigration()
            let s = try XCTUnwrap(readState())
            XCTAssertEqual(s["phase"] as? String, expect, phase)
            XCTAssertEqual(s["status"] as? String, "pending")
            XCTAssertNil(s["lastError"])
            XCTAssertEqual(s["phaseFailureCount"] as? Int, 0)
            XCTAssertEqual(s["progress"] as? [String: Int], ["k": 1])
        }
        XCTAssertTrue(SyncV2Bootstrap.isMigrationRequested)
        XCTAssertEqual(ud.string(forKey: "cloudSync.v2.migrationStatus"), "pending")
        XCTAssertNil(ud.object(forKey: "cloudSync.v2.migrationCanceledRemaining"))
        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.backlogScanCanceled") as? Bool, false)
        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.initialBacklogMarked") as? Bool, true, "kept")
        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.backlogScanCursorAt") as? Double, 12345, "kept")
    }

    func testRequestWithoutStateFileOnlySetsKeys() {
        engine.requestMigration()
        XCTAssertNil(readState())
        XCTAssertEqual(engine.currentStatus(), .pending)
    }

    func testCancelMigrationKeyEffects() async throws {
        let ud = UserDefaults.standard
        SyncV2Bootstrap.setMigrationRequested(true)
        ud.set(55.0, forKey: "cloudSync.v2.backlogScanCursorAt")
        try writeState(#"{"status":"in_progress","phase":"v2InitialPush","lastUpdatedAt":1,"progress":{},"phaseFailureCount":0}"#)
        await engine.cancelMigration()
        XCTAssertFalse(SyncV2Bootstrap.isMigrationRequested)
        XCTAssertNotNil(ud.object(forKey: "cloudSync.v2.migrationCanceledRemaining"))
        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.backlogScanCanceled") as? Bool, true)
        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.backlogScanCursorAt") as? Double, 55, "cursor kept")
        XCTAssertEqual(engine.currentStatus(), .completed)
        XCTAssertEqual(readState()?["status"] as? String, "completed")
        XCTAssertEqual(readState()?["phase"] as? String, "v2InitialPush")
        let summary = await engine.progressSummary()
        XCTAssertNil(summary)
    }

    func testIsCanceledByUser() {
        XCTAssertFalse(engine.isCanceledByUser())
        UserDefaults.standard.set(3, forKey: "cloudSync.v2.migrationCanceledRemaining")
        XCTAssertTrue(engine.isCanceledByUser())
        SyncV2Bootstrap.setMigrationRequested(true)
        XCTAssertFalse(engine.isCanceledByUser())
        SyncV2Bootstrap.setMigrationRequested(false)
        UserDefaults.standard.set(0, forKey: "cloudSync.v2.migrationCanceledRemaining")
        XCTAssertFalse(engine.isCanceledByUser())
    }

    func testProgressSummaryGates() async throws {
        var s = await engine.progressSummary()
        XCTAssertNil(s, "not requested")
        SyncV2Bootstrap.setMigrationRequested(true)
        UserDefaults.standard.set("failed", forKey: "cloudSync.v2.migrationStatus")
        s = await engine.progressSummary()
        XCTAssertNil(s, "failed is terminal")
        UserDefaults.standard.set("in_progress", forKey: "cloudSync.v2.migrationStatus")
        UserDefaults.standard.set(true, forKey: "cloudSync.v2.migrationSuspended")
        try writeState(#"{"status":"in_progress","phase":"v2InitialPush","lastUpdatedAt":1,"progress":{},"lastError":"le","phaseFailureCount":0}"#)
        s = await engine.progressSummary()
        let got = try XCTUnwrap(s)
        XCTAssertEqual(got.status, .inProgress)
        XCTAssertEqual(got.phase, .v2InitialPush)
        XCTAssertEqual(got.lastError, "le")
        XCTAssertTrue(got.isSuspended)
        XCTAssertGreaterThanOrEqual(got.pushTotal, got.pushDone, "total is clamped to at least done")
    }

    func testResetMigrationProgressKeyEffects() async throws {
        let ud = UserDefaults.standard
        let keys = ["cloudSync.v2.initialBacklogMarked", "cloudSync.v2.backlogScanCursorAt", "cloudSync.v2.pushedCumulative",
                    "cloudSync.v2.estimatedExtraSessionFiles", "cloudSync.v2.migrationCanceledRemaining",
                    "cloudSync.v2.migrationSuspended", "cloudSync.v2.migrationStatus"]
        for k in keys { ud.set(1, forKey: k) }
        ud.set(true, forKey: "cloudSync.v2.backlogScanCanceled")
        SyncV2Bootstrap.setMigrationRequested(true)
        try writeState(Self.oldBuildFile)
        // Keep the shared pushed ledger: reset clears it, so snapshot and restore it.
        let db = LegacyStorageMigration.chatDatabase(in: CharDB.senkoChat)
        let pushed = CharDB.rows("SELECT record_name FROM sync_pushed_records", at: db).compactMap { $0.first ?? nil }
        let backlog = CharDB.rows("SELECT record_type, record_id, zone_name, operation, priority, created_at FROM sync_dirty_records WHERE priority >= 1", at: db)
        defer {
            for n in pushed { CharDB.exec("INSERT OR IGNORE INTO sync_pushed_records (record_name) VALUES ('\(n.replacingOccurrences(of: "'", with: "''"))')", at: db) }
            for r in backlog {
                let vals = r.map { $0.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" } ?? "NULL" }.joined(separator: ",")
                CharDB.exec("INSERT OR IGNORE INTO sync_dirty_records (record_type, record_id, zone_name, operation, priority, created_at) VALUES (\(vals))", at: db)
            }
        }
        await engine.resetMigrationProgress()
        XCTAssertNil(readState())
        for k in keys { XCTAssertNil(ud.object(forKey: k), k) }
        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.backlogScanCanceled") as? Bool, false)
        XCTAssertFalse(SyncV2Bootstrap.isMigrationRequested)
        XCTAssertEqual(CharDB.rows("SELECT COUNT(*) FROM sync_pushed_records", at: db).first?.first ?? nil, "0")
    }

    // MARK: - v1 delete safeguard

    func testV1DeleteDecisionTable() {
        typealias E = MigrationEngine
        XCTAssertEqual(E.v1DeleteDecision(localSessions: 0, localMessages: 0, cloudSessions: nil), .deleteZone)
        XCTAssertEqual(E.v1DeleteDecision(localSessions: 0, localMessages: 9, cloudSessions: nil),
                       .deferUntilNextLaunch(remaining: 9), "0 sessions but messages: DB may be unreadable")
        XCTAssertEqual(E.v1DeleteDecision(localSessions: 10, localMessages: 0, cloudSessions: nil),
                       .deferUntilNextLaunch(remaining: 10), "unknown cloud count defers, never fails")
        XCTAssertEqual(E.v1DeleteDecision(localSessions: 10, localMessages: 0, cloudSessions: 5), .deleteZone)
        XCTAssertEqual(E.v1DeleteDecision(localSessions: 11, localMessages: 0, cloudSessions: 5), .deleteZone, "11 / 2 = 5")
        XCTAssertEqual(E.v1DeleteDecision(localSessions: 10, localMessages: 0, cloudSessions: 4),
                       .fail("v2 cloud count (4) far below local (10) — aborting v1 zone delete"))
        XCTAssertEqual(E.v1DeleteDecision(localSessions: 1, localMessages: 0, cloudSessions: 0), .deleteZone, "1 / 2 = 0")
    }

    func testZoneDeleteTransientCodes() {
        let transient: [CKError.Code] = [.requestRateLimited, .zoneBusy, .serviceUnavailable, .networkUnavailable,
                                         .networkFailure, .internalError]
        for c in transient { XCTAssertTrue(LegacyZoneTools.isTransientCKError(CKError(c)), "\(c.rawValue)") }
        for c: CKError.Code in [.zoneNotFound, .permissionFailure, .unknownItem, .partialFailure] {
            XCTAssertFalse(LegacyZoneTools.isTransientCKError(CKError(c)), "\(c.rawValue)")
        }
    }

    func testMigrationErrorTexts() {
        XCTAssertTrue((MigrationError.deferredUntilNextLaunch(remaining: 3).errorDescription ?? "").contains("Deferred"),
                      "the legacy auto-recovery matches on this wording")
    }

    // MARK: - Zone list classification

    func testZoneClassification() {
        let own = "device-ME"
        func k(_ n: String) -> String {
            let z = LegacyZoneTools.zoneInfo(forZoneName: n, ownZoneName: own)
            return "\(z.kind.rawValue)\(z.isOwn ? "*" : "")"
        }
        XCTAssertEqual(["senko-shared", "senko-devices", "senko-secrets", "device-ME", "device-OTHER", "_defaultZone",
                        "minis-shared", "devices", "x"].map(k),
                       ["v2", "v2", "v2", "v1*", "v1", "system", "other", "other", "other"])
    }
}
