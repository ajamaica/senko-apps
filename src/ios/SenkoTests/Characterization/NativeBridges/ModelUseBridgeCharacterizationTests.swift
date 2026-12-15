import XCTest
@testable import Senko

/// Black-box behaviour of `senko-model-use` (spec
/// docs/cleanroom/ios/native-bridge-modeluse-ios.md §14).
final class ModelUseBridgeCharacterizationTests: XCTestCase {
    private typealias Fixtures = ModelUseFixtures

    private func message(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch { return error.localizedDescription }
    }

    // MARK: §14.1 retry under cancellation

    func testCancellationDuringSecondSleepStopsRetrying() async {
        let outcome = await Task { () -> (attempts: Int, delays: [UInt64], cancelled: Bool) in
            var attempts = 0
            var delays: [UInt64] = []
            do {
                _ = try await ModelUseOffloadBridge.withTransientRetry(label: "test", sleeper: { delay in
                    delays.append(delay)
                    if delays.count == 2 { withUnsafeCurrentTask { $0?.cancel() } }
                }) { () throws -> String in
                    attempts += 1
                    throw LLMError.transientError(message: "503")
                }
                return (attempts, delays, false)
            } catch { return (attempts, delays, error is CancellationError) }
        }.value
        XCTAssertTrue(outcome.cancelled)
        XCTAssertEqual(outcome.attempts, 2)
        XCTAssertEqual(outcome.delays, [2_000_000_000, 4_000_000_000])
    }

    // MARK: §14.2 managed references

