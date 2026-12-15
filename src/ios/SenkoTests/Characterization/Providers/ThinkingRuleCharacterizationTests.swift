import Foundation
import XCTest
@testable import Senko

/// Pins the persisted thinking-rule format (the JSON stored in the provider
/// database and synced between devices), the scope glob shared with Android,
/// rule storage round trips and the catalog of thinking ceilings (providers
/// spec §3.5, §3.6; test gaps §3.14 10, 11, 14).
@MainActor
final class ThinkingRuleCharacterizationTests: XCTestCase {

    private func sorted(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Gap 10 — wire-format JSON coding

    func testWireFormatPersistedJSONGolden() {
        let formats: [ThinkingWireFormat] = [
            .omitEverything, .reasoningEffort(offValue: nil), .reasoningEffort(offValue: "none"),
            .reasoningEffortNested(offValue: nil), .reasoningEffortNested(offValue: "minimal"),
            .deepSeekSibling, .qwenDual, .qwenRootOnly,
            .anthropicThinking(style: .adaptive), .anthropicThinking(style: .budgetTokens),
            .geminiBudget(floor: 512, canDisable: true), .geminiThinkingLevel,
            .booleanToggle(path: "chat_template_kwargs.enable_thinking"),
            .extraBodyToggle(path: "thinking.enabled"),
            .customPath(path: "reasoning.mode", values: [.low: "fast", .high: "deep"], offValue: nil),
        ]
        let lines = formats.map { sorted($0.persistedJSON) }
        CharGolden.assertEqual(lines.joined(separator: "\n"), #"""
            {"kind":"omitEverything"}
            {"kind":"reasoningEffort","offValue":null}
            {"kind":"reasoningEffort","offValue":"none"}
            {"kind":"reasoningEffortNested","offValue":null}
            {"kind":"reasoningEffortNested","offValue":"minimal"}
            {"kind":"deepSeekSibling"}
            {"kind":"qwenDual"}
            {"kind":"qwenRootOnly"}
            {"kind":"anthropicThinking","style":"adaptive"}
            {"kind":"anthropicThinking","style":"budgetTokens"}
            {"canDisable":true,"floor":512,"kind":"geminiBudget"}
            {"kind":"geminiThinkingLevel"}
            {"kind":"booleanToggle","path":"chat_template_kwargs.enable_thinking"}
            {"kind":"extraBodyToggle","path":"thinking.enabled"}
            {"kind":"customPath","offValue":null,"path":"reasoning.mode","values":{"high":"deep","low":"fast"}}
            """#, "thinking-wire-format-json")
        for f in formats {
            XCTAssertEqual(ThinkingWireFormat.fromPersistedJSON(f.persistedJSON), f, "\(f) round-trips")
        }
    }

    func testMalformedPayloadDecoding() {
        XCTAssertNil(ThinkingWireFormat.fromPersistedJSON(["kind": "booleanToggle"]), "missing path")
        XCTAssertNil(ThinkingWireFormat.fromPersistedJSON(["kind": "customPath"]), "missing path")
        XCTAssertNil(ThinkingWireFormat.fromPersistedJSON(["kind": "teleport"]), "unknown kind")
        XCTAssertNil(ThinkingWireFormat.fromPersistedJSON([:]))
        XCTAssertEqual(ThinkingWireFormat.fromPersistedJSON(["kind": "customPath", "path": "p", "values": ["high": 1]]),
                       .customPath(path: "p", values: [:], offValue: nil), "non-string values → empty")
        XCTAssertEqual(ThinkingWireFormat.fromPersistedJSON(["kind": "geminiBudget"]),
                       .geminiBudget(floor: 128, canDisable: false))
        XCTAssertEqual(ThinkingWireFormat.fromPersistedJSON(["kind": "anthropicThinking", "style": "weird"]),
                       .anthropicThinking(style: .budgetTokens))
        XCTAssertEqual(ThinkingRule.Scope.fromPersisted(kind: "modelPattern", pattern: ""), .allModels)
        XCTAssertEqual(ThinkingRule.Scope.fromPersisted(kind: "bogus", pattern: "x"), .allModels)
        XCTAssertNil(ReasoningEchoPolicy.fromPersisted(field: "", timing: "everyTurn"))
        XCTAssertEqual(ReasoningEchoPolicy.fromPersisted(field: "reasoning_content", timing: "?")?.timing, .afterToolUseOnly)
    }

    func testBuiltInRuleIdFormat() {
        let rule = ThinkingRule(kind: .officialVendor, scope: .modelPattern("glm-*"), wireFormat: .deepSeekSibling, label: "GLM")
        XCTAssertEqual(rule.id, "builtin:GLM:modelPattern:glm-*")
        let all = ThinkingRule(kind: .providerTypeDefault, scope: .allModels, wireFormat: nil, label: "Default")
        XCTAssertEqual(all.id, "builtin:Default:allModels:*")
    }

    // MARK: Rule storage

    func testRuleStorageRoundTripAndRawRow() async throws {
        let dir = CharTemp.directory("thinking-db")
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try ProviderConfigDB(url: dir.appendingPathComponent("p.sqlite"))
        await db.bulkReplace(from: ProviderConfig(
            instances: [ProviderInstance(id: "inst", label: "I", providerType: .openAI, credentialType: .apiKey)],
            modelEntries: [], modelGroups: [], defaultPrimaryGroupId: nil, defaultSubGroupId: nil, sessionBindings: [:]))
        let withFormat = ThinkingRule(kind: .custom, scope: .modelPattern("qwen*"), wireFormat: .reasoningEffort(offValue: nil),
                                      reasoningEcho: ReasoningEchoPolicy(fieldName: "reasoning_content", timing: .everyTurn),
                                      label: "Qwen", id: "rule-1")
        let noFormat = ThinkingRule(kind: .custom, scope: .allModels, wireFormat: nil, label: "Nothing", id: "rule-2")
        let saved1 = await db.upsertThinkingRule(withFormat, instanceId: "inst", sortOrder: 0)
        let saved2 = await db.upsertThinkingRule(noFormat, instanceId: "inst", sortOrder: 1)
        XCTAssertTrue(saved1)
        XCTAssertTrue(saved2)
        let loaded = await db.loadThinkingRules(instanceId: "inst")
        XCTAssertEqual(loaded.map(\.id), ["rule-1", "rule-2"])
        XCTAssertEqual(loaded.first, withFormat)
        XCTAssertEqual(loaded.last?.wireFormat, .omitEverything, "a nil format reads back as omitEverything")
        let raw = CharDB.rows("SELECT * FROM provider_thinking_rules ORDER BY sort_order", at: dir.appendingPathComponent("p.sqlite"))
        let columns = CharDB.columns("provider_thinking_rules", at: dir.appendingPathComponent("p.sqlite"))
        // The writer serializes a dictionary without `.sortedKeys`, so key order in
        // `wire_format_json` follows Swift's per-process hash seed. Every reader
        // (rule loader, sync, backup) parses it, so the column is compared as JSON.
        let described = raw.map { row in
            zip(columns, row).map { column, value in
                let name = column.split(separator: " ").first.map(String.init) ?? ""
                let text = name == "wire_format_json" ? value.map { CharWire.canonical(data: Data($0.utf8)) } : value
                return "\(name)=\(text ?? "NULL")"
            }
                .filter { !$0.hasPrefix("created_at=") && !$0.hasPrefix("updated_at=") }
                .joined(separator: " ")
        }
        CharGolden.assertEqual(described.joined(separator: "\n"), #"""
            id=rule-1 instance_id=inst sort_order=0 scope_kind=modelPattern scope_pattern=qwen* wire_format_json={"kind":"reasoningEffort","offValue":null} echo_field=reasoning_content echo_timing=everyTurn label=Qwen is_builtin=0
            id=rule-2 instance_id=inst sort_order=1 scope_kind=allModels scope_pattern=NULL wire_format_json={"kind":"omitEverything"} echo_field=NULL echo_timing=NULL label=Nothing is_builtin=0
            """#, "thinking-rule-rows")
    }

    // MARK: Gap 11 — glob table (shared with Android)

    func testScopeGlobTable() {
        var rows: [String] = []
        let patterns = ["*", "a*", "*a", "a*b", "a*a", "gpt-5.5*", "GPT-*", "*-mini*-high", "a"]
        let inputs = ["a", "ab", "ba", "aXb", "aa", "aXa", "gpt-5-5-pro", "gpt-5.5", "GPT-4o", "o4-mini-x-high", "A"]
        for p in patterns {
            let matches = inputs.filter { ThinkingRule.Scope.modelPattern(p).matches($0) }
            rows.append("\(p) → \(matches.joined(separator: ","))")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            * → a,ab,ba,aXb,aa,aXa,gpt-5-5-pro,gpt-5.5,GPT-4o,o4-mini-x-high,A
            a* → a,ab,aXb,aa,aXa,A
            *a → a,ba,aa,aXa,A
            a*b → ab,aXb
            a*a → aa,aXa
            gpt-5.5* → gpt-5-5-pro,gpt-5.5
            GPT-* → gpt-5-5-pro,gpt-5.5,GPT-4o
            *-mini*-high → o4-mini-x-high
            a → a,A
            """#, "thinking-glob-table")
    }

    // MARK: Gap 14 — ThinkingLevelCatalog

    func testThinkingLevelCatalog() {
        let ids = ["gpt-5.6-sol-mini", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-5.5x", "gpt-5.5-pro", "MiMo-2.5", "mimo-v2.5-pro",
                   "agnes-1", "seed-1.6", "bytedance-seed/seed-2.0", "claude-opus-4.8", "claude-opus-4-8",
                   "claude-sonnet-4-6", "gpt-5.4", "o3"]
        let rows = ids.map { "\($0) \(ThinkingLevelCatalog.declaredMaxLevel(for: $0)?.rawValue ?? "nil")" }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            gpt-5.6-sol-mini max
            gpt-5.6-terra max
            gpt-5.6-luna max
            gpt-5.5x xhigh
            gpt-5.5-pro xhigh
            MiMo-2.5 high
            mimo-v2.5-pro high
            agnes-1 high
            seed-1.6 high
            bytedance-seed/seed-2.0 high
            claude-opus-4.8 max
            claude-opus-4-8 max
            claude-sonnet-4-6 nil
            gpt-5.4 nil
            o3 nil
            """#, "thinking-level-catalog")
    }

    func testThinkingLevelLenientDecodeAndOrder() throws {
        XCTAssertEqual(ThinkingLevel.allCases.map(\.rawValue), ["off", "low", "medium", "high", "xhigh", "max", "ultra"])
        let decoded = try JSONDecoder().decode([String: SessionInferenceConfig].self,
                                               from: Data(#"{"a":{"thinkingLevel":"turbo"},"b":{"thinkingEnabled":false},"c":{}}"#.utf8))
        XCTAssertEqual(decoded["a"]?.thinkingLevel, .xhigh)
        XCTAssertEqual(decoded["b"]?.thinkingLevel, .off)
        XCTAssertEqual(decoded["c"]?.thinkingLevel, .off)
        var cfg = SessionInferenceConfig()
        cfg.thinkingLevel = .ultra
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(cfg), as: UTF8.self), #"{"thinkingLevel":"ultra"}"#)
    }
}
