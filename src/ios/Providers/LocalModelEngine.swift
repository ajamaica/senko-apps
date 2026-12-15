import Foundation
import MLX
import MLXLLM
import MLXLMCommon

private let logger = AppLogger(category: "LocalModel")

/// One message of a local chat, flattened from Senko's history: a user text,
/// an assistant reply with its tool calls, or one tool result.
struct LocalChatMessage: Sendable, Equatable {
    enum Role: Sendable { case user, assistant, tool }
    let role: Role
    var content: String
    var calls: [ToolCall] = []
    var toolID: String?
    var toolName: String?

    var chatMessage: Chat.Message {
        switch role {
        case .user: .user(content)
        case .assistant: .assistant(content, toolCalls: calls.isEmpty ? nil : calls)
        case .tool: .tool(content, id: toolID, name: toolName)
        }
    }

    /// Tool results stay tool messages, so the model's own template shows them
    /// as results. A fixed "continue" user prompt after them made small models
    /// answer that prompt instead of the user's request.
    static func flatten(_ messages: [AgentMessage]) -> [LocalChatMessage] {
        var out: [LocalChatMessage] = []
        for message in messages {
            var text: [String] = []
            var calls: [ToolCall] = []
            var results: [LocalChatMessage] = []
            for part in message.parts {
                switch part {
                case .text(let value):
                    text.append(message.role == .assistant ? LocalModelRuntime.withoutShownCards(value) : value)
                case .toolUse(let id, let name, let input):
                    guard !message.isInterrupted else { continue }
                    // Senko's mark on its own file_write is not for the model to see or copy.
                    var input = input
                    input[LocalModelRuntime.newAppArgument] = nil
                    calls.append(ToolCall(function: .init(name: name, arguments: sendable(input)), id: id))
                case .toolResult(let id, let name, let content, let isError, _, _, _, _):
                    results.append(LocalChatMessage(role: .tool, content: isError ? "Tool error: \(content)" : LocalModelRuntime.withoutCards(content),
                                                    toolID: id, toolName: name))
                case .imageData:
                    continue
                }
            }
            var joined = text.joined(separator: "\n")
            // A page Senko saved from the reply is in the call; once is enough.
            for call in calls where call.function.name == "file_write" {
                if case .string(let content)? = call.function.arguments["content"], content.count > 200 {
                    joined = joined.replacingOccurrences(of: content, with: "(saved)")
                }
            }
            if message.role == .assistant {
                if !joined.isEmpty || !calls.isEmpty {
                    out.append(LocalChatMessage(role: .assistant, content: joined, calls: calls))
                }
            } else {
                out += results
                if !joined.isEmpty { out.append(LocalChatMessage(role: .user, content: joined)) }
            }
        }
        return out
    }

    private static func sendable(_ input: [String: Any]) -> [String: any Sendable] {
        input.compactMapValues { value -> (any Sendable)? in
            switch value {
            case let value as String: value
            case let value as Bool: value
            case let value as Int: value
            case let value as Double: value
            case is NSNull: nil
            default:
                (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]))
                    .map { String(decoding: $0, as: UTF8.self) }
            }
        }
    }
}

/// Splits a streamed reply into hidden reasoning (`<think>…</think>`) and the
/// answer. Holds back a tail that may still become a tag.
struct LocalThinkSplitter {
    private var raw = ""
    private(set) var thinking = ""
    private(set) var answer = ""

    /// Feeds a chunk; returns the new reasoning and answer text.
    mutating func feed(_ chunk: String, final: Bool = false) -> (thinking: String, answer: String) {
        raw += chunk
        let open = "<think>", close = "</think>"
        let body = raw.drop { $0.isWhitespace || $0.isNewline }
        var nextThinking = "", nextAnswer = ""
        if body.hasPrefix(open) {
            let inner = body.dropFirst(open.count)
            if let end = inner.range(of: close) {
                nextThinking = String(inner[..<end.lowerBound])
                nextAnswer = String(inner[end.upperBound...].drop { $0.isWhitespace || $0.isNewline })
            } else {
                nextThinking = final ? String(inner) : Self.withoutPartial(String(inner), of: close)
            }
        } else if !final, open.hasPrefix(body), body.count < open.count {
            // Might still become "<think>".
        } else {
            nextAnswer = String(body)
        }
        nextThinking = nextThinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : nextThinking
        defer { thinking = nextThinking; answer = nextAnswer }
        return (nextThinking.hasPrefix(thinking) ? String(nextThinking.dropFirst(thinking.count)) : "",
                nextAnswer.hasPrefix(answer) ? String(nextAnswer.dropFirst(answer.count)) : "")
    }

    private static func withoutPartial(_ text: String, of tag: String) -> String {
        for length in stride(from: min(tag.count - 1, text.count), to: 0, by: -1) where text.hasSuffix(tag.prefix(length)) {
            return String(text.dropLast(length))
        }
        return text
    }
}

/// What the model's cache holds: the cache itself and the exact prompt tokens
/// it was filled from. Only the engine's one running request touches it.
private final class LocalPromptCache: @unchecked Sendable {
    var cache: [KVCache]?
    var tokens: [Int] = []
}

