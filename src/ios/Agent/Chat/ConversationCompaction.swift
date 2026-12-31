import Foundation

extension AIChatViewModel {
    static var summaryProvider: (ModelEntry) async throws -> any LLMProvider = { try await makeLLMProvider(for: $0) }
    static var summaryTimeLimit: (Int) -> TimeInterval = CompactionMath.timeLimit(transcriptCharacters:)
    static var compactSourceRule: String { CompactionMath.sourceRule }
    static func compactSummaryWrappedText(_ text: String, continuing: Bool = false) -> String {
        CompactionMath.wrappedSummary(text, continuing: continuing)
    }
    static func compactSummaryUserMessage(_ text: String, midRun: Bool = false) -> String {
        CompactionMath.summaryUserMessage(text, midRun: midRun)
    }

    /// An on-device model's reply limit, for `ContextPolicy`; nil for any other
    /// model, whose compact line stays as it was.
    func onDeviceOutputCap(_ model: LLMModel) -> Int? {
        AppleAI.runsOnDevice(model.id) ? model.maxOutputTokens : nil
    }

    func checkContextBeforeSend() -> ContextPolicy.CheckResult {
        guard let entry = resolveCurrentEntry() else { return .ok }
        let window = effectiveContextWindow(for: entry.model)
        guard window != 0 else { return .ok }
        return ContextPolicy(contextWindow: window, outputCap: onDeviceOutputCap(entry.model)).check(estimatedTokens: measuredContextTokens())
    }

    func compactionCanRelieve() -> Bool {
        guard let entry = resolveCurrentEntry() else { return true }
        let threshold = ContextPolicy(contextWindow: effectiveContextWindow(for: entry.model), outputCap: onDeviceOutputCap(entry.model)).compactThreshold
        guard threshold > 0, let anchor = agentHistory.last(where: { $0.dbMessageId != nil })?.dbMessageId else { return true }
        // Ask the existing history builder what a fold through the last saved
        // entry would retain. Restore the real marker before returning; this
        // calculation neither suspends nor writes a marker to the store.
        let saved = cachedLatestMarker
        defer { cachedLatestMarker = saved }
        cachedLatestMarker = CompactMarker(id: "prospective-compaction", sessionId: sessionId ?? "", summary: "",
            firstKeptSortOrder: 0, compactedCount: 0, createdAt: Date(), uiBoundarySortOrder: nil,
            boundaryMessageId: nil, firstKeptMessageId: nil, lastCompactedMessageId: anchor, version: 2)
        return measuredContextTokens() < threshold
    }

    func compactAndSend() {
        showCompactBeforeSendPrompt = false
        let handOff = pendingSendIsHandOff
        pendingSendIsHandOff = false
        let prompt = QueuedPrompt(text: pendingSendText ?? "", attachments: pendingSendAttachments,
                                  sourceNote: pendingSendSourceNote, answersTap: pendingSendAnswersTap)
        pendingSendAnswersTap = nil
        pendingSendText = nil
        pendingSendAttachments = []
        pendingSendSourceNote = nil
        promptQueue.append(prompt)
        let bubble = ChatMessage(role: .user, content: prompt.text, isQueued: true)
        bubble.queuedPromptId = prompt.id
        bubble.inputAttachments = prompt.attachments
        messages.append(bubble)
        scrollToBottomSignal.send()
        let eligible = messages.filter { CompactPlan.counts($0, queuedToo: false) }
        guard eligible.count >= 2, let boundary = eligible.last?.id else {
            promptQueue.removeAll { $0.id == prompt.id }
            messages.removeAll { $0.id == bubble.id }
            if handOff {
                // A hand-off is sent as is, around the person's composer, which stays theirs.
                let draft = inputText, files = attachments, notes = pendingCardActionNotes, source = pendingTurnSourceNote
                attachments = []
                pendingCardActionNotes = []
                pendingTurnSourceNote = prompt.sourceNote
                inputText = prompt.text
                skipCompactCheck = true
                send()
                inputText = draft
                attachments = files
                pendingCardActionNotes = notes + pendingCardActionNotes
                pendingTurnSourceNote = source
                return
            }
            inputText = prompt.text
            attachments = prompt.attachments
            pendingTurnSourceNote = prompt.sourceNote
            skipCompactCheck = true
            let held = heldQueuedPrompt
            heldQueuedPrompt = nil
            send(byPerson: prompt.answersTap == browserTabPool.checkoutTap)
            // A prompt an edit set aside during the queue wait comes back to the composer once the edit went out.
            if let held {
                inputText = held.text
                attachments = held.attachments
                pendingTurnSourceNote = held.sourceNote
            }
            return
        }
        // A prompt an edit set aside during the queue wait is answered after it, in order.
        if let held = heldQueuedPrompt {
            heldQueuedPrompt = nil
            appendQueuedBubble(for: held)
        }
        compactTask = Task {
            _ = await compactBefore(boundary)
            if !Task.isCancelled { schedulePostCompactDrain() }
        }
    }

