import Foundation
import XCTest
@testable import Senko

/// Upload-policy categories and keys, the v2 bootstrap flags and the v1
/// cleanup, and the session-file change tracker's path rules
/// (icloud-sync spec §2.3, §5.1, §7.1, §7.2; scenarios 14, 16, 17).
@MainActor
final class SyncPolicyCharacterizationTests: XCTestCase {
    private var snapshot: SyncDefaultsSnapshot!

    private static let categoryKeys = [
        "cloudSync.v2.upload.chatSessions", "cloudSync.v2.upload.sessionFiles", "cloudSync.v2.upload.skills",
        "cloudSync.v2.upload.providers", "cloudSync.v2.upload.envVars", "cloudSync.v2.upload.memory",
        // R6 (user decision, S5): MCP servers and Soul switches, appended last.
        "cloudSync.v2.upload.mcpServers", "cloudSync.v2.upload.soul",
    ]

    override func setUp() {
        snapshot = SyncDefaultsSnapshot(
            keys: Self.categoryKeys + [
                "cloudSync.v2.upload.maxFileSize", "cloudSync.v2.deviceName",
                "cloudSync.v2.enabled", "cloudSync.enabled", "cloudSync.v1LegacyCleanupDone",
                "cloudSync.syncSessions", "cloudSync.syncFiles", "cloudSync.syncSkills",
                "cloudSync.syncProviders", "cloudSync.syncEnvironments", "cloudSync.maxSyncFileSize",
                "cloudSync.backfillDone.v1", "cloudSync.v2.migrationRequested",
            ],
            prefixes: ["cloudSync.device."])
    }

    override func tearDown() {
        snapshot.restore()
    }

    // MARK: - Upload policy (scenario 16)

    func testCategoriesKeysAndOrder() {
        XCTAssertEqual(UploadPolicy.Category.allCases.map(\.rawValue),
                       ["chatSessions", "sessionFiles", "skills", "providers", "envVars", "memory",
                        "mcpServers", "soul"])
        XCTAssertEqual(UploadPolicy.Category.allCases.map(\.defaultsKey), Self.categoryKeys)
    }

    func testAbsentCategoryReadsTrueAndWritesTheKey() {
        snapshot.clear()
        for cat in UploadPolicy.Category.allCases {
            XCTAssertNil(UserDefaults.standard.object(forKey: cat.defaultsKey))
            XCTAssertTrue(UploadPolicy.isEnabled(cat))
            XCTAssertEqual(UserDefaults.standard.object(forKey: cat.defaultsKey) as? Bool, true,
                           "first read persists true for \(cat)")
        }
    }

