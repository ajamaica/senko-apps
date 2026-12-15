import XCTest
@testable import Senko

/// One test per behaviour change in the clean-room model-use bridge (spec
/// §13 B1–B21 and the §15 decisions).
final class ModelUseBridgeFixesTests: XCTestCase {
    private typealias Fixtures = ModelUseFixtures
    private var files: FakeModelUseFiles!

    override func setUp() {
        super.setUp()
        files = FakeModelUseFiles()
    }

    override func tearDown() {
        files.remove()
        files = nil
        super.tearDown()
    }

    private func run(_ request: ModelUseRunRequest = Fixtures.request(), files: FakeModelUseFiles? = nil) -> ModelUseRun {
        ModelUseRun(request: request, context: ModelUseContext(files: files, sessionID: "ab-cd-ef12-3456"))
    }

    private func message(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch { return error.localizedDescription }
    }

    private func response(_ text: String, media: [LLMMediaAttachment] = [], usage: LLMUsage? = nil) -> LLMResponse {
        LLMResponse(text: text, stopReason: nil, usage: usage, mediaAttachments: media)
    }

    private var model: LLMModel { LLMModel(id: "m", displayName: "M", provider: "OpenAI") }

    // B1: a custom endpoint path is used verbatim.
    func testB1CustomEndpointIsAppliedVerbatim() throws {
        let input = #"{"messages":[{"role":"user","content":"hi"}],"image_endpoint":" /api/v3/x?k=1 "}"#
        let provider = OpenAIProvider(apiKey: "k")
        var feedback = ModelUseFeedback()
        run(Fixtures.request(input: input)).applyStandardExtras(provider, options: try ModelUseOptions(input), feedback: &feedback)
        XCTAssertEqual(provider.absoluteEndpointOverride, "/api/v3/x?k=1")
        var result: [String: Any] = [:]
        feedback.apply(to: &result)
        XCTAssertEqual((result["applied_extras"] as? [String: Any])?["custom_endpoint"] as? String, "/api/v3/x?k=1")
    }

    func testStandardExtrasOnOpenAIAndWarningsElsewhere() throws {
        let input = #"{"messages":[{"role":"user","content":"hi"}],"extra_body":{"b":1,"a":2},"extra_headers":{"X-B":"1","X-A":"2"}}"#
        let openAI = OpenAIProvider(apiKey: "k")
        var feedback = ModelUseFeedback()
        run(Fixtures.request(input: input)).applyStandardExtras(openAI, options: try ModelUseOptions(input), feedback: &feedback)
        XCTAssertEqual(openAI.extraHeaders["X-A"], "2")
        XCTAssertEqual(openAI.chatExtraBody["a"] as? Int, 2)
        XCTAssertEqual(feedback.extraBodyKeys, ["a", "b"])
        XCTAssertEqual(feedback.extraHeadersKeys, ["X-A", "X-B"])

        let gemini = GeminiProvider(apiKey: "k")
        var geminiFeedback = ModelUseFeedback()
        run(Fixtures.request(input: input)).applyStandardExtras(gemini, options: try ModelUseOptions(input), feedback: &geminiFeedback)
        XCTAssertEqual(geminiFeedback.warnings.count, 2)
        XCTAssertTrue(geminiFeedback.warnings[0].contains("GeminiProvider"))
        XCTAssertTrue(geminiFeedback.warnings[0].contains("generation_config"))
        XCTAssertTrue(geminiFeedback.warnings[1].hasPrefix("extra_headers"))
        XCTAssertFalse(geminiFeedback.warnings[1].contains("generation_config"))
    }

    // B2: provider misses and an empty catalog read cleanly.
    func testB2NotFoundMessages() {
        XCTAssertEqual(message { try ModelUseCatalog.resolve("gpt-4o", provider: nil, candidates: [], lookup: { _ in nil }) },
                       "Model 'gpt-4o' not found. \(ModelUseError.noModelsHint)")
        XCTAssertEqual(message { try ModelUseCatalog.resolve("gpt-4o", provider: "Nope", candidates: Fixtures.resolutionCandidates,
                                                             lookup: { _ in nil }) },
                       "No provider matches --provider 'Nope'. Use 'senko-model-use list' to see provider labels.")
    }