/// Runs downloaded MLX models. It keeps the model's cache between requests and
/// reads only what changed: a new chat shares the prompt and tool list with
/// the last one (about 4,000 tokens, 10 seconds on a phone), and a tool round
/// or follow-up shares the whole chat so far. The Foundation Models bridge
/// built a fresh session per request and re-read all of it every time.
actor LocalModelEngine {
    static let shared = LocalModelEngine()

    struct Request: Sendable {
        let spec: LocalModelSpec
        let messages: [LocalChatMessage]
        let instructions: String
        let tools: [AgentToolDefinition]
        let maxTokens: Int
        let thinks: Bool
        /// False for a one-off request (a chat title, a compaction summary):
        /// it runs beside the kept cache and leaves the chat's prompt in it.
        var keepsSession = true
    }

    enum Event: Sendable {
        case thinking(String)
        case text(String)
    }

    struct Reply: Sendable {
        var text = ""
        var calls: [ToolCall] = []
        var rejections: [RejectedToolCall] = []
        var inputTokens = 0
        var cachedTokens = 0
        var outputTokens = 0
        var hitLimit = false

        var wasRejected: Bool { !rejections.isEmpty }
        /// The reply ended in the middle of writing a tool call.
        var ranOutMidCall: Bool { rejections.contains { $0.reason == .incompleteOutput } }
    }

    private struct Started: Sendable {
        let stream: AsyncStream<Generation>
        let task: Task<Void, Never>
        let promptTokens: Int
        let cachedTokens: Int
    }

    private var containers: [String: Task<ModelContainer, Error>] = [:]
    private var kept: (specID: String, cache: LocalPromptCache)?
    private var running: Task<Void, Never>?

    /// Generates one reply. Requests run one at a time: they share the GPU.
    func reply(to request: Request, emit: @escaping @Sendable (Event) -> Void) async throws -> Reply {
        let previous = running
        let (gate, open) = AsyncStream<Void>.makeStream()
        running = Task { await previous?.value; for await _ in gate {} }
        defer { open.finish() }
        await previous?.value
        try Task.checkCancellation()
        return try await generate(request, emit: emit)
    }

    private func generate(_ request: Request, emit: @escaping @Sendable (Event) -> Void) async throws -> Reply {
        let started = Date()
        let container = try await container(for: request.spec)
        let loaded = Date()
        try Task.checkCancellation()

        let promptCache: LocalPromptCache
        if !request.keepsSession {
            promptCache = LocalPromptCache()
        } else if let kept, kept.specID == request.spec.id {
            promptCache = kept.cache
        } else {
            promptCache = LocalPromptCache()
            kept = (request.spec.id, promptCache)
        }
        var messages = request.messages
        if messages.last?.role != .user, messages.last?.role != .tool {
            messages.append(LocalChatMessage(role: .user, content: "Continue."))
        }
        let parameters = GenerateParameters(maxTokens: request.maxTokens, temperature: 0.6)
        let tools = request.tools.isEmpty ? nil : request.tools.map(Self.toolSpec)
        let context: [String: any Sendable]? = request.spec.supportsReasoning ? ["enable_thinking": request.thinks] : nil
        let instructions = request.instructions

        let run = try await container.perform { model -> Started in
            let chat = [Chat.Message.system(instructions)] + messages.map(\.chatMessage)
            let input = try await model.processor.prepare(input: UserInput(chat: chat, tools: tools, additionalContext: context))
            let tokens = input.text.tokens.asArray(Int.self)
            // Keep the part of the cache this prompt starts with, drop the rest.
            var cache = promptCache.cache
            var shared = 0
            if let held = cache, canTrimPromptCache(held), let filled = held.first?.offset {
                shared = Self.sharedPrefix(promptCache.tokens.prefix(filled), tokens)
                shared = min(shared, tokens.count - 1)
                if filled > shared { trimPromptCache(held, numTokens: filled - shared) }
                if held.first?.offset != shared { cache = nil }
            } else {
                cache = nil
            }
            if cache == nil {
                cache = try model.model.newCache(parameters: parameters)
                shared = 0
            }
            promptCache.cache = cache
            promptCache.tokens = tokens
            let rest = LMInput(tokens: MLXArray(Array(tokens[shared...])))
            let iterator = try TokenIterator(input: rest, model: model.model, cache: cache, parameters: parameters)
            let (stream, task) = generateTask(
                promptTokenCount: tokens.count, modelConfiguration: model.configuration, tokenizer: model.tokenizer,
                iterator: iterator, tools: tools, toolCallPolicy: parameters.toolCallPolicy)
            return Started(stream: stream, task: task, promptTokens: tokens.count, cachedTokens: shared)
        }
        let prefilled = Date()

        var reply = Reply()
        reply.inputTokens = run.promptTokens
        reply.cachedTokens = run.cachedTokens
        var splitter = LocalThinkSplitter()
        var speed = 0.0
        for await item in run.stream {
            if Task.isCancelled { break }
            switch item {
            case .chunk(let chunk):
                let delta = splitter.feed(chunk)
                if !delta.thinking.isEmpty { emit(.thinking(delta.thinking)) }
                if !delta.answer.isEmpty { emit(.text(delta.answer)) }
            case .toolCall(let call):
                reply.calls.append(call)
            case .rejectedToolCall(let rejection):
                reply.rejections.append(rejection)
                // Only the reason: the call's text can hold a reminder title, a
                // contact or file contents, and warnings travel with crash reports.
                logger.warning("rejected tool call reason=\(rejection.reason.rawValue)")
            case .info(let info):
                reply.outputTokens = info.generationTokenCount
                reply.hitLimit = info.stopReason == .length
                speed = info.generateTime > 0 ? Double(info.generationTokenCount) / info.generateTime : 0
            }
        }
        // The cache is free for the next request only once generation has stopped.
        if Task.isCancelled { run.task.cancel() }
        await run.task.value
        try Task.checkCancellation()
        let tail = splitter.feed("", final: true)
        if !tail.thinking.isEmpty { emit(.thinking(tail.thinking)) }
        if !tail.answer.isEmpty { emit(.text(tail.answer)) }
        reply.text = splitter.answer

        let now = Date()
        logger.info("""
        reply model=\(request.spec.repo) load=\(Self.seconds(started, loaded)) read=\(Self.seconds(loaded, prefilled)) \
        total=\(Self.seconds(started, now)) prompt=\(reply.inputTokens) cached=\(reply.cachedTokens) out=\(reply.outputTokens) \
        tok/s=\(String(format: "%.1f", speed)) thinks=\(request.thinks) calls=\(reply.calls.map(\.function.name)) \
        rejected=\(reply.rejections.count) limit=\(reply.hitLimit)
        """)
        return reply
    }

    /// How many leading tokens two prompts share.
    static func sharedPrefix(_ held: ArraySlice<Int>, _ tokens: [Int]) -> Int {
        var count = 0
        for (old, new) in zip(held, tokens) {
            guard old == new else { break }
            count += 1
        }
        return count
    }

    static func toolSpec(_ tool: AgentToolDefinition) -> ToolSpec {
        let properties: [String: any Sendable] = tool.parameters.mapValues { parameter -> any Sendable in
            let type: String = switch parameter.type {
            case .string: "string"
            case .integer: "integer"
            case .boolean: "boolean"
            }
            var property: [String: any Sendable] = ["type": type, "description": parameter.description]
            if let values = parameter.enumValues, !values.isEmpty { property["enum"] = values }
            return property
        }
        let parameters: [String: any Sendable] = ["type": "object", "properties": properties, "required": tool.required]
        let function: [String: any Sendable] = ["name": tool.name, "description": tool.description, "parameters": parameters]
        return ["type": "function", "function": function]
    }

    private static func seconds(_ from: Date, _ to: Date) -> String {
        String(format: "%.1fs", to.timeIntervalSince(from))
    }

    // MARK: - Weights

    private func container(for spec: LocalModelSpec) async throws -> ModelContainer {
        if let task = containers[spec.id] { return try await task.value }
        // One model in memory at a time: two sets of weights do not fit a phone.
        containers.removeAll()
        kept = nil
        _ = Self.limitBufferCache
        let task = Task {
            try await MLXLMCommon.loadModelContainer(
                from: InstalledModelDownloader(), using: LocalTokenizerLoader(),
                configuration: spec.configuration, progressHandler: { _ in })
        }
        containers[spec.id] = task
        do {
            return try await task.value
        } catch {
            if containers[spec.id] == task { containers[spec.id] = nil }
            throw error
        }
    }

    /// MLX keeps freed GPU buffers for reuse, without a limit unless one is set;
    /// on a phone that grows until iOS ends Senko for memory. 256 MB holds the
    /// activations and cache of a 4B model.
    private static let limitBufferCache: Void = { MLX.Memory.cacheLimit = 256 * 1024 * 1024 }()

    /// Loads the weights ahead of the first message, so it does not wait for them.
    func warm(_ spec: LocalModelSpec) async {
        _ = try? await container(for: spec)
    }

    /// Frees the weights and the kept cache. A load still in flight is cancelled.
    func evict(_ spec: LocalModelSpec? = nil) {
        kept = nil
        if let spec {
            containers[spec.id]?.cancel()
            containers[spec.id] = nil
        } else {
            containers.values.forEach { $0.cancel() }
            containers.removeAll()
        }
    }
}

/// Resolves only models that finished downloading; chat never starts a download.
private struct InstalledModelDownloader: MLXLMCommon.Downloader {
    func download(id: String, revision: String?, matching patterns: [String], useLatest: Bool,
                  progressHandler: @Sendable @escaping (Progress) -> Void) async throws -> URL {
        guard let spec = LocalModelCatalog.all.first(where: { $0.repo == id }), LocalModelFiles.isInstalled(spec) else {
            throw LocalModelError(message: String(localized: "This on-device model is not downloaded. Download it in Settings → Advanced → On-device models."))
        }
        return LocalModelFiles.directory(for: spec)
    }
}
