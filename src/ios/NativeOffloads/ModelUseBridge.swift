import Foundation

/// Host side of `senko-model-use`: lists the models the agent loop may call,
/// runs one model call, and relays managed MCP messages. `ModelUseTool` parses
/// the command line and prints; everything here returns typed values or plain
/// JSON objects for the tool to render.
enum ModelUseOffloadBridge {
    static let logger = AppLogger(category: "ModelUseOffload")

    // MARK: - list / search

    @MainActor
    static func listModels(provider: String?, modalityFilter: String?, showAll: Bool) -> ModelUseCatalogResult {
        _ = showAll  // The tool only ever offers agent-loop models.
        let pool = ModelUseCatalog.enabledCandidates(catalogSnapshot(sessionID: callerSessionID()))
        let models = ModelUseCatalog.filter(pool, provider: provider, modalities: modalityFilter)
        return ModelUseCatalogResult(models: models.map(ModelUseModelInfo.init), query: nil)
    }

    @MainActor
    static func searchModels(query: String, modalityFilter: String?, showAll: Bool,
                             provider: String? = nil) -> ModelUseCatalogResult {
        _ = showAll
        let pool = ModelUseCatalog.enabledCandidates(catalogSnapshot(sessionID: callerSessionID()))
        let matched = ModelUseCatalog.search(pool, query: query)
        let models = ModelUseCatalog.filter(matched, provider: provider, modalities: modalityFilter)
        return ModelUseCatalogResult(models: models.map(ModelUseModelInfo.init), query: query)
    }

    // MARK: - run / managed MCP

    /// Starts one model call and returns at once. `completion` runs exactly
    /// once, on any thread, with the result object or an error message. Cancel
    /// the returned handle when the caller stops waiting.
    @discardableResult
    static func runModel(idOrName: String, providerFilter: String?, inputJSON: String, systemPrompt: String?,
                         maxTokens: Int, temperature: Double, outputHostPath: String?, streamFd: Int32,
                         systemPromptIsDefault: Bool = false,
                         completion: @escaping @Sendable ([String: Any]?, String?) -> Void) -> ModelUseRunHandle {
        let invocation = RustNativeInvocation.current
        let request = ModelUseRunRequest(
            idOrName: idOrName, providerFilter: providerFilter, inputJSON: inputJSON,
            systemPrompt: systemPrompt, systemPromptIsDefault: systemPromptIsDefault,
            maxTokens: maxTokens, temperature: temperature, outputHostPath: outputHostPath, streamFd: streamFd)
        let context = ModelUseContext(files: invocation, sessionID: callerSessionID(invocation))
        let task = Task {
            await RustNativeInvocation.$taskContext.withValue(invocation) {
                let outcome = await ModelUseRun(request: request, context: context).execute()
                switch outcome {
                case .success(let box): completion(box.object, nil)
                case .failure(let message): completion(nil, message)
                }
            }
        }
        return ModelUseRunHandle(task: task)
    }

    /// Relays one JSON-RPC message to Senko's managed MCP endpoint. Always
    /// completes exactly once, with the backend reply or a JSON-RPC error.
    static func managedMCP(_ json: String, completion: @escaping @Sendable ([String: Any]) -> Void) {
        let invocation = RustNativeInvocation.current
        let sessionID = callerSessionID(invocation)
        Task { @MainActor in
            await RustNativeInvocation.$taskContext.withValue(invocation) {
                let reply = await ModelUseManagedMCP.relay(json, sessionID: sessionID,
                                                          isCancelled: { invocation?.isCancelled ?? false },
                                                          dependencies: .live)
                completion(reply.object)
            }
        }
    }

    // MARK: - Shared helpers