    // B3: the error hint describes the model --provider picked.
    func testB3HintFollowsTheProviderFilter() throws {
        let image: ModelModality = [.textInput, .textOutput, .imageOutput]
        let candidates = [
            Fixtures.candidate("image-1", name: "Image One", on: Fixtures.instance("o", label: "OpenAI"), modalities: image),
            Fixtures.candidate("image-1", name: "Image One", on: Fixtures.instance("g", label: "Gem", type: .gemini), modalities: image),
        ]
        let picked = try ModelUseCatalog.resolve("image-1", provider: "gem", candidates: candidates, lookup: { _ in nil })
        let hint = try XCTUnwrap(ModelUseRun.imageParameterHint(for: picked))
        XCTAssertTrue(hint.contains("aspect_ratio"))
        XCTAssertFalse(hint.contains("extra_headers"))
    }

    // B4: a successful auto-probe reports warnings and applied extras.
    func testB4AutoProbeKeepsFeedback() async throws {
        var persisted: [ImageEndpointMode] = []
        let probed = try await ModelUseRun.probeImagesEndpoint(generate: { self.response("") }, checkCancelled: {},
                                                               persist: { persisted.append($0) })
        XCTAssertNotNil(probed)
        XCTAssertEqual(persisted, [.imagesGenerations])

        var feedback = ModelUseFeedback(warnings: ["w"])
        feedback.recordExtraBody(["seed"])
        let result = try run(files: files).responseResult(try XCTUnwrap(probed), model: model,
                                                          writer: Fixtures.writer(files), feedback: feedback,
                                                          imageEndpoint: "images_generations", chatPath: false)
        XCTAssertEqual(result["warnings"] as? [String], ["w"])
        XCTAssertNotNil(result["applied_extras"])
        XCTAssertEqual(result["image_endpoint"] as? String, "images_generations")
    }

