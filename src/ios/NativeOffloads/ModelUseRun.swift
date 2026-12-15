import Foundation

/// Arguments of one `senko-model-use run`.
struct ModelUseRunRequest: Sendable {
    let idOrName: String
    let providerFilter: String?
    let inputJSON: String
    /// The `--system`/`--system-file` text, or the tool's default prompt.
    let systemPrompt: String?
    /// True when `systemPrompt` is the tool's default (no flag was given).
    let systemPromptIsDefault: Bool
    let maxTokens: Int
    /// Negative when `--temperature` was not given.
    let temperature: Double
    let outputHostPath: String?
    /// The guest's stdout for `--stream`, otherwise -1.
    let streamFd: Int32
}

/// A finished run's result object, handed across the completion.
struct ModelUseResultBox: @unchecked Sendable {
    let object: [String: Any]
}

enum ModelUseRunOutcome: Sendable {
    case success(ModelUseResultBox)
    case failure(String)
}

/// A provider built for this run only and used by its task alone.
struct ModelUseProviderBox: @unchecked Sendable {
    let provider: any LLMProvider
}

/// The system prompt a run sends.
struct ModelUseSystemPrompt: Equatable {
    let text: String?
    /// The tool's default prompt was sent (echoed as `injected_system_prompt`).
    let injected: Bool
    let warning: String?

    /// Input `system` messages become the prompt when no flag set one;
    /// otherwise they are dropped with a warning.
    init(flagOrDefault: String?, isDefault: Bool, inputTexts: [String]) {
        let fromInput = inputTexts.isEmpty ? nil : inputTexts.joined(separator: "\n\n")
        if isDefault, let fromInput {
            text = fromInput; injected = false; warning = nil
        } else {
            text = flagOrDefault
            injected = isDefault
            warning = !isDefault && fromInput != nil ? ModelUseInput.systemFromFlagWarning : nil
        }
    }
}

/// Warnings and applied extras reported with a standard result.
struct ModelUseFeedback {
    var warnings: [String] = []
    var extraBodyKeys: [String]?
    var extraHeadersKeys: [String]?
    var customEndpoint: String?

    mutating func recordExtraBody(_ keys: some Sequence<String>) { extraBodyKeys = keys.sorted() }
    mutating func recordExtraHeaders(_ keys: some Sequence<String>) { extraHeadersKeys = keys.sorted() }

    func apply(to result: inout [String: Any]) {
        var unique: [String] = []
        for warning in warnings where !unique.contains(warning) { unique.append(warning) }
        if !unique.isEmpty { result["warnings"] = unique }
        var extras: [String: Any] = [:]
        if let extraBodyKeys { extras["extra_body_keys"] = extraBodyKeys }
        if let extraHeadersKeys { extras["extra_headers_keys"] = extraHeadersKeys }
        if let customEndpoint { extras["custom_endpoint"] = customEndpoint }
        if !extras.isEmpty { result["applied_extras"] = extras }
    }
}

/// One `run`: resolve the model, build the provider, then take the
/// passthrough, image or chat route.
struct ModelUseRun {
    let request: ModelUseRunRequest
    let context: ModelUseContext
    private var logger: AppLogger { ModelUseOffloadBridge.logger }

    func execute() async -> ModelUseRunOutcome {
        var resolved: ModelUseCandidate?
        do {
            let object = try await run(resolved: &resolved)
            return .success(ModelUseResultBox(object: object))
        } catch {
            let message = Self.failureMessage(error, candidate: resolved)
            logger.error("run failed for '\(request.idOrName)': \(message.prefix(300))")
            return .failure(message)
        }
    }

    /// The error text, plus the image parameter hint when the named model
    /// generates images.
    static func failureMessage(_ error: Error, candidate: ModelUseCandidate?) -> String {
        var message = error is CancellationError ? "The model request was cancelled." : error.localizedDescription
        if let candidate, let hint = imageParameterHint(for: candidate) { message += "\n\n" + hint }
        return message
    }

    private func checkCancelled() throws {
        if Task.isCancelled || context.files?.isCancelled == true { throw CancellationError() }
    }

