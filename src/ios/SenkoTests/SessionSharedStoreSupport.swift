import Foundation
import XCTest
@testable import Senko

/// Sessions written to the app's own `ChatStore.shared`, for tests that go
/// through `AIChatViewModel` (which always talks to the shared stores).
///
/// Every id is a fresh UUID, and `cleanUp()` removes the rows, the provider
/// binding/inference config and badges the view model may have left behind,
/// so the simulator's real data is never touched beyond the test's own ids.
@MainActor
final class SharedSessionFixture {
    private(set) var sessionIds: [String] = []
    let modelId: String

    init(modelId: String = "char-model-\(UUID().uuidString.prefix(8))") {
        self.modelId = modelId
    }

    /// A new session row; the first one made is `primary`.
    @discardableResult
    func makeSession(modelId: String? = nil, title: String? = nil) async -> String {
        let session = await ChatStore.shared.createSession(modelId: modelId ?? self.modelId, title: title)
        sessionIds.append(session.id)
        return session.id
    }

    /// Remember a session created elsewhere (e.g. by `ensureSession`) for clean-up.
    func adopt(_ sessionId: String) {
        if !sessionIds.contains(sessionId) { sessionIds.append(sessionId) }
    }

    func append(_ rows: [RawMessage]) async {
        for row in rows { await ChatStore.shared.appendMessage(row) }
    }

    func stored(_ sessionId: String) async -> [RawMessage] {
        await ChatStore.shared.loadMessages(sessionId: sessionId)
    }

    func cleanUp() async {
        let providers = ProviderConfigStore.shared
        for id in sessionIds {
            await ChatStore.shared.deleteSessionLocalOnly(id)
            if providers.binding(for: id) != nil { providers.removeBinding(for: id) }
            if providers.inferenceConfig(for: id) != nil { providers.removeInferenceConfig(for: id) }
            SessionBadgeStore.shared.remove(.paused, for: id)
            SessionBadgeStore.shared.remove(.unread, for: id)
            ViewModelCache.shared.remove(sessionId: id)
        }
        sessionIds = []
    }
}

/// Builders for stored rows. Times are seconds since 1970 so tests can order
/// rows against a compact marker's `createdAt`.
enum SessionRows {
    static func user(_ sid: String, _ text: String, at t: TimeInterval = 1_000, id: String = UUID().uuidString) -> RawMessage {
        row(sid, .user, [.text(text)], at: t, id: id)
    }

    static func assistant(_ sid: String, _ text: String, at t: TimeInterval = 1_000, id: String = UUID().uuidString) -> RawMessage {
        row(sid, .assistant, [.text(text)], at: t, id: id)
    }

    static func row(_ sid: String, _ role: MessageRole, _ parts: [ContentPart],
                    at t: TimeInterval = 1_000, id: String = UUID().uuidString) -> RawMessage {
        RawMessage(id: id, sessionId: sid, role: role, parts: parts, createdAt: Date(timeIntervalSince1970: t))
    }

    static func call(_ name: String, _ input: String = "{}", id: String, signature: String? = nil,
                     description: String? = nil) -> ContentPart {
        .toolUse(ToolUse(toolUseId: id, name: name, input: input, description: description, thoughtSignature: signature))
    }

    static func result(_ output: String, id: String, success: Bool = true, status: String? = "success",
                       snapshot: ToolSnapshot? = nil, mediaRef: MediaRef? = nil, pageURL: String? = nil) -> ContentPart {
        .toolResult(ToolResult(toolUseId: id, output: output, success: success, mediaRef: mediaRef,
                               snapshot: snapshot, pageURL: pageURL, status: status))
    }

    static func textSnapshot(_ text: String, duration: TimeInterval? = nil) -> ToolSnapshot {
        ToolSnapshot(type: .text, text: text, mediaRef: nil, duration: duration)
    }
}

/// Swaps `ProviderConfigStore.shared.config` for a test and puts the
/// original back afterwards.
@MainActor
struct SharedProviderConfigSwap {
    private let original: ProviderConfig

    init(_ replacement: ProviderConfig) {
        original = ProviderConfigStore.shared.config
        ProviderConfigStore.shared.applyConfig(replacement)
    }

    /// The host app installs the managed Senko provider (and, when no group
    /// is the default, makes its group the default) once its launch-time
    /// account preparation finishes. Waiting for that first keeps it from
    /// landing in the middle of a test's swapped config.
    static func settleLaunchBootstrap() async {
        await SenkoSessionStore.shared.prepare()
    }

    func restore() {
        // Keep any binding/inference config the test wrote for its own
        // sessions out of the restored copy: the fixture removes them anyway.
        ProviderConfigStore.shared.applyConfig(original)
    }
}

/// Small provider graphs. `.apple` instances count as credentialed without a
/// Keychain probe, so they're the "usable" provider in these tests; an
/// `.anthropic` API-key instance with a random id has no credential.
enum ProviderGraph {
    static func instance(_ label: String, type: ProviderType = .apple, enabled: Bool = true,
                         id: String = "inst-\(UUID().uuidString.prefix(8))") -> ProviderInstance {
        ProviderInstance(id: id, label: label, providerType: type, credentialType: .apiKey, isEnabled: enabled)
    }

    static func entry(_ instance: ProviderInstance, model: String, hidden: Bool = false,
                      modality: ModelModality? = nil, reasoning: Bool? = nil) -> ModelEntry {
        var llm = LLMModel(id: model, displayName: "Display \(model)", provider: instance.providerType.rawValue,
                           modalityOverride: modality)
        llm.supportsReasoning = reasoning
        return ModelEntry(providerInstanceId: instance.id, model: llm, isHidden: hidden)
    }

    static func group(_ name: String, members: [ModelEntry], thinking: ThinkingLevel? = nil,
                      id: String = "group-\(UUID().uuidString.prefix(8))") -> ModelGroup {
        ModelGroup(id: id, name: name, memberEntryIds: members.map(\.id), defaultThinkingLevel: thinking)
    }

    static func config(instances: [ProviderInstance], entries: [ModelEntry], groups: [ModelGroup] = [],
                       primary: String? = nil, sub: String? = nil,
                       bindings: [String: SessionModelBinding] = [:]) -> ProviderConfig {
        ProviderConfig(instances: instances, modelEntries: entries, modelGroups: groups,
                       defaultPrimaryGroupId: primary, defaultSubGroupId: sub, sessionBindings: bindings)
    }
}

extension ToolBlockStatus {
    /// Compact text form for assertions.
    var label: String {
        switch self {
        case .streaming: return "streaming"
        case .running: return "running"
        case .success: return "success"
        case .failed(let message): return "failed(\(message))"
        case .cancelled: return "cancelled"
        }
    }
}