    func testAutoProbeFallsBackOnlyForMissingEndpoints() async throws {
        var persisted: [ImageEndpointMode] = []
        let fallback = try await ModelUseRun.probeImagesEndpoint(
            generate: { throw LLMError.providerError(message: "HTTP 404 Not Found") }, checkCancelled: {},
            persist: { persisted.append($0) })
        XCTAssertNil(fallback)
        XCTAssertEqual(persisted, [.chatCompletions])

        persisted = []
        do {
            _ = try await ModelUseRun.probeImagesEndpoint(generate: { throw LLMError.invalidAPIKey(detail: "401") },
                                                          checkCancelled: {}, persist: { persisted.append($0) })
            XCTFail("expected the auth error")
        } catch LLMError.invalidAPIKey {}
        XCTAssertEqual(persisted, [])

        do {
            _ = try await ModelUseRun.probeImagesEndpoint(generate: { self.response("") },
                                                          checkCancelled: { throw CancellationError() },
                                                          persist: { persisted.append($0) })
            XCTFail("expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(persisted, [], "nothing is remembered after a cancel")
    }

    // B5: a chat answer with text and an image still writes the image to --output.
    func testB5ChatMediaGoesToMediaOutputEvenWithText() throws {
        let png = Fixtures.pngData()
        let writer = Fixtures.writer(files, output: "/var/senko/workspace/out.png")
        let result = try run(files: files).responseResult(
            response("Here it is", media: [LLMMediaAttachment(type: .image, mimeType: "image/png", data: png)]),
            model: model, writer: writer, feedback: ModelUseFeedback(), imageEndpoint: nil, chatPath: true)
        XCTAssertEqual(FileManager.default.contents(atPath: files.hostPath("/var/senko/workspace/out.png", writing: false)!), png)
        XCTAssertEqual(result["output_file"] as? String, "/var/senko/workspace/out.png")
        let media = try XCTUnwrap(result["media_files"] as? [[String: Any]])
        XCTAssertEqual(media.first?["path"] as? String, "/var/senko/workspace/out.png")
        XCTAssertEqual(media.first?["mime_type"] as? String, "image/png")
        XCTAssertEqual(result["stop_reason"] as? String, "end_turn")
        XCTAssertEqual(result["streamed"] as? Bool, false)
    }

    // B6: only a streamed answer skips the printed envelope.
    func testB6NonStreamedResultsArePrinted() {
        XCTAssertFalse(ModelUseTool.printsResult(["streamed": true]))
        XCTAssertTrue(ModelUseTool.printsResult(["streamed": false]))
        XCTAssertTrue(ModelUseTool.printsResult(["passthrough": true]))
        XCTAssertTrue(ModelUseTool.printsResult(nil))
    }

    // B7: --stream is ignored for media models and media --output.
    func testB7StreamOnlyForTextAnswers() {
        XCTAssertTrue(ModelUseRun.shouldStream(streamFd: 1, modalities: .vision, outputExtension: "md"))
        XCTAssertFalse(ModelUseRun.shouldStream(streamFd: -1, modalities: .vision, outputExtension: ""))
        XCTAssertFalse(ModelUseRun.shouldStream(streamFd: 1, modalities: [.textInput, .textOutput, .imageOutput], outputExtension: ""))
        XCTAssertFalse(ModelUseRun.shouldStream(streamFd: 1, modalities: [.textInput, .audioOutput], outputExtension: ""))
        XCTAssertFalse(ModelUseRun.shouldStream(streamFd: 1, modalities: .vision, outputExtension: "png"))
    }

    // B8: cancelling the run handle ends the run with a cancellation (and
    // the tool waits 600 s, §15.2).
    @MainActor
    func testB8CancelledRunCompletesOnce() async {
        let done = expectation(description: "completion")
        let messages = MessageLog()
        let handle = ModelUseOffloadBridge.runModel(
            idOrName: "anything", providerFilter: nil, inputJSON: #"{"prompt":"x"}"#, systemPrompt: nil,
            maxTokens: 10, temperature: -1, outputHostPath: nil, streamFd: -1
        ) { result, error in
            messages.append(result == nil ? error : "unexpected result")
            done.fulfill()
        }
        handle.cancel()
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(messages.values, ["The model request was cancelled."])
        XCTAssertEqual(ModelUseTool.runTimeout, 600)
    }

    // B9: text answers never need the attachments directory.
    func testB9TextOnlyRunsIgnoreARefusedAttachmentsDirectory() throws {
        let refusing = FakeModelUseFiles(refused: ["/var/senko/attachments"])
        defer { refusing.remove() }
        let result = try run(files: refusing).responseResult(response("plain"), model: model, writer: Fixtures.writer(refusing),
                                                             feedback: ModelUseFeedback(), imageEndpoint: nil, chatPath: true)
        XCTAssertEqual(result["output_text"] as? String, "plain")
        XCTAssertTrue(result["output_file"] is NSNull)
        XCTAssertNil(result["media_files"])
        XCTAssertEqual(message {
            try self.run(files: refusing).responseResult(
                self.response("", media: [LLMMediaAttachment(type: .image, mimeType: "image/png", data: Data([1]))]),
                model: self.model, writer: Fixtures.writer(refusing), feedback: ModelUseFeedback(), imageEndpoint: nil,
                chatPath: true)
        }, ModelUseMedia.attachmentsUnavailable)
    }

    // B10: list/search drop disabled providers and honour --provider.
    func testB10ProviderFilterAndDisabledInstances() {
        let pool = ModelUseCatalog.enabledCandidates(Fixtures.resolutionCandidates)
        XCTAssertFalse(pool.contains { $0.instance?.label == "Other" })
        // The deepseek instance is OpenAI-compatible, so the type name matches it too.
        XCTAssertEqual(ModelUseCatalog.filter(pool, provider: "openai", modalities: nil).map(\.model.id),
                       ["gpt-4o", "gpt-4o-mini", "deepseek-ai/DeepSeek-V4"])
        XCTAssertEqual(ModelUseCatalog.filter(pool, provider: "openai-1", modalities: nil).map(\.model.id), ["gpt-4o", "gpt-4o-mini"])
        XCTAssertEqual(ModelUseCatalog.filter(pool, provider: "DEEPSEEK-1", modalities: nil).count, 1)
        XCTAssertEqual(ModelUseCatalog.filter(pool, provider: "DeepSeek", modalities: nil).count, 1)
        XCTAssertEqual(ModelUseCatalog.filter(pool, provider: "OpenAI", modalities: "image").count, 2)
        XCTAssertEqual(ModelUseCatalog.filter(pool, provider: "nobody", modalities: nil).count, 0)
        let gemini = Fixtures.candidate("g", name: "G", provider: "Google", on: Fixtures.instance("x", label: "Mine", type: .gemini))
        XCTAssertEqual(ModelUseCatalog.filter([gemini], provider: "google gemini", modalities: nil).count, 1)
    }

    // B11: `multimodal` adds to the terms before it.
    func testB11MultimodalIsAUnion() {
        XCTAssertTrue(ModelUseCatalog.requiredModalities("video_output,multimodal").contains(.videoOutput))
    }

    // B12: YAML strings are escaped and media fields quoted.
    func testB12YAMLEscaping() {
        XCTAssertEqual(ModelUseMedia.yamlQuoted("a\\b\"c\nd\re\tf\u{01}"), #""a\\b\"c\nd\re\tf\u0001""#)
        let file = ModelUseMediaFile(type: "image", mimeType: "image/png", path: "/var/senko/a \"b\".png", size: 3)
        XCTAssertEqual(ModelUseMedia.yaml(modelID: "m", text: "", mediaFiles: [file], usage: nil, date: Fixtures.date()), """
            media_files:
              - mime_type: "image/png"
                path: "/var/senko/a \\"b\\".png"
                size: 3
                type: "image"
            model_id: "m"
            timestamp: "2026-11-04T10:00:00Z"

            """)
    }

    // B13: jpg/jpeg are one format; mime_type names the bytes actually written.
    func testB13NoNeedlessReencodeAndHonestMIME() throws {
        let jpeg = ModelUseMedia.convert(Fixtures.pngData(), from: "image/png", to: "jpg").data
        XCTAssertEqual(ModelUseMedia.convert(jpeg, from: "image/jpeg", to: "jpeg").data, jpeg)
        XCTAssertFalse(ModelUseMedia.convert(jpeg, from: "image/jpeg", to: "jpeg").converted)

        let mp3 = Data([0x49, 0x44, 0x33, 0x04])
        let saved = try Fixtures.writer(files, output: "/var/senko/workspace/out.wav").saveMedia(
            [LLMMediaAttachment(type: .audio, mimeType: "audio/mpeg", data: mp3)], firstToOutput: true)
        XCTAssertEqual(saved.first?.mimeType, "audio/mpeg")
        XCTAssertEqual(saved.first?.size, 4)
        XCTAssertEqual(FileManager.default.contents(atPath: files.hostPath("/var/senko/workspace/out.wav", writing: false)!), mp3)

        let jpegSaved = try Fixtures.writer(files, output: "/var/senko/workspace/out.jpeg").saveMedia(
            [LLMMediaAttachment(type: .image, mimeType: "image/jpeg", data: jpeg)], firstToOutput: true)
        XCTAssertEqual(jpegSaved.first?.mimeType, "image/jpeg")
        XCTAssertEqual(FileManager.default.contents(atPath: files.hostPath("/var/senko/workspace/out.jpeg", writing: false)!), jpeg)

        let pcm = try Fixtures.writer(files, output: "/var/senko/workspace/voice.wav").saveMedia(
            [LLMMediaAttachment(type: .audio, mimeType: "audio/L16;rate=16000", data: Data([1, 2]))], firstToOutput: true)
        XCTAssertEqual(pcm.first?.mimeType, "audio/wav")
        XCTAssertEqual(pcm.first?.size, 46)
    }

    // B14: generated names never overwrite an earlier file.
    func testB14GeneratedNamesGetASuffix() throws {
        let writer = Fixtures.writer(files, session: "ab-cd-ef12-3456", model: "openai/gpt-image-1")
        let attachment = LLMMediaAttachment(type: .image, mimeType: "image/png", data: Data([7]))
        let first = try writer.saveMedia([attachment], firstToOutput: true)
        let second = try writer.saveMedia([attachment], firstToOutput: true)
        XCTAssertEqual(first.first?.path, "/var/senko/attachments/model-use-abcdef12-openai_gpt-image-1-1730000000-0.png")
        XCTAssertEqual(second.first?.path, "/var/senko/attachments/model-use-abcdef12-openai_gpt-image-1-1730000000-0-1.png")
        XCTAssertEqual(ModelUseMedia.numbered("a.png", 2), "a-2.png")

        // A text --output puts media next to it.
        let beside = try Fixtures.writer(files, output: "/var/senko/workspace/notes/answer.md")
            .saveMedia([attachment, attachment], firstToOutput: true)
        XCTAssertEqual(beside.map(\.path), ["/var/senko/workspace/notes/model-use-m-1730000000-0.png",
                                            "/var/senko/workspace/notes/model-use-m-1730000000-1.png"])
    }

    // B15 and §15.1: system messages in the input.
    func testB15SystemMessagesBecomeThePromptWithoutAFlag() {
        let fromInput = ModelUseSystemPrompt(flagOrDefault: "default", isDefault: true, inputTexts: ["one", "two"])
        XCTAssertEqual(fromInput, ModelUseSystemPrompt(flagOrDefault: "default", isDefault: true, inputTexts: ["one", "two"]))
        XCTAssertEqual(fromInput.text, "one\n\ntwo")
        XCTAssertFalse(fromInput.injected)
        XCTAssertNil(fromInput.warning)

        let flagged = ModelUseSystemPrompt(flagOrDefault: "mine", isDefault: false, inputTexts: ["one"])
        XCTAssertEqual(flagged.text, "mine")
        XCTAssertEqual(flagged.warning, "system messages in the input are ignored; pass the system prompt with --system or --system-file.")

        let plain = ModelUseSystemPrompt(flagOrDefault: "default", isDefault: true, inputTexts: [])
        XCTAssertEqual(plain.text, "default")
        XCTAssertTrue(plain.injected)
        XCTAssertNil(ModelUseSystemPrompt(flagOrDefault: "", isDefault: false, inputTexts: []).warning)
    }

    // B16: string image_url works; skipped parts are named once.
    func testB16ImageURLStringsAndIgnoredParts() throws {
        let uri = "data:image/png;base64,iVBORw0KGgo="
        let input = try ModelUseInput.parse(#"{"messages":[{"role":"user","content":[{"type":"text","text":"x"},{"type":"image_url","image_url":"\#(uri)"},{"type":"file","file":{}},{"type":"file"},{"type":"input_image"}]}]}"#, files: nil)
        XCTAssertEqual(input.messages.first?.images.count, 1)
        XCTAssertEqual(input.ignoredPartTypes, ["file", "input_image"])
        XCTAssertEqual(input.warnings.count, 2)
        XCTAssertTrue(input.warnings[0].contains("'file'"))
    }

    // B17: the passthrough merge baseline says it dropped media.
    func testB17MergeBaselineWarnsAboutDroppedMedia() throws {
        let parsed = try ModelUseInput.parse(#"{"messages":[{"role":"user","content":[{"type":"text","text":"q"},{"type":"image_url","image_url":{"url":"data:image/png;base64,AAAA"}}]}]}"#, files: nil)
        let built = ModelUseRun.passthroughBody(bodyMode: "merge", body: ["seed": 1], parsed: parsed,
                                                system: ModelUseSystemPrompt(flagOrDefault: "S", isDefault: false, inputTexts: []),
                                                modelID: "m", maxTokens: 5)
        XCTAssertEqual(built.warnings, [ModelUseRun.textOnlyBaselineWarning])
        XCTAssertEqual(Fixtures.sortedJSON(built.body ?? [:]),
                       #"{"max_tokens":5,"messages":[{"content":"S","role":"system"},{"content":"q","role":"user"}],"model":"m","seed":1,"stream":false}"#)
    }

    // B18: inline text cut after a failed --output write is flagged.
    func testB18TruncatedAfterFailedOutput() {
        let result = ModelUseRun.passthroughResult(status: 200, contentType: "text/plain",
                                                   data: Data(String(repeating: "b", count: 70_000).utf8), url: "u",
                                                   bodyMode: "merge", modelID: "m", outputRequested: true, outputFile: nil,
                                                   outputError: "could not write --output at : nope", warnings: [])
        XCTAssertEqual(result["truncated"] as? Bool, true)
        XCTAssertNotNil(result["output_error"])
        XCTAssertNil(result["output_file"])
        XCTAssertNil(result["hint"])
    }

    // B19: stream writes deliver every byte through partial writes.
    func testB19StreamWriterDeliversEveryByte() async {
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&fds), 0)
        let readEnd = fds[0], writeEnd = fds[1]
        let reader = Task.detached { () -> Int in
            var total = 0
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                let count = read(readEnd, &buffer, buffer.count)
                if count <= 0 { break }
                total += count
            }
            return total
        }
        let writer = ModelUseStreamWriter(fd: writeEnd)
        writer.write(String(repeating: "x", count: 300_000))
        close(writeEnd)
        let received = await reader.value
        close(readEnd)
        XCTAssertEqual(received, 300_000)

        let closed = ModelUseStreamWriter(fd: 987_654)
        closed.write("lost")
        closed.text += "kept"
        XCTAssertEqual(closed.text, "kept")
    }

    // B20: http(s) image references explain how to fetch them.
    func testB20RemoteImagesGetADownloadHint() {
        XCTAssertEqual(message { try ModelUseInput.image("https://example.com/a.png", files: self.files) },
                       ModelUseInput.remoteReference)
        XCTAssertEqual(message { try ModelUseInput.image("HTTP://example.com/a.png", files: self.files) },
                       ModelUseInput.remoteReference)
    }

    // B21: invalid JSON gets the input-shape message.
    func testB21InvalidJSONMessage() {
        XCTAssertEqual(message { try ModelUseInput.parse("{not json", files: nil) },
                       "Input must be a JSON object with a 'messages' array")
    }

    // §4: nothing is written without an invocation, or outside its mapping.
    func testWritesNeedTheInvocationMapping() throws {
        let attachment = LLMMediaAttachment(type: .image, mimeType: "image/png", data: Data([1]))
        XCTAssertEqual(message { try Fixtures.writer(nil).saveMedia([attachment], firstToOutput: true) },
                       ModelUseMedia.outputUnavailable)
        let writer = Fixtures.writer(files)
        XCTAssertEqual(message { try writer.authorize("/somewhere/else.png") }, ModelUseMedia.outputUnavailable)
        let cancelled = FakeModelUseFiles(cancelled: true)
        defer { cancelled.remove() }
        XCTAssertEqual(message { try Fixtures.writer(cancelled, output: "/var/senko/workspace/o.md").writeText("x") },
                       ModelUseMedia.outputUnavailable)
    }

    // Self-review: a symlink at --output is replaced, never written through.
    func testOutputSymlinkIsReplacedNotFollowed() throws {
        let victim = files.put("/var/senko/workspace/victim.txt", Data("keep".utf8))
        let link = files.hostPath("/var/senko/workspace/out.png", writing: true)!
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: victim)
        _ = try Fixtures.writer(files, output: "/var/senko/workspace/out.png").saveMedia(
            [LLMMediaAttachment(type: .image, mimeType: "image/png", data: Data([1, 2]))], firstToOutput: true)
        XCTAssertEqual(FileManager.default.contents(atPath: victim), Data("keep".utf8))
        XCTAssertEqual(FileManager.default.contents(atPath: link), Data([1, 2]))
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link))
    }