    private func systemPrompt(texts: [String]) -> ModelUseSystemPrompt {
        ModelUseSystemPrompt(flagOrDefault: request.systemPrompt, isDefault: request.systemPromptIsDefault, inputTexts: texts)
    }

    private func run(resolved: inout ModelUseCandidate?) async throws -> [String: Any] {
        try checkCancelled()
        let request = request, sessionID = context.sessionID
        let candidate = try await MainActor.run {
            if Task.isCancelled { throw CancellationError() }
            let store = ProviderConfigStore.shared
            return try ModelUseCatalog.resolve(
                request.idOrName, provider: request.providerFilter,
                candidates: ModelUseOffloadBridge.catalogSnapshot(sessionID: sessionID),
                lookup: { id in
                    store.entry(for: id).map { ModelUseCandidate(entry: $0, instance: store.instance(for: $0.providerInstanceId)) }
                })
        }
        resolved = candidate
        let provider = try await Self.makeProvider(candidate.entry).provider
        let writer = ModelUseFileWriter(context: context, modelID: candidate.model.id, outputHostPath: request.outputHostPath,
                                        runTimestamp: Int(Date().timeIntervalSince1970), now: Date())
        return try await route(provider, candidate: candidate, writer: writer)
    }

    /// Everything after the model and provider are known: passthrough, image
    /// routes or chat. Each route reports `injected_system_prompt` only when
    /// its request carried the default prompt.
    func route(_ provider: any LLMProvider, candidate: ModelUseCandidate,
               writer: ModelUseFileWriter) async throws -> [String: Any] {
        let options = try ModelUseOptions(request.inputJSON)
        if options.passthrough.active {
            return try await passthrough(provider, options: options, candidate: candidate, writer: writer)
        }

        let input = try ModelUseInput.parse(request.inputJSON, files: context.files)
        let system = systemPrompt(texts: input.systemTexts)
        var feedback = ModelUseFeedback(warnings: options.passthrough.warnings)
        applyStandardExtras(provider, options: options, feedback: &feedback)
        feedback.warnings += input.warnings
        if let warning = system.warning { feedback.warnings.append(warning) }
        if let config = options.generationConfig, let gemini = provider as? GeminiProvider {
            gemini.extraGenerationConfig = config
        }
        try validateModalities(candidate, provider: provider, messages: input.messages, ext: writer.outputExtension)

        var imageEndpoint: String?
        if candidate.modalities.contains(.imageOutput), let openAI = provider as? OpenAIProvider {
            if let result = try await imageRoute(openAI, candidate: candidate, input: input, options: options,
                                                 feedback: &feedback, writer: writer) {
                return result
            }
            imageEndpoint = ImageEndpointMode.chatCompletions.rawValue
        }

        let temperature = request.temperature >= 0 ? request.temperature : nil
        let streams = Self.shouldStream(streamFd: request.streamFd, modalities: candidate.modalities,
                                        outputExtension: writer.outputExtension)
        logger.info("[ModelUseRoute] chat model=\(candidate.model.id) streaming=\(streams) messages=\(input.messages.count)")
        var result: [String: Any]
        if streams {
            result = try await streamChat(provider, model: candidate.model, messages: input.messages, system: system.text,
                                          temperature: temperature, feedback: feedback, writer: writer)
        } else {
            let model = candidate.model, request = request
            let response = try await ModelUseOffloadBridge.withTransientRetry(label: "run/send \(model.id)") {
                try await provider.sendMessage(messages: input.messages, systemPrompt: system.text,
                                               maxTokens: request.maxTokens, temperature: temperature)
            }
            result = try responseResult(response, model: model, writer: writer, feedback: feedback,
                                        imageEndpoint: imageEndpoint, chatPath: true)
        }
        Self.echoDefaultPrompt(&result, system: system, sent: true)
        return result
    }

    /// Adds `injected_system_prompt` when the tool's default prompt went out
    /// with the request.
    static func echoDefaultPrompt(_ result: inout [String: Any], system: ModelUseSystemPrompt, sent: Bool) {
        guard sent, system.injected, let text = system.text, !text.isEmpty else { return }
        result["injected_system_prompt"] = text
    }

