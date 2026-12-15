import Foundation

// MARK: - The current model, for the composer and the session sheet

extension AIChatViewModel {
    /// Totals for this session: tokens counted while streaming, the latest
    /// context size, and the number of tool calls or replies.
    var sessionTokenStats: (input: Int, output: Int, cacheRead: Int, cacheWrite: Int, context: Int, loopCount: Int) {
        (sessionInputTokens, sessionOutputTokens, sessionCacheReadTokens, sessionCacheWriteTokens,
         TranscriptTally.context(messages), TranscriptTally.loops(messages))
    }

    var sessionOutputTokensPerSecond: Double {
        sessionStreamDuration > 0 ? Double(sessionStreamOutputTokens) / sessionStreamDuration : 0
    }

    /// The window the send path and the capacity checks use for this model.
    var currentModelContextWindow: Int? {
        resolveCurrentEntry().map { effectiveContextWindow(for: $0.model) }
    }

    /// Whether to offer the thinking toggle: by the session's binding (any
    /// member of a group will do), else by the model the chat would use;
    /// with nothing configured, whatever the user already picked.
    var currentModelSupportsReasoning: Bool {
        let store = ProviderConfigStore.shared
        if let sessionId, let binding = store.binding(for: sessionId) { return bindingResolver.supportsReasoning(binding) }
        if let entry = resolveCurrentEntry() { return Self.entryAllowsReasoning(entry, store: store) }
        return (pendingThinkingLevel ?? .off) != .off
    }

    /// One choice per effort tier the model declares, so no two choices send
    /// the same value; Low to XHigh when no model resolves.
    var availableThinkingLevels: [ThinkingLevel] {
        resolveCurrentEntry()?.selectableThinkingLevels ?? ThinkingLevel.allCases.filter { $0 != .off && $0 <= .xhigh }
    }

    static func entryAllowsReasoning(_ entry: ModelEntry, store: ProviderConfigStore) -> Bool {
        ReasoningRule.allows(entry, instance: store.instance(for: entry.providerInstanceId))
    }

    /// The bound model's output cap from its catalog entry.
    var currentModelMaxOutputTokens: Int? {
        boundPrimaryEntryId.flatMap { ProviderConfigStore.shared.entry(for: $0) }?.model.maxOutputTokens
    }

    /// For the session sheet: whether the bound model can think, whether
    /// thinking is on, and what that sends. A group whose resolved model is
    /// gone is described by its first member.
    var currentModelThinkingInfo: (supported: Bool, enabled: Bool, level: String)? {
        let store = ProviderConfigStore.shared
        guard let sessionId, let binding = store.binding(for: sessionId), let entryId = boundPrimaryEntryId else { return nil }
        var entry = store.entry(for: entryId)
        if entry == nil, case .group(let groupId, _) = binding.primarySource,
           let first = store.group(for: groupId)?.memberEntryIds.first {
            entry = store.entry(for: first)
        }
        guard let entry, let instance = store.instance(for: entry.providerInstanceId) else { return nil }
        let config = store.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
        let level = config.thinkingEnabled
            ? ThinkingLabel.text(for: entry.model, provider: instance.providerType, level: config.thinkingLevel) : "—"
        return (ReasoningRule.allows(entry, instance: instance), config.thinkingEnabled, level)
    }

    /// The entry the binding names: the direct one, or the group's last resolution.
    private var boundPrimaryEntryId: String? {
        guard let sessionId, let binding = ProviderConfigStore.shared.binding(for: sessionId) else { return nil }
        switch binding.primarySource {
        case .directEntry(let id, _): return id
        case .group(_, let resolved): return resolved
        }
    }
}
