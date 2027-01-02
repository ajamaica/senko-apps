import Foundation
import UIKit
import XCTest
@testable import Senko

/// Pins persisted and wire formats owned by `src/ios/Shared/` (shared
/// utilities spec, parts A and B): `env-vars.json` and its Keychain items,
/// log file names and retention, the pending-share record, the Live Activity
/// content state keys, the `senko://` route table and cl100k token counts.
@MainActor
final class SharedFormatsCharacterizationTests: XCTestCase {

    // MARK: - env-vars.json

    private var envFile: URL { CharDB.senkoChat.appendingPathComponent("env-vars.json") }
    private let envService = "com.usesenko.app.envvar"

    private func withEnvFileRestored(_ body: () throws -> Void) rethrows {
        let saved = try? Data(contentsOf: envFile)
        defer {
            if let saved { try? saved.write(to: envFile, options: .atomic) } else { try? FileManager.default.removeItem(at: envFile) }
            EnvVarStore.shared.reloadFromDisk()
        }
        try body()
    }

    func testEnvVarsFileShapeAndReferenceDateSeconds() throws {
        try withEnvFileRestored {
            let before = Date()
            EnvVarStore.shared.add(key: "  char_probe_key ", value: "value-ü-\u{7}ok\tTab", note: "a note")
            let entry = try XCTUnwrap(EnvVarStore.shared.entries.first { $0.key == "CHAR_PROBE_KEY" },
                                      "names are trimmed and uppercased")
            defer { EnvVarStore.shared.delete(id: entry.id) }
            let array = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: envFile)) as? [[String: Any]])
            let raw = try XCTUnwrap(array.first { $0["key"] as? String == "CHAR_PROBE_KEY" })
            XCTAssertEqual(CharJSON.sortedKeys(raw), ["createdAt", "id", "key", "note"])
            XCTAssertEqual(raw["note"] as? String, "a note")
            let id = try XCTUnwrap(raw["id"] as? String)
            XCTAssertEqual(id, id.uppercased())
            XCTAssertNotNil(UUID(uuidString: id))
            let createdAt = try XCTUnwrap(raw["createdAt"] as? Double)
            XCTAssertEqual(createdAt, before.timeIntervalSinceReferenceDate, accuracy: 30,
                           "seconds since 2001-01-01, not Unix epoch")

            // Value: Keychain, synchronizable, service + account = name; sanitised to printable ASCII + tab.
            let value = CharKeychain.data(service: envService, account: "CHAR_PROBE_KEY", synchronizable: true)
            XCTAssertEqual(value.flatMap { String(data: $0, encoding: .utf8) }, "value--ok\tTab")
            XCTAssertNil(CharKeychain.data(service: envService, account: id), "account is the name, not the id")
            XCTAssertEqual(EnvVarStore.shared.allAsDict()["CHAR_PROBE_KEY"], "value--ok\tTab")
            XCTAssertFalse(FileManager.default.contents(atPath: envFile.path).map {
                String(decoding: $0, as: UTF8.self).contains("value-ok") } ?? true, "values never hit the file")
        }
    }

    func testEnvVarsFileDecodesLegacyShapes() throws {
        try withEnvFileRestored {
            try Data("""
                [{"id":"11111111-1111-1111-1111-111111111111","key":"OLD_NO_NOTE","createdAt":700000000},
                 {"id":"22222222-2222-2222-2222-222222222222","key":"WITH_NOTE","createdAt":700000001.5,"note":"n"}]
                """.utf8).write(to: envFile, options: .atomic)
            EnvVarStore.shared.reloadFromDisk()
            let entries = EnvVarStore.shared.entries
            XCTAssertEqual(entries.map(\.key), ["OLD_NO_NOTE", "WITH_NOTE"])
            XCTAssertEqual(entries.map(\.note), ["", "n"])
            XCTAssertEqual(entries[0].createdAt, Date(timeIntervalSinceReferenceDate: 700_000_000))
            XCTAssertEqual(entries[0].createdAt.timeIntervalSince1970, 1_678_307_200)

            try Data("not json".utf8).write(to: envFile, options: .atomic)
            EnvVarStore.shared.reloadFromDisk()
            XCTAssertEqual(EnvVarStore.shared.entries.count, 0, "unreadable file is an empty list")
        }
    }

    func testEnvVarNameValidationAndPrivacyDefault() {
        XCTAssertTrue(EnvVarStore.isValidKey("A1_b"))
        XCTAssertTrue(EnvVarStore.isValidKey("lower"))
        XCTAssertFalse(EnvVarStore.isValidKey("1ABC"))
        XCTAssertFalse(EnvVarStore.isValidKey("A-B"))
        XCTAssertFalse(EnvVarStore.isValidKey(" A"))
        XCTAssertFalse(EnvVarStore.isValidKey(""))

        let saved = UserDefaults.standard.object(forKey: "envvar.privacy_mode_enabled")
        defer { UserDefaults.standard.set(saved, forKey: "envvar.privacy_mode_enabled") }
        UserDefaults.standard.removeObject(forKey: "envvar.privacy_mode_enabled")
        XCTAssertTrue(EnvVarPrivacyStore.isEnabled(), "absent key means ON")
        UserDefaults.standard.set(false, forKey: "envvar.privacy_mode_enabled")
        XCTAssertFalse(EnvVarPrivacyStore.isEnabled())
    }

    func testRedactorMasks() {
        XCTAssertEqual(EnvVarRedactor.mask("abc"), "***")
        XCTAssertEqual(EnvVarRedactor.mask("abcdefgh"), "ab****gh")
        XCTAssertEqual(EnvVarRedactor.mask("sk-1234567890"), "sk*********90")
        let (text, hits) = EnvVarRedactor.redact("key=sk-1234567890 again sk-1234567890 short=abcd longer=abcdefghij",
                                                 against: ["sk-1234567890", "abcd", "abcdefghij", "sk-1234567890"])
        XCTAssertEqual(text, "key=sk*********90 again sk*********90 short=abcd longer=ab******ij")
        XCTAssertEqual(hits, 2)
        XCTAssertEqual(EnvVarRedactor.minMatchLen, 5)
    }

    // MARK: - Logs

    /// The log capture reads the app's lines from standard error, which it points at a pipe.
    func testALogLineReachesStandardErrorWhenItIsAPipe() throws {
        fflush(stderr)
        var ends: [Int32] = [-1, -1]
        XCTAssertEqual(pipe(&ends), 0)
        let saved = dup(STDERR_FILENO)
        XCTAssertGreaterThanOrEqual(dup2(ends[1], STDERR_FILENO), 0)
        close(ends[1])
        Senko.AppLogger(category: "CharTest").info("to the pipe")
        Senko.AppLogger(category: "CharTest").error("and a second line")
        dup2(saved, STDERR_FILENO)
        close(saved)
        _ = fcntl(ends[0], F_SETFL, O_NONBLOCK)
        var buffer = [UInt8](repeating: 0, count: 16384)
        let count = read(ends[0], &buffer, buffer.count)
        close(ends[0])
        // Other threads may have written while the pipe was in place: only this test's lines count.
        let lines = String(decoding: buffer.prefix(max(0, count)), as: UTF8.self)
            .components(separatedBy: "\n").filter { $0.contains("[CharTest]") }
        XCTAssertEqual(lines.count, 2, "\(lines)")
        let stamp = #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{6}[+-]\d{4} .+\[\d+:\d+\] \[CharTest\] "#
        XCTAssertNotNil(lines.first?.range(of: stamp + #"\[INFO\] to the pipe$"#, options: .regularExpression), "\(lines)")
        XCTAssertNotNil(lines.last?.range(of: stamp + #"\[ERROR\] and a second line$"#, options: .regularExpression), "\(lines)")
    }

    func testLogFileNamingTypesAndRetention() async throws {
        let mgr = LoggingManager.shared
        let wasEnabled = mgr.isEnabled
        defer { mgr.isEnabled = wasEnabled }
        XCTAssertEqual(mgr.logDirectory.path, CharDB.library.appendingPathComponent("Logs").path)

        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let crash = DateFormatter()
        crash.locale = Locale(identifier: "en_US_POSIX")
        crash.dateFormat = "yyyyMMdd-HHmmss"
        let now = Date()
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

        mgr.isEnabled = true
        mgr.writeRawLine(category: "CharTest", level: "INFO", message: "first")
        mgr.flushSync()
        let today = mgr.logDirectory.appendingPathComponent("senko-\(day.string(from: now)).log")
        XCTAssertTrue(FileManager.default.fileExists(atPath: today.path), today.path)
        let line = try String(contentsOf: today, encoding: .utf8).components(separatedBy: "\n")
            .last { $0.contains("[CharTest]") } ?? ""
        XCTAssertNotNil(line.range(of: #"^\[\d{2}:\d{2}:\d{2}\] \[CharTest\] \[INFO\] first$"#, options: .regularExpression),
                        line)

        // Seed files, then force a reopen (deleting today's log drops the handle).
        let keep = [
            "senko-\(day.string(from: ago(14))).log", "minis-\(day.string(from: ago(10))).log",
            "crash-\(crash.string(from: ago(3))).log", "char-other-recent.log",
        ]
        let drop = [
            "senko-\(day.string(from: ago(16.5))).log", "minis-\(day.string(from: ago(40))).log",
            "crash-\(crash.string(from: ago(15.5))).log", "char-other-old.log",
        ]
        for name in keep + drop {
            FileManager.default.createFile(atPath: mgr.logDirectory.appendingPathComponent(name).path,
                                           contents: Data("x\n".utf8))
        }
        try FileManager.default.setAttributes([.modificationDate: ago(20)],
                                              ofItemAtPath: mgr.logDirectory.appendingPathComponent("char-other-old.log").path)
        // A misnamed running log falls back to mtime, which is recent: kept.
        FileManager.default.createFile(atPath: mgr.logDirectory.appendingPathComponent("senko-notadate.log").path,
                                       contents: Data())
        defer {
            for name in keep + drop + ["senko-notadate.log"] {
                try? FileManager.default.removeItem(at: mgr.logDirectory.appendingPathComponent(name))
            }
        }

        let types = Dictionary(uniqueKeysWithValues: mgr.logFiles().map { ($0.name, $0.type) })
        XCTAssertEqual(types[keep[0]], "running")
        XCTAssertEqual(types[keep[1]], "running", "legacy minis- logs are listed as running")
        XCTAssertEqual(types[keep[2]], "crash")
        XCTAssertEqual(types[keep[3]], "other")
        let dates = mgr.logFiles().map(\.date)
        XCTAssertEqual(dates, dates.sorted(by: >), "newest first by modification date")

        mgr.deleteLog(at: today)
        mgr.writeRawLine(category: "CharTest", message: "after reopen")
        mgr.flushSync()
        var remaining = Set<String>()
        for _ in 0..<100 {
            remaining = Set((try? FileManager.default.contentsOfDirectory(atPath: mgr.logDirectory.path)) ?? [])
            if drop.allSatisfy({ !remaining.contains($0) }) { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        for name in drop { XCTAssertFalse(remaining.contains(name), "\(name) should be pruned") }
        for name in keep + ["senko-notadate.log"] { XCTAssertTrue(remaining.contains(name), "\(name) should be kept") }
    }

    func testReadLogTailHeader() throws {
        let url = LoggingManager.shared.logDirectory.appendingPathComponent("char-tail.log")
        defer { try? FileManager.default.removeItem(at: url) }
        let body = (1...200).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try Data(body.utf8).write(to: url)
        XCTAssertEqual(LoggingManager.shared.readLog(at: url), body)
        let tail = LoggingManager.shared.readLog(at: url, maxBytes: 100)
        let lines = tail.components(separatedBy: "\n")
        XCTAssertTrue(lines[0].hasPrefix("…"), lines[0])
        XCTAssertTrue(tail.hasSuffix("line 200\n"))
        XCTAssertFalse(lines.dropFirst().contains { $0.hasPrefix("ine") || $0.hasPrefix("ne ") }, "first partial line dropped")
    }

    // MARK: - Pending share

    func testPendingShareRecordJSON() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "group.com.usesenko.app"))
        let saved = defaults.data(forKey: "pendingShare")
        defer { if let saved { defaults.set(saved, forKey: "pendingShare") } else { defaults.removeObject(forKey: "pendingShare") } }

        let share = PendingShare(items: [.init(kind: .inlineText, value: "https://example.com/a?b=c"),
                                         .init(kind: .attachment, value: "open-ABC.pdf")],
                                 timestamp: Date(timeIntervalSince1970: 1_767_323_045))
        SharedContainerStore.savePendingShare(share)
        let data = try XCTUnwrap(defaults.data(forKey: "pendingShare"))
        let obj = try XCTUnwrap(CharJSON.object(data))
        XCTAssertEqual(CharJSON.sortedKeys(obj), ["items", "timestamp"])
        XCTAssertEqual(obj["timestamp"] as? String, "2026-01-02T03:04:05Z")
        let items = obj["items"] as? [[String: String]]
        XCTAssertEqual(items ?? [], [["kind": "inlineText", "value": "https://example.com/a?b=c"],
                                     ["kind": "attachment", "value": "open-ABC.pdf"]])

        defaults.set(Data(#"{"items":[{"kind":"attachment","value":"x.txt"}],"timestamp":"2025-12-31T23:59:59Z"}"#.utf8),
                     forKey: "pendingShare")
        let loaded = try XCTUnwrap(SharedContainerStore.loadPendingShare())
        XCTAssertEqual(loaded.items, [.init(kind: .attachment, value: "x.txt")])
        XCTAssertEqual(loaded.timestamp, Date(timeIntervalSince1970: 1_767_225_599))

        SharedContainerStore.clearPendingShare()
        XCTAssertNil(defaults.data(forKey: "pendingShare"))
    }

    func testPendingShareStagingAndMerge() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "group.com.usesenko.app"))
        let saved = defaults.data(forKey: "pendingShare")
        defer { if let saved { defaults.set(saved, forKey: "pendingShare") } else { defaults.removeObject(forKey: "pendingShare") } }
        SharedContainerStore.clearPendingShare()

        XCTAssertEqual(SharedContainerStore.inlineTextLimit, 1000)
        let short = try XCTUnwrap(SharedContainerStore.stageText(String(repeating: "é", count: 1000)))
        XCTAssertEqual(short.kind, .inlineText)
        let long = try XCTUnwrap(SharedContainerStore.stageText(String(repeating: "a", count: 1001)))
        XCTAssertEqual(long.kind, .attachment)
        XCTAssertNotNil(long.value.range(of: #"^shared-text-[0-9A-F]{8}\.txt$"#, options: .regularExpression), long.value)
        let file = try XCTUnwrap(SharedContainerStore.sharedFileDirectory).appendingPathComponent(long.value)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).count, 1001)
        XCTAssertEqual(SharedContainerStore.sharedFileDirectory?.lastPathComponent, "ShareExtension")

        XCTAssertFalse(SharedContainerStore.commitPendingShare([]))
        XCTAssertTrue(SharedContainerStore.commitPendingShare([.init(kind: .inlineText, value: "one")]))
        XCTAssertTrue(SharedContainerStore.commitPendingShare([.init(kind: .inlineText, value: "two")]))
        XCTAssertEqual(SharedContainerStore.loadPendingShare()?.items.map(\.value), ["one", "two"],
                       "a record younger than 300 s is appended to")
        SharedContainerStore.savePendingShare(PendingShare(items: [.init(kind: .inlineText, value: "stale")],
                                                           timestamp: Date().addingTimeInterval(-301)))
        XCTAssertTrue(SharedContainerStore.commitPendingShare([.init(kind: .inlineText, value: "fresh")]))
        XCTAssertEqual(SharedContainerStore.loadPendingShare()?.items.map(\.value), ["fresh"], "older records are replaced")
    }

    // MARK: - Live Activity content state

    private func sampleState() -> AgentActivityAttributes.ContentState {
        var s = AgentActivityAttributes.ContentState(
            activeSessionCount: 2,
            sessions: [LiveSessionSnapshot(sessionId: "s1", title: "T", toolIcon: "hammer", toolStatus: "running",
                                           loopIteration: 3)],
            carouselIndex: 0, soulName: "Senko")
        s.finishedAt = Date(timeIntervalSinceReferenceDate: 100)
        return s
    }

    func testContentStateEncodedKeys() throws {
        let data = try JSONEncoder().encode(sampleState())
        let obj = try XCTUnwrap(CharJSON.object(data))
        XCTAssertEqual(CharJSON.sortedKeys(obj), [
            "activeSessionCount", "allCompleted", "audioTitle", "carouselIndex", "finishedAt", "isAudioLoaded",
            "isAudioPlaying", "latestToolIcon", "minimalShowsTool", "privacyMode", "sessions", "soulName",
        ])
        let snap = (obj["sessions"] as? [[String: Any]])?.first
        XCTAssertEqual(CharJSON.sortedKeys(snap), ["isCompleted", "lastMessage", "loopIteration", "sessionId",
                                                    "title", "toolIcon", "toolStatus"])
        XCTAssertEqual(obj["finishedAt"] as? Double, 100)
        XCTAssertEqual(snap?["isCompleted"] as? Bool, false)
        XCTAssertEqual(snap?["lastMessage"] as? String, "")

        var noFinish = sampleState()
        noFinish.finishedAt = nil
        let without = try XCTUnwrap(CharJSON.object(try JSONEncoder().encode(noFinish)))
        XCTAssertNil(without["finishedAt"], "nil finishedAt is omitted")
    }

    /// Spec risk B16.1 fixed in BI-1: the content state now has a tolerant
    /// decoder, so an older state missing defaulted keys still decodes.
    /// (Before BI-1 removing `privacyMode` made decoding throw.)
    func testContentStateDecodeTolerance() throws {
        let full = try JSONEncoder().encode(sampleState())
        var obj = try XCTUnwrap(CharJSON.object(full))
        obj.removeValue(forKey: "finishedAt")
        XCTAssertNoThrow(try JSONDecoder().decode(AgentActivityAttributes.ContentState.self,
                                                   from: JSONSerialization.data(withJSONObject: obj)))
        obj.removeValue(forKey: "privacyMode")
        let decoded = try JSONDecoder().decode(AgentActivityAttributes.ContentState.self,
                                               from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertFalse(decoded.privacyMode, "a missing key takes its default")
        XCTAssertEqual(decoded.soulName, "Senko")
    }

    // MARK: - senko:// routes

    private func route(_ string: String) {
        DeepLinkRouter.handle(url: URL(string: string)!, shareCoordinator: ShareCoordinator.shared)
    }

    private func resetCoordinator() {
        let c = DeepLinkCoordinator.shared
        c.pendingSettingsTarget = nil
        c.pendingLogsTab = nil
        c.pendingEnvVarCreate = nil
        c.pendingRootfsManagement = false
        c.pendingFocus = [:]
        c.showAlarmList = false
        c.showTerminal = false
        c.pendingTerminalCommand = nil
        c.terminalInitCommand = nil
        c.pendingArtifact = nil
    }

    func testSettingsRouteTable() {
        let c = DeepLinkCoordinator.shared
        defer { resetCoordinator() }
        let table: [(String, SettingsDeepLinkTarget)] = [
            ("senko://settings", .home),
            ("senko://settings/", .home),
            ("senko://settings/providers", .providers),
            ("senko://settings/providers/inst-1", .providerDetail(instanceId: "inst-1")),
            ("senko://settings/providers/inst-1/extra", .providerDetail(instanceId: "inst-1")),
            ("senko://settings/model-groups", .modelGroups),
            ("senko://settings/model_groups/g-9", .modelGroupDetail(groupId: "g-9")),
            ("senko://settings/usage", .usage), ("senko://settings/usage-stats", .usage),
            ("senko://settings/usage_stats", .usage),
            ("senko://settings/skills", .skills), ("senko://settings/soul", .soul),
            ("senko://settings/mcp-servers", .mcpIntegrations), ("senko://settings/mcp_servers", .mcpIntegrations),
            ("senko://settings/mcp", .mcpIntegrations),
            ("senko://settings/mcp-servers/my%20server", .mcpServerDetail(serverId: "my server")),
            ("senko://settings/mcp-servers/a%2Fb", .mcpServerDetail(serverId: "a")),
            ("senko://settings/memory", .memory), ("senko://settings/storage", .storage),
            ("senko://settings/appearance", .appearance), ("senko://settings/about", .about),
            ("senko://settings/permissions", .permissions),
            ("senko://settings/mount-external", .mountedFolders), ("senko://settings/mounts", .mountedFolders),
            ("senko://settings/mounted_folders", .mountedFolders),
            ("senko://settings/shared-folders", .sharedFolders), ("senko://settings/shared_folders", .sharedFolders),
            ("senko://settings/logs", .logs), ("senko://settings/background", .background),
            ("senko://settings/environments", .environments), ("senko://settings/integrations", .integrations),
            ("senko://settings/Providers", .home), ("senko://settings/nonsense", .home),
        ]
        for (url, expected) in table {
            resetCoordinator()
            route(url)
            XCTAssertEqual(c.pendingSettingsTarget, expected, url)
        }
    }

    func testSettingsRouteParameters() {
        let c = DeepLinkCoordinator.shared
        defer { resetCoordinator() }
        resetCoordinator()
        route("senko://settings/logs?tab=config-audit")
        XCTAssertEqual(c.pendingLogsTab, "config-audit")

        resetCoordinator()
        route("senko://settings/environments?create_key=API_TOKEN&create_value=a%20b&create_key=SECOND")
        XCTAssertEqual(c.pendingEnvVarCreate?.key, "API_TOKEN")
        XCTAssertEqual(c.pendingEnvVarCreate?.value, "a b")
        XCTAssertEqual(c.pendingEnvVarCreate?.note, "")
        resetCoordinator()
        route("senko://settings/environments?create_key=")
        XCTAssertNil(c.pendingEnvVarCreate)
        XCTAssertEqual(c.pendingSettingsTarget, .environments)

        resetCoordinator()
        route("senko://settings/background?focus=" + "a:true,b:0, c ,d:maybe,:x,e:FALSE".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!)
        // Current behaviour: the token ":x" yields key "x" (not skipped as an empty key).
        XCTAssertEqual(c.pendingFocus.keys.sorted(), ["a", "b", "c", "d", "e", "x"])
        XCTAssertEqual(c.pendingFocus["x"], .some(nil))
        XCTAssertEqual(c.pendingFocus["a"], .some(true))
        XCTAssertEqual(c.pendingFocus["b"], .some(false))
        XCTAssertEqual(c.pendingFocus["c"], .some(nil))
        XCTAssertEqual(c.pendingFocus["d"], .some(nil))
        XCTAssertEqual(c.pendingFocus["e"], .some(false))

        for alias in ["rootfs", "rootfs-management", "rootfs_management", "mirrors"] {
            resetCoordinator()
            route("senko://settings/\(alias)")
            XCTAssertTrue(c.pendingRootfsManagement, alias)
            XCTAssertNil(c.pendingSettingsTarget, alias)
        }
    }

    func testOtherRoutes() async {
        let c = DeepLinkCoordinator.shared
        defer { resetCoordinator() }
        resetCoordinator()
        route("senko://views/alarm")
        XCTAssertTrue(c.showAlarmList)
        resetCoordinator()
        route("senko://views/other")
        XCTAssertFalse(c.showAlarmList)

        // A command waits for the user's confirmation (tail-shell.md, second review).
        route("senko://open_terminal?init_command=ls%20-la")
        XCTAssertFalse(c.showTerminal)
        XCTAssertEqual(c.pendingTerminalCommand, "ls -la")
        c.confirmTerminalCommand(shown: "ls -la")
        XCTAssertTrue(c.showTerminal)
        XCTAssertEqual(c.terminalInitCommand, "ls -la")

        var seen: [String] = []
        let token = NotificationCenter.default.addObserver(forName: .openSessionFromIntent, object: nil, queue: nil) { n in
            seen.append(n.userInfo?["sessionId"] as? String ?? "<nil>")
        }
        defer { NotificationCenter.default.removeObserver(token) }
        route("senko://sessions/abc")
        route("senko://session/legacy-1")
        route("senko://sessions/a/b/")
        route("senko://sessions/")
        XCTAssertEqual(seen, ["abc", "legacy-1", "a/b"])

        resetCoordinator()
        route("minis://settings/providers")
        route("senko:settings")
        route("SENKO://settings/providers")
        XCTAssertNil(c.pendingSettingsTarget, "only the exact `senko` scheme with a host routes")

        _ = QuickActionRouter.shared.consumeWidgetDraft()
        route("senko://action/prompt?text=%20%20hello%20there%0A")
        XCTAssertEqual(QuickActionRouter.shared.consumeWidgetDraft(), "hello there")
        route("senko://action/prompt?text=" + String(repeating: "x", count: 2001))
        XCTAssertNil(QuickActionRouter.shared.consumeWidgetDraft())
        route("senko://action/prompt?text=" + String(repeating: "x", count: 2000))
        XCTAssertEqual(QuickActionRouter.shared.consumeWidgetDraft()?.count, 2000)
        XCTAssertEqual(QuickActionRouter.maxLinkPromptLength, 2000)
    }

    // MARK: - Token counting (cl100k)

    func testTokenCountsForFixedStrings() {
        let t = BPETokenizer.shared
        let cases: [(String, Int)] = [
            ("", 0),
            ("hello world", 2),
            ("The quick brown fox jumps over the lazy dog.", 10),
            ("你好，世界", 6),
            ("func main() {\n    print(\"hi\")\n}\n", 10),
            ("senko://settings/logs?tab=config-audit", 10),
            ("I'm   spaced\t\tout\n\n\nok", 8),
            ("12345678901", 4),
            ("🦊🦊", 6),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(t.countTokens(text), expected, "\(text.debugDescription)")
        }
    }

    func testImageTokenEstimates() {
        func png(_ w: Int, _ h: Int) -> Data {
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { _ in }.pngData()!
        }
        let t = BPETokenizer.shared
        XCTAssertEqual(t.countImageTokens(png(64, 64)), 85, "minimum 85")
        XCTAssertEqual(t.countImageTokens(png(320, 640)), 200)
        XCTAssertEqual(t.countImageTokens(png(4096, 1024)), 1024, "longer edge scaled to 2048")
        XCTAssertEqual(t.countImageTokens(Data("nope".utf8)), 1000)
    }
}
