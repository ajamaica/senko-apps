import Foundation

private let logger = AppLogger(category: "AIChatVM")
private let retryLog = AppLogger(category: "RetryDiag")

// MARK: - Retry, delete, re-run from a tool block, edit

extension AIChatViewModel {
    /// Re-runs from a user message: everything after it goes from the screen,
    /// the model history and the database, then a new reply streams in.
    /// `replacementAttachments` swaps that message's files first.
    func retryFromMessage(_ messageId: UUID, replacementAttachments: [InputAttachment]? = nil) {
        // Refused while the queue waits after a Stop: its turn starts in a moment, and a chat runs one turn.
        guard !isProcessing, !isAwaitingQueueResume else { return }
        // A retry, not a new send (keeps the keyboard down).
        turnStartedByRetry = true
        // Holds back a sync reload that would rebuild the chat from a
        // half-truncated database and lose the retried message.
        beginTruncation()
        guard let index = userMessageIndex(messageId) else {
            isTruncatingForRetry = false
            return
        }
        if index + 1 < messages.count { messages.removeSubrange((index + 1)...) }
        publishCut()
        retryLog.info("[RetryDiag] retryFromMessage truncated userIdx=\(index) messagesCount=\(self.messages.count)")

        let bubble = messages[...index].filter { $0.role == .user }.count
        var keep = HistoryCut.throughBubble(bubble, in: agentHistory, isBubble: Self.isUserBubbleEntry) ?? {
            // Screen and history disagree: keep everything (too much context
            // is recoverable; cutting the wrong place is not).
            logger.error("[RetryDiag] retryFromMessage anchor NOT FOUND (targetUserCount=\(bubble), history=\(self.agentHistory.count)) — keeping full history")
            return agentHistory.count - 1
        }()
        if keep + 1 < agentHistory.count { agentHistory.removeSubrange((keep + 1)...) }

        if let replacements = replacementAttachments, !replacements.isEmpty {
            replaceAttachments(of: index, historyEntry: &keep, with: replacements)
        }

        logger.info("[DeleteAfter] resend path: sid=\(sessionId?.prefix(8) ?? "nil") keepCount=\(self.agentHistory.count) hasMarker=\(self.cachedLatestMarker != nil)")
        truncateStoredMessages(keeping: agentHistory.count)
        rebuildToolSnapshotsFromMessages()
        launchRerunAgentLoop(label: "retryFromMessage")
    }

    /// Deletes a user message and everything after it. Only a cut at a whole
    /// turn is safe: an arbitrary cut could strand a tool call without its
    /// result, which every provider rejects. The history then ends on the
    /// previous reply.
    func deleteFromMessage(_ messageId: UUID) {
        // Refused while the queue waits after a Stop, so a queued prompt never loses its bubble.
        guard !isProcessing, !isAwaitingQueueResume else { return }
        // No turn follows to keep reloads suppressed, so the guard stays up
        // until the database delete has landed.
        beginTruncation()
        guard let index = userMessageIndex(messageId) else {
            isTruncatingForRetry = false
            return
        }
        let deleted = messages.count - index
        messages.removeSubrange(index...)
        publishCut()

        // The deleted bubble is the one after those still on screen. Deleting
        // the first one legitimately keeps nothing (-1).
        let surviving = messages.filter { $0.role == .user }.count
        let keep = HistoryCut.beforeBubble(surviving + 1, in: agentHistory, isBubble: Self.isUserBubbleEntry) ?? {
            logger.error("[DeleteDiag] deleteFromMessage anchor NOT FOUND (keepUserCount=\(surviving), history=\(self.agentHistory.count)) — keeping full history")
            return agentHistory.count - 1
        }()
        if keep + 1 < agentHistory.count { agentHistory.removeSubrange((keep + 1)...) }
        logger.info("[DeleteDiag] deleteFromMessage idx=\(index) deleted=\(deleted) messagesLeft=\(self.messages.count) historyLeft=\(self.agentHistory.count)")

        truncateStoredMessages(keeping: agentHistory.count)
        rebuildToolSnapshotsFromMessages()
    }

