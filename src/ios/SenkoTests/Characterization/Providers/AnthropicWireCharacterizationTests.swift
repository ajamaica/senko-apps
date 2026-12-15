import Foundation
import SwiftAnthropic
import XCTest
@testable import Senko

/// Pins the Anthropic wire format (providers spec §5.1–§5.8, test gaps §5.18):
/// agent-path request bodies (thinking shapes, cache breakpoints, history
/// healing and merging, tool-input fidelity), the per-mode headers including
/// the Claude subscription fingerprint, the SSE → event mapping, error
/// mapping and the establishment retry.
///
/// The OAuth identity system prompt is a build setting that is empty in test
/// builds, and the provider traps when OAuth mode needs it. So the OAuth
/// fingerprint is pinned at the OAuth HTTP client (the layer that owns it)
/// with a hand-built request, and the bodies are pinned in API-key mode,
/// which shares every body rule except that identity block.
@MainActor
final class AnthropicWireCharacterizationTests: XCTestCase {

    override func tearDown() async throws {
        CharHTTPStub.deactivate()
    }

    // MARK: Fixtures

    private func model(_ id: String, reasoning: Bool? = true, interleaved: String? = nil) -> LLMModel {
        LLMModel(id: id, displayName: id, provider: "Anthropic", supportsReasoning: reasoning,
                 interleavedReasoningField: interleaved)
    }

    private func tool(_ name: String) -> AgentToolDefinition {
        AgentToolDefinition(name: name, description: "Tool \(name)",
                            parameters: ["q": AgentToolParam(type: .string, description: "Query"),
                                         "n": AgentToolParam(type: .integer, description: "Count", enumValues: nil)],
                            required: ["q"], propertyOrdering: ["q", "n"])
    }

