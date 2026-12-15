import Foundation
import XCTest
@testable import Senko

/// An `AgentProvider` that plays back scripted streams, one per request, and
/// records what each request carried. No network, no consent gate.
final class ScriptedAgentProvider: AgentProvider, ToolCallMetadataRecording, @unchecked Sendable {
    enum Step {
        /// Yields the events, then finishes cleanly.
        case reply([AgentStreamEvent])
        /// Yields the events, then fails with the error.
        case breakOff([AgentStreamEvent], Error)
        /// Fails while opening the stream (before any event).
        case refuse(Error)
        /// Yields the events, then stays open until the consumer goes away.
        case stall([AgentStreamEvent])
    }

    struct Request {
        let messages: [AgentMessage]
        let systemPrompt: String?
        let toolNames: [String]
        let maxTokens: Int
        /// The definitions the request offered, in order.
        var tools: [AgentToolDefinition] = []
    }

    let name: String
    let model: LLMModel
    var defaultMaxTokens: Int { 4096 }
    var sendsDataToThirdParty: Bool { false }

    private var steps: [Step]
    /// Runs on the main actor as request number `n` (from 1) is opened.
    var onRequest: (@MainActor (Int) -> Void)?
    private(set) var requests: [Request] = []
    private var openStalls: [AsyncThrowingStream<AgentStreamEvent, Error>.Continuation] = []

    init(model: LLMModel, name: String = "Scripted", steps: [Step] = []) {
        self.model = model
        self.name = name
        self.steps = steps
    }

    func script(_ more: Step...) { steps.append(contentsOf: more) }
    var unplayedSteps: Int { steps.count }

    /// Records the request, then plays the next scripted step. The thinking level is not recorded.
    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel _: ThinkingLevel) async throws
        -> AsyncThrowingStream<AgentStreamEvent, Error> {
        requests.append(Request(messages: messages, systemPrompt: systemPrompt,
                                toolNames: tools.map(\.name), maxTokens: maxTokens, tools: tools))
        if let onRequest {
            let number = requests.count
            await MainActor.run { onRequest(number) }
        }
        let step = steps.isEmpty ? .reply(AgentScript.text("<unscripted request>") + [.done(stopReason: .endTurn)])
                                 : steps.removeFirst()
        switch step {
        case .refuse(let error):
            throw error
        case .reply(let events):
            return AsyncThrowingStream { c in
                events.forEach { c.yield($0) }
                c.finish()
            }
        case .breakOff(let events, let error):
            return AsyncThrowingStream { c in
                events.forEach { c.yield($0) }
                c.finish(throwing: error)
            }
        case .stall(let events):
            var held: AsyncThrowingStream<AgentStreamEvent, Error>.Continuation?
            let stream = AsyncThrowingStream<AgentStreamEvent, Error> { c in
                events.forEach { c.yield($0) }
                held = c
            }
            if let held { openStalls.append(held) }
            return stream
        }
    }

    /// Thought signatures recorded on this provider, by tool-call id.
    private(set) var recordedSignatures: [String: String] = [:]

    func recordToolCallMetadata(id: String, metadata: ToolCallMetadata?) {
        if let signature = metadata?.thoughtSignature { recordedSignatures[id] = signature }
    }

    func releaseStalls() {
        openStalls.forEach { $0.finish() }
        openStalls.removeAll()
    }
}

/// Event builders for scripts.
enum AgentScript {
    static func text(_ deltas: String...) -> [AgentStreamEvent] { text(deltas) }
    static func text(_ deltas: [String]) -> [AgentStreamEvent] {
        [.contentBlockStart(.text)] + deltas.map { .textDelta($0) }
    }

    static func thinking(_ deltas: String...) -> [AgentStreamEvent] { deltas.map { .thinkingDelta($0) } }

    static func tool(_ id: String, _ name: String, _ args: [String: Any], signature: String? = nil,
                     partial: String? = nil) -> [AgentStreamEvent] {
        let json = partial ?? AgentTranscript.json(args)
        return [
            .contentBlockStart(.toolUse(id: id, name: name)),
            .toolInputDelta(name: name, accumulated: json),
            .toolCallComplete(id: id, name: name, args: args,
                              metadata: signature.map { ToolCallMetadata(thoughtSignature: $0) }),
        ]
    }