    func testRetryDelayConversionNeverTraps() async {
        var delays: [UInt64] = []
        _ = try? await ModelUseOffloadBridge.withTransientRetry(label: "t", maxRetries: 2, initialDelaySeconds: -.nan,
                                                                sleeper: { delays.append($0) }) { () throws -> Int in
            throw LLMError.transientError(message: "x")
        }
        XCTAssertEqual(delays, [0, 0])
    }

    func testStructuredOutputOnTheChatPath() throws {
        let usage = LLMUsage(inputTokens: 1, outputTokens: 2, cacheCreationInputTokens: nil, cacheReadInputTokens: nil)
        let result = try run(files: files).responseResult(response("answer", usage: usage), model: model,
                                                          writer: Fixtures.writer(files, output: "/var/senko/workspace/r.json"),
                                                          feedback: ModelUseFeedback(), imageEndpoint: "chat_completions",
                                                          chatPath: true)
        XCTAssertEqual((result["usage"] as? [String: Int])?["output_tokens"], 2)
        XCTAssertEqual(result["image_endpoint"] as? String, "chat_completions")
        let data = try XCTUnwrap(FileManager.default.contents(atPath: files.hostPath("/var/senko/workspace/r.json", writing: false)!))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["content", "model_id", "timestamp", "usage"])
    }
}

/// Collects completion values from any thread.
final class MessageLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String?] = []
    func append(_ value: String?) { lock.lock(); stored.append(value); lock.unlock() }
    var values: [String?] { lock.lock(); defer { lock.unlock() }; return stored }
}