    /// 4 messages ending with a user tool_result.
    private var history: [AgentMessage] {
        [
            AgentMessage(role: .user, parts: [.text("Find it")]),
            AgentMessage(role: .assistant, parts: [.text("Looking."), .toolUse(id: "toolu_1", name: "a", input: ["q": "x"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "toolu_1", name: "a", content: "found", isError: false), .text("and?")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "toolu_2", name: "b", input: ["q": "y"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "toolu_2", name: "b", content: "done", isError: false)]),
        ]
    }

    private static let endTurnSSE: [String] = [
        "event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_1\",\"type\":\"message\",\"role\":\"assistant\",\"model\":\"m\",\"content\":[],\"stop_reason\":null,\"stop_sequence\":null,\"usage\":{\"input_tokens\":3,\"output_tokens\":1}}}\n\n",
        "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"ok\"}}\n\n",
        "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
        "event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":2}}\n\n",
        "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
    ]

    private struct Run {
        var requests: [CharHTTPStub.Captured]
        var events: [String]
        var error: String
        var request: CharHTTPStub.Captured? { requests.first }
    }

    private func agentRun(_ provider: AnthropicProvider, messages: [AgentMessage]? = nil, system: String? = "SYS",
                          tools: [AgentToolDefinition]? = nil, maxTokens: Int = 64000,
                          level: ThinkingLevel = .off, extendedTTL: Bool = false,
                          replies: [CharHTTPStub.Reply]) async -> Run {
        CharHTTPStub.activate(replies)
        nonisolated(unsafe) let agent = AnthropicAgentProvider(provider: provider)
        agent.extendedCacheTTL = extendedTTL
        var events: [String] = []
        var error: Error?
        do {
            let stream = try await agent.streamAgentMessageClamped(
                messages: messages ?? history, systemPrompt: system, tools: tools ?? [tool("a"), tool("b")],
                maxTokens: maxTokens, thinkingLevel: level)
            let collected = await CharStream.collect(stream)
            events = collected.items.map(CharEvents.describe)
            error = collected.error
        } catch let e {
            error = e
        }
        let requests = CharHTTPStub.captured
        CharHTTPStub.deactivate()
        return Run(requests: requests, events: Self.collapseToolInput(events), error: CharEvents.error(error))
    }

    /// Tool-input deltas are throttled by wall clock, so their count is not
    /// stable; a run of them is pinned as one marker with the final value.
    private static func collapseToolInput(_ events: [String]) -> [String] {
        var out: [String] = []
        for e in events {
            if e.hasPrefix("toolInput("), let last = out.last, last.hasPrefix("toolInput(") {
                out[out.count - 1] = e
            } else {
                out.append(e)
            }
        }
        return out.map { $0.hasPrefix("toolInput(") ? "toolInput(≥1)" : $0 }
    }

    private func apiKeyProvider(_ model: LLMModel, base: String? = nil, appendV1: Bool = true) -> AnthropicProvider {
        AnthropicProvider(apiKey: "sk-ant-test", model: model, basePath: base, appendV1Suffix: appendV1,
                          customUserAgent: "CharUA/1")
    }

    private func headerLines(_ r: CharHTTPStub.Captured?) -> String {
        CharWire.headerLines(r?.headers ?? [:], dropping: ["content-length"]).joined(separator: "\n")
    }

    // MARK: Request encoding (gaps 1–4)

    func testAdaptiveOpusBodyAndApiKeyHeaders() async {
        let run = await agentRun(apiKeyProvider(model("claude-opus-4-7")), level: .high, replies: [.sse(Self.endTurnSSE)])
        CharGolden.assertEqual(run.request?.url ?? "", "https://api.anthropic.com/v1/messages", "anthropic-url")
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"max_tokens":64000,"messages":[{"content":[{"text":"Find it","type":"text"}],"role":"user"},{"content":[{"text":"Looking.","type":"text"},{"id":"toolu_1","input":{"q":"x"},"name":"a","type":"tool_use"}],"role":"assistant"},{"content":[{"content":"found","is_error":false,"tool_use_id":"toolu_1","type":"tool_result"},{"cache_control":{"type":"ephemeral"},"text":"and?","type":"text"}],"role":"user"},{"content":[{"id":"toolu_2","input":{"q":"y"},"name":"b","type":"tool_use"}],"role":"assistant"},{"content":[{"cache_control":{"type":"ephemeral"},"content":"done","is_error":false,"tool_use_id":"toolu_2","type":"tool_result"}],"role":"user"}],"model":"claude-opus-4-7","output_config":{"effort":"high"},"stream":true,"system":[{"cache_control":{"type":"ephemeral"},"text":"SYS","type":"text"}],"thinking":{"display":"summarized","type":"adaptive"},"tool_choice":{"type":"auto"},"tools":[{"description":"Tool a","eager_input_streaming":true,"input_schema":{"properties":{"n":{"description":"Count","type":"integer"},"q":{"description":"Query","type":"string"}},"required":["q"],"type":"object"},"name":"a"},{"cache_control":{"type":"ephemeral"},"description":"Tool b","eager_input_streaming":true,"input_schema":{"properties":{"n":{"description":"Count","type":"integer"},"q":{"description":"Query","type":"string"}},"required":["q"],"type":"object"},"name":"b"}]}
            """#, "anthropic-opus47-high-body")
        CharGolden.assertEqual(headerLines(run.request), #"""
            anthropic-beta: effort-2025-11-24
            anthropic-version: 2023-06-01
            content-type: application/json
            user-agent: CharUA/1
            x-api-key: sk-ant-test
            """#, "anthropic-apikey-headers")
        CharGolden.assertEqual(run.events.joined(separator: "\n"), #"""
            usage(in=3 out=1 cw=nil cr=nil)
            blockStart(text)
            text(ok)
            usage(in=0 out=2 cw=nil cr=nil)
            done(endTurn)
            """#, "anthropic-endturn-events")
    }

    func testExtendedCacheTTLMarksMessagesAndSystemButNotTools() async {
        let run = await agentRun(apiKeyProvider(model("claude-opus-4-7")), level: .high, extendedTTL: true,
                                 replies: [.sse(Self.endTurnSSE)])
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"max_tokens":64000,"messages":[{"content":[{"text":"Find it","type":"text"}],"role":"user"},{"content":[{"text":"Looking.","type":"text"},{"id":"toolu_1","input":{"q":"x"},"name":"a","type":"tool_use"}],"role":"assistant"},{"content":[{"content":"found","is_error":false,"tool_use_id":"toolu_1","type":"tool_result"},{"cache_control":{"ttl":"1h","type":"ephemeral"},"text":"and?","type":"text"}],"role":"user"},{"content":[{"id":"toolu_2","input":{"q":"y"},"name":"b","type":"tool_use"}],"role":"assistant"},{"content":[{"cache_control":{"ttl":"1h","type":"ephemeral"},"content":"done","is_error":false,"tool_use_id":"toolu_2","type":"tool_result"}],"role":"user"}],"model":"claude-opus-4-7","output_config":{"effort":"high"},"stream":true,"system":[{"cache_control":{"ttl":"1h","type":"ephemeral"},"text":"SYS","type":"text"}],"thinking":{"display":"summarized","type":"adaptive"},"tool_choice":{"type":"auto"},"tools":[{"description":"Tool a","eager_input_streaming":true,"input_schema":{"properties":{"n":{"description":"Count","type":"integer"},"q":{"description":"Query","type":"string"}},"required":["q"],"type":"object"},"name":"a"},{"cache_control":{"type":"ephemeral"},"description":"Tool b","eager_input_streaming":true,"input_schema":{"properties":{"n":{"description":"Count","type":"integer"},"q":{"description":"Query","type":"string"}},"required":["q"],"type":"object"},"name":"b"}]}
            """#, "anthropic-opus47-ttl-body")
        CharGolden.assertEqual(run.request?.header("anthropic-beta") ?? "nil", "effort-2025-11-24", "anthropic-ttl-beta")
    }

    func testLegacyBudgetThinkingForcesTemperatureAndInterleavedBeta() async {
        let run = await agentRun(apiKeyProvider(model("claude-3-7-sonnet-20250219")), tools: [], level: .medium,
                                 replies: [.sse(Self.endTurnSSE)])
        let json = run.request?.json ?? [:]
        CharGolden.assertEqual(CharWire.canonical(json["thinking"] ?? NSNull()), #"""
            {"budget_tokens":32768,"type":"enabled"}
            """#, "anthropic-legacy-thinking")
        CharGolden.assertEqual("\(json["temperature"] ?? "absent")", "1", "anthropic-legacy-temperature")
        CharGolden.assertEqual(run.request?.header("anthropic-beta") ?? "nil", "interleaved-thinking-2025-05-14", "anthropic-legacy-beta")
    }

    func testExplicitOffPerModelFamily() async {
        var rows: [String] = []
        for id in ["claude-sonnet-4-6", "claude-opus-5", "claude-3-5-haiku-20241022"] {
            let run = await agentRun(apiKeyProvider(model(id)), tools: [], level: .off, replies: [.sse(Self.endTurnSSE)])
            let json = run.request?.json ?? [:]
            rows.append("\(id) thinking=\(json["thinking"].map(CharWire.canonical) ?? "absent") temperature=\(json["temperature"].map { "\($0)" } ?? "absent") output_config=\(json["output_config"].map(CharWire.canonical) ?? "absent")")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            claude-sonnet-4-6 thinking={"type":"disabled"} temperature=absent output_config=absent
            claude-opus-5 thinking=absent temperature=absent output_config=absent
            claude-3-5-haiku-20241022 thinking=absent temperature=0.7 output_config=absent
            """#, "anthropic-explicit-off")
    }

    // MARK: History conversion (gaps 5–8)

    func testHealingOrphansMergeReorderAndToolInputFidelity() async {
        let messages: [AgentMessage] = [
            AgentMessage(role: .user, parts: [.text("go")]),
            // x and y requested; only y answered → x healed with an error result.
            AgentMessage(role: .assistant, parts: [.toolUse(id: "x", name: "a", input: ["q": "1"]),
                                                   .toolUse(id: "y", name: "a", input: ["n": 1.5, "arr": [1], "obj": [String: Any](), "s": "x", "b": true])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "y", name: "a", content: "ry", isError: false)]),
            // A duplicate result for y is an orphan; the message empties and is removed.
            AgentMessage(role: .user, parts: [.toolResult(id: "y", name: "a", content: "dup", isError: false)]),
            // assistant tool_use then assistant text merge into one, text first.
            AgentMessage(role: .assistant, parts: [.toolUse(id: "z", name: "b", input: [:])]),
            AgentMessage(role: .assistant, parts: [.text("thinking aloud")]),
            // user text then user tool_result merge into one, tool_result first.
            AgentMessage(role: .user, parts: [.text("after")]),
            AgentMessage(role: .user, parts: [.toolResult(id: "z", name: "b", content: "rz", isError: true)]),
            // Last message an assistant tool_use → a user message is appended.
            AgentMessage(role: .assistant, parts: [.toolUse(id: "w id", name: "a", input: ["q": "w"])]),
        ]
        let run = await agentRun(apiKeyProvider(model("claude-sonnet-4-5")), messages: messages, system: nil, tools: [],
                                 level: .off, replies: [.sse(Self.endTurnSSE)])
        let wire = (run.request?.json?["messages"]).map(CharWire.canonical) ?? "nil"
        CharGolden.assertEqual(wire, #"""
            [{"content":[{"text":"go","type":"text"}],"role":"user"},{"content":[{"id":"x","input":{"q":"1"},"name":"a","type":"tool_use"},{"id":"y","input":{"b":true,"n":1,"s":"x"},"name":"a","type":"tool_use"}],"role":"assistant"},{"content":[{"content":"Tool execution was interrupted before a result was returned (the session or stream ended mid-tool). Treat this tool call as unfinished and retry or proceed without its result.","is_error":true,"tool_use_id":"x","type":"tool_result"},{"content":"ry","is_error":false,"tool_use_id":"y","type":"tool_result"}],"role":"user"},{"content":[{"id":"z","input":{},"name":"b","type":"tool_use"}],"role":"assistant"},{"content":[{"content":"Tool execution was interrupted before a result was returned (the session or stream ended mid-tool). Treat this tool call as unfinished and retry or proceed without its result.","is_error":true,"tool_use_id":"z","type":"tool_result"}],"role":"user"},{"content":[{"text":"thinking aloud","type":"text"}],"role":"assistant"},{"content":[{"cache_control":{"type":"ephemeral"},"text":"after","type":"text"}],"role":"user"},{"content":[{"id":"w-id","input":{"q":"w"},"name":"a","type":"tool_use"}],"role":"assistant"},{"content":[{"cache_control":{"type":"ephemeral"},"content":"Tool execution was interrupted before a result was returned (the session or stream ended mid-tool). Treat this tool call as unfinished and retry or proceed without its result.","is_error":true,"tool_use_id":"w-id","type":"tool_result"}],"role":"user"}]
            """#, "anthropic-history-healing")
    }

    func testCompatProxyReasoningEcho() async {
        let messages: [AgentMessage] = [
            AgentMessage(role: .user, parts: [.text("q1")]),
            AgentMessage(role: .assistant, parts: [.text("a1")], reasoningContent: "a"),
            AgentMessage(role: .assistant, parts: [.text("a2")], reasoningContent: "b"),
            AgentMessage(role: .user, parts: [.text("q2")]),
            AgentMessage(role: .assistant, parts: [.text("a3")]),
            AgentMessage(role: .user, parts: [.text("q3")]),
        ]
        let m = model("glm-4.6", interleaved: "reasoning_content")
        let proxy = await agentRun(apiKeyProvider(m, base: "https://proxy.example/anthropic"), messages: messages,
                                   system: nil, tools: [], level: .off, replies: [.sse(Self.endTurnSSE)])
        CharGolden.assertEqual((proxy.request?.json?["messages"]).map(CharWire.canonical) ?? "nil", #"""
            [{"content":[{"text":"q1","type":"text"}],"role":"user"},{"content":[{"thinking":"a\nb","type":"thinking"},{"text":"a1","type":"text"},{"text":"a2","type":"text"}],"role":"assistant"},{"content":[{"cache_control":{"type":"ephemeral"},"text":"q2","type":"text"}],"role":"user"},{"content":[{"thinking":"","type":"thinking"},{"text":"a3","type":"text"}],"role":"assistant"},{"content":[{"cache_control":{"type":"ephemeral"},"text":"q3","type":"text"}],"role":"user"}]
            """#, "anthropic-compat-echo")
        let official = await agentRun(apiKeyProvider(m), messages: messages, system: nil, tools: [], level: .off,
                                      replies: [.sse(Self.endTurnSSE)])
        XCTAssertFalse(official.request?.bodyText.contains("\"thinking\"") ?? true, "no echo to the official API")
    }

    // MARK: Transport (gaps 11–13)

    func testBaseNormalisationAndManualTokenHeaders() async {
        let a = await agentRun(apiKeyProvider(model("claude-opus-4-7"), base: "https://x/anthropic/v1//"), tools: [],
                               replies: [.sse(Self.endTurnSSE)])
        let b = await agentRun(apiKeyProvider(model("claude-opus-4-7"), base: "https://x/v1", appendV1: false), tools: [],
                               replies: [.sse(Self.endTurnSSE)])
        CharGolden.assertEqual([a.request?.url ?? "", b.request?.url ?? ""].joined(separator: "\n"), #"""
            https://x/anthropic/v1/messages
            https://x/v1/v1/messages
            """#, "anthropic-base-urls")

        let manual = AnthropicProvider(manualToken: "tok-manual", model: model("claude-opus-4-7"),
                                       basePath: "https://relay.example", customUserAgent: "Relay/2")
        let c = await agentRun(manual, tools: [], replies: [.sse(Self.endTurnSSE)])
        CharGolden.assertEqual(headerLines(c.request), #"""
            anthropic-version: 2023-06-01
            authorization: Bearer tok-manual
            content-type: application/json
            user-agent: Relay/2
            x-api-key: tok-manual
            """#, "anthropic-manual-headers")
    }

    func testDoneTerminatorFromCompatProxyIsDropped() async {
        let run = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [],
                                 replies: [.sse(Self.endTurnSSE + ["data: [DONE]\n\n"])])
        CharGolden.assertEqual(run.events.joined(separator: "\n") + "\nerror=" + run.error, #"""
            usage(in=3 out=1 cw=nil cr=nil)
            blockStart(text)
            text(ok)
            usage(in=0 out=2 cw=nil cr=nil)
            done(endTurn)
            error=nil
            """#, "anthropic-done-terminator")
    }

    // MARK: OAuth subscription fingerprint (§5.3)

    func testOAuthClientFingerprintHeadersAndToolPatches() async throws {
        let client = OAuthHTTPClient(tokenProvider: { "oauth-access" })
        let body = #"{"model":"claude-opus-4-7","max_tokens":10,"stream":true,"messages":[{"role":"user","content":"hi"}],"tools":[{"name":"a","input_schema":{"type":"object"}},{"name":"b","input_schema":{"type":"object"}}]}"#
        let request = HTTPRequest(
            url: URL(string: "https://api.anthropic.com/v1/messages")!, method: .post,
            headers: ["x-api-key": "oauth-placeholder", "anthropic-version": "2023-06-01",
                      "anthropic-beta": "oauth-2025-04-20", "Content-Type": "application/json"],
            body: Data(body.utf8))
        CharHTTPStub.activate([.sse(Self.endTurnSSE)])
        let (stream, response) = try await client.bytes(for: request)
        _ = response
        if case .lines(let lines) = stream { for try await _ in lines {} }
        if case .bytes(let bytes) = stream { for try await _ in bytes {} }
        let sent = CharHTTPStub.captured.first
        CharGolden.assertEqual(headerLines(sent), #"""
            anthropic-beta: oauth-2025-04-20,claude-code-20250219,interleaved-thinking-2025-05-14,prompt-caching-scope-2026-01-05,effort-2025-11-24,context-management-2025-06-27,extended-cache-ttl-2025-04-11
            anthropic-dangerous-direct-browser-access: true
            anthropic-version: 2023-06-01
            authorization: Bearer oauth-access
            content-type: application/json
            user-agent: claude-cli/2.1.195 (external, cli)
            x-app: cli
            x-stainless-arch: arm64
            x-stainless-lang: js
            x-stainless-os: Linux
            x-stainless-package-version: 0.106.0
            x-stainless-retry-count: 0
            x-stainless-runtime: node
            x-stainless-runtime-version: v24.18.0
            x-stainless-timeout: 600
            """#, "anthropic-oauth-headers")
        CharGolden.assertJSON(sent?.body ?? Data(), #"""
            {"max_tokens":10,"messages":[{"content":"hi","role":"user"}],"model":"claude-opus-4-7","stream":true,"tools":[{"eager_input_streaming":true,"input_schema":{"type":"object"},"name":"a"},{"cache_control":{"type":"ephemeral"},"eager_input_streaming":true,"input_schema":{"type":"object"},"name":"b"}]}
            """#, "anthropic-oauth-patched-body")
        XCTAssertNil(sent?.header("x-api-key"))
        XCTAssertNil(sent?.header("X-Senko-OAuth-UUID"))
        XCTAssertNil(sent?.header("X-Senko-Patch-UUID"))
    }

    // MARK: Streaming (gaps 14–16)

    private static let toolTurnSSE: [String] = [
        "event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg_2\",\"type\":\"message\",\"role\":\"assistant\",\"model\":\"m\",\"content\":[],\"stop_reason\":null,\"stop_sequence\":null,\"usage\":{\"input_tokens\":10,\"output_tokens\":1,\"cache_read_input_tokens\":5}}}\n\n",
        "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\"}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"Let me\"}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\" think\"}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"c2ln\"}}\n\n",
        "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\n",
        "event: ping\ndata: {\"type\":\"ping\"}\n\n",
        "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"Hi\"}}\n\n",
        "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":1}\n\n",
        "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"tool_use\",\"id\":\"toolu_9\",\"name\":\"a\",\"input\":{}}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"q\\\"\"}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\": \\\"x\"}}\n\n",
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"\\\"}\"}}\n\n",
        "event: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":2}\n\n",
        "event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":42}}\n\n",
        "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n",
    ]

    func testAgentSSEGoldenWithThinkingOnAndOff() async {
        let on = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [], level: .high,
                                replies: [.sse(Self.toolTurnSSE)])
        CharGolden.assertEqual(on.events.joined(separator: "\n"), #"""
            usage(in=10 out=1 cw=nil cr=5)
            thinking(Let me)
            thinking( think)
            blockStart(text)
            text(Hi)
            blockStart(toolUse toolu_9 a)
            toolInput(≥1)
            toolCall(toolu_9 a {"q":"x"})
            usage(in=0 out=42 cw=nil cr=nil)
            reasoning(Let me think)
            done(toolUse)
            """#, "anthropic-sse-thinking-on")
        let off = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [], level: .off,
                                 replies: [.sse(Self.toolTurnSSE)])
        CharGolden.assertEqual(off.events.joined(separator: "\n"), #"""
            usage(in=10 out=1 cw=nil cr=5)
            blockStart(text)
            text(Hi)
            blockStart(toolUse toolu_9 a)
            toolInput(≥1)
            toolCall(toolu_9 a {"q":"x"})
            usage(in=0 out=42 cw=nil cr=nil)
            reasoning(Let me think)
            done(toolUse)
            """#, "anthropic-sse-thinking-off")
    }

    func testMidStreamErrorEventAndStopReasons() async {
        let error = Array(Self.endTurnSSE.prefix(3)) + [
            "event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}\n\n",
        ]
        let run = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [], replies: [.sse(error)])
        CharGolden.assertEqual(run.events.joined(separator: "\n") + "\nerror=" + run.error, #"""
            usage(in=3 out=1 cw=nil cr=nil)
            blockStart(text)
            text(ok)
            error=nil
            """#, "anthropic-midstream-error")

        var rows: [String] = []
        for reason in ["refusal", "pause_turn", "max_tokens", "stop_sequence"] {
            let sse = Self.endTurnSSE.map { $0.replacingOccurrences(of: "\"end_turn\"", with: "\"\(reason)\"") }
            let r = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [], replies: [.sse(sse)])
            rows.append("\(reason) → \(r.events.last ?? "none")")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            refusal → done(refusal)
            pause_turn → done(endTurn)
            max_tokens → done(maxTokens)
            stop_sequence → done(endTurn)
            """#, "anthropic-stop-reasons")
    }

    func testSimplePathStreamChunks() async throws {
        nonisolated(unsafe) let provider = apiKeyProvider(model("claude-opus-4-7"))
        CharHTTPStub.activate([.sse(Self.toolTurnSSE)])
        let stream = try await provider.streamMessage(messages: [LLMMessage(role: .user, content: "hi")],
                                                      systemPrompt: "S", maxTokens: 100, temperature: 0.5)
        let collected = await CharStream.collect(stream)
        let body = CharHTTPStub.captured.first?.body ?? Data()
        CharGolden.assertEqual(collected.items.map(CharEvents.describe).joined(separator: "\n"), #"""
            started
            usage(in=10 out=1 cw=nil cr=5)
            text(Hi)
            usage(in=0 out=42 cw=nil cr=nil)
            finished(tool_use)
            """#, "anthropic-simple-chunks")
        CharGolden.assertJSON(body, #"""
            {"max_tokens":100,"messages":[{"content":"hi","role":"user"}],"model":"claude-opus-4-7","stream":true,"system":[{"cache_control":{"type":"ephemeral"},"text":"S","type":"text"}]}
            """#, "anthropic-simple-body")
    }

    // MARK: Errors and retries (gaps 17–20)

    func testHTTPErrorsOnOpen() async {
        var rows: [String] = []
        let cases: [(Int, String, [String: String])] = [
            (529, #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#, [:]),
            (429, #"{"type":"error","error":{"type":"rate_limit_error","message":"Slow down"}}"#, ["Retry-After": "3"]),
            (401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, [:]),
            (400, #"{"type":"error","error":{"type":"invalid_request_error","message":"bad"}}"#, [:]),
        ]
        for (status, body, headers) in cases {
            let run = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [],
                                     replies: [.json(status, body, headers: headers)])
            rows.append("\(status) requests=\(run.requests.count) \(run.error)")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            529 requests=1 transientError([overloaded_error] Overloaded)
            429 requests=1 rateLimited
            401 requests=1 invalidAPIKey([authentication_error] invalid x-api-key)
            400 requests=1 providerError([invalid_request_error] bad)
            """#, "anthropic-open-errors")
    }

    func testEstablishmentRetry() async {
        let recovered = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [],
                                       replies: [.fail(.networkConnectionLost), .sse(Self.endTurnSSE)])
        XCTAssertEqual(recovered.requests.count, 2)
        XCTAssertEqual(recovered.error, "nil")
        if recovered.requests.count == 2 {
            let gap = recovered.requests[1].at.timeIntervalSince(recovered.requests[0].at)
            XCTAssertGreaterThanOrEqual(gap, 0.9, "about 1 s backoff")
            XCTAssertLessThan(gap, 1.8)
        }

        let exhausted = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [],
                                       replies: [.fail(.notConnectedToInternet)])
        CharGolden.assertEqual("requests=\(exhausted.requests.count) \(exhausted.error)", "requests=3 networkError(URLError -1009)", "anthropic-retry-exhausted")

        let midStream = await agentRun(apiKeyProvider(model("claude-opus-4-7")), tools: [],
                                       replies: [.failAfter(status: 200, headers: ["Content-Type": "text/event-stream"],
                                                            chunks: Self.endTurnSSE.prefix(3).map { Data($0.utf8) },
                                                            code: .networkConnectionLost)])
        CharGolden.assertEqual("requests=\(midStream.requests.count) \(midStream.events.joined(separator: ",")) \(midStream.error)",
                               #"""
                                   requests=1 usage(in=3 out=1 cw=nil cr=nil),blockStart(text),text(ok) networkError(URLError -1005)
                                   """#, "anthropic-midstream-drop")
    }

    // MARK: Version predicates (§5.2)

    func testVersionPredicates() {
        var rows: [String] = []
        for id in ["claude-3-5-sonnet", "claude-opus-4-7", "anthropic/claude-opus-4.7", "claude-opus-5",
                   "claude-sonnet-4-20250514", "claude-sonnet-4-5", "claude-sonnet-4-6", "gpt-5"] {
            let v = AnthropicProvider.parseClaudeVersion(id).map { "\($0.major).\($0.minor)" } ?? "nil"
            rows.append("\(id) v=\(v) rejectsTemp=\(AnthropicProvider.modelRejectsTemperature(id)) adaptive=\(AnthropicProvider.modelUsesAdaptiveThinking(id)) explicitOff=\(AnthropicProvider.modelAcceptsExplicitThinkingDisabled(id))")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            claude-3-5-sonnet v=3.5 rejectsTemp=false adaptive=false explicitOff=false
            claude-opus-4-7 v=4.7 rejectsTemp=true adaptive=true explicitOff=true
            anthropic/claude-opus-4.7 v=4.7 rejectsTemp=true adaptive=true explicitOff=true
            claude-opus-5 v=5.0 rejectsTemp=true adaptive=true explicitOff=false
            claude-sonnet-4-20250514 v=4.20250514 rejectsTemp=true adaptive=true explicitOff=true
            claude-sonnet-4-5 v=4.5 rejectsTemp=false adaptive=false explicitOff=false
            claude-sonnet-4-6 v=4.6 rejectsTemp=true adaptive=true explicitOff=true
            gpt-5 v=nil rejectsTemp=false adaptive=false explicitOff=false
            """#, "anthropic-version-predicates")
    }
}
