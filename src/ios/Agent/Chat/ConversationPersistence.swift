import Foundation

private let persistenceLog = AppLogger(category: "ConversationPersistence")

extension AIChatViewModel {
    static var reloadRequested: ((String) -> Void)?

    func effectiveAgentHistoryUncounted() -> [AgentMessage] {
        AgentHistorySanitizer.effectiveHistory(agentHistory, marker: cachedLatestMarker,
            keepRecentUserTurns: rescueLeadUserTurns ?? CompactionMath.keepRecentUserTurns, leadBudget: compactionLeadBudget, logger: persistenceLog)
    }

    func effectiveAgentHistory() -> [AgentMessage] {
        let history = AgentHistorySanitizer.pairedForRequest(effectiveAgentHistoryUncounted(), logger: persistenceLog)
        persistenceLog.info("Request history: \(history.count) entries from \(agentHistory.count)")
        return history
    }

    func lastEffectiveMessageIsToolResult() -> Bool {
        AgentHistorySanitizer.endsWithToolResult(effectiveAgentHistoryUncounted())
    }

    func historyWithEmptyToolResultReminder() -> [AgentMessage] {
        AgentHistorySanitizer.addingEmptyResponseReminder(to: effectiveAgentHistory())
    }

    var bindingResolver: SessionBindingResolver {
        SessionBindingResolver(store: .shared, recentSessions: { await ChatStore.shared.listSessions() })
    }

    func ensureSessionBindingFromDefaults(sessionId: String) {
        bindingResolver.bindSyncedSession(sessionId, cachedModelId: cachedSessionModelId)
    }

    func ensureSession() async {
        if sessionId == nil { _ = await ensureSessionReturningId() }
    }

    @discardableResult
    func ensureSessionReturningId() async -> String {
        if let sessionId { return sessionId }
        // A document chat is titled after its document, and the ref is written
        // before any message, so the session's first sync push carries it.
        let session = await ChatStore.shared.createSession(modelId: selectedModel.id, title: documentRef?.name,
                                                           source: sessionSource, documentRef: documentRef)
        let id = session.id
        sessionId = id
        // Made with this chat's document (or none): its kind is known.
        noteStoredKind(id)
        if !isEmbedded { Self.activeSessionId = id }
        memoryEnabled = await ChatStore.shared.getMemoryEnabled(sessionId: id)
        if isProcessing, !isEmbedded {
            SessionActivityTracker.shared.setActive(id)
            if let draftId {
                SessionActivityTracker.shared.setDraftAlias(draft: draftId, real: id)
                SessionActivityTracker.shared.setInactive(draftId)
            }
        }
        let keepThinking = flushPendingThinkingLevel()
        ViewModelCache.shared.cacheDraft(self, sessionId: id)
        mountSenko(for: id)
        if let model = await bindingResolver.bindNewSession(id, longPressGroupId: initialGroupId,
                                                                   keepThinkingLevel: keepThinking)?.modelId {
            Task.detached { await ChatStore.shared.updateSessionModelId(id, modelId: model) }
        }
        NotificationCenter.default.post(name: .sessionDidCreate, object: id,
            userInfo: draftId.map { ["draftId": $0] })
        return id
    }

