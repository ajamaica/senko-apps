import Foundation
import XCTest
@testable import Senko

/// Black-box pins for the `senko-config` guest command (config-registry spec
/// §3, §7, §8): envelope shapes, `get`'s JSON-in-a-string value, the exit-code
/// map, secret masking and the master switch. Driven through `ConfigTool.run`
/// with real argv and fds; the confirmation sheet is answered through the
/// gate's user actions, the same ones the sheet's buttons call.
@MainActor
final class ConfigToolCharacterizationTests: XCTestCase {

    private var savedDefaults: [String: Any?] = [:]
    private let touchedKeys = ["fabOnLeft", "BrowserCustomViewportWidth", "fileBrowser.sortKey",
                               "speechRate", "appearanceMode", "permissions.senkoConfig.enabled"]

    override func setUp() async throws {
        ConfigRegistry.shared.registerBuiltinsIfNeeded()
        for k in touchedKeys { savedDefaults[k] = UserDefaults.standard.object(forKey: k) }
        SenkoConfigPermissionStore.shared.enabled = true
        UserDefaults.standard.set(false, forKey: "fabOnLeft")
        UserDefaults.standard.set(0, forKey: "BrowserCustomViewportWidth")
        UserDefaults.standard.set("name", forKey: "fileBrowser.sortKey")
    }