    func testManagedReferenceShapes() throws {
        let jpeg = try ModelUseOffloadBridge.managedReferenceImages(#"{"image":"data:image/jpeg;base64,/9j/"}"#)
        XCTAssertEqual(jpeg.count, 1)
        XCTAssertEqual(jpeg.first?.mimeType, "image/jpeg")
        XCTAssertEqual(jpeg.first?.data, Data([0xFF, 0xD8, 0xFF]))
        XCTAssertThrowsError(try ModelUseOffloadBridge.managedReferenceImages(#"{"image":"data:image/png,AAAA"}"#))
        XCTAssertThrowsError(try ModelUseOffloadBridge.managedReferenceImages(#"{"image":null}"#))
        XCTAssertThrowsError(try ModelUseOffloadBridge.managedReferenceImages(#"{"images":[1]}"#))
        XCTAssertEqual(try ModelUseOffloadBridge.managedReferenceImages("[]").count, 0)
        XCTAssertEqual(try ModelUseOffloadBridge.managedReferenceImages("{}").count, 0)
    }

    func testManagedReferenceOrder() throws {
        func uri(_ byte: UInt8) -> String { "data:image/png;base64," + Data([byte]).base64EncodedString() }
        let json = #"{"image":"\#(uri(1))","images":["\#(uri(2))","\#(uri(3))"],"extra_body":{"image":"\#(uri(4))"}}"#
        let images = try ModelUseOffloadBridge.managedReferenceImages(json)
        XCTAssertEqual(images.map(\.data), [Data([1]), Data([2]), Data([3]), Data([4])])
    }

    // MARK: §14.3 data URLs

    func testDataURLs() throws {
        let png = try ModelUseInput.image("data:image/png;base64,iVBORw0KGgo=", files: nil)
        XCTAssertEqual(png.mimeType, "image/png")
        XCTAssertEqual(png.data, Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        XCTAssertEqual(message { try ModelUseInput.image("data:image/png;base64,iVBO Rw0KGgo=", files: nil) },
                       "data: URL base64 payload failed to decode")
        let empty = try ModelUseInput.image("data:;base64,AAAA", files: nil)
        XCTAssertEqual(empty.mimeType, "")
        XCTAssertEqual(empty.data, Data([0, 0, 0]))
        XCTAssertEqual(message { try ModelUseInput.image("/var/senko/workspace/a.png", files: nil) },
                       "Use a data: URL or a local guest image path")
    }

    // MARK: §14.4 guest images

    func testGuestImageMIMETypesAndPaths() throws {
        let files = FakeModelUseFiles()
        defer { files.remove() }
        files.put("/var/senko/workspace/a.JPG", Data([1]))
        files.put("/var/senko/workspace/a.tiff", Data([2]))
        files.put("/var/senko/workspace/a b.png", Data([3]))
        XCTAssertEqual(try ModelUseInput.image("/var/senko/workspace/a.JPG", files: files).mimeType, "image/jpeg")
        XCTAssertEqual(try ModelUseInput.image("/var/senko/workspace/a.tiff", files: files).mimeType, "image/png")
        let spaced = try ModelUseInput.image("senko://workspace/a%20b.png", files: files)
        XCTAssertEqual(spaced.data, Data([3]))
        XCTAssertEqual(try ModelUseInput.image("file:///var/senko/workspace/a%20b.png", files: files).data, Data([3]))
        XCTAssertEqual(message { try ModelUseInput.image("/var/senko/workspace/missing.png", files: files) },
                       "Image file is unavailable at '/var/senko/workspace/missing.png'")
        XCTAssertEqual(message { try ModelUseInput.image("relative.png", files: files) },
                       "Use a data: URL or a local guest image path")
    }

    // MARK: §14.5 message parser

    func testMessageParser() throws {
        let joined = try ModelUseInput.parse(#"{"messages":[{"role":"system","content":"s"},{"role":"user","content":[{"type":"text","text":"a"},{"type":"text","text":"b"}]}]}"#, files: nil)
        XCTAssertEqual(joined.messages.count, 1)
        XCTAssertEqual(joined.messages.first?.content, "a\nb")
        XCTAssertEqual(joined.messages.first?.role, .user)
        XCTAssertEqual(joined.systemTexts, ["s"])
        // With --system set, that system message is dropped with a warning.
        XCTAssertEqual(ModelUseSystemPrompt(flagOrDefault: "S", isDefault: false, inputTexts: joined.systemTexts).warning,
                       ModelUseInput.systemFromFlagWarning)

        let prompt = try ModelUseInput.parse(#"{"prompt":"draw"}"#, files: nil)
        XCTAssertEqual(prompt.messages.map(\.content), ["draw"])
        XCTAssertTrue(message { try ModelUseInput.parse(#"{"prompt":""}"#, files: nil) }?.contains("messages") == true)
        XCTAssertEqual(message { try ModelUseInput.parse(#"{"messages":[]}"#, files: nil) },
                       "No valid user/assistant messages found in input")
        XCTAssertEqual(message { try ModelUseInput.parse("[1]", files: nil) },
                       "Input must be a JSON object with a 'messages' array")
        XCTAssertEqual(message { try ModelUseInput.parse(#"{"messages":[{"role":"assistant","content":null}]}"#, files: nil) },
                       "No valid user/assistant messages found in input")
        XCTAssertEqual(message { try ModelUseInput.parse(#"{"messages":["hi"]}"#, files: nil) }, ModelUseInput.missingMessages)
        let roles = try ModelUseInput.parse(#"{"messages":[{"role":"tool","content":"t"},{"role":7,"content":"x"},{"role":"assistant","content":"ok"}]}"#, files: nil)
        XCTAssertEqual(roles.messages.map(\.role), [.assistant])
    }

    // MARK: §14.6 audio

    func testAudioParts() throws {
        func audio(_ block: String) throws -> LLMMessage.AudioAttachment? {
            try ModelUseInput.parse(#"{"messages":[{"role":"user","content":[{"type":"input_audio","input_audio":\#(block)}]}]}"#,
                                    files: nil).messages.first?.audios.first
        }
        XCTAssertEqual(message { try audio(#"{"data":""}"#) as Any }, ModelUseInput.malformedAudio)
        XCTAssertEqual(message { try audio(#"{"data":"abc"}"#) as Any }, "input_audio.data is not valid base64.")
        XCTAssertEqual(try audio(#"{"data":"AAAA","format":"MP3"}"#)?.format, "mp3")
        XCTAssertEqual(try audio(#"{"data":"AAAA"}"#)?.format, "wav")
        XCTAssertEqual(try audio(#"{"data":"AA\nAA"}"#)?.base64Data, "AA\nAA")
    }

    // MARK: §14.7 modality filter

    func testModalityFilterTerms() {
        XCTAssertEqual(ModelUseCatalog.requiredModalities("image"), [.imageInput])
        XCTAssertEqual(ModelUseCatalog.requiredModalities("tts"), [.audioOutput])
        XCTAssertEqual(ModelUseCatalog.requiredModalities("text"), [.textInput, .textOutput])
        XCTAssertEqual(ModelUseCatalog.requiredModalities("foo"), [])
        XCTAssertEqual(ModelUseCatalog.requiredModalities(" Image_Output , pdf "), [.imageOutput, .pdfInput])
        XCTAssertEqual(ModelUseCatalog.requiredModalities("image_output,multimodal"),
                       ModelModality.fullMultimodalInput.union(.imageOutput))
    }

    // MARK: §14.8 resolution

    func testResolution() throws {
        let all = Fixtures.resolutionCandidates
        func resolve(_ name: String, provider: String? = nil) throws -> ModelUseCandidate {
            try ModelUseCatalog.resolve(name, provider: provider, candidates: all, lookup: { _ in nil })
        }
        XCTAssertEqual(try resolve("GPT-4O").entry.id, all[0].entry.id)
        XCTAssertEqual(try resolve("gpt-4").entry.id, all[0].entry.id)
        XCTAssertEqual(try resolve("4o mini").entry.id, all[1].entry.id)
        XCTAssertEqual(try resolve("openai/gpt-4o-mini").entry.id, all[1].entry.id)
        XCTAssertEqual(try resolve("deepseek-ai/DeepSeek-V4").entry.id, all[2].entry.id)
        XCTAssertEqual(try resolve("deepseek/deepseek-ai/deepseek-v4").entry.id, all[2].entry.id)
        XCTAssertEqual(message { try resolve("gpt-4o", provider: "other") },
                       "No provider matches --provider 'other'. Use 'senko-model-use list' to see provider labels.")
        XCTAssertEqual(message { try resolve("nope") },
                       "Model 'nope' not found. Use 'senko-model-use list' to see available models.")
        XCTAssertEqual(try resolve("gpt-4o", provider: "OPENAI-1").entry.id, all[0].entry.id)
        // An opaque entry id resolves through the store.
        let viaStore = try ModelUseCatalog.resolve(all[2].entry.id, provider: nil, candidates: [all[2]],
                                                   lookup: { $0 == all[2].entry.id ? all[2] : nil })
        XCTAssertEqual(viaStore.entry.id, all[2].entry.id)
    }

    // MARK: §14.9 / §14.10 listing

    func testModelObjectForImageOnlyAndTextModels() {
        let openAI = Fixtures.instance("openai-1", label: "OpenAI", mode: .auto, resolved: .imagesGenerations)
        let image = ModelUseModelInfo(Fixtures.candidate("gpt-image-1", name: "GPT Image 1", on: openAI,
                                                         modalities: [.textInput, .imageInput, .imageOutput])).json
        XCTAssertEqual(image["modalities"] as? [String], ["text_input", "image_input", "image_output"])
        XCTAssertNotNil(image["note"])
        XCTAssertEqual(image["image_endpoint_mode"] as? String, "auto")
        XCTAssertEqual(image["image_endpoint_resolved"] as? String, "images_generations")
        XCTAssertEqual(image["instance_label"] as? String, "OpenAI")
        XCTAssertEqual(image["provider_type"] as? String, "OpenAI")
        XCTAssertEqual(image["entry_id"] as? String, "openai-1/gpt-image-1")

        let text = ModelUseModelInfo(Fixtures.candidate("gpt-4o", name: "GPT-4o", on: openAI)).json
        for key in ["note", "image_endpoint_mode", "image_endpoint_resolved"] { XCTAssertNil(text[key], key) }
        let orphan = ModelUseModelInfo(Fixtures.candidate("x", name: "X", on: nil)).json
        XCTAssertEqual(orphan["instance_label"] as? String, "unknown")
        XCTAssertEqual(orphan["provider_type"] as? String, "unknown")
    }

    func testEmptyListEnvelope() {
        let data = ModelUseCatalogResult(models: [], query: nil).json
        XCTAssertEqual(Set(data.keys), ["count", "hint", "models"])
        XCTAssertEqual(data["count"] as? Int, 0)
        XCTAssertEqual((data["models"] as? [Any])?.count, 0)
        let found = ModelUseCatalogResult(models: [ModelUseModelInfo(Fixtures.resolutionCandidates[0])], query: "Gpt").json
        XCTAssertEqual(Set(found.keys), ["count", "models", "query", "usage"])
        XCTAssertEqual(found["query"] as? String, "Gpt")
    }

    func testSearchMatchesIdNameOrProvider() {
        let pool = ModelUseCatalog.enabledCandidates(Fixtures.resolutionCandidates)
        XCTAssertEqual(ModelUseCatalog.search(pool, query: "").count, 3)
        XCTAssertEqual(ModelUseCatalog.search(pool, query: "MINI").map(\.model.id), ["gpt-4o-mini"])
        XCTAssertEqual(ModelUseCatalog.search(pool, query: "deepseek").map(\.model.id), ["deepseek-ai/DeepSeek-V4"])
    }

    // MARK: §14.11 / §14.12 image endpoint

    func testMissingEndpointHeuristic() {
        XCTAssertTrue(ModelUseRun.looksLikeMissingEndpoint("HTTP 404"))
        XCTAssertTrue(ModelUseRun.looksLikeMissingEndpoint("Method Not Allowed"))
        XCTAssertTrue(ModelUseRun.looksLikeMissingEndpoint("Unsupported Route"))
        XCTAssertFalse(ModelUseRun.looksLikeMissingEndpoint("401 unauthorized"))
        XCTAssertFalse(ModelUseRun.looksLikeMissingEndpoint("invalid api key"))
    }

    func testEffectiveEndpointMode() {
        let pure: ModelModality = [.textInput, .imageInput, .imageOutput]
        let chatty: ModelModality = [.textInput, .textOutput, .imageOutput]
        let chatInstance = Fixtures.instance("i", label: "I", mode: .chatCompletions)
        let resolvedChat = Fixtures.instance("i", label: "I", mode: .auto, resolved: .chatCompletions)
        XCTAssertEqual(ModelUseRun.endpointMode(override: .chatCompletions, modalities: pure, isOAuth: false, instance: nil), .chatCompletions)
        XCTAssertEqual(ModelUseRun.endpointMode(override: nil, modalities: pure, isOAuth: false, instance: chatInstance), .imagesGenerations)
        XCTAssertEqual(ModelUseRun.endpointMode(override: nil, modalities: chatty, isOAuth: false, instance: resolvedChat), .chatCompletions)
        XCTAssertEqual(ModelUseRun.endpointMode(override: nil, modalities: chatty, isOAuth: false, instance: nil), .auto)
        XCTAssertEqual(ModelUseRun.endpointMode(override: nil, modalities: pure, isOAuth: true, instance: chatInstance), .chatCompletions)
    }

    // MARK: §14.13 Codex top-level model

    func testCodexTopLevelModel() {
        func model(_ id: String) -> LLMModel { LLMModel(id: id, displayName: id, provider: "OpenAI") }
        let mixed = ["gpt-5", "gpt-5.3-codex", "gpt-5.5", "o3"].map(model) + [LLMModel.gptImage2]
        XCTAssertEqual(ModelUseRun.codexTopLevelModel(input: [:], instanceModels: mixed), "gpt-5.5")
        XCTAssertEqual(ModelUseRun.codexTopLevelModel(input: [:], instanceModels: ["gpt-4.1-mini", "gpt-4o"].map(model)), "gpt-4.1-mini")
        XCTAssertEqual(ModelUseRun.codexTopLevelModel(input: ["chat_model": "gpt-x"], instanceModels: mixed), "gpt-x")
        XCTAssertEqual(ModelUseRun.codexTopLevelModel(input: ["generation_config": ["model": "m"]], instanceModels: mixed), "m")
        XCTAssertEqual(ModelUseRun.codexTopLevelModel(input: [:], instanceModels: [model("o3"), LLMModel.gptImage2]), "gpt-5.5")
        XCTAssertEqual(ModelUseRun.codexTopLevelModel(input: [:], instanceModels: ["gpt-5.5-pro", "gpt-5.5"].map(model)), "gpt-5.5-pro")
    }

    // MARK: §14.14 media names

    func testMediaNames() {
        XCTAssertEqual(ModelUseMedia.generatedName(sessionID: "ab-cd-ef12-3456", modelID: "openai/gpt-image-1",
                                                   timestamp: 1_730_000_000, index: 1, mimeType: "image/png"),
                       "model-use-abcdef12-openai_gpt-image-1-1730000000-1.png")
        XCTAssertEqual(ModelUseMedia.generatedName(sessionID: nil, modelID: "openai/gpt-image-1",
                                                   timestamp: 1_730_000_000, index: 1, mimeType: "image/png"),
                       "model-use-openai_gpt-image-1-1730000000-1.png")
        XCTAssertTrue(ModelUseMedia.generatedName(sessionID: nil, modelID: "m", timestamp: 1, index: 0,
                                                  mimeType: "audio/L16;rate=16000").hasSuffix(".wav"))
        XCTAssertTrue(ModelUseMedia.generatedName(sessionID: nil, modelID: "m", timestamp: 1, index: 0,
                                                  mimeType: "application/x-foo").hasSuffix(".bin"))
    }

    // MARK: §14.15 / §14.16 conversion

    func testWAVWrapper() {
        let wav = ModelUseMedia.wavWrapped(Data([1, 2, 3, 4]), mime: "audio/L16;codec=pcm;rate=16000")
        XCTAssertEqual(Array(wav), [0x52, 0x49, 0x46, 0x46, 0x28, 0x00, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45,
                                    0x66, 0x6D, 0x74, 0x20, 0x10, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00,
                                    0x80, 0x3E, 0x00, 0x00, 0x00, 0x7D, 0x00, 0x00, 0x02, 0x00, 0x10, 0x00,
                                    0x64, 0x61, 0x74, 0x61, 0x04, 0x00, 0x00, 0x00, 0x01, 0x02, 0x03, 0x04])
        let defaultRate = ModelUseMedia.wavWrapped(Data([1, 2]), mime: "audio/pcm")
        XCTAssertEqual(Array(defaultRate[24..<28]), [0xC0, 0x5D, 0x00, 0x00])
        let converted = ModelUseMedia.convert(Data([1, 2]), from: "audio/L16", to: "wav")
        XCTAssertTrue(converted.converted)
        XCTAssertEqual(converted.data.count, 46)
    }

    func testImageConversion() {
        let png = Fixtures.pngData()
        let jpeg = ModelUseMedia.convert(png, from: "image/png", to: "jpg")
        XCTAssertTrue(jpeg.converted)
        XCTAssertEqual(Array(jpeg.data.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(ModelUseMedia.convert(png, from: "image/png", to: "png").data, png)
        XCTAssertEqual(ModelUseMedia.convert(png, from: "image/png", to: "bin").data, png)
        XCTAssertEqual(ModelUseMedia.convert(Data([9]), from: "image/png", to: "jpg").data, Data([9]), "undecodable bytes stay")
    }

    // MARK: §14.17 – §14.19 output files

    func testTextFileData() throws {
        let json = try ModelUseMedia.textFileData("hi", ext: "json", date: Fixtures.date())
        XCTAssertEqual(String(decoding: json, as: UTF8.self),
                       "{\n  \"content\" : \"hi\",\n  \"timestamp\" : \"2026-11-04T10:00:00Z\",\n  \"type\" : \"text\"\n}")
        XCTAssertEqual(String(decoding: try ModelUseMedia.textFileData("a/b", ext: "md", date: Fixtures.date()), as: UTF8.self), "a/b")
    }

    func testStructuredJSON() throws {
        let file = ModelUseMediaFile(type: "image", mimeType: "image/png", path: "/var/senko/attachments/x.png", size: 3)
        let data = try ModelUseMedia.structuredFileData(ext: "json", modelID: "m", text: "", mediaFiles: [file],
                                                        usage: nil, date: Fixtures.date())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["media_files", "model_id", "timestamp"])
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#"\/var\/senko\/attachments\/x.png"#))
    }

    func testStructuredYAML() throws {
        let usage = LLMUsage(inputTokens: 3, outputTokens: 5, cacheCreationInputTokens: nil, cacheReadInputTokens: nil)
        let data = try ModelUseMedia.structuredFileData(ext: "yaml", modelID: "m", text: "say \"hi\"\nnext",
                                                        mediaFiles: [], usage: usage, date: Fixtures.date())
        XCTAssertEqual(String(decoding: data, as: UTF8.self), """
            content: "say \\"hi\\"\\nnext"
            model_id: "m"
            timestamp: "2026-11-04T10:00:00Z"
            usage:
              input_tokens: 3
              output_tokens: 5

            """)
    }

    // MARK: §14.20 / §14.21 passthrough

    func testPassthroughResult() throws {
        let long = Data(String(repeating: "a", count: 70_000).utf8)
        let cut = ModelUseRun.passthroughResult(status: 200, contentType: "text/plain", data: long, url: "https://x/y?k=1",
                                                bodyMode: "merge", modelID: "m", outputRequested: false,
                                                outputFile: nil, outputError: nil, warnings: [])
        let text = try XCTUnwrap(cut["response_text"] as? String)
        XCTAssertEqual(text.count, 65_536 + "…[truncated]".count)
        XCTAssertTrue(text.hasSuffix("…[truncated]"))
        XCTAssertEqual(cut["truncated"] as? Bool, true)
        XCTAssertEqual(cut["bytes"] as? Int, 70_000)
        XCTAssertEqual(cut["endpoint_url"] as? String, "https://x/y?k=1")
        XCTAssertNil(cut["error_hint"])
        XCTAssertNil(cut["warnings"])

        let binary = ModelUseRun.passthroughResult(status: 404, contentType: nil, data: Data([0xFF, 0xFE]), url: "u",
                                                   bodyMode: "replace", modelID: "m", outputRequested: false,
                                                   outputFile: nil, outputError: nil, warnings: ["w", "w"])
        XCTAssertTrue((binary["hint"] as? String)?.contains("2 bytes") == true)
        XCTAssertNil(binary["response_text"])
        XCTAssertNotNil(binary["error_hint"])
        XCTAssertTrue(binary["content_type"] is NSNull)
        XCTAssertEqual(binary["warnings"] as? [String], ["w", "w"])
        XCTAssertEqual(binary["passthrough"] as? Bool, true)
        XCTAssertNil(binary["applied_extras"])

        let written = ModelUseRun.passthroughResult(status: 200, contentType: nil, data: Data("ok".utf8), url: "u",
                                                    bodyMode: "merge", modelID: "m", outputRequested: true,
                                                    outputFile: "/var/senko/workspace/o.bin", outputError: nil, warnings: [])
        XCTAssertEqual(written["output_file"] as? String, "/var/senko/workspace/o.bin")
        XCTAssertNil(written["response_text"])

        let none = ModelUseRun.passthroughBody(bodyMode: "replace", body: [:], parsed: nil,
                                               system: ModelUseSystemPrompt(flagOrDefault: "S", isDefault: false, inputTexts: []),
                                               modelID: "m", maxTokens: 1)
        XCTAssertNil(none.body)
        XCTAssertEqual(none.warnings, [ModelUseRun.emptyReplaceWarning])
    }

    func testMergeBaseline() {
        let body = ModelUseRun.mergeBaseline(modelID: "m", messages: [LLMMessage(role: .user, content: "q")],
                                             systemPrompt: "S", maxTokens: 100, overlay: ["model": "evil", "seed": 1])
        XCTAssertEqual(Fixtures.sortedJSON(body),
                       #"{"max_tokens":100,"messages":[{"content":"S","role":"system"},{"content":"q","role":"user"}],"model":"m","seed":1,"stream":false}"#)
        XCTAssertEqual(Fixtures.sortedJSON(ModelUseRun.mergeBaseline(modelID: "m", messages: nil, systemPrompt: "S",
                                                                     maxTokens: 1, overlay: [:])), #"{"model":"m"}"#)
    }

    // MARK: §14.22 feedback

    func testFeedback() {
        var result: [String: Any] = [:]
        ModelUseFeedback(warnings: ["a", "b", "a"]).apply(to: &result)
        XCTAssertEqual(result["warnings"] as? [String], ["a", "b"])
        XCTAssertNil(result["applied_extras"])

        var empty: [String: Any] = [:]
        ModelUseFeedback().apply(to: &empty)
        XCTAssertTrue(empty.isEmpty)

        var feedback = ModelUseFeedback()
        feedback.recordExtraBody(["b", "a"])
        var extras: [String: Any] = [:]
        feedback.apply(to: &extras)
        XCTAssertEqual((extras["applied_extras"] as? [String: Any])?["extra_body_keys"] as? [String], ["a", "b"])
    }

    // MARK: §14.24 managed MCP

    @MainActor
    func testManagedMCPErrorEnvelopes() async throws {
        let message = #"{"jsonrpc":"2.0","id":7,"method":"tools/list"}"#
        var stub = ModelUseManagedMCP.Dependencies.live
        stub.prepareBackend = {}
        stub.baseURL = { URL(string: "https://api.example.test") }
        stub.usesSenko = { _ in false }
        stub.send = { _ in XCTFail("must not send"); throw URLError(.badURL) }
        stub.report = { _, _ in }

        let notSenko = await ModelUseManagedMCP.relay(message, sessionID: "s", isCancelled: { false }, dependencies: stub).object
        XCTAssertEqual(notSenko["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(notSenko["id"] as? Int, 7)
        let error = try XCTUnwrap(notSenko["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? Int, -32000)
        XCTAssertEqual(error["message"] as? String, SenkoAccountError.unavailable.localizedDescription)

        var unavailable = stub
        unavailable.prepareBackend = { throw SenkoAccountError.unavailable }
        let early = await ModelUseManagedMCP.relay(message, sessionID: "s", isCancelled: { false }, dependencies: unavailable).object
        XCTAssertTrue(early["id"] is NSNull)
        XCTAssertEqual((early["error"] as? [String: Any])?["code"] as? Int, -32000)

        let broken = await ModelUseManagedMCP.relay("{", sessionID: "s", isCancelled: { false }, dependencies: stub).object
        XCTAssertTrue(broken["id"] is NSNull)
        XCTAssertEqual((broken["error"] as? [String: Any])?["message"] as? String, ModelUseManagedMCP.fallbackMessage)

        let batch = await ModelUseManagedMCP.relay("[]", sessionID: "s", isCancelled: { false }, dependencies: stub).object
        XCTAssertTrue(batch["id"] is NSNull)
        XCTAssertEqual((batch["error"] as? [String: Any])?["message"] as? String,
                       SenkoAccountError.invalidResponse.localizedDescription)
    }

    @MainActor
    func testManagedMCPWarnsWhenAToolCallReplyIsLost() async throws {
        var stub = ModelUseManagedMCP.Dependencies.live
        stub.prepareBackend = {}
        stub.baseURL = { URL(string: "https://api.example.test") }
        stub.usesSenko = { _ in true }
        stub.accessToken = { "token" }
        stub.report = { _, _ in }
        let call = #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"run"}}"#

        stub.send = { _ in throw URLError(.timedOut) }
        let lost = await ModelUseManagedMCP.relay(call, sessionID: "s", isCancelled: { false }, dependencies: stub).object
        XCTAssertEqual(lost["id"] as? Int, 3)
        let result = try XCTUnwrap(lost["result"] as? [String: Any])
        XCTAssertEqual(result["isError"] as? Bool, true)
        XCTAssertEqual((result["content"] as? [[String: Any]])?.first?["text"] as? String, ModelUseManagedMCP.replyLostMessage)

        // A call that never left the device is an ordinary failure.
        for unsent in [URLError.Code.notConnectedToInternet, .secureConnectionFailed] {
            stub.send = { _ in throw URLError(unsent) }
            let reply = await ModelUseManagedMCP.relay(call, sessionID: "s", isCancelled: { false }, dependencies: stub).object
            XCTAssertNotNil(reply["error"])
        }
        // So is a lookup, which cannot start a paid run.
        stub.send = { _ in throw URLError(.timedOut) }
        let status = #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"run_status"}}"#
        let checked = await ModelUseManagedMCP.relay(status, sessionID: "s", isCancelled: { false }, dependencies: stub).object
        XCTAssertNotNil(checked["error"])
        XCTAssertNil(ModelUseManagedMCP.lostReply(to: status))
        XCTAssertNil(ModelUseManagedMCP.lostReply(to: #"{"method":"tools/call","params":{"name":["run"]}}"#))
        XCTAssertEqual(ModelUseManagedMCP.lostReply(to: call)?["id"] as? Int, 3)
    }

    @MainActor
    func testManagedMCPForwardsToTheBackend() async throws {
        var sent: URLRequest?
        var reported: Int?
        var stub = ModelUseManagedMCP.Dependencies.live
        stub.prepareBackend = {}
        stub.baseURL = { URL(string: "https://api.example.test") }
        stub.usesSenko = { $0 == "s" }
        stub.accessToken = { "token" }
        stub.send = { request in
            sent = request
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8), response)
        }
        stub.report = { status, _ in reported = status }
        let json = #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#
        let reply = await ModelUseManagedMCP.relay(json, sessionID: "s", isCancelled: { false }, dependencies: stub).object
        XCTAssertNotNil(reply["result"])
        XCTAssertEqual(reported, 200)
        let request = try XCTUnwrap(sent)
        XCTAssertEqual(request.url?.absoluteString, "https://api.example.test/v1/mcp")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.timeoutInterval, 130)
        XCTAssertEqual(request.httpBody, Data(json.utf8))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let key = try XCTUnwrap(request.value(forHTTPHeaderField: "Idempotency-Key"))
        XCTAssertEqual(key, key.uppercased())
        XCTAssertNotNil(UUID(uuidString: key))

        stub.send = { request in
            (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!)
        }
        let failed = await ModelUseManagedMCP.relay(json, sessionID: "s", isCancelled: { false }, dependencies: stub).object
        XCTAssertEqual((failed["error"] as? [String: Any])?["message"] as? String, SenkoAccountError.http(502).localizedDescription)
        XCTAssertEqual(failed["id"] as? Int, 1)
    }

    // MARK: §14.25 error suffix

    func testImageModelErrorsCarryTheParameterHint() {
        let openAI = Fixtures.instance("openai-1", label: "OpenAI")
        let image = Fixtures.candidate("gpt-image-1", name: "GPT Image 1", on: openAI,
                                       modalities: [.textInput, .imageInput, .imageOutput])
        let failure = ModelUseRun.failureMessage(LLMError.providerError(message: "bad size"), candidate: image)
        XCTAssertTrue(failure.hasPrefix("Provider error: bad size\n\n"))
        XCTAssertTrue(failure.contains("generation_config"))
        let text = Fixtures.candidate("gpt-4o", name: "GPT-4o", on: openAI)
        XCTAssertEqual(ModelUseRun.failureMessage(LLMError.providerError(message: "x"), candidate: text), "Provider error: x")
        XCTAssertEqual(ModelUseRun.failureMessage(LLMError.providerError(message: "x"), candidate: nil), "Provider error: x")
        let managed = Fixtures.candidate("senko-image", name: "Senko Images", on: nil, instanceID: SenkoManaged.instanceID,
                                         modalities: [.textInput, .imageInput, .imageOutput])
        XCTAssertEqual(ModelUseRun.imageParameterHint(for: managed), SenkoManagedMedia.imageParameterHint)
        let anthropic = Fixtures.candidate("img", name: "Img", on: Fixtures.instance("a", label: "A", type: .anthropic),
                                           modalities: [.imageOutput])
        XCTAssertNil(ModelUseRun.imageParameterHint(for: anthropic))
        XCTAssertEqual(ModelUseRun.failureMessage(CancellationError(), candidate: nil), "The model request was cancelled.")
    }
}