    /// Whether a passthrough body still starts with the system prompt the
    /// merge baseline added (a body `messages` key replaces it).
    static func passthroughSentSystemPrompt(_ body: [String: Any]?, system: ModelUseSystemPrompt) -> Bool {
        guard let first = (body?["messages"] as? [[String: Any]])?.first, let text = system.text else { return false }
        return first["role"] as? String == "system" && first["content"] as? String == text
    }

    /// `--stream` applies only to text answers; media models and a media
    /// `--output` take the non-streaming path.
    static func shouldStream(streamFd: Int32, modalities: ModelModality, outputExtension: String) -> Bool {
        streamFd >= 0 && modalities.isDisjoint(with: [.imageOutput, .audioOutput, .videoOutput])
            && !ModelUseMedia.isMedia(outputExtension)
    }

    @MainActor
    private static func makeProvider(_ entry: ModelEntry) async throws -> ModelUseProviderBox {
        ModelUseProviderBox(provider: try await LLMProviderFactory.makeProvider(for: entry))
    }

    // MARK: Extras and checks

    func applyStandardExtras(_ provider: any LLMProvider, options: ModelUseOptions, feedback: inout ModelUseFeedback) {
        if let openAI = provider as? OpenAIProvider {
            let chat = options.chat
            feedback.warnings += chat.warnings
            let custom = options.customEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines)
            if openAI.isCodexBackend {
                // The ChatGPT backend has a fixed URL and body; only headers go out.
                if !chat.body.isEmpty || custom?.hasPrefix("/") == true { feedback.warnings.append(Self.codexExtrasWarning) }
                if !chat.headers.isEmpty {
                    openAI.extraHeaders.merge(chat.headers) { _, new in new }
                    feedback.recordExtraHeaders(chat.headers.keys)
                }
                return
            }
            if !chat.body.isEmpty {
                openAI.chatExtraBody = chat.body
                feedback.recordExtraBody(chat.body.keys)
            }
            if !chat.headers.isEmpty {
                openAI.extraHeaders.merge(chat.headers) { _, new in new }
                feedback.recordExtraHeaders(chat.headers.keys)
            }
            if let custom, custom.hasPrefix("/") {
                openAI.absoluteEndpointOverride = custom
                feedback.customEndpoint = custom
                logger.info("[ModelUseRoute] custom endpoint \(Self.withoutQuery(custom))")
            }
            return
        }
        guard let object = Self.inputObject(request.inputJSON) else { return }
        let name = Self.typeName(provider)
        if object.keys.contains("extra_body") {
            var warning = "extra_body only applies to OpenAI-compatible providers and was ignored for \(name)."
            if provider is GeminiProvider {
                warning += " Put Gemini settings in the top-level snake_case generation_config; it is merged into the request's generationConfig."
            }
            feedback.warnings.append(warning)
        }
        if object.keys.contains("extra_headers") {
            feedback.warnings.append("extra_headers only applies to OpenAI-compatible providers and was ignored for \(name).")
        }
    }

    private func validateModalities(_ candidate: ModelUseCandidate, provider: any LLMProvider,
                                    messages: [LLMMessage], ext: String) throws {
        let supported = candidate.modalities
        func require(_ modality: ModelModality, _ name: String) throws {
            guard !supported.contains(modality) else { return }
            throw ModelUseError.unsupportedModality(model: candidate.model.displayName, required: name,
                                                    supported: ModelUseCatalog.names(supported))
        }
        if messages.contains(where: { !$0.images.isEmpty }) { try require(.imageInput, "image_input") }
        if messages.contains(where: { !$0.audios.isEmpty }) {
            try require(.audioInput, "audio_input")
            if !(provider is OpenAIProvider) {
                throw ModelUseError.invalidInput("input_audio only works with OpenAI-compatible providers for now; "
                    + "provider type \(Self.typeName(provider)) would drop the audio.")
            }
        }
        if ModelUseMedia.imageExtensions.contains(ext) { try require(.imageOutput, "image_output") }
        if ModelUseMedia.audioExtensions.contains(ext) { try require(.audioOutput, "audio_output") }
        if ModelUseMedia.videoExtensions.contains(ext) { try require(.videoOutput, "video_output") }
    }

    // MARK: Chat

    private func streamChat(_ provider: any LLMProvider, model: LLMModel, messages: [LLMMessage], system: String?,
                            temperature: Double?, feedback: ModelUseFeedback,
                            writer: ModelUseFileWriter) async throws -> [String: Any] {
        let stream = ModelUseStreamWriter(fd: request.streamFd)
        let maxTokens = request.maxTokens
        try await ModelUseOffloadBridge.withTransientRetry(label: "run/stream \(model.id)",
                                                           canRetry: { !stream.emitted }) {
            stream.text = ""
            let chunks = try await provider.streamMessage(messages: messages, systemPrompt: system,
                                                          maxTokens: maxTokens, temperature: temperature)
            for try await chunk in chunks {
                switch chunk {
                case .text(let text):
                    // The tool may have stopped waiting; its stdout is no longer ours.
                    try checkCancelled()
                    stream.text += text
                    stream.emitted = true
                    stream.write(text)
                case .finished:
                    try checkCancelled()
                    stream.write("\n")
                default:
                    break
                }
            }
        }
        try checkCancelled()
        if request.outputHostPath != nil { try writer.writeText(stream.text) }
        var result: [String: Any] = [
            "model_id": model.id, "model_name": model.displayName,
            "output_text": stream.text, "streamed": true, "output_file": writer.outputFileValue,
        ]
        feedback.apply(to: &result)
        return result
    }

    /// Saves media and output files for a non-streamed response and builds
    /// the result object.
    func responseResult(_ response: LLMResponse, model: LLMModel, writer: ModelUseFileWriter,
                                feedback: ModelUseFeedback, imageEndpoint: String?, chatPath: Bool) throws -> [String: Any] {
        try checkCancelled()
        let media = try writer.saveMedia(response.mediaAttachments, firstToOutput: true)
        let ext = writer.outputExtension
        if ModelUseMedia.structuredExtensions.contains(ext) {
            try writer.writeStructured(text: response.text, mediaFiles: media, usage: response.usage)
        } else if !response.text.isEmpty, !ModelUseMedia.isMedia(ext) || (chatPath && media.isEmpty) {
            try writer.writeText(response.text)
        }
        var result: [String: Any] = [
            "model_id": model.id, "model_name": model.displayName, "output_text": response.text,
            "stop_reason": response.stopReason ?? "end_turn", "streamed": false, "output_file": writer.outputFileValue,
        ]
        if !media.isEmpty { result["media_files"] = media.map(\.json) }
        if let usage = response.usage {
            result["usage"] = ["input_tokens": usage.inputTokens, "output_tokens": usage.outputTokens]
        }
        if let imageEndpoint { result["image_endpoint"] = imageEndpoint }
        feedback.apply(to: &result)
        return result
    }

    // MARK: Images

    /// Runs the image routes. Returns nil when the call should continue on
    /// the chat path.
    private func imageRoute(_ openAI: OpenAIProvider, candidate: ModelUseCandidate, input: ModelUseInput,
                            options: ModelUseOptions, feedback: inout ModelUseFeedback,
                            writer: ModelUseFileWriter) async throws -> [String: Any]? {
        let config = options.imageConfig
        let model = candidate.model, instanceID = candidate.entry.providerInstanceId
        let instance = candidate.instance
        let prompt = config.prompt.flatMap { $0.isEmpty ? nil : $0 }
            ?? input.messages.last(where: { $0.role == .user })?.content ?? ""
        var images = input.messages.flatMap(\.images)
        if instanceID == SenkoManaged.instanceID {
            images += try ModelUseInput.managedReferenceImages(request.inputJSON, files: context.files)
        }
        let image = options.image
        openAI.imageExtraBody = image.body
        openAI.imagePathOverride = image.path
        openAI.extraHeaders.merge(image.headers) { _, new in new }
        feedback.warnings += image.warnings

        if model.id == LLMModel.gptImage2.id, openAI.isOAuth, openAI.customBaseURL == nil, !openAI.forceResponsesAPI {
            let siblings = await MainActor.run { ProviderConfigStore.shared.entries(for: instanceID).map(\.model) }
            let topLevel = Self.codexTopLevelModel(input: Self.inputObject(request.inputJSON) ?? [:], instanceModels: siblings)
            logger.info("[ModelUseRoute] codex image model=\(model.id) top=\(topLevel) images=\(images.count); size, quality and n are not used by this backend")
            try checkCancelled()
            let response = try await openAI.generateImageViaCodexResponses(prompt: prompt, inputImages: images,
                                                                          topLevelModel: topLevel, size: config.size,
                                                                          quality: config.quality)
            return try responseResult(response, model: model, writer: writer, feedback: feedback,
                                      imageEndpoint: nil, chatPath: false)
        }

        let mode = Self.endpointMode(override: config.endpointOverride.flatMap(ImageEndpointMode.init(rawValue:)),
                                     modalities: candidate.modalities, isOAuth: openAI.isOAuth, instance: instance)
        logger.info("[ModelUseRoute] image model=\(model.id) mode=\(mode.rawValue) override=\(config.endpointOverride ?? "none") images=\(images.count) instance=\(instance != nil)")
        func generate() async throws -> LLMResponse {
            try checkCancelled()
            if images.isEmpty {
                return try await openAI.generateImage(prompt: prompt, n: config.n, size: config.size, quality: config.quality)
            }
            return try await openAI.editImage(prompt: prompt, images: images, n: config.n, size: config.size, quality: config.quality)
        }
        let generations = ImageEndpointMode.imagesGenerations.rawValue
        // A multipart edit carries no JSON extras; report only what was sent.
        var imageFeedback = feedback
        if !images.isEmpty, !image.body.isEmpty || image.path != nil {
            imageFeedback.warnings.append(Self.editExtrasWarning)
            imageFeedback.extraBodyKeys = nil
        }
        switch mode {
        case .imagesGenerations:
            return try responseResult(try await generate(), model: model, writer: writer, feedback: imageFeedback,
                                      imageEndpoint: generations, chatPath: false)
        case .auto where instance != nil:
            let probed = try await Self.probeImagesEndpoint(generate: generate, checkCancelled: checkCancelled) { endpoint in
                logger.info("[ModelUseRoute] auto probe for \(model.id) resolved \(endpoint.rawValue)")
                try await persistResolvedEndpoint(endpoint, instanceID: instanceID)
            }
            guard let response = probed else { return nil }
            return try responseResult(response, model: model, writer: writer, feedback: imageFeedback,
                                      imageEndpoint: generations, chatPath: false)
        default:
            return nil
        }
    }

    /// Tries images/generations once. Success remembers that endpoint; an
    /// error that looks like a missing endpoint remembers chat completions and
    /// returns nil; any other error is thrown. Nothing is remembered after a
    /// cancellation.
    static func probeImagesEndpoint(generate: () async throws -> LLMResponse, checkCancelled: () throws -> Void,
                                    persist: (ImageEndpointMode) async throws -> Void) async throws -> LLMResponse? {
        let response: LLMResponse
        do {
            response = try await generate()
        } catch {
            guard let text = endpointErrorText(error), looksLikeMissingEndpoint(text) else { throw error }
            try checkCancelled()
            try await persist(.chatCompletions)
            return nil
        }
        try checkCancelled()
        try await persist(.imagesGenerations)
        return response
    }

    /// Saves the probed endpoint on the main actor. Cancellation is checked
    /// again once the hop runs, so a run cancelled while it was queued
    /// changes nothing.
    func persistResolvedEndpoint(_ endpoint: ImageEndpointMode, instanceID: String,
                                 save: @escaping @MainActor @Sendable (String, ImageEndpointMode) -> Void = { id, value in
                                     ProviderConfigStore.shared.setImageEndpointResolved(instanceId: id, endpoint: value)
                                 }) async throws {
        let files = context.files
        try await MainActor.run {
            if Task.isCancelled || files?.isCancelled == true { throw CancellationError() }
            save(instanceID, endpoint)
        }
    }

    /// Which image endpoint a call uses: the `--endpoint` override, then
    /// images/generations for a pure generator, then the instance setting.
    static func endpointMode(override: ImageEndpointMode?, modalities: ModelModality, isOAuth: Bool,
                             instance: ProviderInstance?) -> ImageEndpointMode {
        if let override { return override }
        if modalities.contains(.imageOutput), !modalities.contains(.textOutput), !isOAuth { return .imagesGenerations }
        guard let instance else { return .auto }
        if instance.imageEndpointMode == .auto, let resolved = instance.imageEndpointResolved { return resolved }
        return instance.imageEndpointMode
    }

    static func endpointErrorText(_ error: Error) -> String? {
        switch error as? LLMError {
        case .providerError(let message): message
        case .invalidAPIKey(let detail): detail
        default: nil
        }
    }

    static func looksLikeMissingEndpoint(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["404", "not found", "no such endpoint", "unknown endpoint", "invalid url", "method not allowed",
                "unsupported route", "405"].contains { lower.contains($0) }
    }

    /// The chat model that drives a Codex image call: `chat_model`, then
    /// `generation_config.model`, then the newest `gpt-` text model on the
    /// instance, then `gpt-5.5`.
    static func codexTopLevelModel(input: [String: Any], instanceModels: [LLMModel]) -> String {
        if let explicit = input["chat_model"] as? String, !explicit.isEmpty { return explicit }
        if let model = (input["generation_config"] as? [String: Any])?["model"] as? String, !model.isEmpty { return model }
        var best: (id: String, version: [Int])?
        for model in instanceModels where model.id.hasPrefix("gpt-")
            && !model.capabilities.supportedModalities.contains(.imageOutput) {
            let version = versionNumbers(model.id)
            // Strictly newer wins, so the first of equal versions stays.
            if let current = best, !current.version.lexicographicallyPrecedes(version) { continue }
            best = (model.id, version)
        }
        return best?.id ?? "gpt-5.5"
    }

    /// `gpt-5.3-codex` → [5, 3].
    static func versionNumbers(_ id: String) -> [Int] {
        guard let start = id.firstIndex(where: \.isNumber) else { return [] }
        let run = id[start...].prefix { $0.isNumber || $0 == "." }
        return run.split(separator: ".").compactMap { Int($0) }
    }

    static func imageParameterHint(for candidate: ModelUseCandidate) -> String? {
        guard candidate.modalities.contains(.imageOutput) else { return nil }
        if candidate.entry.providerInstanceId == SenkoManaged.instanceID { return SenkoManagedMedia.imageParameterHint }
        switch candidate.instance?.providerType {
        case .gemini, .antigravity: return geminiImageHint(candidate.model.displayName)
        case .openAI, .openAIResponses, .openRouter, .xAI, .kimiCode: return openAIImageHint(candidate.model.displayName)
        default: return nil
        }
    }

    static func geminiImageHint(_ name: String) -> String {
        """
        \(name) is a Gemini image model. Put image settings in generation_config:
          aspect_ratio       "1:1", "16:9", "9:16", "4:3" or "3:4"
          image_size         "512px", "1K", "2K" or "4K"
          number_of_images   1 to 4
          person_generation  "DONT_ALLOW" or "ALLOW_ADULT"
        Example: {"messages":[{"role":"user","content":"a lighthouse at dusk"}],"generation_config":{"aspect_ratio":"16:9","image_size":"2K"}}
        """
    }

    static func openAIImageHint(_ name: String) -> String {
        """
        \(name) is an OpenAI-compatible image model. Put image settings in generation_config:
          n        number of images
          size     for example "1024x1024", "1792x1024" or "1024x1792"
          quality  "standard" or "hd"
        Example: {"messages":[{"role":"user","content":"a lighthouse at dusk"}],"generation_config":{"size":"1024x1024","quality":"hd","n":1}}
        Other fields pass straight through: unknown top-level keys and extra_body go into the images request body, \
        extra_headers are added to the request headers, endpoint_path replaces /images/generations, and model is \
        always set to this model. Setting response_format skips the b64_json request.
        Image-to-image on Seedream: {"prompt":"make it watercolor","image":"data:image/png;base64,<...>","size":"2K","watermark":false}
        Explicit envelope: {"messages":[{"role":"user","content":"a lighthouse"}],"extra_body":{"seed":7},"endpoint_path":"/api/v3/images/generations"}
        """
    }

    // MARK: Passthrough

    private func passthrough(_ provider: any LLMProvider, options: ModelUseOptions, candidate: ModelUseCandidate,
                             writer: ModelUseFileWriter) async throws -> [String: Any] {
        guard let openAI = provider as? OpenAIProvider else {
            throw ModelUseError.invalidInput("Passthrough mode is not supported for provider type \(Self.typeName(provider)) yet; "
                + "only OpenAI-compatible providers support it. Use the standard OpenAI input format instead.")
        }
        let settings = options.passthrough
        let parsed = settings.bodyMode == "replace" ? nil : try? ModelUseInput.parse(request.inputJSON, files: context.files)
        let (body, extraWarnings) = Self.passthroughBody(
            bodyMode: settings.bodyMode, body: settings.body, parsed: parsed,
            system: systemPrompt(texts: parsed?.systemTexts ?? []), modelID: candidate.model.id, maxTokens: request.maxTokens)
        let warnings = settings.warnings + extraWarnings
        let system = systemPrompt(texts: parsed?.systemTexts ?? [])
        let sentDefault = Self.passthroughSentSystemPrompt(body, system: system)
        logger.info("[ModelUseRoute] passthrough model=\(candidate.model.id) mode=\(settings.bodyMode) method=\(settings.method) "
            + "body_keys=\(settings.body.keys.sorted()) header_keys=\(settings.headers.keys.sorted())")
        try checkCancelled()
        let raw = try await openAI.rawPassthroughRequest(endpoint: settings.endpoint, method: settings.method,
                                                         headers: settings.headers, bodyObject: body)
        try checkCancelled()
        logger.info("[ModelUseRoute] passthrough status=\(raw.status) bytes=\(raw.data.count) url=\(Self.withoutQuery(raw.url))")
        var outputFile: String?, outputError: String?
        if let output = request.outputHostPath {
            let guest = writer.guestPath(output)
            do {
                try? FileManager.default.createDirectory(atPath: (output as NSString).deletingLastPathComponent,
                                                         withIntermediateDirectories: true)
                try writer.authorize(output)
                // Atomic: a symlink planted at the destination is replaced, not followed.
                try raw.data.write(to: URL(fileURLWithPath: output), options: [.atomic])
                outputFile = guest
            } catch {
                outputError = "could not write --output at \(guest): \(error.localizedDescription)"
            }
        }
        var result = Self.passthroughResult(status: raw.status, contentType: raw.contentType, data: raw.data, url: raw.url,
                                            bodyMode: settings.bodyMode, modelID: candidate.model.id,
                                            outputRequested: request.outputHostPath != nil, outputFile: outputFile,
                                            outputError: outputError, warnings: warnings)
        Self.echoDefaultPrompt(&result, system: system, sent: sentDefault)
        return result
    }

    static let codexExtrasWarning = "extra_body, unknown top-level keys and custom endpoints are not used by the "
        + "ChatGPT sign-in backend and were ignored."
    static let editExtrasWarning = "Image edits are sent as a file upload: extra_body, unknown top-level keys and "
        + "endpoint_path were not included."
    static let emptyReplaceWarning = "passthrough body_mode \"replace\" had an empty body, so the request was sent "
        + "with no body. Put request fields inside passthrough.body."
    static let textOnlyBaselineWarning = "passthrough merge baseline carries message text only; images/audio were not included."
    static let inlineLimit = 65_536

    /// The body a passthrough call sends, and the warnings it adds. `replace`
    /// sends the body as given (none when empty); `merge` layers it over the
    /// converted messages.
    static func passthroughBody(bodyMode: String, body: [String: Any], parsed: ModelUseInput?,
                                system: ModelUseSystemPrompt, modelID: String,
                                maxTokens: Int) -> (body: [String: Any]?, warnings: [String]) {
        if bodyMode == "replace" {
            return body.isEmpty ? (nil, [emptyReplaceWarning]) : (body, [])
        }
        var warnings: [String] = []
        if parsed != nil, let warning = system.warning { warnings.append(warning) }
        if let messages = parsed?.messages, messages.contains(where: { !$0.images.isEmpty || !$0.audios.isEmpty }) {
            warnings.append(textOnlyBaselineWarning)
        }
        return (mergeBaseline(modelID: modelID, messages: parsed?.messages, systemPrompt: system.text,
                              maxTokens: maxTokens, overlay: body), warnings)
    }

    /// `{"model": …, "messages": …, "max_tokens": …, "stream": false}` under
    /// the passthrough body, with `model` locked.
    static func mergeBaseline(modelID: String, messages: [LLMMessage]?, systemPrompt: String?, maxTokens: Int,
                              overlay: [String: Any]) -> [String: Any] {
        var body: [String: Any] = ["model": modelID]
        if let messages, !messages.isEmpty {
            var wire: [[String: Any]] = []
            if let systemPrompt, !systemPrompt.isEmpty { wire.append(["role": "system", "content": systemPrompt]) }
            wire += messages.map { ["role": $0.role.rawValue, "content": $0.content] }
            body["messages"] = wire
            body["max_tokens"] = maxTokens
            body["stream"] = false
        }
        body.merge(overlay) { _, new in new }
        body["model"] = modelID
        return body
    }

    static func passthroughResult(status: Int, contentType: String?, data: Data, url: String, bodyMode: String,
                                  modelID: String, outputRequested: Bool, outputFile: String?, outputError: String?,
                                  warnings: [String]) -> [String: Any] {
        var result: [String: Any] = [
            "passthrough": true, "http_status": status, "content_type": contentType ?? NSNull(), "bytes": data.count,
            "endpoint_url": url, "body_mode": bodyMode, "model_id": modelID,
        ]
        if let outputFile { result["output_file"] = outputFile }
        if let outputError { result["output_error"] = outputError }
        if outputFile == nil {
            if let text = String(data: data, encoding: .utf8) {
                if text.count > inlineLimit {
                    result["response_text"] = String(text.prefix(inlineLimit)) + "…[truncated]"
                    result["truncated"] = true
                } else {
                    result["response_text"] = text
                }
            } else if !outputRequested {
                result["hint"] = "The response is binary (\(data.count) bytes) and no --output was given; re-run with --output <path>."
            }
        }
        if !(200..<300).contains(status) {
            result["error_hint"] = "The provider returned HTTP \(status); the raw body is unmodified."
        }
        if !warnings.isEmpty { result["warnings"] = warnings }
        return result
    }

    // MARK: Small helpers

    static func inputObject(_ json: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    }

    static func typeName(_ provider: any LLMProvider) -> String { String(describing: type(of: provider)) }

    static func withoutQuery(_ url: String) -> String {
        String(url.prefix { $0 != "?" && $0 != "#" })
    }
}

/// Text collected from a stream and written to the guest's stdout as it arrives.
final class ModelUseStreamWriter {
    let fd: Int32
    var text = ""
    var emitted = false
    private var broken = false

    init(fd: Int32) { self.fd = fd }

    /// Writes every byte, retrying on EINTR. Any other failure stops further
    /// writes; the text is still collected.
    func write(_ chunk: String) {
        guard fd >= 0, !broken else { return }
        let bytes = Array(chunk.utf8)
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes { buffer in
                Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), bytes.count - offset)
            }
            if count > 0 { offset += count }
            else if count < 0 && errno == EINTR { continue }
            else { broken = true; return }
        }
    }
}