    override func tearDown() async throws {
        SenkoConfigPermissionStore.shared.enabled = true
        for (k, v) in savedDefaults {
            if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    // MARK: - Standard envelope (list-topics / topic-help / usage errors)

    func testListTopicsUsesStandardEnvelope() async {
        let r = await ConfigCLI.run(["list-topics"])
        XCTAssertEqual(r.exit, 0)
        let env = r.json
        XCTAssertEqual(CharJSON.sortedKeys(env), ["action", "data", "ok", "timestamp", "tool"])
        XCTAssertEqual(env?["ok"] as? Bool, true)
        XCTAssertEqual(env?["tool"] as? String, "senko-config")
        XCTAssertEqual(env?["action"] as? String, "list-topics")
        let topics = (env?["data"] as? [String: Any])?["topics"] as? [String] ?? []
        XCTAssertEqual(topics, topics.sorted(), "topics are sorted")
        for t in ["appearance", "background", "browser", "chat", "defaults", "envvars", "files", "groups",
                  "logs", "memory", "models", "permissions", "providers", "rootfs-mirror", "session",
                  "soul", "speech", "sync", "system", "thinkingrules"] {
            XCTAssertTrue(topics.contains(t), "missing topic \(t) in \(topics)")
        }
    }

    func testBareCommandListsTopics() async {
        let r = await ConfigCLI.run([])
        XCTAssertEqual(r.exit, 0)
        XCTAssertEqual(r.json?["action"] as? String, "list-topics")
    }

    func testOutputIsPrettyPrintedWithSortedKeysUnlessCompact() async {
        let pretty = await ConfigCLI.run(["list-topics"])
        XCTAssertTrue(pretty.stdout.hasPrefix("{\n  \"action\" : \"list-topics\",\n  \"data\" : {"),
                      pretty.stdout)
        let compact = await ConfigCLI.run(["list-topics", "--compact"])
        // --compact is one line; key order is not sorted in that mode.
        XCTAssertEqual(compact.stdout.filter { $0 == "\n" }.count, 1, compact.stdout)
        XCTAssertEqual(compact.json?["action"] as? String, "list-topics")
        // Standard-envelope timestamps are local ISO-8601 with a colon offset.
        XCTAssertNotNil((pretty.json?["timestamp"] as? String)?
            .range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}([+-]\d{2}:\d{2}|Z)$"#, options: .regularExpression))
    }

    func testTopicHelpFieldShape() async {
        let r = await ConfigCLI.run(["topic-help", "chat"])
        XCTAssertEqual(r.exit, 0)
        let data = r.json?["data"] as? [String: Any]
        XCTAssertEqual(data?["topic"] as? String, "chat")
        let fields = data?["fields"] as? [[String: Any]] ?? []
        let paths = fields.compactMap { $0["path"] as? String }
        XCTAssertEqual(paths, ["chat.autoFocusAfterReply", "chat.fabOnLeft", "chat.inputFontSize",
                               "chat.keepScreenAwake", "chat.messageFontSize", "chat.returnKey",
                               "chat.toolPreview"])
        let fab = fields.first { $0["path"] as? String == "chat.fabOnLeft" }
        XCTAssertEqual(CharJSON.sortedKeys(fab), ["access", "description", "display_name", "path",
                                                   "revertable", "risk", "schema"])
        XCTAssertEqual(fab?["schema"] as? String, "bool")
        XCTAssertEqual(fab?["access"] as? String, "readwrite")
        XCTAssertEqual(fab?["risk"] as? String, "normal")
        XCTAssertEqual(fab?["revertable"] as? Bool, true)
        let returnKey = fields.first { $0["path"] as? String == "chat.returnKey" }
        XCTAssertEqual(returnKey?["schema"] as? String, "one of: newline, send")
    }

    func testTopicHelpSchemaRendering() async {
        func schema(_ topic: String, _ path: String) async -> String? {
            let r = await ConfigCLI.run(["topic-help", topic])
            let fields = (r.json?["data"] as? [String: Any])?["fields"] as? [[String: Any]] ?? []
            return fields.first { $0["path"] as? String == path }?["schema"] as? String
        }
        let viewport = await schema("browser", "browser.viewportWidth")
        XCTAssertEqual(viewport, "int (0..4096)")
        let rate = await schema("speech", "speech.rate")
        XCTAssertEqual(rate, "double (0.0..1.0)")
        let ua = await schema("browser", "browser.customUA")
        XCTAssertEqual(ua, "string max 1024 chars")
        let sortKey = await schema("files", "files.sortKey")
        XCTAssertEqual(sortKey, "string")
        let loop = await schema("defaults", "defaults.agentLoopEntries")
        XCTAssertEqual(loop, "[string]")
        let providers = await schema("providers", "providers")
        XCTAssertEqual(providers, "json")
    }

    func testTopicHelpUnknownTopicIsOkWithNoFields() async {
        let r = await ConfigCLI.run(["topic-help", "no-such-topic"])
        XCTAssertEqual(r.exit, 0)
        let data = r.json?["data"] as? [String: Any]
        XCTAssertEqual((data?["fields"] as? [Any])?.count, 0)
    }

    func testUsageErrorEnvelopeAndExit2() async {
        let r = await ConfigCLI.run(["get"])
        XCTAssertEqual(r.exit, 2)
        let env = r.json
        XCTAssertEqual(CharJSON.sortedKeys(env), ["action", "error", "ok", "timestamp", "tool"])
        XCTAssertEqual(env?["ok"] as? Bool, false)
        XCTAssertEqual(env?["action"] as? String, "get")
        let error = env?["error"] as? [String: Any]
        XCTAssertEqual(error?["code"] as? String, "invalid_args")
        XCTAssertNotNil(error?["message"] as? String)
    }

    func testUnknownSubcommandIsUsageError() async {
        let r = await ConfigCLI.run(["frobnicate"])
        XCTAssertEqual(r.exit, 2)
        XCTAssertEqual((r.json?["error"] as? [String: Any])?["code"] as? String, "invalid_args")
    }

    func testHelpGoesToStderrAndExitsZero() async {
        for flag in ["--help", "-h"] {
            let r = await ConfigCLI.run(["get", "chat.fabOnLeft", flag])
            XCTAssertEqual(r.exit, 0)
            XCTAssertEqual(r.stdout, "")
            XCTAssertTrue(r.stderr.contains("senko-config"), r.stderr)
            XCTAssertTrue(r.stderr.contains("audit-revert"), r.stderr)
        }
    }

    func testSetBatchValidationOfSizeIsUsageError() async {
        let empty = await ConfigCLI.run(["set-batch"], stdin: "[]")
        XCTAssertEqual(empty.exit, 2)
        XCTAssertEqual(empty.json?["action"] as? String, "set-batch")
        let items = (0..<51).map { _ in ["path": "chat.fabOnLeft", "value_json": "true"] }
        let big = String(data: try! JSONSerialization.data(withJSONObject: items), encoding: .utf8)!
        let tooMany = await ConfigCLI.run(["set-batch"], stdin: big)
        XCTAssertEqual(tooMany.exit, 2)
        let notArray = await ConfigCLI.run(["set-batch"], stdin: "{\"path\":\"x\"}")
        XCTAssertEqual(notArray.exit, 2)
    }

    // MARK: - Bridge envelope: get

    func testGetReturnsValueAsJSONText() async {
        UserDefaults.standard.set(true, forKey: "fabOnLeft")
        let r = await ConfigCLI.run(["get", "chat.fabOnLeft"])
        XCTAssertEqual(r.exit, 0)
        let env = r.json
        XCTAssertEqual(CharJSON.sortedKeys(env), ["display_name", "ok", "schema", "value"])
        XCTAssertEqual(env?["value"] as? String, "true", "value is a STRING holding JSON")
        XCTAssertEqual(env?["schema"] as? String, "bool")

        UserDefaults.standard.set("dateModified", forKey: "fileBrowser.sortKey")
        let s = await ConfigCLI.run(["get", "files.sortKey"])
        XCTAssertEqual(s.json?["value"] as? String, "\"dateModified\"")

        UserDefaults.standard.set(1024, forKey: "BrowserCustomViewportWidth")
        let i = await ConfigCLI.run(["get", "browser.viewportWidth"])
        XCTAssertEqual(i.json?["value"] as? String, "1024")
    }

    func testGetDefaultsWhenKeyAbsent() async {
        UserDefaults.standard.removeObject(forKey: "speechRate")
        let r = await ConfigCLI.run(["get", "speech.rate"])
        XCTAssertEqual(r.json?["value"] as? String, "0.5")
        UserDefaults.standard.removeObject(forKey: "appearanceMode")
        let theme = await ConfigCLI.run(["get", "appearance.theme"])
        XCTAssertEqual(theme.json?["value"] as? String, "\"system\"")
        UserDefaults.standard.set(2, forKey: "appearanceMode")
        let dark = await ConfigCLI.run(["get", "appearance.theme"])
        XCTAssertEqual(dark.json?["value"] as? String, "\"dark\"", "int-coded enum exposes the case name")
        UserDefaults.standard.set(99, forKey: "appearanceMode")
        let bad = await ConfigCLI.run(["get", "appearance.theme"])
        XCTAssertEqual(bad.json?["value"] as? String, "\"system\"", "out-of-range index reads as default")
    }

    func testGetUnknownPathIsBridgeEnvelopeExit2() async {
        let r = await ConfigCLI.run(["get", "chat.noSuchField"])
        XCTAssertEqual(r.exit, 2)
        XCTAssertEqual(CharJSON.sortedKeys(r.json), ["error", "ok", "reason"])
        XCTAssertEqual(r.json?["error"] as? String, "unknown_path")
        XCTAssertNil(r.json?["tool"], "bridge envelopes carry no tool/action/timestamp")
    }

    func testGetReadOnlyMasterSwitchIsReadable() async {
        let r = await ConfigCLI.run(["get", "permissions.senkoConfig.enabled"])
        XCTAssertEqual(r.exit, 0)
        XCTAssertEqual(r.json?["value"] as? String, "true")
    }

    func testGetHiddenFieldIsPermissionDenied126() async {
        // providers.<id>.oauthToken / envvars.<key>.value are hidden fields;
        // a nonexistent child id is unknown_path instead. Use an env var.
        EnvVarStore.shared.add(key: "CHAR_HIDDEN_PROBE", value: "secret-value-123", note: "")
        defer {
            if let id = EnvVarStore.shared.entries.first(where: { $0.key == "CHAR_HIDDEN_PROBE" })?.id {
                EnvVarStore.shared.delete(id: id)
            }
        }
        let r = await ConfigCLI.run(["get", "envvars.CHAR_HIDDEN_PROBE.value"])
        XCTAssertEqual(r.exit, 126)
        XCTAssertEqual(r.json?["error"] as? String, "permission_denied")
        XCTAssertFalse(r.stdout.contains("secret-value-123"))
        let note = await ConfigCLI.run(["get", "envvars.CHAR_HIDDEN_PROBE.note"])
        XCTAssertEqual(note.exit, 0)
        XCTAssertEqual(note.json?["value"] as? String, "\"\"")
    }

    func testFilterAndPaginationMetadata() async {
        // A scalar that doesn't match collapses to null with matched:0.
        let r = await ConfigCLI.run(["get", "files.sortKey", "--filter", "zzz-no-match"])
        XCTAssertEqual(r.exit, 0)
        let env = r.json
        XCTAssertEqual(env?["filtered"] as? Bool, true)
        XCTAssertEqual(env?["filter"] as? String, "zzz-no-match")
        XCTAssertEqual(env?["matched"] as? Int, 0)
        XCTAssertEqual(env?["total"] as? Int, 1)
        XCTAssertEqual(env?["value"] as? String, "null")

        // Arrays paginate; an out-of-range page is an empty array, not an error.
        let models = await ConfigCLI.run(["get", "groups", "--page", "99", "--page-size", "5"])
        XCTAssertEqual(models.exit, 0)
        let pagination = models.json?["pagination"] as? [String: Any]
        XCTAssertEqual(CharJSON.sortedKeys(pagination),
                       ["has_next", "has_prev", "page", "page_size", "total", "total_pages"])
        XCTAssertEqual(pagination?["page"] as? Int, 99)
        XCTAssertEqual(pagination?["page_size"] as? Int, 5)
        XCTAssertEqual(pagination?["has_next"] as? Bool, false)
        XCTAssertEqual(pagination?["has_prev"] as? Bool, true)
        XCTAssertGreaterThanOrEqual(pagination?["total_pages"] as? Int ?? 0, 1)
        XCTAssertEqual(models.json?["value"] as? String, "[]")
        XCTAssertNotNil(models.json?["agent_hint"] as? String)

        let clamped = await ConfigCLI.run(["get", "groups", "--page-size", "1000"])
        XCTAssertEqual((clamped.json?["pagination"] as? [String: Any])?["page_size"] as? Int, 100)
        XCTAssertEqual((clamped.json?["pagination"] as? [String: Any])?["page"] as? Int, 1)
    }

    // MARK: - Writes, exit codes 0 / 2 / 125

    func testApprovedSetEnvelopeAuditAndSheet() async throws {
        let r = await ConfigCLI.run(["set", "chat.fabOnLeft", "true", "--caption", "move fab", "--session", "S-char"],
                                    sheet: .approveAll)
        XCTAssertEqual(r.exit, 0, r.stdout)
        let env = r.json
        XCTAssertEqual(CharJSON.sortedKeys(env), ["applied", "audit_ids", "audit_url", "ok", "user_message"])
        XCTAssertEqual(env?["audit_url"] as? String, "senko://settings/logs?tab=config-audit")
        let applied = env?["applied"] as? [[String: Any]] ?? []
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(CharJSON.sortedKeys(applied.first), ["display_name", "new", "old", "path"])
        XCTAssertEqual(applied.first?["path"] as? String, "chat.fabOnLeft")
        XCTAssertEqual(applied.first?["old"] as? String, "false")
        XCTAssertEqual(applied.first?["new"] as? String, "true")
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "fabOnLeft"), true)

        XCTAssertEqual(r.sheetCaption, "move fab")
        XCTAssertEqual(r.sheetRows.count, 1)
        XCTAssertEqual(r.sheetRows.first?.verb, "set")
        XCTAssertEqual(r.sheetRows.first?.path, "chat.fabOnLeft")

        let ids = env?["audit_ids"] as? [String] ?? []
        XCTAssertEqual(ids.count, 1)
        let row = CharDB.rows("""
            SELECT actor, session_id, scope, key, old_value, new_value, status, revert_of, caption,
                   confirmed_at IS NOT NULL, typeof(at), typeof(confirmed_at)
            FROM config_audit WHERE id = '\(ids[0])'
            """, at: ConfigAuditDB.url).first
        XCTAssertEqual(row, ["agent", "S-char", "chat", "chat.fabOnLeft", "false", "true", "applied", nil,
                             "move fab", "1", "real", "real"])

        // audit-get exposes the row without the caption.
        let get = await ConfigCLI.run(["audit-get", ids[0]])
        XCTAssertEqual(get.exit, 0)
        let entry = get.json?["entry"] as? [String: Any]
        XCTAssertEqual(CharJSON.sortedKeys(entry),
                       ["actor", "at", "confirmed_at", "id", "key", "new", "old", "scope", "session_id", "status"])
        XCTAssertEqual(entry?["old"] as? String, "false")
        XCTAssertEqual(entry?["new"] as? String, "true")
    }