    static func usage(_ input: Int, _ output: Int, create: Int? = nil, read: Int? = nil) -> AgentStreamEvent {
        .usage(LLMUsage(inputTokens: input, outputTokens: output, cacheCreationInputTokens: create,
                        cacheReadInputTokens: read))
    }

    static let endTurn = AgentStreamEvent.done(stopReason: .endTurn)
    static let toolUse = AgentStreamEvent.done(stopReason: .toolUse)
}

/// A real `AIChatViewModel` on a fresh session whose providers are scripted.
/// Group members use `.apple` instances (credentialed without Keychain) and
/// every provider the view model builds comes from `providers`.
@MainActor
final class AgentLoopHarness {
    private typealias G = ProviderGraph
    let fx = SharedSessionFixture()
    private var swap: SharedProviderConfigSwap?
    private var speechWasEnabled = false
    private(set) var vm: AIChatViewModel!
    private(set) var sid = ""
    private(set) var entries: [ModelEntry] = []
    private(set) var providers: [ScriptedAgentProvider] = []
    private(set) var groupId = ""
    var provider: ScriptedAgentProvider { providers[0] }

    func start(models: Int = 1, fallback: FallbackStrategy = .limited, memory: Bool = false,
               title: String? = "Loop test") async {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        let instances = (0..<models).map { G.instance("Loop\($0)") }
        entries = instances.enumerated().map { G.entry($1, model: "loop-\($0)-\(UUID().uuidString.prefix(6))") }
        var group = G.group("Loop", members: entries)
        group.fallbackStrategy = fallback
        groupId = group.id
        swap = SharedProviderConfigSwap(G.config(instances: instances, entries: entries, groups: [group],
                                                 primary: group.id))
        providers = entries.enumerated().map { ScriptedAgentProvider(model: $1.model, name: "Scripted\($0)") }
        sid = await fx.makeSession(modelId: entries[0].model.id, title: title)
        let vm = AIChatViewModel()
        vm.sessionId = sid
        vm.titleGenAttempts = 3
        vm.memoryEnabled = memory
        speechWasEnabled = VoiceOutputState.shared.isEnabled
        VoiceOutputState.shared.isEnabled = false
        let byEntry = Dictionary(uniqueKeysWithValues: zip(entries.map(\.id), providers))
        vm.agentProviderOverride = { entry in byEntry[entry.id] ?? ScriptedAgentProvider(model: entry.model) }
        self.vm = vm
    }

    /// The user turn the loop answers: on screen and in the model history.
    func seedUserTurn(_ text: String = "hi") {
        vm.messages.append(ChatMessage(role: .user, content: text))
        vm.agentHistory.append(AgentMessage(role: .user, parts: [.text(text)]))
    }

    func rows() async -> [RawMessage] { await fx.stored(sid) }

    func stop() async {
        providers.forEach { $0.releaseStalls() }
        VoiceOutputState.shared.isEnabled = speechWasEnabled
        await fx.cleanUp()
        swap?.restore()
        swap = nil
    }

    /// Polls (on the main actor, so the loop keeps running) until `condition` holds.
    func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }
}

/// Canonical text forms of what a turn left behind, for exact comparison.
/// JSON objects are printed with sorted keys; tool durations become `<dur>`.
@MainActor
enum AgentTranscript {
    nonisolated static func json(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return "<invalid>"
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func sortedJSON(_ text: String?) -> String {
        guard let text else { return "nil" }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return text }
        return json(object)
    }

