import XCTest
@testable import Senko

/// `senko-model-use run` routes driven end to end against a loopback
/// OpenAI-compatible server: which URL each request hits, and which fields
/// the result reports as sent.
final class ModelUseRouteRequestTests: XCTestCase {
    private typealias Fixtures = ModelUseFixtures
    private var files: FakeModelUseFiles!
    private var server: LoopbackHTTPServer!
    private let defaultPrompt = "DEFAULT-PROMPT"
    private let pure: ModelModality = [.textInput, .imageInput, .imageOutput]

    override func setUpWithError() throws {
        try super.setUpWithError()
        // These tests create OpenAIProvider.mediaSession. Install the shared HTTP
        // stub first (left inactive, so loopback traffic passes) so the session
        // still routes through it for the provider characterization suites.
        CharHTTPStub.activate([])
        CharHTTPStub.deactivate()
        files = FakeModelUseFiles()
        let png = Fixtures.pngData().base64EncodedString()
        server = try LoopbackHTTPServer { path, _ in
            if path.hasPrefix("/v1/chat/completions") {
                return (200, Data(#"{"id":"c","object":"chat.completion","model":"m","choices":[{"index":0,"message":{"role":"assistant","content":"hi"},"finish_reason":"stop"}]}"#.utf8))
            }
            if path.hasPrefix("/echo") { return (200, Data(#"{"ok":1}"#.utf8)) }
            return (200, Data(#"{"data":[{"b64_json":"\#(png)"}]}"#.utf8))
        }
    }

    override func tearDown() {
        server?.stop()
        files.remove()
        super.tearDown()
    }

    private func provider(_ id: String, modalities: ModelModality) -> OpenAIProvider {
        OpenAIProvider(apiKey: "k", model: LLMModel(id: id, displayName: id, provider: "OpenAI", modalityOverride: modalities),
                       customBaseURL: server.baseURL)
    }

    private func route(_ input: String, model id: String = "img", modalities: ModelModality? = nil,
                       isDefault: Bool = true) async throws -> [String: Any] {
        let modalities = modalities ?? pure
        let run = ModelUseRun(request: Fixtures.request(input: input, system: defaultPrompt, isDefault: isDefault),
                              context: ModelUseContext(files: files, sessionID: nil))
        let candidate = Fixtures.candidate(id, name: id, on: nil, instanceID: "loop", modalities: modalities)
        return try await run.route(provider(id, modalities: modalities), candidate: candidate,
                                   writer: Fixtures.writer(files, model: id))
    }

    private var paths: [String] { server.hits().map(\.path) }

    // Finding 2 (B1 on the edit route): a custom endpoint reaches image edits.
    func testEditWithReferenceImageUsesTheCustomEndpoint() async throws {
        let input = #"{"messages":[{"role":"user","content":[{"type":"text","text":"make it blue"},{"type":"image_url","image_url":{"url":"data:image/png;base64,iVBORw0KGgo="}}]}],"image_endpoint":"/custom/edit"}"#
        let result = try await route(input)
        XCTAssertEqual(paths, ["/custom/edit"])
        XCTAssertEqual((result["applied_extras"] as? [String: Any])?["custom_endpoint"] as? String, "/custom/edit")
        XCTAssertEqual(result["image_endpoint"] as? String, "images_generations")
        XCTAssertEqual((result["media_files"] as? [Any])?.count, 1)
        XCTAssertNil(result["injected_system_prompt"], "an image edit sends no system prompt")
    }

    func testEditWithoutOverrideUsesImagesEdits() async throws {
        let input = #"{"messages":[{"role":"user","content":[{"type":"text","text":"x"},{"type":"image_url","image_url":"data:image/png;base64,iVBORw0KGgo="}]}]}"#
        _ = try await route(input)
        XCTAssertEqual(paths, ["/v1/images/edits"])
    }

    // An edit is multipart: JSON extras are not sent, so they are not reported.
    func testEditReportsThatJSONExtrasWereNotSent() async throws {
        let input = #"{"messages":[{"role":"user","content":[{"type":"text","text":"x"},{"type":"image_url","image_url":"data:image/png;base64,iVBORw0KGgo="}]}],"extra_body":{"seed":7}}"#
        let result = try await route(input)
        XCTAssertNil((result["applied_extras"] as? [String: Any])?["extra_body_keys"])
        XCTAssertTrue((result["warnings"] as? [String] ?? []).contains(ModelUseRun.editExtrasWarning))
    }

    // Finding 3: image generation sends no system prompt and does not echo one.
    func testImageGenerationDoesNotEchoTheDefaultPrompt() async throws {
        let result = try await route(#"{"prompt":"a red dot","extra_body":{"seed":7}}"#)
        XCTAssertEqual(paths, ["/v1/images/generations"])
        XCTAssertNil(result["injected_system_prompt"])
        XCTAssertEqual((result["applied_extras"] as? [String: Any])?["extra_body_keys"] as? [String], ["seed"])
        XCTAssertTrue(String(decoding: server.hits().first?.body ?? Data(), as: UTF8.self).contains("\"seed\""))
    }

    // Finding 3: chat sends the default prompt and echoes it.
    func testChatEchoesTheDefaultPromptItSent() async throws {
        let result = try await route(#"{"messages":[{"role":"user","content":"q"}]}"#, model: "chat", modalities: .textOnly)
        XCTAssertEqual(paths, ["/v1/chat/completions"])
        XCTAssertTrue(String(decoding: server.hits().first?.body ?? Data(), as: UTF8.self).contains(defaultPrompt))
        XCTAssertEqual(result["injected_system_prompt"] as? String, defaultPrompt)

        server.clear()
        let flagged = try await route(#"{"messages":[{"role":"user","content":"q"}]}"#, model: "chat",
                                      modalities: .textOnly, isDefault: false)
        XCTAssertNil(flagged["injected_system_prompt"])
    }

    // Finding 3: passthrough echoes only when the merged body carried the prompt.
    func testPassthroughEchoFollowsTheSentBody() async throws {
        let replace = try await route(#"{"passthrough":{"endpoint":"/echo","body":{"a":1},"body_mode":"replace"}}"#,
                                      model: "chat", modalities: .textOnly)
        XCTAssertNil(replace["injected_system_prompt"])

        let merge = try await route(#"{"messages":[{"role":"user","content":"q"}],"passthrough":{"endpoint":"/echo","body":{"a":1}}}"#,
                                    model: "chat", modalities: .textOnly)
        XCTAssertEqual(merge["injected_system_prompt"] as? String, defaultPrompt)

        let overridden = try await route(#"{"messages":[{"role":"user","content":"q"}],"passthrough":{"endpoint":"/echo","body":{"messages":[]}}}"#,
                                         model: "chat", modalities: .textOnly)
        XCTAssertNil(overridden["injected_system_prompt"], "a body messages key replaces the baseline prompt")
        XCTAssertEqual(paths, ["/echo", "/echo", "/echo"])
    }

    // Same pattern on the ChatGPT sign-in backend: extra_body and custom paths
    // are never sent there, so they are not reported as applied.
    func testCodexBackendDoesNotReportUnsentExtras() throws {
        let input = #"{"messages":[{"role":"user","content":"q"}],"extra_body":{"seed":1},"extra_headers":{"X-A":"1"},"image_endpoint":"/x"}"#
        let codex = OpenAIProvider(oauthTokenProvider: { "t" })
        XCTAssertTrue(codex.isCodexBackend)
        var feedback = ModelUseFeedback()
        ModelUseRun(request: Fixtures.request(input: input), context: ModelUseContext(files: nil, sessionID: nil))
            .applyStandardExtras(codex, options: try ModelUseOptions(input), feedback: &feedback)
        XCTAssertNil(feedback.extraBodyKeys)
        XCTAssertNil(feedback.customEndpoint)
        XCTAssertNil(codex.absoluteEndpointOverride)
        XCTAssertEqual(feedback.extraHeadersKeys, ["X-A"])
        XCTAssertEqual(codex.extraHeaders["X-A"], "1")
        XCTAssertTrue(feedback.warnings.contains(ModelUseRun.codexExtrasWarning))
    }

    // Finding 1: a run cancelled while the save hop is queued saves nothing.
    @MainActor
    func testResolvedEndpointIsNotSavedWhenCancelledWhileQueued() async {
        let saved = MessageLog()
        let run = ModelUseRun(request: Fixtures.request(), context: ModelUseContext(files: nil, sessionID: nil))
        let task = Task.detached {
            try await run.persistResolvedEndpoint(.chatCompletions, instanceID: "i", save: { _, value in saved.append(value.rawValue) })
        }
        // The main actor is busy with this test, so the hop cannot run before the cancel.
        task.cancel()
        let outcome = await task.result
        XCTAssertThrowsError(try outcome.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(saved.values, [])

        let live = Task.detached {
            try await run.persistResolvedEndpoint(.imagesGenerations, instanceID: "i", save: { _, value in saved.append(value.rawValue) })
        }
        try? await live.value
        XCTAssertEqual(saved.values, ["images_generations"])

        let cancelledInvocation = FakeModelUseFiles(cancelled: true)
        defer { cancelledInvocation.remove() }
        let stopped = ModelUseRun(request: Fixtures.request(), context: ModelUseContext(files: cancelledInvocation, sessionID: nil))
        await XCTAssertThrowsErrorAsync {
            try await stopped.persistResolvedEndpoint(.chatCompletions, instanceID: "i", save: { _, value in saved.append(value.rawValue) })
        }
        XCTAssertEqual(saved.values, ["images_generations"])
    }

    @MainActor
    private func XCTAssertThrowsErrorAsync(_ body: () async throws -> Void, line: UInt = #line) async {
        do { try await body(); XCTFail("expected an error", line: line) } catch {}
    }
}
