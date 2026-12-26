import Foundation

enum FallbackTrail {
    static func error(reasons: [(model: String, instance: String, reason: String)], finalError: Error) -> Error {
        guard !reasons.isEmpty else { return finalError }
        // One model tried and nothing else to fall back to: its reason is the start of the final error itself, and
        // the trail would only say the same thing twice ("Provider error: ⚠️ Senko (Senko): Provider error: …").
        if reasons.count == 1, finalError.localizedDescription.hasPrefix(reasons[0].reason) { return finalError }
        let lines = reasons.map { "⚠️ \($0.model) (\($0.instance)): \($0.reason)" }
        return LLMError.providerError(message: (lines + [finalError.localizedDescription]).joined(separator: "\n"))
    }
}

extension AIChatViewModel {
    static let retryDelays = [3, 5, 10, 15, 30]
    static var retrySleep: (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }

    func streamWithAutoRetry(provider: any AgentProvider, messages: [AgentMessage], systemPrompt: String,
                             tools: [AgentToolDefinition], maxTokens: Int, chatMessage: ChatMessage) async throws
        -> AsyncThrowingStream<AgentStreamEvent, Error> {
        var current = provider
        var failure: Error?
        for attempt in 0...Self.retryDelays.count {
            if attempt > 0 {
                autoRetryAttempt = attempt
                chatMessage.error = failure?.localizedDescription
                for remaining in stride(from: Self.retryDelays[attempt - 1], through: 1, by: -1) {
                    try Task.checkCancellation()
                    autoRetryCountdown = remaining
                    try await Self.retrySleep(1_000_000_000)
                }
                autoRetryCountdown = 0
                chatMessage.error = nil
                if let entry = resolveCurrentEntry() { current = await makeAgentProvider(for: entry) }
            }
            do {
                let stream = try await current.streamAgentMessage(messages: messages, systemPrompt: systemPrompt,
                    tools: tools, maxTokens: maxTokens, thinkingLevel: currentThinkingLevel)
                autoRetryAttempt = 0
                return stream
            } catch {
                guard (error as? LLMError)?.isRetryable == true else {
                    autoRetryAttempt = 0
                    throw error
                }
                failure = error
            }
        }
        autoRetryAttempt = 0
        throw failure ?? LLMError.unknown(underlying: nil)
    }

    func streamWithGroupFallback(provider: any AgentProvider, messages: [AgentMessage], baseSystemPrompt: String,
                                  systemPrompt: String, tools: [AgentToolDefinition], model: LLMModel,
                                  lastContextTokens: Int, chatMessage: ChatMessage,
                                  activeGroupId: inout String?, activeEntryId: inout String?,
                                  servedBy: ((any AgentProvider) -> Void)? = nil) async throws
        -> AsyncThrowingStream<AgentStreamEvent, Error> {
        let store = ProviderConfigStore.shared
        let initialEntry = activeEntryId
        var current = provider
        var currentModel = model
        var prompt = systemPrompt
        var tried: Set<String> = []
        while true {
            let entry = activeEntryId.flatMap { store.entry(for: $0) }
            if let id = activeEntryId { tried.insert(id) }
            let maxTokens = dynamicMaxTokens(provider: current, model: currentModel, lastContextTokens: lastContextTokens)
            let thinking = min(currentThinkingLevel, entry?.effectiveMaxThinkingLevel ?? currentModel.catalogMaxThinkingLevel)
            if current is AppleAgentProvider && AppleAI.runsOnDevice(current.model.id) {
                activeGroupId = nil
                let stream = try await current.streamAgentMessage(messages: messages, systemPrompt: prompt,
                    tools: tools, maxTokens: maxTokens, thinkingLevel: thinking)
                servedBy?(current)
                return stream
            }
            var lastError: Error
            do {
                let stream = try await current.streamAgentMessage(messages: messages, systemPrompt: prompt,
                    tools: tools, maxTokens: maxTokens, thinkingLevel: thinking)
                if activeEntryId != initialEntry, let group = activeGroupId, let entry {
                    bindConversationFallback(group: group, entry: entry, clampThinking: true)
                }
                servedBy?(current)
                return stream
            } catch {
                lastError = error
                if (error as? LLMError)?.isContextTooLarge == true { throw error }
                let always = activeGroupId.flatMap { store.group(for: $0) }?.fallbackStrategy == .always
                if (error as? LLMError)?.isFallbackable != true && !always {
                    do {
                        let stream = try await streamWithAutoRetry(provider: current, messages: messages, systemPrompt: prompt,
                            tools: tools, maxTokens: maxTokens, chatMessage: chatMessage)
                        if activeEntryId != initialEntry, let group = activeGroupId, let entry {
                            bindConversationFallback(group: group, entry: entry, clampThinking: false)
                        }
                        servedBy?(current)
                        return stream
                    } catch { lastError = error }
                }
            }
            if let entry {
                fallbackReasons.append((entry.model.displayName,
                    store.instance(for: entry.providerInstanceId)?.label ?? entry.model.provider,
                    (lastError as? LLMError)?.fallbackReason ?? lastError.localizedDescription))
            }
            guard let groupId = activeGroupId, let group = store.group(for: groupId), let id = activeEntryId else { throw lastError }
            guard let nextId = ModelGroupRouter.nextFallback(group: group, currentEntryId: id, store: store),
                  !tried.contains(nextId), let next = store.entry(for: nextId) else {
                fallbackReasons.append(contentsOf: ModelGroupRouter.unavailableMembers(group: group, store: store))
                throw FallbackTrail.error(reasons: fallbackReasons, finalError: lastError)
            }
            activeEntryId = next.id
            current = await makeAgentProvider(for: next)
            currentModel = next.model
            // The whole prompt, not only the base: the fallback model answers this
            // round and needs the skills, MCP servers, memory and memory status too.
            prompt = agentSystemPrompt(for: next.model, base: baseSystemPrompt)
        }
    }

