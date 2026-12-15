import Foundation
import XCTest
@testable import Senko

/// Pins the OpenAI-family wire format (providers spec §4.5–§4.11, test gaps
/// §4.19 3–8): exact Chat Completions and Responses request bodies, headers
/// including the Codex subscription fingerprint, the event sequence each SSE
/// fixture produces, and how HTTP and transport failures surface.
///
/// Providers are built through the real factory builders from a
/// `ProviderInstance`, with the key in the real Keychain slot, so the
/// construction defaults (User-Agent, OpenRouter attribution, Mistral flags)
/// are part of what is pinned.
@MainActor
final class OpenAIWireCharacterizationTests: XCTestCase {

    private var instanceIDs: [String] = []
    private var savedFastMode: Any?

    override func setUp() async throws {
        savedFastMode = UserDefaults.standard.object(forKey: "codexFastModeEnabled")
        UserDefaults.standard.removeObject(forKey: "codexFastModeEnabled")
    }

    override func tearDown() async throws {
        CharHTTPStub.deactivate()
        for id in instanceIDs { ProviderKeychainHelper.deleteAPIKey(instanceId: id) }
        if let savedFastMode { UserDefaults.standard.set(savedFastMode, forKey: "codexFastModeEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "codexFastModeEnabled") }
    }

    // MARK: Fixtures

    private func instance(_ type: ProviderType, id: String, key: String? = "sk-test",
                          base: String? = nil, appendV1: Bool = true, azure: Bool = false,
                          userAgent: String? = nil) -> ProviderInstance {
        instanceIDs.append(id)
        if let key { ProviderKeychainHelper.saveAPIKey(key, instanceId: id) } else { ProviderKeychainHelper.deleteAPIKey(instanceId: id) }
        return ProviderInstance(id: id, label: "Char", providerType: type, credentialType: .apiKey,
                                createdAt: Date(timeIntervalSinceReferenceDate: 0),
                                customBaseURL: base, appendV1Suffix: appendV1,
                                customUserAgent: userAgent, azureMode: azure)
    }

    private func model(_ id: String, reasoning: Bool? = nil) -> LLMModel {
        LLMModel(id: id, displayName: id, provider: "Char", supportsReasoning: reasoning)
    }

    private let tool = AgentToolDefinition(
        name: "ls", description: "List a directory",
        parameters: ["path": AgentToolParam(type: .string, description: "Directory")],
        required: ["path"])

    /// user → assistant(text + tool_use) → user(tool_result) → user text.
    private var history: [AgentMessage] {
        [
            AgentMessage(role: .user, parts: [.text("List files")]),
            AgentMessage(role: .assistant, parts: [.text("Sure."), .toolUse(id: "call_1", name: "ls", input: ["path": "/tmp"])],
                         reasoningContent: "need to look"),
            AgentMessage(role: .user, parts: [.toolResult(id: "call_1", name: "ls", content: "a.txt", isError: false)]),
            AgentMessage(role: .user, parts: [.text("Thanks")]),
        ]
    }

    private static let chatSSE: [String] = [
        "data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}\n\n",
        "data: {\"choices\":[{\"delta\":{\"content\":\"lo\"},\"finish_reason\":\"stop\"}]}\n\n",
        "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":20,\"completion_tokens\":3,\"prompt_tokens_details\":{\"cached_tokens\":8}}}\n\n",
        "data: [DONE]\n\n",
    ]

    private static let responsesSSE: [String] = [
        "event: response.output_text.delta\ndata: {\"type\":\"response.output_text.delta\",\"delta\":\"Hi\"}\n\n",
        "event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\",\"usage\":{\"input_tokens\":30,\"output_tokens\":4,\"input_tokens_details\":{\"cached_tokens\":10}}}}\n\n",
        "data: [DONE]\n\n",
    ]

    private struct Run {
        var request: CharHTTPStub.Captured?
        var events: [String]
        var error: String
    }

    private func agentRun(_ provider: OpenAIProvider, messages: [AgentMessage]? = nil, system: String? = "SYS",
                          tools: [AgentToolDefinition]? = nil, maxTokens: Int = 1000,
                          level: ThinkingLevel = .off, reply: CharHTTPStub.Reply) async -> Run {
        CharHTTPStub.activate([reply])
        nonisolated(unsafe) let agent = OpenAIAgentProvider(provider: provider)
        var events: [String] = []
        var error: Error?
        do {
            let stream = try await agent.streamAgentMessageClamped(
                messages: messages ?? history, systemPrompt: system, tools: tools ?? [tool],
                maxTokens: maxTokens, thinkingLevel: level)
            let collected = await CharStream.collect(stream)
            events = collected.items.map(CharEvents.describe)
            error = collected.error
        } catch let e {
            error = e
        }
        let request = CharHTTPStub.captured.first
        CharHTTPStub.deactivate()
        return Run(request: request, events: events, error: CharEvents.error(error))
    }

    private func headers(_ request: CharHTTPStub.Captured?) -> [String] {
        CharWire.headerLines(request?.headers ?? [:]).map {
            $0.replacingOccurrences(of: SenkoUserAgent.default, with: "<SenkoUA>")
        }
    }

    // MARK: Chat Completions (gap 3)

    func testAgentSurfaceAndManagedConsentDefault() {
        let provider = OpenAIProvider(apiKey: "key", model: model("gpt-4.1"))
        let agent = OpenAIAgentProvider(provider: provider)
        XCTAssertEqual(agent.name, provider.name)
        XCTAssertEqual(agent.model, provider.model)
        XCTAssertEqual(agent.defaultMaxTokens, 16_384)
        XCTAssertTrue(agent.sendsDataToThirdParty)
        provider.forceResponsesAPI = true
        XCTAssertEqual(agent.defaultMaxTokens, 32_768)
        provider.managedTokenProvider = { "managed" }
        XCTAssertTrue(agent.sendsDataToThirdParty)
    }

    /// The fallback seed for a conversation without user text is pinned by
    /// property in `TailProvidersTests` (hole 2), not by value.
    func testPromptCacheKeyFallbacksAndFirstUserTextRemainStable() async {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key", model: model("gpt-4.1"))
        let samples: [([AgentMessage], String)] = [
            ([], "senko-7c94090d1facea06f991d697f4d3b40d"),
            ([AgentMessage(role: .user, parts: [.text(""), .text("Stable")]), AgentMessage(role: .user, parts: [.text("Later")])], "senko-90ee305714d7103317705bfffd734c65"),
        ]
        for (messages, expected) in samples {
            let run = await agentRun(provider, messages: messages, tools: [], reply: .sse(["data: [DONE]\n\n"]))
            XCTAssertEqual(run.error, "nil")
            XCTAssertEqual(run.request?.json?["prompt_cache_key"] as? String, expected)
        }
    }

    func testOfficialChatBodyHeadersAndStream() async {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenAIProvider(instance: instance(.openAI, id: "char-oai-chat"), model: model("gpt-4.1"))
        let run = await agentRun(p, reply: .sse(Self.chatSSE))
        XCTAssertEqual(run.request?.url, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(run.request?.method, "POST")
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"max_completion_tokens":1000,"messages":[{"content":"SYS","role":"system"},{"content":"List files","role":"user"},{"content":"Sure.","reasoning_content":"need to look","role":"assistant","tool_calls":[{"function":{"arguments":"{\"path\":\"\\/tmp\"}","name":"ls"},"id":"call_1","type":"function"}]},{"content":"a.txt","role":"tool","tool_call_id":"call_1"},{"content":"Thanks","role":"user"}],"model":"gpt-4.1","prompt_cache_key":"senko-e700817c9d5ece144fe01c5bdfcc5400","stream":true,"stream_options":{"include_usage":true},"tools":[{"function":{"description":"List a directory","name":"ls","parameters":{"properties":{"path":{"description":"Directory","type":"string"}},"required":["path"],"type":"object"}},"type":"function"}]}
            """#, "openai-chat-official-body")
        CharGolden.assertEqual(headers(run.request).joined(separator: "\n"), #"""
            authorization: Bearer sk-test
            content-length: 731
            content-type: application/json
            user-agent: <SenkoUA>
            """#, "testOfficialChatBodyHeadersAndStream-headers-1")
        CharGolden.assertEqual(run.events.joined(separator: "\n"), #"""
            blockStart(text)
            text(Hel)
            text(lo)
            done(endTurn)
            usage(in=12 out=3 cw=nil cr=8)
            done(endTurn)
            """#, "testOfficialChatBodyHeadersAndStream-events-1")
        XCTAssertEqual(run.error, "nil")
    }

    func testOpenRouterAnthropicChatBody() async {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenRouterProvider(instance: instance(.openRouter, id: "char-oai-or"),
                                                          model: model("anthropic/claude-sonnet-4"))
        let run = await agentRun(p, reply: .sse(Self.chatSSE))
        CharGolden.assertEqual(run.request?.url ?? "", "https://openrouter.ai/api/v1/chat/completions", "testOpenRouterAnthropicChatBody-url-1")
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"cache_control":{"type":"ephemeral"},"max_tokens":1000,"messages":[{"content":"SYS","role":"system"},{"content":"List files","role":"user"},{"content":"Sure.","reasoning_content":"need to look","role":"assistant","tool_calls":[{"function":{"arguments":"{\"path\":\"\\/tmp\"}","name":"ls"},"id":"call_1","type":"function"}]},{"content":"a.txt","role":"tool","tool_call_id":"call_1"},{"content":"Thanks","role":"user"}],"model":"anthropic/claude-sonnet-4","stream":true,"tools":[{"function":{"description":"List a directory","name":"ls","parameters":{"properties":{"path":{"description":"Directory","type":"string"}},"required":["path"],"type":"object"}},"type":"function"}]}
            """#, "openai-chat-openrouter-body")
        CharGolden.assertEqual(headers(run.request).joined(separator: "\n"), #"""
            authorization: Bearer sk-test
            content-length: 676
            content-type: application/json
            http-referer: https://senko.computer
            user-agent: <SenkoUA>
            x-title: Senko App
            """#, "testOpenRouterAnthropicChatBody-headers-1")
    }

    func testMistralChatBodyHasNoReasoningKeys() async {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenAIProvider(
            instance: instance(.openAI, id: "char-oai-mistral", base: "https://api.mistral.ai"),
            model: model("mistral-large-latest"))
        let run = await agentRun(p, level: .high, reply: .sse(Self.chatSSE))
        CharGolden.assertEqual(run.request?.url ?? "", "https://api.mistral.ai/v1/chat/completions", "testMistralChatBodyHasNoReasoningKeys-url-1")
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"max_tokens":1000,"messages":[{"content":"SYS","role":"system"},{"content":"List files","role":"user"},{"content":"Sure.","role":"assistant","tool_calls":[{"function":{"arguments":"{\"path\":\"\\/tmp\"}","name":"ls"},"id":"call_1","type":"function"}]},{"content":"a.txt","role":"tool","tool_call_id":"call_1"},{"content":"Thanks","role":"user"}],"model":"mistral-large-latest","stream":true,"tools":[{"function":{"description":"List a directory","name":"ls","parameters":{"properties":{"path":{"description":"Directory","type":"string"}},"required":["path"],"type":"object"}},"type":"function"}]}
            """#, "openai-chat-mistral-body")
        XCTAssertFalse(run.request?.bodyText.contains("reasoning") ?? true)
    }

    func testDashScopeQwenCacheBreakpoints() async {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenAIProvider(
            instance: instance(.openAI, id: "char-oai-dash", base: "https://dashscope.aliyuncs.com/compatible-mode/v1", appendV1: false),
            model: model("qwen3-max"))
        var messages = history
        messages.insert(AgentMessage(role: .assistant, parts: [.text("Hi")]), at: 0)
        messages.insert(AgentMessage(role: .user, parts: [.text("Hello")]), at: 0)
        let run = await agentRun(p, messages: messages, reply: .sse(Self.chatSSE))
        CharGolden.assertEqual(run.request?.url ?? "", "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions", "testDashScopeQwenCacheBreakpoints-url-1")
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"enable_thinking":false,"extra_body":{"enable_thinking":false,"thinking_budget":null},"max_completion_tokens":1000,"messages":[{"content":[{"cache_control":{"type":"ephemeral"},"text":"SYS","type":"text"}],"role":"system"},{"content":"Hello","role":"user"},{"content":"Hi","role":"assistant"},{"content":[{"cache_control":{"type":"ephemeral"},"text":"List files","type":"text"}],"role":"user"},{"content":"Sure.","reasoning_content":"need to look","role":"assistant","tool_calls":[{"function":{"arguments":"{\"path\":\"\\/tmp\"}","name":"ls"},"id":"call_1","type":"function"}]},{"content":"a.txt","role":"tool","tool_call_id":"call_1"},{"content":[{"cache_control":{"type":"ephemeral"},"text":"Thanks","type":"text"}],"role":"user"}],"model":"qwen3-max","stream":true,"stream_options":{"include_usage":true},"tools":[{"function":{"cache_control":{"type":"ephemeral"},"description":"List a directory","name":"ls","parameters":{"properties":{"path":{"description":"Directory","type":"string"}},"required":["path"],"type":"object"}},"type":"function"}]}
            """#, "openai-chat-dashscope-body")
    }

    func testCustomBaseHasNoPromptCacheKeyAndCustomUserAgent() async {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenAIProvider(
            instance: instance(.openAI, id: "char-oai-relay", base: "https://relay.example/v1", userAgent: "Relay/1"),
            model: model("gpt-4.1"))
        let run = await agentRun(p, tools: [], reply: .sse(Self.chatSSE))
        CharGolden.assertEqual(run.request?.url ?? "", "https://relay.example/v1/chat/completions", "testCustomBaseHasNoPromptCacheKeyAndCustomUserAgent-url-1")
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"max_completion_tokens":1000,"messages":[{"content":"SYS","role":"system"},{"content":"List files","role":"user"},{"content":"Sure.","reasoning_content":"need to look","role":"assistant","tool_calls":[{"function":{"arguments":"{\"path\":\"\\/tmp\"}","name":"ls"},"id":"call_1","type":"function"}]},{"content":"a.txt","role":"tool","tool_call_id":"call_1"},{"content":"Thanks","role":"user"}],"model":"gpt-4.1","stream":true,"stream_options":{"include_usage":true}}
            """#, "openai-chat-relay-body")
        CharGolden.assertEqual(headers(run.request).joined(separator: "\n"), #"""
            authorization: Bearer sk-test
            content-length: 466
            content-type: application/json
            user-agent: Relay/1
            """#, "testCustomBaseHasNoPromptCacheKeyAndCustomUserAgent-headers-1")
    }

    func testEmptyKeySendsNoAuthorizationAndAzureUsesApiKeyHeader() async {
        let keyless = LLMProviderFactory.makeOpenAIProvider(
            instance: instance(.openAI, id: "char-oai-keyless", key: nil, base: "http://localhost:11434"),
            model: model("llama3"))
        let run1 = await agentRun(keyless, tools: [], reply: .sse(Self.chatSSE))
        CharGolden.assertEqual(run1.request?.url ?? "", "http://localhost:11434/v1/chat/completions", "testEmptyKeySendsNoAuthorizationAndAzureUsesApiKeyHeader-url-1")
        CharGolden.assertEqual(headers(run1.request).joined(separator: "\n"), #"""
            content-length: 465
            content-type: application/json
            user-agent: <SenkoUA>
            """#, "testEmptyKeySendsNoAuthorizationAndAzureUsesApiKeyHeader-headers-1")

        let azure = LLMProviderFactory.makeOpenAIProvider(
            instance: instance(.openAI, id: "char-oai-azure", key: "az-key",
                               base: "https://x.openai.azure.com/openai/v1/?api-version=2024-10-21", azure: true),
            model: model("my-deploy"))
        let run2 = await agentRun(azure, tools: [], reply: .sse(Self.chatSSE))
        CharGolden.assertEqual(run2.request?.url ?? "", #"""
            https://x.openai.azure.com/openai/deployments/my-deploy/chat/completions?api-version=2024-10-21
            """#, "testEmptyKeySendsNoAuthorizationAndAzureUsesApiKeyHeader-url-2")
        CharGolden.assertEqual(headers(run2.request).joined(separator: "\n"), #"""
            api-key: az-key
            content-length: 468
            content-type: application/json
            user-agent: <SenkoUA>
            """#, "testEmptyKeySendsNoAuthorizationAndAzureUsesApiKeyHeader-headers-2")
        CharGolden.assertJSON(run2.request?.body ?? Data(), #"""
            {"max_completion_tokens":1000,"messages":[{"content":"SYS","role":"system"},{"content":"List files","role":"user"},{"content":"Sure.","reasoning_content":"need to look","role":"assistant","tool_calls":[{"function":{"arguments":"{\"path\":\"\\/tmp\"}","name":"ls"},"id":"call_1","type":"function"}]},{"content":"a.txt","role":"tool","tool_call_id":"call_1"},{"content":"Thanks","role":"user"}],"model":"my-deploy","stream":true,"stream_options":{"include_usage":true}}
            """#, "openai-chat-azure-body")
    }

    // MARK: Responses (gap 4)

    private func codexProvider(_ model: LLMModel) -> OpenAIProvider {
        let p = OpenAIProvider(oauthTokenProvider: { "codex-token" }, model: model)
        p.codexAccountId = "acct-1"
        return p
    }

    func testCodexResponsesBodyAndFingerprintHeaders() async {
        let run = await agentRun(codexProvider(model("gpt-5.5", reasoning: true)), reply: .sse(Self.responsesSSE))
        XCTAssertEqual(run.request?.url, "https://chatgpt.com/backend-api/codex/responses")
        CharGolden.assertJSON(run.request?.body ?? Data(), #"""
            {"include":["reasoning.encrypted_content"],"input":[{"content":"List files","role":"user"},{"content":"Sure.","role":"assistant"},{"arguments":"{\"path\":\"\\/tmp\"}","call_id":"call_1","id":"fc_syn_call_1","name":"ls","type":"function_call"},{"call_id":"call_1","output":"a.txt","type":"function_call_output"},{"content":"Thanks","role":"user"}],"instructions":"SYS","model":"gpt-5.5","parallel_tool_calls":true,"prompt_cache_key":"senko-e700817c9d5ece144fe01c5bdfcc5400","reasoning":{"effort":"low","summary":"auto"},"store":false,"stream":true,"tool_choice":"auto","tools":[{"description":"List a directory","name":"ls","parameters":{"properties":{"path":{"description":"Directory","type":"string"}},"required":["path"],"type":"object"},"type":"function"}]}
            """#, "openai-codex-off-body")
        CharGolden.assertEqual(headers(run.request).joined(separator: "\n"), #"""
            authorization: Bearer codex-token
            chatgpt-account-id: acct-1
            content-length: 761
            content-type: application/json
            conversation_id: senko-e700817c9d5ece144fe01c5bdfcc5400
            openai-beta: responses=experimental
            originator: codex_cli_rs
            session_id: senko-e700817c9d5ece144fe01c5bdfcc5400
            user-agent: codex_cli_rs/0.144.1 (iOS; arm64)
            version: 0.144.1
            """#, "testCodexResponsesBodyAndFingerprintHeaders-headers-1")
        CharGolden.assertEqual(run.events.joined(separator: "\n"), #"""
            blockStart(text)
            text(Hi)
            usage(in=20 out=4 cw=nil cr=10)
            done(endTurn)
            """#, "testCodexResponsesBodyAndFingerprintHeaders-events-1")
        let key = run.request?.json?["prompt_cache_key"] as? String
        XCTAssertNotNil(key)
        XCTAssertEqual(run.request?.header("Session_id"), key)
        XCTAssertEqual(run.request?.header("Conversation_id"), key)
    }

    func testCodexThinkingLevelsMapToReasoningEffort() async {
        var rows: [String] = []
        for level in [ThinkingLevel.off, .low, .high, .xhigh, .max, .ultra] {
            let run = await agentRun(codexProvider(model("gpt-5.5", reasoning: true)), tools: [], level: level,
                                     reply: .sse(Self.responsesSSE))
            let json = run.request?.json ?? [:]
            rows.append("\(level.rawValue) reasoning=\(CharWire.canonical(json["reasoning"] ?? NSNull())) include=\(CharWire.canonical(json["include"] ?? NSNull())) max_output_tokens=\(json["max_output_tokens"].map { "\($0)" } ?? "absent")")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            off reasoning={"effort":"low","summary":"auto"} include=["reasoning.encrypted_content"] max_output_tokens=absent
            low reasoning={"effort":"low","summary":"auto"} include=["reasoning.encrypted_content"] max_output_tokens=absent
            high reasoning={"effort":"high","summary":"auto"} include=["reasoning.encrypted_content"] max_output_tokens=absent
            xhigh reasoning={"effort":"xhigh","summary":"auto"} include=["reasoning.encrypted_content"] max_output_tokens=absent
            max reasoning={"effort":"max","summary":"auto"} include=["reasoning.encrypted_content"] max_output_tokens=absent
            ultra reasoning={"effort":"max","summary":"auto"} include=["reasoning.encrypted_content"] max_output_tokens=absent
            """#, "openai-codex-levels")
    }

    func testForcedResponsesRelayAndOfficialReasoningNone() async {
        let relay = LLMProviderFactory.makeOpenAIResponsesProvider(
            instance: instance(.openAIResponses, id: "char-oai-resp", base: "https://relay.example"),
            model: model("gpt-5.5", reasoning: true))
        let run1 = await agentRun(relay, reply: .sse(Self.responsesSSE))
        CharGolden.assertEqual(run1.request?.url ?? "", "https://relay.example/v1/responses", "testForcedResponsesRelayAndOfficialReasoningNone-url-1")
        CharGolden.assertJSON(run1.request?.body ?? Data(), #"""
            {"input":[{"content":"List files","role":"user"},{"content":"Sure.","role":"assistant"},{"arguments":"{\"path\":\"\\/tmp\"}","call_id":"call_1","id":"fc_syn_call_1","name":"ls","type":"function_call"},{"call_id":"call_1","output":"a.txt","type":"function_call_output"},{"content":"Thanks","role":"user"}],"instructions":"SYS","max_output_tokens":1000,"model":"gpt-5.5","parallel_tool_calls":true,"prompt_cache_key":"senko-e700817c9d5ece144fe01c5bdfcc5400","store":false,"stream":true,"tool_choice":"auto","tools":[{"description":"List a directory","name":"ls","parameters":{"properties":{"path":{"description":"Directory","type":"string"}},"required":["path"],"type":"object"},"type":"function"}]}
            """#, "openai-responses-relay-body")
        CharGolden.assertEqual(headers(run1.request).joined(separator: "\n"), #"""
            authorization: Bearer sk-test
            content-length: 698
            content-type: application/json
            user-agent: <SenkoUA>
            """#, "testForcedResponsesRelayAndOfficialReasoningNone-headers-1")

        let official = LLMProviderFactory.makeOpenAIResponsesProvider(
            instance: instance(.openAIResponses, id: "char-oai-resp-off"),
            model: model("gpt-5.5", reasoning: true))
        let run2 = await agentRun(official, tools: [], reply: .sse(Self.responsesSSE))
        CharGolden.assertEqual(run2.request?.url ?? "", "https://api.openai.com/v1/responses", "testForcedResponsesRelayAndOfficialReasoningNone-url-2")
        CharGolden.assertJSON(run2.request?.body ?? Data(), #"""
            {"input":[{"content":"List files","role":"user"},{"content":"Sure.","role":"assistant"},{"arguments":"{\"path\":\"\\/tmp\"}","call_id":"call_1","id":"fc_syn_call_1","name":"ls","type":"function_call"},{"call_id":"call_1","output":"a.txt","type":"function_call_output"},{"content":"Thanks","role":"user"}],"instructions":"SYS","max_output_tokens":1000,"model":"gpt-5.5","parallel_tool_calls":true,"prompt_cache_key":"senko-e700817c9d5ece144fe01c5bdfcc5400","reasoning":{"effort":"none"},"store":false,"stream":true}
            """#, "openai-responses-official-body")
    }

    func testFastModeServiceTier() async {
        UserDefaults.standard.set(true, forKey: "codexFastModeEnabled")
        let a = await agentRun(codexProvider(model("gpt-5.5", reasoning: true)), tools: [], reply: .sse(Self.responsesSSE))
        let b = await agentRun(codexProvider(model("o3", reasoning: true)), tools: [], reply: .sse(Self.responsesSSE))
        XCTAssertEqual(a.request?.json?["service_tier"] as? String, "priority")
        XCTAssertNil(b.request?.json?["service_tier"])
    }

    // MARK: Plain LLMProvider path (gap 5)

    func testPlainSendMessageChatBodyAndExtraBodyMerge() async throws {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenAIProvider(instance: instance(.openAI, id: "char-oai-plain"), model: model("gpt-4.1"))
        p.chatExtraBody = ["model": "other", "plugins": [["id": "web"]]]
        CharHTTPStub.activate([.json(200, #"{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":1}}"#)])
        let response = try await p.sendMessage(messages: [LLMMessage(role: .user, content: "Hi")],
                                               systemPrompt: "SYS", maxTokens: 50, temperature: 0.2)
        let request = CharHTTPStub.captured.first
        CharGolden.assertJSON(request?.body ?? Data(), #"""
            {"max_completion_tokens":50,"messages":[{"content":"SYS","role":"system"},{"content":"Hi","role":"user"}],"model":"gpt-4.1","plugins":[{"id":"web"}],"stream":false}
            """#, "openai-plain-send-body")
        XCTAssertEqual(response.text, "ok")
        CharGolden.assertEqual(response.stopReason ?? "nil", "stop", "testPlainSendMessageChatBodyAndExtraBodyMerge-value-1")
        CharGolden.assertEqual(response.usage.map(CharEvents.usage) ?? "nil", "in=5 out=1 cw=nil cr=nil", "testPlainSendMessageChatBodyAndExtraBodyMerge-value-2")
    }

    func testCodexSendMessageStreamsAndConcatenates() async throws {
        nonisolated(unsafe) let p = codexProvider(model("gpt-5.5", reasoning: true))
        CharHTTPStub.activate([.sse(Self.responsesSSE)])
        let response = try await p.sendMessage(messages: [LLMMessage(role: .user, content: "Hi")],
                                               systemPrompt: "SYS", maxTokens: 50, temperature: nil)
        let request = CharHTTPStub.captured.first
        XCTAssertEqual(request?.url, "https://chatgpt.com/backend-api/codex/responses")
        CharGolden.assertJSON(request?.body ?? Data(), #"""
            {"include":["reasoning.encrypted_content"],"input":[{"content":"Hi","role":"user"}],"instructions":"SYS","model":"gpt-5.5","parallel_tool_calls":true,"reasoning":{"effort":"low"},"store":false,"stream":true}
            """#, "openai-codex-plain-body")
        XCTAssertEqual(response.text, "Hi")
        CharGolden.assertEqual(response.stopReason ?? "nil", "nil", "testCodexSendMessageStreamsAndConcatenates-value-1")
        CharGolden.assertEqual(response.usage.map(CharEvents.usage) ?? "nil", "in=20 out=4 cw=nil cr=10", "testCodexSendMessageStreamsAndConcatenates-value-2")
    }

    // MARK: Errors (gaps 7, 8)

    func testHTTPErrorMappingThroughTheStream() async {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenAIProvider(instance: instance(.openAI, id: "char-oai-err"), model: model("gpt-4.1"))
        var rows: [String] = []
        for (status, body) in [(400, #"{"error":{"message":"bad thing"}}"#), (401, "nope"), (404, "missing"),
                               (429, "slow"), (500, "boom"), (529, "overloaded")] {
            let run = await agentRun(p, tools: [], reply: .json(status, body))
            rows.append("\(status) \(run.error)")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            400 providerError([400] bad thing)
            401 invalidAPIKey(HTTP 401)
            404 providerError(HTTP 404)
            429 rateLimited
            500 transientError(HTTP 500)
            529 transientError(HTTP 529)
            """#, "openai-stream-http-errors")
    }

    func testOpenPhaseFailureIsRawURLErrorButMidStreamIsNetworkError() async {
        nonisolated(unsafe) let p = LLMProviderFactory.makeOpenAIProvider(instance: instance(.openAI, id: "char-oai-net"), model: model("gpt-4.1"))
        let open = await agentRun(p, tools: [], reply: .fail(.notConnectedToInternet))
        CharGolden.assertEqual(open.error, "raw(URLError -1009)", "testOpenPhaseFailureIsRawURLErrorButMidStreamIsNetworkError-error-1")
        let mid = await agentRun(p, tools: [], reply: .failAfter(
            status: 200, headers: ["Content-Type": "text/event-stream"],
            chunks: [Data(Self.chatSSE[0].utf8)], code: .networkConnectionLost))
        CharGolden.assertEqual(mid.events.joined(separator: "\n"), #"""
            blockStart(text)
            text(Hel)
            """#, "testOpenPhaseFailureIsRawURLErrorButMidStreamIsNetworkError-events-1")
        CharGolden.assertEqual(mid.error, "networkError(URLError -1005)", "testOpenPhaseFailureIsRawURLErrorButMidStreamIsNetworkError-error-2")
    }

    func testMapHTTPErrorTable() {
        let p = OpenAIProvider(apiKey: "k", model: model("gpt-4.1"))
        var rows: [String] = []
        let long = String(repeating: "x", count: 700)
        for (status, body) in [(400, #"{"error":{"message":"msg"}}"#), (400, long), (401, long), (403, "forbidden"),
                               (404, "nf"), (408, "slow"), (429, "rl"), (500, "e"), (502, "e"), (503, "e"),
                               (504, "e"), (529, "e"), (418, "teapot")] {
            rows.append("\(status) \(CharEvents.error(p.mapHTTPError(statusCode: status, body: body)))")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            400 providerError([400] msg)
            400 providerError(HTTP 400)
            401 invalidAPIKey(HTTP 401)
            403 invalidAPIKey(HTTP 403)
            404 providerError(HTTP 404)
            408 providerError(HTTP 408)
            429 rateLimited
            500 transientError(HTTP 500)
            502 transientError(HTTP 502)
            503 transientError(HTTP 503)
            504 transientError(HTTP 504)
            529 transientError(HTTP 529)
            418 providerError(HTTP 418)
            """#, "openai-map-http-error")
        let gateway = p.mapHTTPError(statusCode: 400, body: #"{"error":{"code":"context_too_large","message":"Compact this conversation to continue in the same chat."}}"#)
        XCTAssertTrue(gateway.isContextTooLarge)
    }
}