    func schedulePostCompactDrain() {
        guard !promptQueue.isEmpty, !postCompactDrainPending else { return }
        postCompactDrainPending = true
        currentTask = Task {
            defer { postCompactDrainPending = false }
            isProcessing = true
            beginBackgroundProcessing()
            await drainQueuedPrompts()
            if !Task.isCancelled {
                isProcessing = false
                endBackgroundProcessing()
            }
        }
    }

    func cancelCompactBeforeSend() {
        showCompactBeforeSendPrompt = false
        pendingSendAnswersTap = nil
        if pendingSendIsHandOff {
            // The main chat's task is dropped; the composer is the person's and stays as it is.
            pendingSendIsHandOff = false
            pendingSendText = nil
            pendingSendAttachments = []
            pendingSendSourceNote = nil
            return
        }
        inputText = pendingSendText ?? ""
        attachments = pendingSendAttachments
        pendingTurnSourceNote = pendingSendSourceNote
        pendingSendText = nil
        pendingSendAttachments = []
        pendingSendSourceNote = nil
        // An edit sent during the queue wait after a Stop is not going out: the queued prompt it set aside goes
        // back in the queue with its files and source note, and the queue's turn runs as the Stop had planned.
        if let held = heldQueuedPrompt {
            heldQueuedPrompt = nil
            appendQueuedBubble(for: held)
            resumeQueueAfterCancel()
        }
    }

    /// Puts `prompt` at the end of the queue with its dashed bubble.
    private func appendQueuedBubble(for prompt: QueuedPrompt) {
        promptQueue.append(prompt)
        let bubble = ChatMessage(role: .user, content: prompt.text, isQueued: true)
        bubble.queuedPromptId = prompt.id
        bubble.inputAttachments = prompt.attachments
        messages.append(bubble)
    }

    func compactAll() {
        // While the queue waits after a Stop its turn is about to run: compacting now would race it.
        guard !isProcessing, !isAwaitingQueueResume else { appendCompactionNotice("Cannot compact while processing."); return }
        let eligible = messages.filter { CompactPlan.counts($0) }
        guard eligible.count >= 2, let id = eligible.last?.id else {
            appendCompactionNotice("Not enough messages to compact.")
            return
        }
        compactTask = Task { _ = await compactBefore(id) }
    }

    func revertCompact() async {
        guard let sessionId else { return }
        guard !isProcessing else {
            appendCompactionNotice("Cannot revert compact while a response is in progress.", icon: "arrow.uturn.backward")
            return
        }
        guard let marker = cachedLatestMarker else {
            appendCompactionNotice("Nothing to revert — no compact marker on this session.", icon: "arrow.uturn.backward")
            return
        }
        guard await ChatStore.shared.deleteCompactMarker(id: marker.id) else {
            appendCompactionNotice("Revert failed: marker not found in DB.", icon: "arrow.uturn.backward")
            return
        }
        cachedLatestMarker = await ChatStore.shared.latestCompactMarker(sessionId: sessionId)
        await loadSession()
    }