    func testRecordTypeLookupTable() {
        snapshot.clear()
        for cat in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(cat, false) }
        let gated = [
            "Session", "SessionV2", "Message", "MessageV2", "CompactMarker", "CompactMarkerV2", "Folder", "FolderV2",
            "SessionFile", "SessionFileV2", "Skill", "SkillV2",
            "ProviderConfig", "ProviderConfigV2", "ProviderInstanceV3", "ProviderModelEntryV3",
            "ProviderModelGroupV3", "ProviderThinkingRuleV3",
            "EnvVar", "EnvVarV2", "EnvVarItem", "MemoryGlobalV2", "MemoryDailyV2",
            "MCPServerItem", "MCPServersV2", "Soul", "SoulV2",
        ]
        for t in gated { XCTAssertFalse(UploadPolicy.allowsRecordType(t), t) }
        // Always allowed, plus unknown types. R6 fixes: `EnvVarItem` follows the
        // Environments switch (S1); MCP and Soul have their own switches (S5).
        for t in ["SyncDevice", "SyncDeviceV2", "Anything"] {
            XCTAssertTrue(UploadPolicy.allowsRecordType(t), t)
        }
        UploadPolicy.setEnabled(.memory, true)
        XCTAssertTrue(UploadPolicy.allowsRecordType("MemoryDailyV2"))
        XCTAssertFalse(UploadPolicy.allowsRecordType("MessageV2"))
    }

    func testUploadTypesStringFollowsCategoryOrder() {
        snapshot.clear()
        XCTAssertEqual(UploadPolicy.currentUploadTypesString(), "chatSessions,sessionFiles,skills,providers,envVars,memory,mcpServers,soul")
        UploadPolicy.setEnabled(.skills, false)
        UploadPolicy.setEnabled(.memory, false)
        XCTAssertEqual(UploadPolicy.currentUploadTypesString(), "chatSessions,sessionFiles,providers,envVars,mcpServers,soul")
    }

    func testMaxFileSizeDefaultAndSetter() {
        snapshot.clear()
        XCTAssertEqual(UploadPolicy.maxFileSizeKey, "cloudSync.v2.upload.maxFileSize")
        XCTAssertEqual(UploadPolicy.maxFileSizeBytes, 1_048_576)
        UserDefaults.standard.set(0, forKey: UploadPolicy.maxFileSizeKey)
        XCTAssertEqual(UploadPolicy.maxFileSizeBytes, 1_048_576)
        UserDefaults.standard.set(-5, forKey: UploadPolicy.maxFileSizeKey)
        XCTAssertEqual(UploadPolicy.maxFileSizeBytes, 1_048_576)
        UploadPolicy.maxFileSizeBytes = 262_144
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "cloudSync.v2.upload.maxFileSize"), 262_144)
        XCTAssertEqual(UploadPolicy.maxFileSizeBytes, 262_144)
    }

    func testCustomDeviceNameEmptyRemovesKey() {
        snapshot.clear()
        UploadPolicy.customDeviceName = "Desk iPad"
        XCTAssertEqual(UserDefaults.standard.string(forKey: "cloudSync.v2.deviceName"), "Desk iPad")
        UploadPolicy.customDeviceName = ""
        XCTAssertNil(UserDefaults.standard.object(forKey: "cloudSync.v2.deviceName"))
        UploadPolicy.customDeviceName = "x"
        UploadPolicy.customDeviceName = nil
        XCTAssertNil(UserDefaults.standard.object(forKey: "cloudSync.v2.deviceName"))
    }

    // MARK: - Bootstrap flags (scenario 17)

    func testEnabledInheritanceMatrix() {
        let ud = UserDefaults.standard
        let cases: [(v2: Bool?, v1: Any?, expect: Bool)] = [
            (true, false, true), (false, true, false),
            (nil, true, true), (nil, false, false), (nil, nil, false),
            (nil, "yes", false),   // a non-Bool v1 value is not inherited
        ]
        for c in cases {
            snapshot.clear()
            if let v2 = c.v2 { ud.set(v2, forKey: "cloudSync.v2.enabled") }
            if let v1 = c.v1 { ud.set(v1, forKey: "cloudSync.enabled") }
            XCTAssertEqual(SyncV2Bootstrap.isEnabled, c.expect, "v2=\(String(describing: c.v2)) v1=\(String(describing: c.v1))")
            XCTAssertEqual(ud.object(forKey: "cloudSync.v2.enabled") as? Bool, c.expect, "resolved value persisted")
        }
    }

    func testMigrationRequestedFlag() {
        snapshot.clear()
        XCTAssertFalse(SyncV2Bootstrap.isMigrationRequested)
        SyncV2Bootstrap.setMigrationRequested(true)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "cloudSync.v2.migrationRequested") as? Bool, true)
        XCTAssertTrue(SyncV2Bootstrap.isMigrationRequested)
    }

    func testV1CleanupRemovesExactlyTheV1KeysOnce() {
        snapshot.clear()
        let ud = UserDefaults.standard
        let v1Keys = ["cloudSync.syncSessions", "cloudSync.syncFiles", "cloudSync.syncSkills",
                      "cloudSync.syncProviders", "cloudSync.syncEnvironments", "cloudSync.maxSyncFileSize",
                      "cloudSync.backfillDone.v1"]
        ud.set(true, forKey: "cloudSync.enabled")
        for k in v1Keys { ud.set(true, forKey: k) }
        ud.set(true, forKey: "cloudSync.device.ABC.enabled")
        ud.set(true, forKey: "cloudSync.device.ABC.syncSessions")
        ud.set(true, forKey: "cloudSync.v2.upload.skills")

        SyncV2Bootstrap.cleanUpLegacyV1IfNeeded()

        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.enabled") as? Bool, true, "v1 choice inherited before deletion")
        XCTAssertNil(ud.object(forKey: "cloudSync.enabled"))
        for k in v1Keys { XCTAssertNil(ud.object(forKey: k), k) }
        XCTAssertNil(ud.object(forKey: "cloudSync.device.ABC.enabled"))
        XCTAssertNil(ud.object(forKey: "cloudSync.device.ABC.syncSessions"))
        XCTAssertEqual(ud.object(forKey: "cloudSync.v2.upload.skills") as? Bool, true, "v2 keys untouched")
        XCTAssertEqual(ud.object(forKey: "cloudSync.v1LegacyCleanupDone") as? Bool, true)

        // Gated: a second call leaves newly written v1 keys alone.
        ud.set(true, forKey: "cloudSync.syncFiles")
        SyncV2Bootstrap.cleanUpLegacyV1IfNeeded()
        XCTAssertEqual(ud.object(forKey: "cloudSync.syncFiles") as? Bool, true)
    }

    // MARK: - Session-file tracker (scenario 14)

    func testPathResolutionTable() {
        let base = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/X/Library/SenkoChat/senko")
        let sid = "sess_1"
        func r(_ p: String, _ s: String = "sess_1") -> String? {
            SessionFileChangeTracker.resolveSessionRelative(rawPath: p, sessionId: s, senkoBaseURL: base)
        }
        XCTAssertEqual(r("/var/senko/workspace/a.txt"), "workspace/a.txt")
        XCTAssertEqual(r("/var/senko/attachments/img/b.png"), "attachments/img/b.png")
        XCTAssertEqual(r("/var/senko/browser/s.jpg"), "browser/s.jpg")
        XCTAssertEqual(r("/var/senko/offloads/env.sh"), "offloads/env.sh")
        XCTAssertNil(r("/var/senko/memory/GLOBAL.md"), "other subdir")
        XCTAssertNil(r("/var/senko/skills/x/SKILL.md"))
        XCTAssertNil(r("/var/senko/workspace"), "no slash after subdir")
        XCTAssertEqual(r("\(base.path)/\(sid)/workspace/c d.txt"), "workspace/c d.txt", "host path")
        XCTAssertEqual(r("/private\(base.path)/\(sid)/workspace/e.txt"), "workspace/e.txt", "/private host path")
        XCTAssertNil(r("\(base.path)/other/workspace/e.txt"), "other session's host path")
        XCTAssertNil(r("\(base.path)/\(sid)/shared/e.txt"))
        XCTAssertNil(r("/tmp/workspace/e.txt"))
    }

    func testDrainKeepsNewestObservationAndDrainSessionRemovesOnlyThatSession() async {
        let tracker = SessionFileChangeTracker.shared
        let base = URL(fileURLWithPath: "/nonexistent-senko-base")
        let a = "char-\(UUID().uuidString)", b = "char-\(UUID().uuidString)"
        await tracker.recordBatch([
            (sid: a, rawPath: "/var/senko/workspace/f.txt", op: 0, tsNs: 200),
            (sid: a, rawPath: "/var/senko/workspace/f.txt", op: 1, tsNs: 100),   // older: ignored
            (sid: a, rawPath: "/var/senko/memory/x.md", op: 0, tsNs: 300),       // not a session file
            (sid: b, rawPath: "/var/senko/workspace/g.txt", op: 1, tsNs: 50),
        ], senkoBaseURL: base, verified: true)
        let drainedA = await tracker.drainSession(a)
        XCTAssertEqual(drainedA.keys.sorted(), ["workspace/f.txt"])
        XCTAssertEqual(drainedA["workspace/f.txt"]?.op, .upsert)
        XCTAssertEqual(drainedA["workspace/f.txt"]?.observedAtNs, 200)
        XCTAssertTrue(drainedA["workspace/f.txt"]?.verified ?? false)
        let againA = await tracker.drainSession(a)
        XCTAssertTrue(againA.isEmpty)

        await tracker.recordBatch([(sid: b, rawPath: "/var/senko/workspace/g.txt", op: 0, tsNs: 60)],
                                  senkoBaseURL: base)
        let drainedB = await tracker.drainSession(b)
        XCTAssertEqual(drainedB["workspace/g.txt"]?.op, .upsert, "newer observation replaces the delete")
        XCTAssertEqual(drainedB["workspace/g.txt"]?.verified, false)
    }

    func testMtimeFilter() async throws {
        let tracker = SessionFileChangeTracker.shared
        let base = CharTemp.directory("tracker")
        defer { try? FileManager.default.removeItem(at: base) }
        let sid = "char-\(UUID().uuidString)"
        let dir = base.appendingPathComponent(sid).appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fresh = dir.appendingPathComponent("fresh.txt")
        let stale = dir.appendingPathComponent("stale.txt")
        try Data("x".utf8).write(to: fresh)
        try Data("x".utf8).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: stale.path)

        await tracker.recordBatch([
            (sid: sid, rawPath: "/var/senko/workspace/fresh.txt", op: 0, tsNs: 1),
            (sid: sid, rawPath: "/var/senko/workspace/stale.txt", op: 0, tsNs: 1),
            (sid: sid, rawPath: "/var/senko/workspace/missing.txt", op: 0, tsNs: 1),
            (sid: sid, rawPath: "/var/senko/workspace/gone.txt", op: 1, tsNs: 1),
        ], senkoBaseURL: base)
        let drained = await tracker.drainAllWithMtimeFilter(senkoBaseURL: base)[sid] ?? [:]
        XCTAssertEqual(drained.keys.sorted(), ["workspace/fresh.txt", "workspace/gone.txt", "workspace/missing.txt"])
        XCTAssertEqual(drained["workspace/gone.txt"]?.op, .delete)
        let kept = await tracker.drainSession(sid)
        XCTAssertEqual(kept.keys.sorted(), ["workspace/stale.txt"], "unverified upsert whose mtime lags stays pending")
    }
}
