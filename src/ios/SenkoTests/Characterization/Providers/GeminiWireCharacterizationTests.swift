import Foundation
import XCTest
@testable import Senko

/// Pins the supported Gemini wire format (providers spec §6.5–§6.7,
/// test gaps §6.12 1–12): direct API-key request bodies and URLs, the
/// generation-config variants, the Cloud Code envelope used when a project
/// is known, tool bodies, SSE → event sequences for the tools stream, the
/// agent adapter and the plain stream, the HTTP error matrix, agent history
/// encoding, and request error timing.
///
/// Google OAuth sign-in and project discovery are out of scope (that flow is
/// retired); compatibility transports here use a fixed token closure.
@MainActor
final class GeminiWireCharacterizationTests: XCTestCase {

    override func tearDown() async throws {
        CharHTTPStub.deactivate()
    }

    private func model(_ id: String, modality: ModelModality? = nil) -> LLMModel {
        LLMModel(id: id, displayName: id, provider: "Gemini", modalityOverride: modality)
    }

    private static let png1x1 = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    private static let okResponse = #"{"candidates":[{"content":{"role":"model","parts":[{"text":"ok"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":7,"candidatesTokenCount":1}}"#

    private func headerLines(_ r: CharHTTPStub.Captured?) -> String {
        CharWire.headerLines(r?.headers ?? [:]).map {
            $0.replacingOccurrences(of: SenkoUserAgent.default, with: "<SenkoUA>")
        }.joined(separator: "\n")
    }

    private func send(_ p: GeminiProvider, messages: [LLMMessage], system: String?, max: Int, temperature: Double?,
                      reply: CharHTTPStub.Reply = .json(200, okResponse)) async -> (CharHTTPStub.Captured?, String) {
        CharHTTPStub.activate([reply])
        nonisolated(unsafe) let provider = p
        var outcome = ""
        do {
            let r = try await provider.sendMessage(messages: messages, systemPrompt: system, maxTokens: max, temperature: temperature)
            outcome = "text=\(r.text) stop=\(r.stopReason ?? "nil") usage=\(r.usage.map(CharEvents.usage) ?? "nil")"
        } catch {
            outcome = CharEvents.error(error)
        }
        let request = CharHTTPStub.captured.first
        CharHTTPStub.deactivate()
        return (request, outcome)
    }

    // MARK: Gaps 1–2 — direct request