    /// Re-runs from just before a tool call: earlier blocks of that turn stay
    /// and the model decides again from there. Anchored on the call's id, so
    /// it holds however the turn's entries map onto the screen. A tool block
    /// that opens its turn re-runs the whole turn instead.
    func retryFromToolBlock(blockId: UUID) {
        guard !isProcessing, !isAwaitingQueueResume,
              let turn = messages.firstIndex(where: { $0.role == .assistant && $0.blocks.contains { $0.id == blockId } }),
              let blockIndex = messages[turn].blocks.firstIndex(where: { $0.id == blockId }),
              let toolUseId = messages[turn].blocks[blockIndex].toolUseId, !toolUseId.isEmpty else { return }

        guard ToolBlockRerun.hasContent(before: blockIndex, in: messages[turn].blocks) else {
            if let user = messages[..<turn].lastIndex(where: { $0.role == .user }) {
                logger.info("[RerunToolBlock] degenerate → retryFromMessage(precedingUser) tuId=\(toolUseId.prefix(12))")
                retryFromMessage(messages[user].id)
            } else {
                rerunWholeTurn(at: turn, toolUseId: toolUseId)
            }
            return
        }
        canResume = false
        userDidCancel = false

        // Screen: keep the blocks before the call, drop every later message.
        let blocks = messages[turn].blocks
        messages[turn].blocks = Array(blocks[..<blockIndex])
        if turn + 1 < messages.count { messages.removeSubrange((turn + 1)...) }
        publishCut()
        retrySnapshotReloadSignal.send()
        retryLog.info("[RetryDiag] blocks truncated asstMsgIdx=\(turn) blockIdx=\(blockIndex) remainingBlocks=\(self.messages[turn].blocks.count) messagesCount=\(self.messages.count)")

        // History: trim the entry that issued the call to before it, drop later entries.
        guard let cut = HistoryCut.toolUse(toolUseId, in: agentHistory) else {
            // A block on screen implies its call is in the history; stop rather than half-apply.
            logger.warning("[RerunToolBlock] toolUseId \(toolUseId.prefix(12)) not found in agentHistory — aborting sub-message cut")
            return
        }
        // One screen message can map to many history entries, so the two index pairs are logged side by side.
        retryLog.info("[RetryDiag] sub-cut anchor tuId=\(toolUseId.prefix(12)) UI(asstMsgIdx=\(turn) blockIdx=\(blockIndex) blocks=\(self.messages[turn].blocks.count)) history(entryIdx=\(cut.entry) partIdx=\(cut.part) entryParts=\(self.agentHistory[cut.entry].parts.count) totalEntries=\(self.agentHistory.count))")
        dumpHistoryPairing("subcut-BEFORE entryIdx=\(cut.entry) partIdx=\(cut.part) targetTU=\(toolUseId.prefix(8))")
        let partsBefore = agentHistory[cut.entry].parts.count
        AppLogger(category: "PairDiag").info("[PairDiag] subcut removes entry[\(cut.entry)].parts[\(cut.part)...]: [\(Self.partSummary(agentHistory[cut.entry].parts[cut.part...]))]")
        agentHistory[cut.entry].parts.removeSubrange(cut.part...)
        let droppedEntries = agentHistory.count - (cut.entry + 1)
        if droppedEntries > 0 { agentHistory.removeSubrange((cut.entry + 1)...) }
        let trimmed = agentHistory[cut.entry]
        retryLog.info("[RetryDiag] sub-cut applied entry[\(cut.entry)] parts \(partsBefore)→\(trimmed.parts.count), droppedTrailingEntries=\(max(droppedEntries, 0)), newHistoryCount=\(self.agentHistory.count), trimmedRowDbId=\(trimmed.dbMessageId?.prefix(8) ?? "nil")")
        // ORPHANS here would mean the cut stranded a tool result in a kept entry.
        dumpHistoryPairing("subcut-AFTER")

        // Database: drop later rows, then rewrite the trimmed row. The entry is
        // captured now: the re-run below can shrink the history while this waits.
        let keepCount = agentHistory.count
        logger.info("[RerunToolBlock] sub-message cut tuId=\(toolUseId.prefix(12)) keepCount=\(keepCount) trimmedRow=\(trimmed.dbMessageId?.prefix(8) ?? "nil")")
        if let sessionId {
            Task {
                await ChatStore.shared.deleteMessagesAfter(sessionId: sessionId, keepCount: keepCount)
                if let row = trimmed.dbMessageId {
                    let raw = await self.buildRawMessage(trimmed)
                    await ChatStore.shared.updateMessageParts(messageId: row, parts: raw?.parts ?? Self.textPartsOnly(trimmed.parts))
                }
            }
        }

        // Continue the trimmed turn rather than open a second reply under it.
        messages[turn].blocks.forEach(Self.cancelIfInFlight)
        rebuildToolSnapshotsFromMessages()
        launchRerunAgentLoop(label: "retryFromToolBlock", resumeAt: turn, resumeBlocks: blockIndex)
    }