    /// Retries `operation` on `LLMError.transientError` with exponential
    /// backoff. Any other error, a vetoed retry or an exhausted budget rethrows
    /// the error unchanged. Cancellation (task or invocation) before or after a
    /// sleep throws `CancellationError`.
    static func withTransientRetry<T>(
        label: String,
        maxRetries: Int = 5,
        initialDelaySeconds: Double = 2,
        canRetry: @escaping () -> Bool = { true },
        sleeper: (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) },
        operation: () async throws -> T
    ) async rethrows -> T {
        var retries = 0
        while true {
            do {
                return try await operation()
            } catch {
                guard case LLMError.transientError(let message) = error,
                      retries < maxRetries, canRetry() else { throw error }
                retries += 1
                let seconds = initialDelaySeconds * pow(2, Double(retries - 1))
                logger.warning("[ModelUseRetry] \(label) retry \(retries)/\(maxRetries) in \(String(format: "%.0f", seconds))s: \(message.prefix(200))")
                if retryCancelled { throw CancellationError() }
                let nanoseconds = seconds * 1_000_000_000
                await sleeper(nanoseconds.isFinite && nanoseconds > 0 ? UInt64(min(nanoseconds, 1e18)) : 0)
                if retryCancelled { throw CancellationError() }
            }
        }
    }

    private static var retryCancelled: Bool {
        Task.isCancelled || (RustNativeInvocation.current?.isCancelled ?? false)
    }

    /// Reference images for a Senko-managed edit: `image` then `images`, at the
    /// top level and then inside `extra_body`.
    static func managedReferenceImages(_ json: String) throws -> [LLMMessage.ImageAttachment] {
        try ModelUseInput.managedReferenceImages(json, files: RustNativeInvocation.current)
    }

    /// The invocation's session, or the mounted session outside one (tests).
    static func callerSessionID(_ invocation: RustNativeInvocation? = RustNativeInvocation.current) -> String? {
        invocation != nil ? invocation?.sessionID : ExecutionCoordinator.mountedSessionIdSnapshot
    }

    @MainActor
    static func catalogSnapshot(sessionID: String?) -> [ModelUseCandidate] {
        let store = ProviderConfigStore.shared
        return store.agentLoopEntries(sessionId: sessionID).map {
            ModelUseCandidate(entry: $0, instance: store.instance(for: $0.providerInstanceId))
        }
    }
}

/// Cancels a running `runModel` call.
struct ModelUseRunHandle: Sendable {
    let task: Task<Void, Never>
    func cancel() { task.cancel() }
}

/// What a bridge call can reach: file access through the invocation, and the
/// caller's session. Tests pass a fake file mapping.
struct ModelUseContext: Sendable {
    let files: (any ModelUseFileAccess)?
    let sessionID: String?
}

/// The invocation's guest-to-host file mapping.
protocol ModelUseFileAccess: AnyObject, Sendable {
    var isCancelled: Bool { get }
    func hostPath(_ guest: String, writing: Bool) -> String?
    func guestPath(_ host: String) -> String?
}

extension RustNativeInvocation: ModelUseFileAccess {}

// MARK: - Errors

enum ModelUseError: LocalizedError, Equatable {
    case notFound(String)
    case invalidInput(String)
    case unsupportedModality(model: String, required: String, supported: [String])

    static let noModelsHint = "No models are available yet. Add models to the agent loop in Settings › Model Groups."

    static func modelNotFound(_ name: String) -> Self {
        .notFound("Model '\(name)' not found. Use 'senko-model-use list' to see available models.")
    }
    static func noModels(_ name: String) -> Self {
        .notFound("Model '\(name)' not found. \(noModelsHint)")
    }
    static func providerMiss(_ provider: String) -> Self {
        .notFound("No provider matches --provider '\(provider)'. Use 'senko-model-use list' to see provider labels.")
    }

    var errorDescription: String? {
        switch self {
        case .notFound(let message), .invalidInput(let message): message
        case .unsupportedModality(let model, let required, let supported):
            "Model '\(model)' does not support \(required). Supported modalities: \(supported.joined(separator: ", ")). "
                + "Use 'senko-model-use list' to find a model with the required capability."
        }
    }
}

// MARK: - Catalog

/// One agent-loop entry with its provider instance (nil when missing).
struct ModelUseCandidate: Sendable {
    let entry: ModelEntry
    let instance: ProviderInstance?
    var model: LLMModel { entry.model }
    var modalities: ModelModality { entry.model.capabilities.supportedModalities }
    var isEnabled: Bool { instance?.isEnabled == true }
}