    static func ui(_ vm: AIChatViewModel, redact: Set<String> = []) -> String {
        var lines: [String] = []
        for (i, msg) in vm.messages.enumerated() {
            var head = "[\(i)] \(msg.role)"
            if !msg.content.isEmpty { head += " content=\(msg.content.debugDescription)" }
            if let error = msg.error { head += " error=\(error.debugDescription)" }
            if msg.streamInterruptCount > 0 { head += " interrupts=\(msg.streamInterruptCount)" }
            if msg.isAwaitingModelResponse { head += " awaiting" }
            if let u = msg.usage {
                head += " usage=\(u.inputTokens)/\(u.outputTokens)/\(u.cacheCreationTokens)/\(u.cacheReadTokens)/\(u.latestContextTokens)"
            }
            lines.append(head)
            for block in msg.blocks {
                let redacted = block.toolUseId.map(redact.contains) ?? false
                var line = "    \(block.kind) \((redacted ? "<redacted>" : block.content).debugDescription)"
                if let status = block.toolStatus { line += " status=\(redacted ? "<redacted>" : status.label)" }
                if let id = block.toolUseId { line += " id=\(id)" }
                if let summary = block.toolSummary { line += " summary=\(summary.debugDescription)" }
                if let args = block.toolInputArgs { line += " args=\(sortedJSON(args))" }
                if block.toolDuration != nil { line += " <dur>" }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    static func history(_ vm: AIChatViewModel, rows: [RawMessage] = [], redact: Set<String> = []) -> String {
        let rowIndex = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
        return vm.agentHistory.enumerated().map { i, msg in
            var line = "[\(i)] \(msg.role.rawValue) " + parts(msg.parts, redact: redact)
            if msg.isInterrupted { line += " interrupted" }
            if let rc = msg.reasoningContent { line += " reasoning=\(rc.debugDescription)" }
            if let id = msg.dbMessageId { line += " db=" + (rowIndex[id].map { "row\($0)" } ?? "?") }
            return line
        }.joined(separator: "\n")
    }

    static func parts(_ parts: [AgentContentPart], redact: Set<String> = []) -> String {
        "[" + parts.map { part -> String in
            switch part {
            case .text(let t): return "text(\(t.debugDescription))"
            case .toolUse(let id, let name, let input): return "use(\(id),\(name),\(json(input)))"
            case .toolResult(let id, _, let content, let isError, let img, _, _, _):
                let body = redact.contains(id) ? "<redacted>" : content.debugDescription
                return "result(\(id),\(isError ? "error" : "ok"),\(body)\(img == nil ? "" : ",img"))"
            case .imageData(_, let mime, _): return "image(\(mime))"
            }
        }.joined(separator: ", ") + "]"
    }

    static func requests(_ provider: ScriptedAgentProvider) -> String {
        provider.requests.enumerated().map { i, r in
            "req\(i): " + r.messages.map { "\($0.role.rawValue)" + summary($0.parts) }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    private static func summary(_ parts: [AgentContentPart]) -> String {
        "{" + parts.map { part -> String in
            switch part {
            case .text(let t): return t.contains("<system-reminder>") ? "text+reminder" : "text"
            case .toolUse(let id, _, _): return "use:\(id)"
            case .toolResult(let id, _, let content, let isError, _, _, _, _):
                return "result:\(id)\(isError ? "!" : "")\(content.contains("<system-reminder>") ? "+reminder" : "")"
            case .imageData: return "image"
            }
        }.joined(separator: ",") + "}"
    }

    /// Stored rows: role, parts_json, token_usage and the other loop-written columns.
    static func rows(_ rows: [RawMessage], entries: [ModelEntry] = [], redact: Set<String> = []) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return rows.enumerated().map { i, row in
            let parts = row.parts.map { part -> ContentPart in
                switch part {
                case .toolUse(let use):
                    return .toolUse(ToolUse(toolUseId: use.toolUseId, name: use.name, input: sortedJSON(use.input),
                                            description: use.description, thoughtSignature: use.thoughtSignature))
                case .toolResult(let r):
                    let shot = r.snapshot.map {
                        ToolSnapshot(type: $0.type, text: redact.contains(r.toolUseId) ? "<redacted>" : $0.text,
                                     mediaRef: $0.mediaRef, duration: $0.duration == nil ? nil : -1)
                    }
                    return .toolResult(ToolResult(toolUseId: r.toolUseId,
                                                  output: redact.contains(r.toolUseId) ? "<redacted>" : r.output,
                                                  success: r.success, mediaRef: r.mediaRef, snapshot: shot,
                                                  pageURL: r.pageURL, status: r.status))
                default:
                    return part
                }
            }
            let partsJSON = (try? encoder.encode(parts)).map { String(decoding: $0, as: UTF8.self) } ?? "?"
            var line = "row\(i) \(row.role) \(partsJSON)"
            if let u = row.tokenUsage, let data = try? encoder.encode(u) {
                line += " usage=" + String(decoding: data, as: UTF8.self)
            }
            if let rc = row.reasoningContent { line += " reasoning=\(rc.debugDescription)" }
            if row.streamInterruptCount != 0 { line += " interrupts=\(row.streamInterruptCount)" }
            if let e = row.errorInfo { line += " error=\(e.debugDescription)" }
            if let model = row.modelId {
                line += " model=" + (entries.firstIndex { $0.model.id == model }.map { "entry\($0)" } ?? model)
            }
            return line
        }.joined(separator: "\n")
    }
}