    func testStringDisplayValuesAreQuoted() async {
        let r = await ConfigCLI.run(["set", "files.sortKey", "\"size\""], sheet: .approveAll)
        XCTAssertEqual(r.exit, 0, r.stdout)
        let applied = (r.json?["applied"] as? [[String: Any]])?.first
        XCTAssertEqual(applied?["old"] as? String, "\"name\"")
        XCTAssertEqual(applied?["new"] as? String, "\"size\"")
        XCTAssertEqual(r.sheetRows.first?.old, "\"name\"")
        XCTAssertEqual(r.sheetRows.first?.new, "\"size\"")
    }

    func testCancelledSetIsUserRejected125() async throws {
        let r = await ConfigCLI.run(["set", "chat.fabOnLeft", "true"], sheet: .cancel)
        XCTAssertEqual(r.exit, 125)
        XCTAssertEqual(r.json?["ok"] as? Bool, false)
        XCTAssertEqual(r.json?["error"] as? String, "user_rejected")
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "fabOnLeft"), false)
        let latest = CharDB.rows("SELECT key, status, confirmed_at IS NOT NULL FROM config_audit ORDER BY at DESC LIMIT 1",
                                 at: ConfigAuditDB.url).first
        XCTAssertEqual(latest, ["chat.fabOnLeft", "rejected", "1"])
    }

    func testAllRowsToggledOffIsAllRejected125() async {
        let r = await ConfigCLI.run(["set", "chat.fabOnLeft", "true"], sheet: .approve([false]))
        XCTAssertEqual(r.exit, 125)
        XCTAssertEqual(r.json?["error"] as? String, "all_rejected")
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "fabOnLeft"), false)
    }

    func testValidationFailuresAreExit2BeforeAnySheet() async {
        let cases: [([String], String, String)] = [
            (["set", "chat.fabOnLeft", "\"yes\""], "validation_failed", "type_mismatch: expected bool"),
            (["set", "browser.viewportWidth", "5000"], "validation_failed", "out_of_range: min=0.0, max=4096.0"),
            (["set", "chat.fabOnLeft", "{not json"], "invalid_value", ""),
            (["set", "chat.noSuchField", "true"], "unknown_path", "chat.noSuchField"),
            (["set", "system.containerId", "\"x\""], "permission_denied", ""),
            (["set", "permissions.senkoConfig.enabled", "false"], "permission_denied", ""),
        ]
        for (args, error, reasonFragment) in cases {
            let r = await ConfigCLI.run(args, sheet: .approveAll)
            XCTAssertEqual(r.json?["error"] as? String, error, "\(args)")
            XCTAssertEqual(r.exit, error == "permission_denied" ? 126 : 2, "\(args)")
            XCTAssertTrue(r.sheetRows.isEmpty, "no sheet for \(args)")
            if !reasonFragment.isEmpty {
                XCTAssertTrue((r.json?["reason"] as? String ?? "").contains(reasonFragment),
                              "\(args): \(r.json?["reason"] ?? "nil")")
            }
        }
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "BrowserCustomViewportWidth"), 0)
    }

    func testBatchOneSheetAndPartialToggle() async {
        let batch = """
            [{"path":"chat.fabOnLeft","value_json":"true"},
             {"path":"browser.viewportWidth","value_json":"800"}]
            """
        let r = await ConfigCLI.run(["set-batch"], stdin: batch, sheet: .approve([false, true]))
        XCTAssertEqual(r.exit, 0, r.stdout)
        XCTAssertEqual(r.sheetRows.map(\.path), ["chat.fabOnLeft", "browser.viewportWidth"])
        let applied = r.json?["applied"] as? [[String: Any]] ?? []
        XCTAssertEqual(applied.compactMap { $0["path"] as? String }, ["browser.viewportWidth"])
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "fabOnLeft"), false)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "BrowserCustomViewportWidth"), 800)
        let statuses = CharDB.rows("SELECT key, status FROM config_audit ORDER BY at DESC LIMIT 2",
                                   at: ConfigAuditDB.url)
        XCTAssertEqual(Set(statuses.map { "\($0[0] ?? ""):\($0[1] ?? "")" }),
                       ["chat.fabOnLeft:rejected", "browser.viewportWidth:applied"])
    }

    func testBatchFirstFailureAbortsWholeBatch() async {
        let batch = """
            [{"path":"chat.fabOnLeft","value_json":"true"},
             {"path":"browser.viewportWidth","value_json":"-1"}]
            """
        let r = await ConfigCLI.run(["set-batch"], stdin: batch, sheet: .approveAll)
        XCTAssertEqual(r.exit, 2)
        XCTAssertEqual(r.json?["error"] as? String, "validation_failed")
        XCTAssertTrue(r.sheetRows.isEmpty)
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "fabOnLeft"), false)
    }

    func testSetFromFile() async throws {
        let dir = CharTemp.directory("cfgfile")
        let file = dir.appendingPathComponent("v.json")
        try Data("\"modified\"".utf8).write(to: file)
        let r = await ConfigCLI.run(["set", "files.sortKey", "--file", file.path], sheet: .approveAll)
        XCTAssertEqual(r.exit, 0, r.stdout)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "fileBrowser.sortKey"), "modified")
        let missing = await ConfigCLI.run(["set", "files.sortKey", "--file", dir.appendingPathComponent("nope").path])
        XCTAssertEqual(missing.exit, 2)
        XCTAssertEqual((missing.json?["error"] as? [String: Any])?["code"] as? String, "invalid_args")
    }

    func testRevertRoundTrip() async throws {
        let set = await ConfigCLI.run(["set", "browser.viewportWidth", "640"], sheet: .approveAll)
        let id = try XCTUnwrap((set.json?["audit_ids"] as? [String])?.first)
        let revert = await ConfigCLI.run(["audit-revert", id], sheet: .approveAll)
        XCTAssertEqual(revert.exit, 0, revert.stdout)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "BrowserCustomViewportWidth"), 0)
        XCTAssertEqual(revert.sheetCaption, "senko-config audit revert \(id.prefix(8))")
        let original = CharDB.rows("SELECT status FROM config_audit WHERE id = '\(id)'", at: ConfigAuditDB.url)
        XCTAssertEqual(original.first?.first ?? nil, "reverted")
        let newest = CharDB.rows("SELECT actor, key, new_value FROM config_audit ORDER BY at DESC LIMIT 1",
                                 at: ConfigAuditDB.url).first
        XCTAssertEqual(newest, ["agent-revert", "browser.viewportWidth", "0"])
        // Reverting a non-applied row is not_revertable (exit 2); unknown id is not_found.
        let again = await ConfigCLI.run(["audit-revert", id])
        XCTAssertEqual(again.exit, 2)
        XCTAssertEqual(again.json?["error"] as? String, "not_revertable")
        let unknown = await ConfigCLI.run(["audit-revert", "00000000-0000-0000-0000-000000000000"])
        XCTAssertEqual(unknown.exit, 2)
        XCTAssertEqual(unknown.json?["error"] as? String, "not_found")
    }

    func testAuditListEnvelope() async {
        _ = await ConfigCLI.run(["set", "chat.fabOnLeft", "true"], sheet: .approveAll)
        let r = await ConfigCLI.run(["audit-list", "--limit", "2", "--scope", "chat"])
        XCTAssertEqual(r.exit, 0)
        XCTAssertEqual(CharJSON.sortedKeys(r.json), ["capacity", "count", "entries", "ok", "total_used"])
        XCTAssertEqual(r.json?["capacity"] as? Int, 1000)
        let entries = r.json?["entries"] as? [[String: Any]] ?? []
        XCTAssertLessThanOrEqual(entries.count, 2)
        XCTAssertTrue(entries.allSatisfy { $0["scope"] as? String == "chat" })
        XCTAssertEqual(entries.first?["key"] as? String, "chat.fabOnLeft")
        let missing = await ConfigCLI.run(["audit-get", "not-an-id"])
        XCTAssertEqual(missing.exit, 2)
        XCTAssertEqual(missing.json?["error"] as? String, "not_found")
    }

    // MARK: - Secret masking

    func testSecretKeysInAddPayloadAreMaskedEverywhereButTheWriter() async throws {
        let payload = #"{"name":"Char Masking Group","apiKey":"sk-live-should-not-leak","nested":{"oauthToken":"tok-xyz","manualOAuthToken":"$$MY_TOKEN"}}"#
        let r = await ConfigCLI.run(["add", "groups", payload], sheet: .approveAll)
        XCTAssertEqual(r.exit, 0, r.stdout)
        let applied = (r.json?["applied"] as? [[String: Any]])?.first
        let newId = try XCTUnwrap(applied?["new"] as? String)
        XCTAssertEqual(applied?["path"] as? String, "groups.\(newId)")
        defer { Task { _ = await ConfigCLI.run(["set", "groups.remove", "\"\(newId)\""], sheet: .approveAll) } }
        XCTAssertFalse(r.stdout.contains("sk-live-should-not-leak"))
        XCTAssertEqual(r.sheetRows.first?.verb, "add")
        XCTAssertFalse(r.sheetRows.first?.new.contains("sk-live") ?? true)

        let auditId = try XCTUnwrap((r.json?["audit_ids"] as? [String])?.first)
        let row = CharDB.rows("SELECT scope, key, old_value, new_value FROM config_audit WHERE id = '\(auditId)'",
                              at: ConfigAuditDB.url).first
        XCTAssertEqual(row?[0] ?? nil, "groups")
        XCTAssertEqual(row?[1] ?? nil, "groups.\(newId)")
        XCTAssertEqual(row?[2] ?? nil, "")
        let audited = CharJSON.object((row?[3] ?? nil) ?? "")
        XCTAssertEqual(audited?["apiKey"] as? String, "••• (hidden)")
        let nested = audited?["nested"] as? [String: Any]
        XCTAssertEqual(nested?["oauthToken"] as? String, "••• (hidden)")
        XCTAssertEqual(nested?["manualOAuthToken"] as? String, "$$MY_TOKEN", "$$ references pass through")
        XCTAssertEqual(audited?["name"] as? String, "Char Masking Group")
    }

    func testProviderApiKeyIsWriteOnly() async throws {
        let payload = #"{"providerType":"openAI","label":"Char Mask Provider","apiKey":"sk-char-provider-secret","customBaseURL":"http://127.0.0.1:9"}"#
        let add = await ConfigCLI.run(["add", "providers", payload], sheet: .approveAll)
        XCTAssertEqual(add.exit, 0, add.stdout)
        let id = try XCTUnwrap((add.json?["applied"] as? [[String: Any]])?.first?["new"] as? String)
        defer { ProviderConfigStore.shared.removeInstance(id) }
        XCTAssertFalse(add.stdout.contains("sk-char-provider-secret"))

        let read = await ConfigCLI.run(["get", "providers.\(id).apiKey"])
        XCTAssertEqual(read.exit, 2, "write-only secret answers reads with read_failed, exit 2")
        XCTAssertEqual(read.json?["error"] as? String, "read_failed")
        XCTAssertTrue((read.json?["reason"] as? String ?? "").hasPrefix("permission_denied: "),
                      read.json?["reason"] as? String ?? "")

        let set = await ConfigCLI.run(["set", "providers.\(id).apiKey", "\"sk-rotated-secret\""], sheet: .approveAll)
        XCTAssertEqual(set.exit, 0, set.stdout)
        let applied = (set.json?["applied"] as? [[String: Any]])?.first
        XCTAssertEqual(applied?["new"] as? String, "\"••• (hidden)\"")
        XCTAssertEqual(set.sheetRows.first?.new, "\"••• (hidden)\"")
        let auditId = try XCTUnwrap((set.json?["audit_ids"] as? [String])?.first)
        let newValue = CharDB.rows("SELECT new_value FROM config_audit WHERE id = '\(auditId)'",
                                   at: ConfigAuditDB.url).first?.first ?? nil
        XCTAssertEqual(newValue, "\"••• (hidden)\"")

        let providers = await ConfigCLI.run(["get", "providers"])
        XCTAssertFalse(providers.stdout.contains("sk-rotated-secret"))
        XCTAssertFalse(providers.stdout.contains("sk-char-provider-secret"))
        let list = CharJSON.any(providers.json?["value"] as? String ?? "") as? [[String: Any]] ?? []
        let mine = list.first { $0["id"] as? String == id }
        XCTAssertEqual(CharJSON.sortedKeys(mine),
                       ["appendV1Suffix", "credentialType", "customBaseURL", "hasVoiceModels", "id",
                        "imageEndpointMode", "isEnabled", "label", "providerType"])
        XCTAssertEqual(mine?["credentialType"] as? String, "apiKey")

        let dup = await ConfigCLI.run(["add", "providers", payload], sheet: .approveAll)
        XCTAssertEqual(dup.exit, 2)
        XCTAssertEqual(dup.json?["error"] as? String, "write_failed")
        XCTAssertEqual((dup.json?["write_errors"] as? [[String: Any]])?.first?["error"] as? String, "already_exists")
    }

    // MARK: - Master switch

    func testMasterSwitchOffDeniesEverythingButHelp() async {
        let before = ConfigAuditLog.shared.usage().count
        SenkoConfigPermissionStore.shared.enabled = false
        XCTAssertEqual(UserDefaults.standard.object(forKey: "permissions.senkoConfig.enabled") as? Bool, false)
        for args in [["list-topics"], ["topic-help", "chat"], ["get", "chat.fabOnLeft"],
                     ["set", "chat.fabOnLeft", "true"], ["audit-list"], ["audit-get", "x"], ["audit-revert", "x"],
                     ["set", "chat.noSuchField", "true"]] {
            let r = await ConfigCLI.run(args, sheet: .approveAll)
            XCTAssertEqual(r.exit, 126, "\(args)")
            XCTAssertEqual(CharJSON.sortedKeys(r.json), ["error", "ok", "reason", "user_message"], "\(args)")
            XCTAssertEqual(r.json?["error"] as? String, "permission_denied")
            XCTAssertTrue((r.json?["user_message"] as? String ?? "").contains("senko://settings/permissions"))
            XCTAssertTrue(r.sheetRows.isEmpty)
        }
        let help = await ConfigCLI.run(["get", "chat.fabOnLeft", "--help"])
        XCTAssertEqual(help.exit, 0)
        XCTAssertEqual(ConfigAuditLog.shared.usage().count, before, "no audit rows while disabled")
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "fabOnLeft"), false)
    }

    func testMasterSwitchDefaultsOnWhenKeyAbsent() async {
        UserDefaults.standard.removeObject(forKey: "permissions.senkoConfig.enabled")
        let r = await ConfigCLI.run(["get", "permissions.senkoConfig.enabled"])
        XCTAssertEqual(r.exit, 0)
    }

    // MARK: - Exit 124 (the gate's timeout, 120 s as shipped)

    func testUnansweredSheetTimesOutWith124() async throws {
        XCTAssertEqual(ConfigConfirmationGate.timeout, 120, "the shipped timeout is 120 s")
        ConfigConfirmationGate.timeout = 1
        defer { ConfigConfirmationGate.timeout = 120 }
        let r = await ConfigCLI.run(["set", "chat.fabOnLeft", "true"], sheet: .untouched, timeout: 140)
        XCTAssertEqual(r.exit, 124, r.stdout)
        XCTAssertEqual(r.json?["error"] as? String, "timeout")
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "fabOnLeft"), false)
        let latest = CharDB.rows("SELECT key, status, confirmed_at FROM config_audit ORDER BY at DESC LIMIT 1",
                                 at: ConfigAuditDB.url).first
        XCTAssertEqual(latest, ["chat.fabOnLeft", "timeout", nil])
    }
}

enum ConfigAuditDB {
    static var url: URL { CharDB.senkoChat.appendingPathComponent("senko-config-audit.db") }
}