enum ModelUseCatalog {
    /// Modality names in the order every listing uses.
    static let modalityNames: [(ModelModality, String)] = [
        (.textInput, "text_input"), (.textOutput, "text_output"), (.imageInput, "image_input"),
        (.pdfInput, "pdf_input"), (.audioInput, "audio_input"), (.videoInput, "video_input"),
        (.imageOutput, "image_output"), (.audioOutput, "audio_output"), (.videoOutput, "video_output"),
    ]

    static func names(_ modalities: ModelModality) -> [String] {
        modalityNames.filter { modalities.contains($0.0) }.map(\.1)
    }

    static func enabledCandidates(_ candidates: [ModelUseCandidate]) -> [ModelUseCandidate] {
        candidates.filter(\.isEnabled)
    }

    /// The modalities a `--modality` value requires; empty means no filter.
    static func requiredModalities(_ filter: String) -> ModelModality {
        var required: ModelModality = []
        for raw in filter.lowercased().split(separator: ",", omittingEmptySubsequences: false) {
            switch raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) {
            case "text": required.formUnion([.textInput, .textOutput])
            case "text_input": required.insert(.textInput)
            case "text_output": required.insert(.textOutput)
            case "image", "image_input", "vision": required.insert(.imageInput)
            case "image_output", "image_gen": required.insert(.imageOutput)
            case "pdf", "pdf_input": required.insert(.pdfInput)
            case "audio", "audio_input": required.insert(.audioInput)
            case "audio_output", "audio_gen", "tts": required.insert(.audioOutput)
            case "video", "video_input": required.insert(.videoInput)
            case "video_output", "video_gen": required.insert(.videoOutput)
            case "multimodal": required.formUnion(.fullMultimodalInput)
            default: break
            }
        }
        return required
    }

    static func search(_ pool: [ModelUseCandidate], query: String) -> [ModelUseCandidate] {
        let needle = query.lowercased()
        guard !needle.isEmpty else { return pool }
        return pool.filter {
            $0.model.id.lowercased().contains(needle) || $0.model.displayName.lowercased().contains(needle)
                || $0.model.provider.lowercased().contains(needle)
        }
    }

    /// Applies `--provider` (instance label or id, model provider, provider
    /// type name; case-insensitive) and `--modality`.
    static func filter(_ pool: [ModelUseCandidate], provider: String?, modalities: String?) -> [ModelUseCandidate] {
        var result = pool
        if let provider, !provider.isEmpty {
            let wanted = provider.lowercased()
            result = result.filter { candidate in
                var names = [candidate.model.provider]
                if let instance = candidate.instance {
                    names += [instance.label, instance.id, instance.providerType.displayName]
                }
                return names.contains { $0.lowercased() == wanted }
            }
        }
        if let modalities, !modalities.isEmpty {
            let required = requiredModalities(modalities)
            if !required.isEmpty { result = result.filter { $0.modalities.isSuperset(of: required) } }
        }
        return result
    }

    // MARK: Resolution

    /// Finds the entry `--model` names. `lookup` resolves an opaque entry id
    /// through the store (last rule).
    static func resolve(_ idOrName: String, provider: String?, candidates all: [ModelUseCandidate],
                        lookup: (String) -> ModelUseCandidate?) throws -> ModelUseCandidate {
        var candidates = enabledCandidates(all)
        if let provider, !provider.isEmpty {
            let wanted = provider.lowercased()
            candidates = candidates.filter {
                $0.instance?.label.lowercased() == wanted || $0.instance?.id.lowercased() == wanted
            }
            if candidates.isEmpty { throw ModelUseError.providerMiss(provider) }
        }
        let query = idOrName.lowercased()
        if let slash = query.firstIndex(of: "/") {
            let label = query[..<slash], model = query[query.index(after: slash)...]
            if !label.isEmpty, !model.isEmpty, let hit = candidates.first(where: {
                $0.instance?.label.lowercased() == String(label) && $0.model.id.lowercased() == String(model)
            }) { return hit }
        }
        let rules: [(ModelUseCandidate) -> Bool] = [
            { $0.model.id.lowercased() == query },
            { $0.model.displayName.lowercased() == query },
            { $0.model.id.lowercased().hasPrefix(query) },
            { $0.model.displayName.lowercased().contains(query) },
        ]
        for rule in rules {
            if let hit = candidates.first(where: rule) { return hit }
        }
        if candidates.contains(where: { $0.entry.id == idOrName }),
           let resolved = lookup(idOrName), resolved.isEnabled {
            return resolved
        }
        throw candidates.isEmpty ? ModelUseError.noModels(idOrName) : ModelUseError.modelNotFound(idOrName)
    }
}