    @discardableResult
    func compactBefore(_ id: UUID, includesBoundary: Bool = false, allowDuringProcessing: Bool = false) async -> Bool {
        guard !isProcessing || allowDuringProcessing else { appendCompactionNotice("Cannot compact while processing."); return false }
        guard !isCompacting, let sessionId, let chosen = messages.firstIndex(where: { $0.id == id }), chosen > 0,
              allowDuringProcessing || messages[..<chosen].contains(where: { CompactPlan.counts($0) }) else { return false }
        let rows = await ChatStore.shared.loadMessages(sessionId: sessionId)
        let boundary = CompactPlan.boundaryRow(sortOrder: messages[chosen].sourceSortOrder, rows: rows, history: agentHistory)
        let end: Int
        if let dbID = boundary.id, let index = agentHistory.firstIndex(where: { $0.dbMessageId == dbID }) {
            // A message of this session chosen by the user ("Compact Above")
            // folds up to its own entry, not to the end of the history. The
            // loop's compaction always folds everything stored.
            let live = boundary.fromSortOrder || allowDuringProcessing ? nil
                : CompactPlan.liveBoundary(chosenIndex: chosen, messages: messages, history: agentHistory, isBubble: Self.isUserBubbleEntry)
            end = live.map { min($0, index) + 1 } ?? index + 1
        } else if includesBoundary {
            end = agentHistory.count
        } else {
            appendCompactionNotice("Cannot compact: boundary not in memory history.")
            return false
        }
        let processingAtStart = isProcessing
        isCompacting = true
        isProcessing = true
        messages.removeAll { $0.role == .systemInfo && $0.systemIcon == "arrow.down.right.and.arrow.up.left" }
        let status = appendCompactionNotice("Compacting conversation...")
        status.isCompactLoading = true
        defer {
            status.isCompactLoading = false
            isCompacting = false
            // A Stop during the loop's own compaction has already ended the
            // turn; putting the flag back would show a run that is gone.
            isProcessing = processingAtStart && !userDidCancel
            compactTask = nil
        }
        let start: Int
        switch CompactPlan.start(after: cachedLatestMarker, history: agentHistory, endExclusive: end) {
        case .from(let index, _): start = index
        case .alreadyCovered:
            status.content = AppLocalized("Already compacted up to this point.")
            return false
        }
        guard start < end else { status.content = AppLocalized("Nothing to compact."); return false }
        var triedSegments = false
        do {
            try Task.checkCancellation()
            guard let entry = resolveCurrentEntry() else { throw ConversationSummaryFailure("no model available for summarization") }
            var summaryEntry = entry
            var providers: [String: any LLMProvider] = [:]
            var visitedModels: Set<String> = [entry.id]
            let config = ProviderConfigStore.shared
            let summaryGroup = AgentTurnRunner.fallbackGroup(for: entry, sessionId: sessionId)
                .flatMap { config.group(for: $0) }
            let folded = Array(agentHistory[start..<end])
            func summarize(_ portion: [AgentMessage], previous: String?, depth: Int) async throws -> String {
                try Task.checkCancellation()
                let transcript = SummaryTranscript.merging(previous: previous, into: SummaryTranscript.text(
                    portion, detailedRecentResults: processingAtStart ? SummaryTranscript.midRunDetailedResults : 0))
                do {
                    while true {
                        do {
                            let provider: any LLMProvider
                            if let cached = providers[summaryEntry.id] { provider = cached }
                            else {
                                provider = try await Self.summaryProvider(summaryEntry)
                                providers[summaryEntry.id] = provider
                            }
                            let stream = try await provider.streamMessage(
                                messages: [LLMMessage(role: .user, content: Self.compactSummaryUserMessage(transcript, midRun: processingAtStart))],
                                systemPrompt: CompactionPrompt.system(midRun: processingAtStart),
                                maxTokens: CompactionPrompt.maxOutputTokens(window: effectiveContextWindow(for: summaryEntry.model),
                                    transcriptCharacters: transcript.count, modelCap: summaryEntry.model.maxOutputTokens, depth: depth),
                                temperature: nil)
                            var text = ""
                            for try await chunk in stream {
                                try Task.checkCancellation()
                                if case .text(let delta) = chunk {
                                    text += delta
                                    status.content = String(format: AppLocalized("Compacting conversation... (%lld chars)"), text.count)
                                }
                            }
                            try Task.checkCancellation()
                            let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !result.isEmpty else { throw ConversationSummaryFailure("LLM returned empty summary") }
                            return result
                        } catch {
                            try Task.checkCancellation()
                            guard CompactionMath.summaryMovesToNextModel(after: error),
                                  !AppleAI.runsOnDevice(summaryEntry.model.id), let group = summaryGroup,
                                  let id = ModelGroupRouter.nextFallback(group: group, currentEntryId: summaryEntry.id, store: config),
                                  !visitedModels.contains(id), let next = config.entry(for: id) else { throw error }
                            visitedModels.insert(id)
                            summaryEntry = next
                        }
                    }
                } catch {
                    try Task.checkCancellation()
                    guard depth < 3, portion.count >= 2, CompactionMath.isSegmentRetryable(error) else { throw error }
                    triedSegments = true
                    let half = portion.count / 2
                    status.content = String(format: AppLocalized("Retry segments %lld+%lld…"), half, portion.count - half)
                    let first = try await summarize(Array(portion[..<half]), previous: previous, depth: depth + 1)
                    let second = try await summarize(Array(portion[half...]), previous: nil, depth: depth + 1)
                    return first + "\n\n" + second
                }
            }
            let previous = cachedLatestMarker?.summary
            let transcript = SummaryTranscript.merging(previous: previous, into: SummaryTranscript.text(
                folded, detailedRecentResults: processingAtStart ? SummaryTranscript.midRunDetailedResults : 0))
            // A model on the device writes a summary at a few tokens a second,
            // and no network can stall it: it gets the whole five minutes.
            let seconds = max(Self.summaryTimeLimit(transcript.count),
                              AppleAI.runsOnDevice(entry.model.id) ? CompactionMath.onDeviceTimeLimit : 0)
            let summary = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask { @MainActor in try await summarize(folded, previous: previous, depth: 0) }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                    throw ConversationSummaryTimeout(seconds: seconds)
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
            try Task.checkCancellation()
            // The summary took a while, and nothing stops the chat being cleared
            // or moved to another session meanwhile: the range folded is then gone.
            guard self.sessionId == sessionId, end <= agentHistory.count else {
                status.content = AppLocalized("Compaction cancelled.")
                return false
            }
            guard let anchor = CompactPlan.anchor(in: agentHistory, before: end, stored: Set(rows.map(\.id))) else {
                status.content = AppLocalized("Compaction failed: could not anchor marker to a persisted message.")
                return false
            }
            let pastEnd = (rows.last?.sortOrder ?? 0) + 1
            let marker = CompactMarker(id: UUID().uuidString, sessionId: sessionId, summary: summary,
                firstKeptSortOrder: pastEnd, compactedCount: end - start, createdAt: Date(), uiBoundarySortOrder: pastEnd,
                boundaryMessageId: nil, firstKeptMessageId: nil, lastCompactedMessageId: anchor.id, version: 2)
            await ChatStore.shared.insertCompactMarker(marker)
            cachedLatestMarker = marker
            messages.removeAll { $0.role == .compactDivider || ($0.role == .systemInfo && $0.systemIcon == "arrow.down.right.and.arrow.up.left") }
            let position = CompactPlan.dividerIndex(anchorSortOrder: rows.first { $0.id == anchor.id }?.sortOrder, messages: messages, chosen: id)
            let count = messages[..<position].filter { CompactPlan.counts($0) }.count
            let divider = ChatMessage(role: .compactDivider, content: String(format: AppLocalized("%lld messages compacted"), count))
            divider.compactSummary = summary
            messages.insert(divider, at: position)
            for message in messages[..<position] where message.role != .systemInfo && message.role != .compactDivider {
                message.isCompactedHistory = true
            }
            offloadContextIfNeeded(model: entry.model, lastContextTokens: 0, force: true)
            forceScrollToBottom.send()
            if !processingAtStart { schedulePostCompactDrain() }
            return true
        } catch {
            if Task.isCancelled || error is CancellationError {
                status.content = AppLocalized("Compaction cancelled.")
            } else if let timeout = error as? ConversationSummaryTimeout {
                status.content = String(format: AppLocalized("Compaction timed out after %lld seconds. Try again."), Int(timeout.seconds))
            } else {
                status.content = String(format: triedSegments ? AppLocalized("Compaction failed after retrying in segments: %@") : AppLocalized("Compaction failed: %@"), error.localizedDescription)
            }
            return false
        }
    }

    @discardableResult
    private func appendCompactionNotice(_ text: String.LocalizationValue, icon: String = "arrow.down.right.and.arrow.up.left") -> ChatMessage {
        let row = ChatMessage(role: .systemInfo, content: AppLocalized(text))
        row.systemIcon = icon
        messages.append(row)
        return row
    }
}

private struct ConversationSummaryFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct ConversationSummaryTimeout: Error {
    let seconds: TimeInterval
}
