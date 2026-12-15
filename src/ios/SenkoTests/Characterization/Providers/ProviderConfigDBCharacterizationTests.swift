import Foundation
import XCTest
@testable import Senko

/// Pins the provider configuration SQLite database (providers spec §2.2,
/// §2.9, risks R2, R4–R7, R12; test gaps §2.17 3, 4, 8, 9, 10): the schema,
/// how a local bulk replace stamps rows, what inbound per-record upserts do,
/// and what a dump loses.
///
/// Known data-loss bugs the rewrite is expected to fix are asserted in their
/// CORRECT form inside `XCTExpectFailure`, next to an assertion of today's
/// behaviour, so both sides flip together when the fix lands.
@MainActor
final class ProviderConfigDBCharacterizationTests: XCTestCase {

    private var dir: URL!
    private var url: URL { dir.appendingPathComponent("provider_config.sqlite") }

    override func setUp() async throws {
        dir = CharTemp.directory("provider-db")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func d(_ s: Double) -> Date { Date(timeIntervalSinceReferenceDate: s) }

    private func config(entries: Int = 3, tombstones: Bool = false) -> ProviderConfig {
        let inst = ProviderInstance(id: "inst-a", label: "A", providerType: .openAI, credentialType: .apiKey, createdAt: d(100))
        let other = ProviderInstance(id: "inst-b", label: "B", providerType: .anthropic, credentialType: .apiKey, createdAt: d(200))
        let models = (0..<entries).map { i in
            ModelEntry(uuid: "u\(i)", providerInstanceId: "inst-a",
                       model: LLMModel(id: "m\(i)", displayName: "M\(i)", provider: "OpenAI"),
                       userModifiedAt: i == 0 ? d(50) : nil)
        }
        let group = ModelGroup(id: "g", name: "G", memberEntryIds: models.map(\.id))
        return ProviderConfig(
            instances: [inst, other], modelEntries: models, modelGroups: [group],
            defaultPrimaryGroupId: "g", defaultSubGroupId: nil, sessionBindings: [:],
            deletedInstances: tombstones ? [ProviderConfigTombstone(id: "dead", deletedAt: d(1))] : [],
            deletedModelEntries: tombstones ? [ProviderConfigTombstone(id: "dead/m", deletedAt: d(1))] : [],
            deletedModelGroups: tombstones ? [ProviderConfigTombstone(id: "dead-g", deletedAt: d(1))] : [])
    }

    // MARK: Gap 3 — schema golden

    func testFreshSchemaGolden() throws {
        let db = try ProviderConfigDB(url: url)
        _ = db
        XCTAssertEqual(CharDB.rows("PRAGMA user_version", at: url), [["2"]])
        // Compare SQLite's schema meaning against the recorded schema; SQL whitespace and
        // inline versus table-level foreign-key syntax are not persisted data contracts.
        var actual: [String: Any] = [:]
        for row in CharDB.rows("SELECT type,name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name", at: url) {
            let type = try XCTUnwrap(row[0]); let name = try XCTUnwrap(row[1])
            if type == "table" {
                actual[name] = ["columns": CharDB.columns(name, at: url).sorted(),
                    "foreignKeys": CharDB.rows("PRAGMA foreign_key_list(\(name))", at: url)] as [String: Any]
            } else if type == "index" {
                actual[name] = ["columns": CharDB.rows("PRAGMA index_info(\(name))", at: url).compactMap { $0[2] }]
            }
        }
        let expected = #"""
{"idx_entries_instance":{"columns":["provider_instance_id"]},"idx_thinking_rules_instance":{"columns":["instance_id","sort_order"]},"provider_agent_loop_ids":{"columns":["kind TEXT 1 NULL 1","sort_order INTEGER 1 NULL 0","target_id TEXT 1 NULL 2"],"foreignKeys":[]},"provider_instances":{"columns":["append_v1_suffix INTEGER 1 1 0","azure_mode INTEGER 1 0 0","created_at REAL 1 NULL 0","credential_type TEXT 0 NULL 0","custom_base_url TEXT 0 NULL 0","custom_user_agent TEXT 0 NULL 0","extras_json TEXT 0 NULL 0","id TEXT 0 NULL 1","image_endpoint_mode TEXT 0 NULL 0","image_endpoint_resolved TEXT 0 NULL 0","is_enabled INTEGER 1 1 0","label TEXT 1 NULL 0","provider_type TEXT 1 NULL 0","secret_blob TEXT 0 NULL 0","secret_kind TEXT 0 NULL 0","secret_updated_at REAL 0 NULL 0","sort_order INTEGER 1 0 0","updated_at REAL 1 NULL 0"],"foreignKeys":[]},"provider_local_kv":{"columns":["key TEXT 0 NULL 1","value TEXT 0 NULL 0"],"foreignKeys":[]},"provider_model_entries":{"columns":["base_model_json TEXT 1 NULL 0","extras_json TEXT 0 NULL 0","id TEXT 0 NULL 1","is_custom INTEGER 1 0 0","is_hidden INTEGER 1 0 0","overrides_json TEXT 0 NULL 0","provider_instance_id TEXT 1 NULL 0","sort_order INTEGER 1 0 0","updated_at REAL 1 NULL 0","user_modified_at REAL 0 NULL 0"],"foreignKeys":[["0","0","provider_instances","provider_instance_id","id","NO ACTION","CASCADE","NONE"]]},"provider_model_groups":{"columns":["added_members_json TEXT 1 '{}' 0","context_limit_remembered INTEGER 0 NULL 0","context_limit_tokens INTEGER 0 NULL 0","default_thinking_level TEXT 0 NULL 0","extras_json TEXT 0 NULL 0","fallback_strategy TEXT 1 NULL 0","id TEXT 0 NULL 1","member_entry_ids_json TEXT 1 NULL 0","name TEXT 1 NULL 0","removed_members_json TEXT 1 '{}' 0","sort_order INTEGER 1 0 0","strategy TEXT 1 NULL 0","updated_at REAL 1 NULL 0"],"foreignKeys":[]},"provider_session_bindings":{"columns":["binding_json TEXT 1 NULL 0","session_id TEXT 0 NULL 1","updated_at REAL 1 NULL 0"],"foreignKeys":[]},"provider_session_inference_configs":{"columns":["config_json TEXT 1 NULL 0","session_id TEXT 0 NULL 1","updated_at REAL 1 NULL 0"],"foreignKeys":[]},"provider_thinking_rules":{"columns":["created_at REAL 1 0 0","echo_field TEXT 0 NULL 0","echo_timing TEXT 0 NULL 0","id TEXT 0 NULL 1","instance_id TEXT 1 NULL 0","is_builtin INTEGER 1 0 0","label TEXT 1 '' 0","scope_kind TEXT 1 NULL 0","scope_pattern TEXT 0 NULL 0","sort_order INTEGER 1 NULL 0","updated_at REAL 1 0 0","wire_format_json TEXT 1 NULL 0"],"foreignKeys":[]}}
"""#
        let actualObject = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: actual)) as! NSDictionary
        let expectedObject = try JSONSerialization.jsonObject(with: Data(expected.utf8)) as! NSDictionary
        XCTAssertEqual(actualObject, expectedObject)
    }

    // MARK: Gap 8 — bulk replace timestamps (R5)

    func testBulkReplaceStampsEveryInstanceAndGroupRow() async throws {
        let db = try ProviderConfigDB(url: url)
        var c = config()
        let t0 = Date().timeIntervalSince1970
        await db.bulkReplace(from: c)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        c.instances[0].label = "A2"  // only instance A changes
        let t1 = Date().timeIntervalSince1970
        await db.bulkReplace(from: c)

        let instances = CharDB.rows("SELECT id, updated_at FROM provider_instances ORDER BY id", at: url)
        for row in instances {
            let ts = Double(row[1] ?? "") ?? 0
            XCTAssertGreaterThanOrEqual(ts, t1 - 0.01, "\(row[0] ?? "") re-stamped even when unchanged")
        }
        let groups = CharDB.rows("SELECT id, updated_at FROM provider_model_groups", at: url)
        XCTAssertGreaterThanOrEqual(Double(groups.first?[1] ?? "") ?? 0, t1 - 0.01)

        let entries = CharDB.rows("SELECT id, updated_at, user_modified_at FROM provider_model_entries ORDER BY id", at: url)
        var described: [String] = []
        for row in entries {
            let ts = Double(row[1] ?? "") ?? 0
            let kind = abs(ts - d(50).timeIntervalSince1970) < 0.01 ? "userModifiedAt"
                : (ts >= t1 - 0.01 ? "second-save" : (ts >= t0 - 0.01 ? "first-save" : "other(\(ts))"))
            described.append("\(row[0] ?? "") updated_at=\(kind)")
        }
        CharGolden.assertEqual(described.joined(separator: "\n"), #"""
            u0 updated_at=userModifiedAt
            u1 updated_at=second-save
            u2 updated_at=second-save
            """#, "provider-db-entry-timestamps")
    }

    // MARK: Gap 9 — inbound instance replace cascade (R2, decision D2)

    func testInboundInstanceUpdatePreservesItsEntries() async throws {
        let db = try ProviderConfigDB(url: url)
        await db.bulkReplace(from: config())
        let count0 = await db.counts().entries
        XCTAssertEqual(count0, 3)
        let applied = await db.upsertInstanceFromInbound(
            id: "inst-a", label: "A remote", providerType: "openAI", credentialType: "apiKey",
            customBaseURL: nil, appendV1Suffix: true, imageEndpointMode: nil, imageEndpointResolved: nil,
            isEnabled: true, sortOrder: 0, secretBlob: nil, secretKind: nil, secretUpdatedAt: nil,
            createdAt: 0, updatedAt: Date().timeIntervalSince1970 + 3600, extrasJson: nil, customUserAgent: nil)
        XCTAssertTrue(applied)
        let remaining = (try await db.testLoadAllEntryRows()).count
        XCTAssertEqual(remaining, 3, "An inbound provider edit must preserve its model entries")
        XCTAssertEqual(CharDB.rows("SELECT label FROM provider_instances WHERE id='inst-a'", at: url).first?.first, "A remote")
    }

    func testInboundInstanceOlderThanLocalIsSkipped() async throws {
        let db = try ProviderConfigDB(url: url)
        await db.bulkReplace(from: config())
        let applied = await db.upsertInstanceFromInbound(
            id: "inst-a", label: "stale", providerType: "openAI", credentialType: "apiKey",
            customBaseURL: nil, appendV1Suffix: true, imageEndpointMode: nil, imageEndpointResolved: nil,
            isEnabled: true, sortOrder: 0, secretBlob: nil, secretKind: nil, secretUpdatedAt: nil,
            createdAt: 0, updatedAt: 1, extrasJson: nil, customUserAgent: nil)
        XCTAssertFalse(applied)
        let count0 = await db.counts().entries
        XCTAssertEqual(count0, 3)
    }

    // MARK: Gap 10 — inbound entry before its instance (R4)

    func testInboundEntryForUnknownInstanceReportsAppliedButStoresNothing() async throws {
        let db = try ProviderConfigDB(url: url)
        let applied = await db.upsertEntryFromInbound(
            id: "ghost/m", providerInstanceId: "ghost",
            baseModelJson: #"{"id":"m","displayName":"M","provider":"OpenAI"}"#, overridesJson: nil,
            isCustom: false, isHidden: false, userModifiedAt: nil, sortOrder: 0, updatedAt: 10, extrasJson: nil)
        XCTAssertTrue(applied)
        let rows0 = (try await db.testLoadAllEntryRows()).count
        XCTAssertEqual(rows0, 0)
    }

    // MARK: R12 — forward-compat columns, R3 — inbound entry ids

    func testLocalBulkReplaceBlanksInboundForwardCompatColumns() async throws {
        let db = try ProviderConfigDB(url: url)
        _ = await db.upsertInstanceFromInbound(
            id: "inst-x", label: "X", providerType: "openAI", credentialType: "apiKey",
            customBaseURL: nil, appendV1Suffix: true, imageEndpointMode: nil, imageEndpointResolved: nil,
            isEnabled: true, sortOrder: 0, secretBlob: "blob", secretKind: "kind", secretUpdatedAt: 5,
            createdAt: 1, updatedAt: 2, extrasJson: #"{"future":1}"#, customUserAgent: nil)
        let before = CharDB.rows("SELECT secret_blob, secret_kind, secret_updated_at, extras_json FROM provider_instances", at: url)
        XCTAssertEqual(before.first?.compactMap { $0 }.count, 4)
        let dumped = await db.dumpProviderConfig()
        await db.bulkReplace(from: dumped)
        let after = CharDB.rows("SELECT secret_blob, secret_kind, secret_updated_at, extras_json FROM provider_instances", at: url)
        XCTAssertEqual(after.first?.map { $0 ?? "NULL" }, ["NULL", "NULL", "NULL", "NULL"])
    }

    func testInboundEntryRowsUseCompositeIdsAndDumpAsUuid() async throws {
        let db = try ProviderConfigDB(url: url)
        await db.bulkReplace(from: config(entries: 1))
        XCTAssertEqual(CharDB.rows("SELECT id FROM provider_model_entries", at: url).map { $0[0] ?? "" }, ["u0"],
                       "local saves key entry rows by uuid")
        _ = await db.upsertEntryFromInbound(
            id: "inst-a/remote", providerInstanceId: "inst-a",
            baseModelJson: #"{"id":"remote","displayName":"R","provider":"OpenAI"}"#, overridesJson: nil,
            isCustom: true, isHidden: false, userModifiedAt: nil, sortOrder: 1, updatedAt: 10, extrasJson: nil)
        let dumped = await db.dumpProviderConfig()
        let remote = dumped.modelEntries.first { $0.model.id == "remote" }
        XCTAssertEqual(remote?.uuid, "inst-a/remote", "inbound rows dump with uuid == composite key")
    }

    // MARK: R6 — tombstones do not survive the DB

    func testDumpDropsTombstones() async throws {
        let db = try ProviderConfigDB(url: url)
        await db.bulkReplace(from: config(tombstones: true))
        let dumped = await db.dumpProviderConfig()
        XCTAssertEqual(dumped.deletedInstances, [])
        XCTAssertEqual(dumped.deletedModelEntries, [])
        XCTAssertEqual(dumped.deletedModelGroups, [])
        XCTAssertEqual(dumped.instances.map(\.id), ["inst-a", "inst-b"])
        XCTAssertEqual(dumped.modelGroups.first?.memberEntryIds, ["inst-a/m0", "inst-a/m1", "inst-a/m2"])
    }

    // MARK: Gap 4 / R7 — adoption over an empty database

    func testMigratedFlagMakesAnEmptyDatabaseAuthoritative() async {
        let lifecycle = ProviderConfigLoadLifecycle()
        let fromJSON = config()
        let read = await lifecycle.read(
            adopting: true,
            database: .init(isEmpty: { true }, config: { .empty },
                            metadata: { .init(rules: [:], aliases: nil) }),
            policy: { .init(enabled: true, migrated: true) },
            waitForWrites: {}, json: { fromJSON })
        var adopted: ProviderConfig?
        if case .database(let c)? = read?.source { adopted = c }
        XCTExpectFailure("R7: an empty DB with the migration flag set must not replace an existing JSON config") {
            XCTAssertNil(adopted)
        }
        XCTAssertEqual(adopted, .empty, "current behaviour: the empty dump is adopted")
    }

    func testAdoptionGatingWithoutTheFlag() async {
        var rows: [String] = []
        for (empty, migrated) in [(true, false), (false, false), (false, true)] {
            let lifecycle = ProviderConfigLoadLifecycle()
            let dbConfig = config(entries: 1)
            let read = await lifecycle.read(
                adopting: true,
                database: .init(isEmpty: { empty }, config: { dbConfig },
                                metadata: { .init(rules: [:], aliases: nil) }),
                policy: { .init(enabled: true, migrated: migrated) },
                waitForWrites: {}, json: { .empty })
            let source: String
            switch read?.source {
            case .retained?: source = "retained"
            case .json?: source = "json"
            case .database?: source = "database"
            case nil: source = "nil"
            }
            rows.append("empty=\(empty) migrated=\(migrated) → \(source) stamp=\(read?.stampMigration ?? false)")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            empty=true migrated=false → retained stamp=false
            empty=false migrated=false → database stamp=true
            empty=false migrated=true → database stamp=false
            """#, "provider-db-adoption-gating")
    }
}