    func loadSession() async {
        guard let id = sessionId else { return }
        if intentRun == nil { intentRun = IntentAgentRun.recover(sessionID: id) }
        if streamingUIUpdatesSuspended { setStreamingUIUpdatesSuspended(false) }
        if !isEmbedded { Self.activeSessionId = id }
        SessionBadgeStore.shared.remove(.unread, for: id)
        isLoadingSession = true
        defer {
            hasCompletedInitialLoad = true
            isLoadingSession = false
        }
        toolLoopDetector.reset()
        memoryEnabled = await ChatStore.shared.getMemoryEnabled(sessionId: id)
        // Set before the empty-session return: a new document chat has no rows yet.
        let stored = await ChatStore.shared.getSession(id)
        documentRef = stored?.documentRef ?? editorHost?.documentRef
        // The row's kind is known now (no row: stays unknown, and the link gate stays closed).
        if stored != nil, sessionId == id { noteStoredKind(id) }
        skipCompactCheck = false
        compactTask?.cancel()
        compactTask = nil
        isCompacting = false
        if showCompactBeforeSendPrompt {
            showCompactBeforeSendPrompt = false
            pendingTurnSourceNote = nil
        }
        // A send parked behind a question that went away without an answer (its pane hid) goes with the reload.
        pendingSendIsHandOff = false
        pendingSendText = nil
        pendingSendAttachments = []
        pendingSendSourceNote = nil
        pendingSendAnswersTap = nil
        let rows = await ChatStore.shared.loadMessages(sessionId: id)
        lastKnownDbSortOrder = rows.last?.sortOrder ?? 0
        lastKnownDbCount = rows.count
        lastKnownDbOrderHash = Self.computeOrderHash(of: rows)
        contextReading = nil
        sessionInputTokens = 0
        sessionOutputTokens = 0
        sessionCacheReadTokens = 0
        sessionCacheWriteTokens = 0
        guard !rows.isEmpty else { mountSenko(for: id); return }

        let media = await ChatStore.shared.mediaFileURLResolver()
        cachedLatestMarker = await ChatStore.shared.latestCompactMarker(sessionId: id)
        let transcript = SessionTranscriptLoader.build(rows: rows, marker: cachedLatestMarker,
            mediaResolver: media,
            showThinking: ProviderConfigStore.shared.inferenceConfig(for: id)?.thinkingLevel.isEnabled ?? false)
        if let repaired = transcript.divider?.healedMarker {
            await ChatStore.shared.updateCompactMarker(repaired)
            cachedLatestMarker = repaired
        }
        agentHistory = transcript.history
        pendingThoughtSignatures = transcript.thoughtSignatures
        lastBadgedAssistantTurnCount = transcript.assistantTurnCount
        for message in transcript.messages {
            for block in message.blocks where block.kind == .text && !block.content.isEmpty {
                cacheAttributedString(for: block)
            }
        }
        toolSnapshots = transcript.snapshots
        messages = transcript.messages
        historicalMessageIds = Set(messages.map(\.id))
        sessionInputTokens = transcript.tokens.input
        sessionOutputTokens = transcript.tokens.output
        sessionCacheReadTokens = transcript.tokens.cacheRead
        sessionCacheWriteTokens = transcript.tokens.cacheWrite
        migrateOffloadsIfNeeded(for: id)
        mountSenko(for: id)
        if let session = await ChatStore.shared.getSession(id) {
            if session.title != nil { titleGenAttempts = 3 }
            cachedSessionModelId = session.modelId
        }
        ensureSessionBindingFromDefaults(sessionId: id)
        refreshResumeFromHistory()
    }

    func reloadMessagesFromDB(reason: String) async {
        Self.reloadRequested?(reason)
        guard let id = sessionId else { return }
        let busy = isProcessing || isCompacting || isTruncatingForRetry
        let heldReason = reason == "cloudSyncDidFetchChanges" || reason == "deferredSyncReloadOnIdle"
        let uncommitted = canResume && (messages.last(where: { $0.role == .assistant })?.blocks.count ?? 0) > committedBlockCount
        guard !busy, !(isSyncHeld && heldReason), !uncommitted else {
            pendingSyncReloadOnIdle = true
            return
        }
        let rows = await ChatStore.shared.loadMessages(sessionId: id)
        guard !isProcessing, !isCompacting else {
            pendingSyncReloadOnIdle = true
            return
        }
        let old = TranscriptReloadCheck.Baseline(lastSortOrder: lastKnownDbSortOrder, count: lastKnownDbCount,
                                               orderHash: lastKnownDbOrderHash)
        if TranscriptReloadCheck.trigger(rows: rows, baseline: old, visibleCount: messages.count) != nil {
            await loadSession()
        } else {
            let next = TranscriptReloadCheck.baseline(after: rows, previous: old, reloaded: false)
            lastKnownDbSortOrder = next.lastSortOrder
            lastKnownDbCount = next.count
            lastKnownDbOrderHash = next.orderHash
            refreshResumeFromHistory()
        }
    }