    /// Adds a quoted snippet ("Add to Chat Input") to the draft, leaving the draft itself as typed.
    func appendToInputText(_ snippet: String) {
        if let text = ComposerText.appending(snippet, to: inputText) { inputText = text }
    }

    /// Puts a sent message back in the composer; the next send replaces it
    /// and re-runs from there. Its files are copied back from the chat's uploads.
    func editMessage(_ messageId: UUID) {
        guard !isProcessing, !isAwaitingQueueResume, let index = userMessageIndex(messageId) else { return }
        let message = messages[index]
        let text = ComposerText.editable(message.content)
        inputText = text
        editingMessageIndex = index
        if !message.attachments.isEmpty, let sid = sessionId {
            attachments = Self.restoreForEditing(message.attachments, uploads: Self.senkoUploadsDir(for: sid))
        }
        scrollToBottomSignal.send()
        logger.info("✏️ editMessage idx=\(index) text=\(text.count)ch attachments=\(message.attachments.count)")
    }

    func cancelEdit() {
        editingMessageIndex = nil
        inputText = ""
        attachments = []
        logger.info("✏️ cancelEdit")
    }

    // MARK: Helpers

    /// Keeps only snapshots still referenced by a tool block on screen.
    func rebuildToolSnapshotsFromMessages() {
        let byId = Dictionary(toolSnapshots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        toolSnapshots = messages.filter { $0.role == .assistant }.flatMap(\.blocks).compactMap { $0.toolUseId.flatMap { byId[$0] } }
    }

    /// The shared re-run start: shows the typing indicator at once on the reply
    /// the loop will run into — `resumeAt`, or a fresh placeholder appended
    /// here — then hands over to `startTurn`. Callers have already cut the
    /// screen, history and database.
    private func launchRerunAgentLoop(label: String, resumeAt: Int? = nil, resumeBlocks: Int? = nil) {
        retryLog.info("[RetryDiag] launchRerunAgentLoop called label=\(label) resumeAt=\(resumeAt.map(String.init) ?? "nil") resumeBlocks=\(resumeBlocks.map(String.init) ?? "nil") messagesCount=\(self.messages.count)")
        errorMessage = nil
        messages.last(where: { $0.role == .assistant })?.streamInterruptCount = 0
        let target: Int
        let committed: Int?
        if let resumeAt {
            if messages.indices.contains(resumeAt), messages[resumeAt].role == .assistant {
                messages[resumeAt].isAwaitingModelResponse = true
            } else {
                retryLog.warning("[RetryDiag] launchRerunAgentLoop SUSPECT resumeAt=\(resumeAt) inBounds=\(resumeAt < self.messages.count) isAssistant=\(resumeAt < self.messages.count && self.messages[resumeAt].role == .assistant) messagesCount=\(self.messages.count) — index may be off-by-one")
            }
            (target, committed) = (resumeAt, resumeBlocks)
        } else {
            let placeholder = ChatMessage(role: .assistant, content: "", blocks: [])
            placeholder.isAwaitingModelResponse = true
            messages.append(placeholder)
            (target, committed) = (messages.count - 1, 0)
        }
        isProcessing = true
        forceScrollToBottom.send()
        startTurn(label: label, resumingAt: target, committedBlocks: committed)
    }

    /// A turn with nothing before its first tool block and no user message
    /// before it (a chat that opens with a reply): drop the whole turn and
    /// what follows, then generate it afresh.
    private func rerunWholeTurn(at turn: Int, toolUseId: String) {
        canResume = false
        userDidCancel = false
        messages.removeSubrange(turn...)
        publishCut()
        retrySnapshotReloadSignal.send()
        retryLog.info("[RetryDiag] degenerate(noPrecedingUser) truncated asstMsgIdx=\(turn) messagesCount=\(self.messages.count)")
        if let entry = HistoryCut.toolUse(toolUseId, in: agentHistory)?.entry { agentHistory.removeSubrange(entry...) }
        let keepCount = agentHistory.count
        logger.info("[RerunToolBlock] degenerate (no precedingUser) → truncate from assistant start tuId=\(toolUseId.prefix(12)) keepCount=\(keepCount)")
        if let sessionId {
            Task { await ChatStore.shared.deleteMessagesAfter(sessionId: sessionId, keepCount: keepCount) }
        }
        rebuildToolSnapshotsFromMessages()
        launchRerunAgentLoop(label: "retryFromToolBlock")
    }

    /// The retried message's files are replaced: the history entry keeps its
    /// typed text and gets the new parts; the bubble shows the new files.
    private func replaceAttachments(of index: Int, historyEntry entry: inout Int, with replacements: [InputAttachment]) {
        let uploads = Self.senkoUploadsDir(for: sessionId ?? "draft")
        try? FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
        let (parts, metas) = processAttachments(replacements, uploadsDir: uploads, nowStr: ISO8601DateFormatter().string(from: Date()))
        Self.cleanupAttachmentFiles(replacements)
        if !agentHistory.isEmpty {
            agentHistory[entry].parts = agentHistory[entry].parts.filter { part in
                switch part {
                case .text(let text): return !text.contains("<user-attached-files>")
                case .imageData: return false
                default: return true
                }
            } + parts
        }
        messages[index].attachments = metas
        // The cell already cached its height; a new set of tiles must re-measure it.
        if !metas.isEmpty {
            NotificationCenter.default.post(name: .senkoUserAttachmentsMounted, object: messages[index].id)
        }
    }

    private func beginTruncation() {
        isTruncatingForRetry = true
        canResume = false
        userDidCancel = false
    }

    private func userMessageIndex(_ id: UUID) -> Int? {
        messages.firstIndex { $0.id == id && $0.role == .user }
    }

    /// The `$messages` sink publishes on a later tick; this clears the cut cells now.
    private func publishCut() {
        if !transitionSuspended { objectWillChange.send() }
    }

    /// Deletes stored rows past `count`, then lifts the truncation guard.
    private func truncateStoredMessages(keeping count: Int) {
        guard let sessionId else {
            isTruncatingForRetry = false
            return
        }
        Task { @MainActor [weak self] in
            await ChatStore.shared.deleteMessagesAfter(sessionId: sessionId, keepCount: count)
            self?.isTruncatingForRetry = false
        }
    }

    private static func cancelIfInFlight(_ block: AssistantBlock) {
        switch block.toolStatus {
        case .streaming, .running: block.toolStatus = .cancelled
        default: break
        }
    }

    /// The stored form of a trimmed entry when the full builder can't run
    /// (no session): only its text survives; images can be fetched again.
    private static func textPartsOnly(_ parts: [AgentContentPart]) -> [ContentPart] {
        parts.compactMap { if case .text(let text) = $0 { return .text(text) } else { return nil } }
    }

    private static func partSummary(_ parts: ArraySlice<AgentContentPart>) -> String {
        var described: [String] = []
        for part in parts {
            switch part {
            case .text(let text):
                described.append("text(\(text.count) chars)")
            case .toolUse(let id, let name, _):
                described.append("call \(name)#\(id.prefix(8))")
            case .toolResult(let id, _, _, _, _, _, _, _):
                described.append("result#\(id.prefix(8))")
            case .imageData:
                described.append("image")
            }
        }
        return described.joined(separator: ", ")
    }

    /// Copies a message's files from the chat's uploads back into the
    /// composer's cache (files no longer there are skipped).
    private static func restoreForEditing(_ metas: [AttachmentMeta], uploads: URL) -> [InputAttachment] {
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("InputAttachments")
        return metas.compactMap { meta in
            let name = (meta.path as NSString).lastPathComponent
            let source = uploads.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: source.path) else { return nil }
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            let copy = cache.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: source, to: copy)
            return InputAttachment(fileName: name, cacheURL: copy, kind: ComposerText.attachmentKind(forExtension: (name as NSString).pathExtension))
        }
    }
}