    private func bindConversationFallback(group: String, entry: ModelEntry, clampThinking: Bool) {
        guard let sessionId else { return }
        let store = ProviderConfigStore.shared
        let sub = store.binding(for: sessionId)?.subModelSource
        store.setBinding(SessionModelBinding(sessionId: sessionId,
            primarySource: .group(groupId: group, resolvedEntryId: entry.id), subModelSource: sub), for: sessionId)
        Task.detached { await ChatStore.shared.updateSessionModelId(sessionId, modelId: entry.model.id) }
        if clampThinking, var config = store.inferenceConfig(for: sessionId), config.thinkingLevel > entry.effectiveMaxThinkingLevel {
            config.thinkingLevel = entry.effectiveMaxThinkingLevel
            store.setInferenceConfig(config, for: sessionId)
        }
    }

    func streamWithGroupFallbackUntilContent(provider: any AgentProvider, messages: [AgentMessage],
        baseSystemPrompt: String, systemPrompt: String, tools: [AgentToolDefinition], model: LLMModel,
        lastContextTokens: Int, chatMessage: ChatMessage, msgIdx: Int,
        activeGroupId: inout String?, activeEntryId: inout String?,
        servedBy: ((any AgentProvider) -> Void)? = nil) async throws -> StreamResult {
        let store = ProviderConfigStore.shared
        var emptyEntries: Set<String> = []
        var nextProvider = provider
        var nextModel = model
        var nextPrompt = systemPrompt
        while true {
            var serving = nextProvider
            let stream = try await streamWithGroupFallback(provider: nextProvider, messages: messages,
                baseSystemPrompt: baseSystemPrompt, systemPrompt: nextPrompt, tools: tools, model: nextModel,
                lastContextTokens: lastContextTokens, chatMessage: chatMessage,
                activeGroupId: &activeGroupId, activeEntryId: &activeEntryId,
                servedBy: { serving = $0; servedBy?($0) })
            let result = try await processStreamEvents(stream: stream, msgIdx: msgIdx, provider: serving)
            guard result.assistantText.isEmpty, result.toolEntries.isEmpty,
                  (result.reasoningContent ?? "").isEmpty, result.stopReason != .maxTokens else { return result }
            if let id = activeEntryId {
                emptyEntries.insert(id)
                if let entry = store.entry(for: id) {
                    fallbackReasons.append((entry.model.displayName,
                        store.instance(for: entry.providerInstanceId)?.label ?? entry.model.provider, "Empty response"))
                }
            }
            guard let groupId = activeGroupId, let group = store.group(for: groupId), let id = activeEntryId,
                  let next = ModelGroupRouter.nextFallback(group: group, currentEntryId: id, store: store),
                  !emptyEntries.contains(next), let entry = store.entry(for: next) else { return result }
            if self.messages.indices.contains(msgIdx) {
                Self.clearUncommittedStreamTail(self.messages[msgIdx], committedBlockCount: committedBlockCount)
            }
            activeEntryId = next
            if let sessionId {
                let sub = store.binding(for: sessionId)?.subModelSource
                store.setBinding(SessionModelBinding(sessionId: sessionId,
                    primarySource: .group(groupId: groupId, resolvedEntryId: next), subModelSource: sub), for: sessionId)
            }
            nextProvider = await makeAgentProvider(for: entry)
            nextModel = entry.model
            nextPrompt = agentSystemPrompt(for: entry.model, base: baseSystemPrompt)
        }
    }
}