    static func computeOrderHash(of rows: [RawMessage]) -> Int {
        TranscriptReloadCheck.orderHash(of: rows)
    }

    private func refreshResumeFromHistory() {
        guard let id = sessionId, !isProcessing, let tail = agentHistory.last else { return }
        guard InterruptedTail.isInterrupted(tail) else {
            if canResume { canResume = false }
            return
        }
        guard !SessionActivityTracker.shared.isActive(id), !canResume else { return }
        isRedetectingInterruptedTail = true
        canResume = true
        isRedetectingInterruptedTail = false
        if let message = messages.last, message.role == .assistant { committedBlockCount = message.blocks.count }
    }

    func buildRawMessage(_ message: AgentMessage, tokenUsage: TokenUsage? = nil,
        snapshots: [String: (toolName: String, snapshot: ToolSnapshot)] = [:], thoughtSignatures: [String: String] = [:],
        reasoningContent: String? = nil, streamInterruptCount: Int = 0, toolStatuses: [String: String] = [:],
        modelEntryId: String? = nil) async -> RawMessage? {
        await ensureSession()
        guard let id = sessionId else { return nil }
        let writer = TurnRecordBuilder(sessionId: id, saveImage: { data, mime, path in
            await ChatStore.shared.saveMedia(data: data, mimeType: mime, sessionId: id, linuxPath: path)
        }, attribution: { TurnAttribution.lookUp(entryId: $0, in: .shared) })
        let options = TurnRecordOptions(tokenUsage: tokenUsage, snapshots: snapshots, thoughtSignatures: thoughtSignatures,
            reasoningContent: reasoningContent, streamInterruptCount: streamInterruptCount, toolStatuses: toolStatuses,
            modelEntryId: modelEntryId)
        return await writer.record(for: message, options: options)
    }

    @discardableResult
    func persistAgentMessage(_ message: AgentMessage, tokenUsage: TokenUsage? = nil,
        snapshots: [String: (toolName: String, snapshot: ToolSnapshot)] = [:], thoughtSignatures: [String: String] = [:],
        reasoningContent: String? = nil, streamInterruptCount: Int = 0, modelEntryId: String? = nil) async -> String? {
        guard let row = await buildRawMessage(message, tokenUsage: tokenUsage, snapshots: snapshots,
            thoughtSignatures: thoughtSignatures, reasoningContent: reasoningContent,
            streamInterruptCount: streamInterruptCount, modelEntryId: modelEntryId) else { return nil }
        await ChatStore.shared.appendMessage(row)
        let stats = await ChatStore.shared.sessionWriteStats(sessionId: row.sessionId)
        persistenceLog.info("Stored turn: rows=\(stats.count) tail=\(stats.maxSortOrder)")
        lastKnownDbSortOrder += 1
        lastKnownDbCount += 1
        return row.id
    }

    func persistErrorInfo(_ error: String?) async {
        switch TurnErrorTarget.choose(error: error, history: agentHistory, hasSession: sessionId != nil) {
        case .none: return
        case .row(let id):
            _ = await ChatStore.shared.updateMessageErrorInfo(messageId: id, errorInfo: error)
        case .carrierRow:
            var carrier = AgentMessage(role: .assistant, parts: [])
            guard let id = await persistAgentMessage(carrier) else { return }
            carrier.dbMessageId = id
            agentHistory.append(carrier)
            _ = await ChatStore.shared.updateMessageErrorInfo(messageId: id, errorInfo: error)
        }
    }
}
