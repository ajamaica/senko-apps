import Foundation
import XCTest
@testable import Senko

/// Pins the deliberate behaviour changes of the clean-room config registry
/// (dotted child ids, agent-only actors, no main-thread waits, exact-int
/// decoding, `revert_of`) plus the value codec. The characterization suites
/// cover everything kept from the old implementation.
@MainActor
final class ConfigCleanRoomTests: XCTestCase {

    private var saved: [String: Any?] = [:]
    private let keys = ["fabOnLeft", "BrowserCustomViewportWidth", "permissions.senkoConfig.enabled"]

    override func setUp() async throws {
        ConfigRegistry.shared.registerBuiltinsIfNeeded()
        // A request left on screen by an earlier, stalled test would show up as this test's sheet.
        while ConfigConfirmationGate.shared.pending != nil { ConfigConfirmationGate.shared.userReject() }
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        SenkoConfigPermissionStore.shared.enabled = true
        UserDefaults.standard.set(false, forKey: "fabOnLeft")
        UserDefaults.standard.set(0, forKey: "BrowserCustomViewportWidth")
    }

    override func tearDown() async throws {
        for (k, v) in saved {
            if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    /// `ConfigCLI.run` with a deadline long enough to ride out the main-thread
    /// stall the test host has right after launch (WebContent start-up), which
    /// this suite meets first because it sorts before the characterization suites.
    private func cli(_ args: [String], stdin: String? = nil,
                     sheet: ConfigCLI.Sheet = .untouched) async -> ConfigCLI.Result {
        await ConfigCLI.run(args, stdin: stdin, sheet: sheet, timeout: 180)
    }

    // MARK: - Value codec

    func testParserSplitsIntAndDouble() throws {
        XCTAssertEqual(try ConfigValue.parse("1"), .int(1))
        if case .double = try ConfigValue.parse("1.0") {} else { XCTFail("1.0 must decode as a double") }
        if case .double = try ConfigValue.parse("1e3") {} else { XCTFail("1e3 must decode as a double") }
        XCTAssertEqual(try ConfigValue.parse(" [true, null, \"a\\/b\", {\"k\": -2}] "),
                       .array([.bool(true), .null, .string("a/b"), .object(["k": .int(-2)])]))
        XCTAssertEqual(try ConfigValue.parse("\"\\ud83d\\ude00\""), .string("😀"))
        XCTAssertThrowsError(try ConfigValue.parse("{not json"))
        XCTAssertThrowsError(try ConfigValue.parse("01"))
        XCTAssertThrowsError(try ConfigValue.parse("[1,]"))
    }

    func testEncoderSortsKeysAndLeavesSlashes() {
        let value = ConfigValue.object(["b": .string("p/m"), "a": .double(0.5), "c": .array([.null, .bool(false)])])
        XCTAssertEqual(value.jsonText, #"{"a":0.5,"b":"p/m","c":[null,false]}"#)
        XCTAssertEqual(ConfigValue.string("line\n\"q\"").jsonText, #""line\n\"q\"""#)
        let long = String(repeating: "x", count: 70) + String(repeating: "y", count: 20)
        XCTAssertEqual(ConfigValue.string(long).displayText,
                       "\"" + String(repeating: "x", count: 60) + "…" + String(repeating: "y", count: 15) + "\"")
    }

    func testIntFieldRejectsWholeDouble() async {
        let r = await cli(["set", "browser.viewportWidth", "640.0"], sheet: .approveAll)
        XCTAssertEqual(r.exit, 2)
        XCTAssertEqual(r.json?["error"] as? String, "validation_failed")
        XCTAssertTrue((r.json?["reason"] as? String ?? "").hasPrefix("type_mismatch: expected int"))
        XCTAssertTrue(r.sheetRows.isEmpty)
        let ok = await cli(["set", "speech.rate", "1"], sheet: .approveAll)
        XCTAssertEqual(ok.exit, 0, "double fields accept ints")
        XCTAssertEqual(UserDefaults.standard.double(forKey: "speechRate"), 1.0)
        UserDefaults.standard.removeObject(forKey: "speechRate")
    }

    // MARK: - Actors

    func testAgentCannotRecordUserActor() async throws {
        let r = await cli(["set", "chat.fabOnLeft", "true", "--actor", "user"], sheet: .approveAll)
        XCTAssertEqual(r.exit, 0, r.stdout)
        let id = try XCTUnwrap((r.json?["audit_ids"] as? [String])?.first)
        XCTAssertEqual(ConfigAuditLog.shared.entry(id: id)?.actor, .agent)

        let revert = await cli(["audit-revert", id, "--actor", "user-revert"], sheet: .approveAll)
        XCTAssertEqual(revert.exit, 0, revert.stdout)
        let revertId = try XCTUnwrap((revert.json?["audit_ids"] as? [String])?.first)
        let row = ConfigAuditLog.shared.entry(id: revertId)
        XCTAssertEqual(row?.actor, .agentRevert)
        XCTAssertEqual(row?.revertOf, id, "the revert row points at the row it reverted")
        XCTAssertEqual(ConfigAuditLog.shared.entry(id: id)?.status, .reverted)
    }

    func testSettingsRevertRecordsUserRevertWithoutSheet() async throws {
        let set = await cli(["set", "browser.viewportWidth", "320"], sheet: .approveAll)
        let id = try XCTUnwrap((set.json?["audit_ids"] as? [String])?.first)
        let result = await ConfigOffloadBridge.revertFromSettings(id: id)
        XCTAssertEqual(result["ok"] as? Bool, true)
        XCTAssertNil(ConfigConfirmationGate.shared.pending)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "BrowserCustomViewportWidth"), 0)
        let newest = ConfigAuditLog.shared.recent(limit: 1).first
        XCTAssertEqual(newest?.actor, .userRevert)
        XCTAssertEqual(newest?.revertOf, id)
    }

    // MARK: - Main thread

    func testMainThreadCallsNeverWait() {
        XCTAssertTrue(Thread.isMainThread)
        let read = ConfigOffloadBridge.readField(path: "chat.fabOnLeft", filter: nil, page: 0, pageSize: 0)
        XCTAssertEqual(read["value"] as? String, "false", "reads run in place on the main thread")
        XCTAssertFalse(ConfigOffloadBridge.allTopics().isEmpty)

        let started = Date()
        let write = ConfigOffloadBridge.writeFields(
            items: [["path": "chat.fabOnLeft", "value_json": "true"] as NSDictionary],
            caption: nil, actorRaw: "agent", sessionId: nil)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1, "a main-thread write returns at once")
        XCTAssertEqual(write["error"] as? String, "internal_error")
        XCTAssertNil(ConfigConfirmationGate.shared.pending, "no sheet was queued")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "fabOnLeft"))
        let revert = ConfigOffloadBridge.auditRevert(id: "x", actorRaw: "agent-revert", sessionId: nil, skipConfirmation: false)
        XCTAssertEqual(revert["error"] as? String, "internal_error")
    }

    // MARK: - Timeout

    func testUnansweredSheetTimesOutWith124AndAuditsTimeout() async throws {
        XCTAssertEqual(ConfigConfirmationGate.timeout, 120, "the shipped timeout is 120 s")
        ConfigConfirmationGate.timeout = 2
        defer { ConfigConfirmationGate.timeout = 120 }
        let r = await cli(["set", "chat.fabOnLeft", "true", "--caption", "short timeout"],
                                    sheet: .untouched)
        XCTAssertEqual(r.exit, 124, r.stdout)
        XCTAssertEqual(r.json?["error"] as? String, "timeout")
        XCTAssertNotNil(r.json?["user_message"] as? String)
        XCTAssertEqual(r.sheetCaption, "short timeout")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "fabOnLeft"))
        XCTAssertNil(ConfigConfirmationGate.shared.pending, "a timed-out request leaves the screen")
        let newest = ConfigAuditLog.shared.recent(limit: 1).first
        XCTAssertEqual(newest?.key, "chat.fabOnLeft")
        XCTAssertEqual(newest?.status, .timeout)
        XCTAssertNil(newest?.confirmedAt)
    }

    // MARK: - Dotted child ids

    func testModelIdsWithDotsAreAddressable() async throws {
        let label = "Char Dotted \(UUID().uuidString.prefix(6))"
        let add = await cli(["add", "providers",
                                       #"{"providerType":"openAI","label":"\#(label)","customBaseURL":"http://127.0.0.1:9"}"#],
                                      sheet: .approveAll)
        XCTAssertEqual(add.exit, 0, add.stdout)
        let instance = try XCTUnwrap((add.json?["applied"] as? [[String: Any]])?.first?["new"] as? String)
        defer { ProviderConfigStore.shared.removeInstance(instance) }

        let model = await cli(["add", "models", #"{"instance_id":"\#(instance)","model_id":"gpt-4.1"}"#],
                                        sheet: .approveAll)
        XCTAssertEqual(model.exit, 0, model.stdout)
        let entryId = try XCTUnwrap((model.json?["applied"] as? [[String: Any]])?.first?["new"] as? String)
        XCTAssertEqual(entryId, "\(instance)/gpt-4.1")

        let set = await cli(["set", "models.\(entryId).displayName", "\"Dotted\""], sheet: .approveAll)
        XCTAssertEqual(set.exit, 0, set.stdout)
        XCTAssertEqual(set.sheetRows.first?.path, "models.\(entryId).displayName")
        let get = await cli(["get", "models.\(entryId).displayName"])
        XCTAssertEqual(get.json?["value"] as? String, "\"Dotted\"")
        let ctx = await cli(["get", "models.\(entryId).contextWindowOverride"])
        XCTAssertEqual(ctx.json?["value"] as? String, "0")

        // A filter containing "/" now matches entry ids (no `\/` escaping).
        let filtered = await cli(["get", "models", "--filter", "\(instance)/gpt-4.1"])
        XCTAssertEqual(filtered.json?["matched"] as? Int, 1)
    }
}