    func testDirectRequestURLBodyAndHeaders() async {
        nonisolated(unsafe) let p = GeminiProvider(apiKey: "K", model: model("gemini-2.5-flash"))
        let msg = LLMMessage(role: .user, content: "Describe", images: [.init(mimeType: "image/png", data: Self.png1x1)])
        let (r, outcome) = await send(p, messages: [msg], system: "S", max: 100, temperature: 0.3)
        CharGolden.assertEqual(r?.url ?? "", #"""
            https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent
            """#, "gemini-direct-url")
        CharGolden.assertEqual(r?.bodyText ?? "", #"""
            {"contents":[{"parts":[{"inlineData":{"data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==","mimeType":"image\/png"}},{"text":"Describe"}],"role":"user"}],"generationConfig":{"maxOutputTokens":100,"temperature":0.29999999999999999,"thinkingConfig":{"thinkingBudget":0}},"systemInstruction":{"parts":[{"text":"S"}]}}
            """#, "gemini-direct-body-bytes")
        CharGolden.assertEqual(headerLines(r), #"""
            content-length: 367
            content-type: application/json
            user-agent: <SenkoUA>
            x-goog-api-key: K
            """#, "gemini-direct-headers")
        CharGolden.assertEqual(outcome, "text=ok stop=end_turn usage=in=7 out=1 cw=nil cr=nil", "gemini-direct-outcome")
    }

    func testAudioAndImageModelGenerationConfig() async {
        var rows: [String] = []
        nonisolated(unsafe) let audio = GeminiProvider(apiKey: "K", model: model("gemini-2.5-flash-preview-tts", modality: [.textInput, .audioOutput]))
        nonisolated(unsafe) let image = GeminiProvider(apiKey: "K", model: model("gemini-3.1-flash-image-preview", modality: [.textInput, .textOutput, .imageOutput]))
        image.extraGenerationConfig = ["imageConfig": ["aspectRatio": "16:9"], "temperature": 1]
        for (name, p) in [("audio", audio), ("image", image)] {
            let (r, _) = await send(p, messages: [LLMMessage(role: .user, content: "Hi")], system: "S", max: 50, temperature: 0.2)
            let json = r?.json ?? [:]
            rows.append("\(name) systemInstruction=\(json["systemInstruction"] != nil) generationConfig=\(CharWire.canonical(json["generationConfig"] ?? NSNull()))")
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            audio systemInstruction=false generationConfig={"maxOutputTokens":50,"responseModalities":["AUDIO"],"temperature":0.20000000000000001}
            image systemInstruction=true generationConfig={"imageConfig":{"aspectRatio":"16:9"},"maxOutputTokens":50,"responseModalities":["TEXT","IMAGE"],"temperature":1}
            """#, "gemini-generation-config-variants")
    }

    // MARK: Gaps 3–4 — OAuth routing

    func testCloudCodeEnvelopeWithProject() async {
        nonisolated(unsafe) let p = GeminiProvider(oauthTokenProvider: { "g-token" }, model: model("gemini-2.5-pro"))
        p.gcpProjectID = "P"
        let (a, _) = await send(p, messages: [LLMMessage(role: .user, content: "one")], system: nil, max: 10, temperature: nil)
        let (b, _) = await send(p, messages: [LLMMessage(role: .user, content: "two")], system: nil, max: 10, temperature: nil)
        CharGolden.assertEqual(a?.url ?? "", "https://cloudcode-pa.googleapis.com/v1internal:generateContent", "gemini-cloudcode-url")
        let ja = a?.json ?? [:], jb = b?.json ?? [:]
        let pid = ja["user_prompt_id"] as? String ?? ""
        XCTAssertEqual(a?.header("Content-Length"), a.map { String($0.body.count) })
        // Client-Metadata is serialized from a dictionary, so its key order varies per launch.
        // user_prompt_id is a random number written in hex without padding, so its
        // length, and with it Content-Length, varies per request.
        let cloudHeaders = headerLines(a).split(separator: "\n").map { line -> String in
            if line.hasPrefix("content-length: "), let length = Int(line.dropFirst("content-length: ".count)) {
                return "content-length: \(length - pid.utf8.count) + user_prompt_id"
            }
            guard line.hasPrefix("client-metadata: ") else { return String(line) }
            return "client-metadata: " + CharWire.canonical(data: Data(line.dropFirst("client-metadata: ".count).utf8))
        }.joined(separator: "\n")
        CharGolden.assertEqual(cloudHeaders, #"""
            authorization: Bearer g-token
            client-metadata: {"ideType":"GEMINI_CLI","platform":"DARWIN_ARM64","pluginType":"GEMINI"}
            content-length: 260 + user_prompt_id
            content-type: application/json
            user-agent: GeminiCLI/0.30.0/gemini-2.5-pro (darwin; arm64)
            """#, "gemini-cloudcode-headers")
        XCTAssertEqual(CharJSON.sortedKeys(ja), ["model", "project", "request", "user_prompt_id"])
        XCTAssertEqual(ja["project"] as? String, "P")
        XCTAssertEqual(ja["model"] as? String, "gemini-2.5-pro")
        let sa = (ja["request"] as? [String: Any])?["session_id"] as? String
        XCTAssertNotNil(sa)
        XCTAssertEqual(sa, (jb["request"] as? [String: Any])?["session_id"] as? String, "stable per provider instance")
        XCTAssertNotNil(pid.range(of: "^[0-9a-f]{1,13}$", options: .regularExpression), pid)
    }

    func testOAuthWithoutProjectUsesGenerativeLanguageWithBearer() async {
        nonisolated(unsafe) let p = GeminiProvider(oauthTokenProvider: { "g-token" }, model: model("gemini-2.5-flash"))
        let (r, _) = await send(p, messages: [LLMMessage(role: .user, content: "x")], system: nil, max: 10, temperature: nil)
        CharGolden.assertEqual(r?.url ?? "", "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent", "gemini-oauth-noproject-url")
        XCTAssertEqual(r?.header("Authorization"), "Bearer g-token")
    }

    // MARK: Gaps 5–7 — tools body and SSE

    private static let toolSSE: [String] = [
        "data: {\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"text\":\"plan\",\"thought\":true}]}}]}\n\n",
        "data: {\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"text\":\"Hello\"}]}}]}\n\n",
        "data:{\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"text\":\"IGNORED\"}]}}]}\n\n",
        "data: {\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"functionCall\":{\"name\":\"ls\",\"args\":{\"path\":\"/\"}},\"thoughtSignature\":\"SIG\"}]}}]}\n\n",
        "data: {\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":12,\"candidatesTokenCount\":5,\"cachedContentTokenCount\":4}}\n\n",
    ]

    private let tool = AgentToolDefinition(name: "ls", description: "List",
                                           parameters: ["path": AgentToolParam(type: .string, description: "Dir")],
                                           required: ["path"])

    func testAgentToolsBodyAndEventSequence() async {
        nonisolated(unsafe) let p = GeminiProvider(apiKey: "K", model: model("gemini-2.5-flash"))
        nonisolated(unsafe) let agent = GeminiAgentProvider(provider: p)
        CharHTTPStub.activate([.sse(Self.toolSSE)])
        var events: [String] = []
        var error: Error?
        do {
            let s = try await agent.streamAgentMessageClamped(
                messages: [AgentMessage(role: .user, parts: [.text("go")])], systemPrompt: "S",
                tools: [tool], maxTokens: 500, thinkingLevel: .high)
            let c = await CharStream.collect(s)
            events = c.items.map(CharEvents.describe)
            error = c.error
        } catch let e { error = e }
        let r = CharHTTPStub.captured.first
        CharGolden.assertEqual(r?.url ?? "", #"""
            https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse
            """#, "gemini-agent-url")
        CharGolden.assertJSON(r?.body ?? Data(), #"""
            {"contents":[{"parts":[{"text":"go"}],"role":"user"}],"generationConfig":{"maxOutputTokens":500,"temperature":0.69999999999999996,"thinkingConfig":{"includeThoughts":true,"thinkingBudget":8192}},"systemInstruction":{"parts":[{"text":"S"}]},"toolConfig":{"functionCallingConfig":{"mode":"AUTO"}},"tools":[{"functionDeclarations":[{"description":"List","name":"ls","parameters":{"properties":{"path":{"description":"Dir","type":"STRING"}},"required":["path"],"type":"OBJECT"}}]}]}
            """#, "gemini-agent-body")
        CharGolden.assertEqual(CharWire.redactUUIDs(events.joined(separator: "\n") + "\nerror=" + CharEvents.error(error)), #"""
            thinking(plan)
            blockStart(text)
            text(Hello)
            blockStart(toolUse <uuid> ls)
            toolCall(<uuid> ls {"path":"/"} sig=SIG)
            done(toolUse)
            usage(in=12 out=5 cw=nil cr=nil)
            done(toolUse)
            error=nil
            """#, "gemini-agent-events")
    }

    func testToolsStreamRawEventsAndEmptyToolList() async throws {
        nonisolated(unsafe) let p = GeminiProvider(apiKey: "K", model: model("gemini-2.5-flash"))
        CharHTTPStub.activate([.sse(Self.toolSSE)])
        let s = try await p.streamWithTools(contents: [["role": "user", "parts": [["text": "go"]]]], systemPrompt: nil,
                                            maxTokens: 100, tools: [], thinkingLevel: .high)
        let c = await CharStream.collect(s)
        let body = CharHTTPStub.captured.first?.json ?? [:]
        XCTAssertNil(body["tools"])
        XCTAssertNil(body["toolConfig"])
        let described = c.items.map { e -> String in
            switch e {
            case .textDelta(let t): return "text(\(t))"
            case .thinkingDelta(let t): return "thinking(\(t))"
            case .functionCall(let n, let a, let sig): return "functionCall(\(n) \(CharWire.canonical(a)) sig=\(sig ?? "nil"))"
            case .finishReason(let r): return "finish(\(r))"
            case .usage(let u): return "usage(\(CharEvents.usage(u)))"
            case .done: return "done"
            }
        }
        CharGolden.assertEqual(described.joined(separator: "\n"), #"""
            thinking(plan)
            text(Hello)
            functionCall(ls {"path":"/"} sig=SIG)
            finish(end_turn)
            usage(in=12 out=5 cw=nil cr=nil)
            done
            """#, "gemini-tools-stream-events")
    }

    func testPlainStreamChunks() async throws {
        nonisolated(unsafe) let p = GeminiProvider(apiKey: "K", model: model("gemini-2.5-flash"))
        let sse = [
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"A\"}]}}],\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":1}}\n\n",
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"B\"}]},\"finishReason\":\"MAX_TOKENS\"}],\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":2}}\n\n",
        ]
        CharHTTPStub.activate([.sse(sse)])
        let s = try await p.streamMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil,
                                          maxTokens: 10, temperature: nil)
        let c = await CharStream.collect(s)
        CharGolden.assertEqual(CharHTTPStub.captured.first?.url ?? "", #"""
            https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse
            """#, "gemini-plain-stream-url")
        CharGolden.assertEqual(c.items.map(CharEvents.describe).joined(separator: "\n"), #"""
            started
            text(A)
            usage(in=3 out=1 cw=nil cr=nil)
            text(B)
            usage(in=3 out=2 cw=nil cr=nil)
            finished(end_turn)
            """#, "gemini-plain-stream-chunks")
    }

    // MARK: Gap 8 — error matrix

    func testErrorMatrixStreamAndNonStream() async {
        var rows: [String] = []
        let long = String(repeating: "e", count: 800)
        for status in [400, 401, 403, 429, 503, 529] {
            nonisolated(unsafe) let p = GeminiProvider(apiKey: "K", model: model("gemini-2.5-flash"))
            let (_, nonStream) = await send(p, messages: [LLMMessage(role: .user, content: "x")], system: nil, max: 5,
                                            temperature: nil, reply: .json(status, long))
            CharHTTPStub.activate([.json(status, long)])
            var streamed = ""
            do {
                let s = try await p.streamMessage(messages: [LLMMessage(role: .user, content: "x")], systemPrompt: nil,
                                                  maxTokens: 5, temperature: nil)
                streamed = CharEvents.error(await CharStream.collect(s).error)
            } catch { streamed = CharEvents.error(error) }
            CharHTTPStub.deactivate()
            rows.append("\(status) send=\(nonStream.count > 120 ? String(nonStream.prefix(60)) + "…(\(nonStream.count))" : nonStream) stream=\(streamed.count > 120 ? String(streamed.prefix(60)) + "…(\(streamed.count))" : streamed)")
        }
        nonisolated(unsafe) let p = GeminiProvider(apiKey: "K", model: model("gemini-2.5-flash"))
        let (_, timeout) = await send(p, messages: [LLMMessage(role: .user, content: "x")], system: nil, max: 5,
                                      temperature: nil, reply: .fail(.timedOut))
        let (_, cancelled) = await send(p, messages: [LLMMessage(role: .user, content: "x")], system: nil, max: 5,
                                        temperature: nil, reply: .fail(.cancelled))
        rows.append("timeout send=\(timeout)")
        rows.append("cancelled send=\(cancelled)")
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            400 send=providerError(Gemini API error 400) stream=providerError(Gemini API error 400)
            401 send=invalidAPIKey(Gemini HTTP 401) stream=invalidAPIKey(Gemini HTTP 401)
            403 send=invalidAPIKey(Gemini HTTP 403) stream=invalidAPIKey(Gemini HTTP 403)
            429 send=rateLimited stream=rateLimited
            503 send=transientError(Gemini API error 503) stream=transientError(Gemini API error 503)
            529 send=transientError(Gemini API error 529) stream=transientError(Gemini API error 529)
            timeout send=raw(URLError -1001)
            cancelled send=raw(URLError -999)
            """#, "gemini-error-matrix")
    }

    // MARK: Gap 9 — agent history

    private func agentBody(_ modelId: String, _ messages: [AgentMessage],
                           metadata: [String: ToolCallMetadata] = [:]) async -> [String: Any] {
        nonisolated(unsafe) let p = GeminiProvider(apiKey: "K", model: model(modelId))
        nonisolated(unsafe) let agent = GeminiAgentProvider(provider: p)
        agent.restoreToolCallMetadata(metadata)
        CharHTTPStub.activate([.sse(Self.toolSSE)])
        if let s = try? await agent.streamAgentMessageClamped(messages: messages, systemPrompt: nil, tools: [tool],
                                                              maxTokens: 100, thinkingLevel: .off) {
            _ = await CharStream.collect(s)
        }
        let body = CharHTTPStub.captured.first?.json ?? [:]
        CharHTTPStub.deactivate()
        return body
    }

    private var toolHistory: [AgentMessage] {
        [
            AgentMessage(role: .user, parts: [.text("go")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "c1", name: "ls", input: ["path": "/"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "c1", name: "ls", content: String(repeating: "r", count: 501),
                                                          isError: false, imageData: Self.png1x1, imageMimeType: "image/png")]),
            AgentMessage(role: .assistant, parts: []),
            AgentMessage(role: .user, parts: [.toolResult(id: "c2", name: "", content: "", isError: false)]),
        ]
    }

    func testAgentHistoryGemini3UnsignedSignedAndGemini25() async {
        let unsigned = await agentBody("gemini-3-pro-preview", toolHistory)
        CharGolden.assertEqual(CharWire.canonical(unsigned["contents"] ?? NSNull()), #"""
            [{"parts":[{"text":"go"}],"role":"user"},{"parts":[{"text":"[Called ls with: {\"path\":\"\\/\"}]"}],"role":"model"},{"parts":[{"text":"[Result of ls: rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr...]"},{"inlineData":{"data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==","mimeType":"image/png"}}],"role":"user"},{"parts":[{"text":"(empty)"}],"role":"model"},{"parts":[{"functionResponse":{"name":"unknown","response":{"result":" "}}}],"role":"user"}]
            """#, "gemini-history-g3-unsigned")
        let signed = await agentBody("gemini-3-pro-preview", toolHistory,
                                     metadata: ["c1": ToolCallMetadata(thoughtSignature: "SIG1")])
        CharGolden.assertEqual(CharWire.canonical(signed["contents"] ?? NSNull()), #"""
            [{"parts":[{"text":"go"}],"role":"user"},{"parts":[{"functionCall":{"args":{"path":"/"},"name":"ls"},"thoughtSignature":"SIG1"}],"role":"model"},{"parts":[{"functionResponse":{"name":"ls","response":{"result":"rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr"}}},{"inlineData":{"data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==","mimeType":"image/png"}}],"role":"user"},{"parts":[{"text":"(empty)"}],"role":"model"},{"parts":[{"functionResponse":{"name":"unknown","response":{"result":" "}}}],"role":"user"}]
            """#, "gemini-history-g3-signed")
        let older = await agentBody("gemini-2.5-flash", toolHistory)
        CharGolden.assertEqual(CharWire.canonical(older["contents"] ?? NSNull()), #"""
            [{"parts":[{"text":"go"}],"role":"user"},{"parts":[{"functionCall":{"args":{"path":"/"},"name":"ls"}}],"role":"model"},{"parts":[{"functionResponse":{"name":"ls","response":{"result":"rrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrrr"}}},{"inlineData":{"data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==","mimeType":"image/png"}}],"role":"user"},{"parts":[{"text":"(empty)"}],"role":"model"},{"parts":[{"functionResponse":{"name":"unknown","response":{"result":" "}}}],"role":"user"}]
            """#, "gemini-history-g25")
    }

}