/// One row of `list` / `search`.
struct ModelUseModelInfo: Sendable, Equatable {
    let entryID: String
    let modelID: String
    let displayName: String
    let provider: String
    let instanceLabel: String
    let providerType: String
    let modalities: [String]
    let contextWindow: Int
    let imageOnly: Bool
    let imageEndpointMode: String?
    let imageEndpointResolved: String?

    init(_ candidate: ModelUseCandidate) {
        let model = candidate.model, modalities = candidate.modalities
        entryID = candidate.entry.id
        modelID = model.id
        displayName = model.displayName
        provider = model.provider
        instanceLabel = candidate.instance?.label ?? "unknown"
        providerType = candidate.instance?.providerType.displayName ?? "unknown"
        self.modalities = ModelUseCatalog.names(modalities)
        contextWindow = model.contextWindowTokens
        let makesImages = modalities.contains(.imageOutput)
        imageOnly = makesImages && !modalities.contains(.textOutput)
        if makesImages, let instance = candidate.instance, instance.supportsImageEndpointSetting {
            imageEndpointMode = instance.imageEndpointMode.rawValue
            imageEndpointResolved = instance.imageEndpointResolved?.rawValue
        } else {
            imageEndpointMode = nil
            imageEndpointResolved = nil
        }
    }

    static let imageOnlyNote = "This model only creates or edits images. It cannot look at an image and describe or read it; "
        + "an input image is only used as the reference for an edit."

    var json: [String: Any] {
        var object: [String: Any] = [
            "entry_id": entryID, "model_id": modelID, "display_name": displayName, "provider": provider,
            "instance_label": instanceLabel, "provider_type": providerType, "modalities": modalities,
            "context_window": contextWindow,
        ]
        if imageOnly { object["note"] = Self.imageOnlyNote }
        if let imageEndpointMode {
            object["image_endpoint_mode"] = imageEndpointMode
            if let imageEndpointResolved { object["image_endpoint_resolved"] = imageEndpointResolved }
        }
        return object
    }
}

/// The `data` object of `list` and `search`.
struct ModelUseCatalogResult: Sendable {
    let models: [ModelUseModelInfo]
    let query: String?

    static let usage = """
        Call a model with `senko-model-use run --model <model_id>`. When the same model_id is \
        configured under more than one provider, pick one with `--model <instance_label>/<model_id>` \
        (for example `--model OpenAI/gpt-4o`) or with `--model <model_id> --provider <instance_label>` \
        (for example `--model gpt-4o --provider OpenAI`). The opaque entry_id works as --model too. \
        Choose by the modalities each model lists: text generation, image generation, image-to-image \
        and image editing, audio (TTS and STT), and embeddings. Each call takes `messages`, optional \
        `generation_config` (size, quality, n, aspect_ratio, image_size) and optional `image_endpoint`. \
        OpenAI-compatible image models also pass extra request fields through `extra_body`, \
        `extra_headers`, `endpoint_path`, and any top-level key the tool does not know. Read the target \
        model's `hint` (shown when a call fails) for the parameters it accepts.
        """

    var json: [String: Any] {
        var object: [String: Any] = ["models": models.map(\.json), "count": models.count]
        if let query { object["query"] = query }
        if models.isEmpty { object["hint"] = ModelUseError.noModelsHint } else { object["usage"] = Self.usage }
        return object
    }
}
