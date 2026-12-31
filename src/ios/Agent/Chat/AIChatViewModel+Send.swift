import Foundation
import UIKit

private let logger = AppLogger(category: "AIChatVM")

// MARK: - Send

extension AIChatViewModel {
    /// Sends the composer: the bubble appears at once, then (in the turn's
    /// task) the chat is created if needed, files are saved and the user turn
    /// is built and stored before the agent loop runs. Near the context limit
    /// it first compacts or asks; editing a message replaces it and what follows.
    /// `byPerson`: the person sent it from this chat, which ends a checkout hold; an automation's message does not.
    func send(byPerson: Bool = false) {
        // A Shortcuts run still saving its cancellation keeps the slot.
        guard intentRun?.cancellationRequested != true || intentRun?.progress == nil else { return }
        // A real send ends any retry origin, so it can't suppress the next focus.
        turnStartedByRetry = false
        // Failed or still-loading chips are dropped; Send is disabled while any load.
        attachments.removeAll { $0.loadState != .ready }
        // Card actions taken since the last message ride along with typed text.
        if !isProcessing, !pendingCardActionNotes.isEmpty, !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            inputText = RichBlockNotes.prefixed(inputText, notes: pendingCardActionNotes)
            pendingCardActionNotes.removeAll()
        }
        if isAwaitingQueueResume, editingMessageIndex == nil {
            // Stopped with prompts queued: their turn starts in a moment, and this prompt joins them.
            enqueuePrompt(byPerson: byPerson)
            return
        }
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        logger.info("🔑DRAFT [vm=\(self.vmInstanceId)] send() text=\(text.count)ch attachments=\(files.count) isProcessing=\(self.isProcessing) sessionId=\(self.sessionId ?? "nil") draftId=\(self.draftId ?? "nil")")
        guard !text.isEmpty || !files.isEmpty, !isProcessing else {
            logger.warning("🔑DRAFT [vm=\(self.vmInstanceId)] send() GUARD FAILED — text.isEmpty=\(text.isEmpty) attachments.isEmpty=\(files.isEmpty) isProcessing=\(self.isProcessing)")
            return
        }
        // An edit sent while the queue waits after a Stop replaces this message and everything after it, the
        // queued prompts too: the wait is called off, the newest prompt goes back to the composer once this send
        // has gone out, and the others are dropped with their bubbles, so nothing hidden is stored or answered.
        var backToComposer: QueuedPrompt?
        if isAwaitingQueueResume {
            currentTask?.cancel()
            isAwaitingQueueResume = false
            let waiting = promptQueue
            promptQueue.removeAll()
            for prompt in waiting { messages.removeAll { $0.queuedPromptId == prompt.id } }
            backToComposer = waiting.last
            Self.cleanupAttachmentFiles(waiting.dropLast().flatMap(\.attachments))
        }
        if intentRun?.record.state != .running { intentRun = nil }
        // The previous reply keeps playing until the new one's first text.
        replySpeech.beginTurn()
        if !text.isEmpty {
            // Only a sent message records the composer mode, so a stray mic tap can't.
            SpeechRecognitionManager.saveInputModePreference(voiceUsedInComposition ? "voice" : "text")
            // Typed words feed the voice corrector (throttled, and only with consent).
            Task.detached(priority: .background) { await TypedVocabularyBuilder.shared.buildIfNeeded() }
        }
        let sourceNote = pendingTurnSourceNote
        pendingTurnSourceNote = nil
        // Held while the near-capacity question is open: compacting answers it after the edit, Cancel puts it back.
        heldQueuedPrompt = backToComposer
        guard contextAllowsSend(text: text, files: files, sourceNote: sourceNote, byPerson: byPerson) else { return }
        heldQueuedPrompt = nil

        SenkoHaptics.play(.lightTap)
        autoRetryAttempt = 0
        autoRetryCountdown = 0
        canResume = false
        committedBlockCount = 0
        prevCommittedBlockCount = 0
        userDidCancel = false
        inputText = ""
        if let edited = editingMessageIndex { replaceEditedMessage(at: edited) }
        // Tool blocks an interrupted reply left spinning stop spinning.
        for block in messages.filter({ $0.role == .assistant }).flatMap(\.blocks) {
            switch block.toolStatus {
            case .streaming, .running: block.toolStatus = .cancelled
            default: break
            }
        }

        // The bubble is born with its files' chips (their count fixes its
        // height), so it doesn't grow a second time when the uploads finish.
        let bubble = ChatMessage(role: .user, content: text)
        bubble.inputAttachments = files
        messages.append(bubble)
        endCheckoutHold(answersTap: byPerson ? browserTabPool.checkoutTap : nil)
        clearAttachments()
        if let prompt = backToComposer {
            inputText = prompt.text
            attachments = prompt.attachments
            pendingTurnSourceNote = prompt.sourceNote
        }
        scrollToBottomSignal.send()
        isProcessing = true
        errorMessage = nil
        logger.info("🔄SESSION [vm=\(self.vmInstanceId)] send started, session=\(self.sessionId ?? "nil")")

        startTurn(label: "send", taggedLoopLogs: false, prepare: { [weak self] in
            await self?.storeUserTurn(text: text, files: files, sourceNote: sourceNote, bubble: bubble)
        }, finish: { [weak self] in
            await self?.refreshStoredBaseline()
        })
    }

    /// What was said in a voice conversation goes out through the screen's `send`. False when it started no turn, which
    /// pauses the conversation. Nil, and nothing goes out, while the chat's browser covers the chat: it was said to
    /// someone else, and would end a checkout's hold (`BrowserTabPool.checkoutHold`).
    func sendSpoken(_ text: String, browserOpen: Bool, send: () -> Void) -> Bool? {
        guard !browserOpen else { return nil }
        guard !isProcessing, isReady, !text.isEmpty else { return false }
        inputText = text
        send()
        // Slash commands, the context-limit refusal and send()'s own guard start no turn; a turn sets isProcessing
        // before send() returns.
        return isProcessing
    }

    /// Near capacity: compacts first (shortcut sessions and auto-compact can't
    /// or needn't ask) or asks. The message waits in the pending-send fields
    /// meanwhile. False when the send stops here.
    private func contextAllowsSend(text: String, files: [InputAttachment], sourceNote: String?, byPerson: Bool) -> Bool {
        if skipCompactCheck {
            skipCompactCheck = false
            return true
        }
        guard checkContextBeforeSend() == .needsCompact else { return true }
        guard compactionCanRelieve() else {
            // The kept recent turns, prompt and tools alone reach the threshold:
            // compacting could not relieve it, so the model judges whether this fits.
            logger.info("[Context] Near capacity, but compaction cannot relieve it — sending as is")
            return true
        }
        let shortcut = sessionSource == "shortcut" || sessionSource == SessionSource.automation
        let onDevice = AppleAI.runsOnDevice(resolveCurrentEntry()?.model.id ?? selectedModel.id)
        pendingSendText = text
        // A send parked here is the person's unless the hand-off that made it says otherwise right after. This is the one
        // place a send is parked: any new park site must reset `pendingSendIsHandOff` too.
        pendingSendIsHandOff = false
        pendingSendAttachments = files
        pendingSendSourceNote = sourceNote
        pendingSendAnswersTap = byPerson ? browserTabPool.checkoutTap : nil
        inputText = ""
        attachments = []
        // An on-device model's window fills every few turns and compacting it
        // costs nothing, so it is not a question for the user. An edit is left
        // as it was: it follows the user's auto-compact setting like any model.
        if shortcut || autoCompactEnabled || (onDevice && editingMessageIndex == nil) {
            logger.info("[Context] Near capacity — auto-compacting (\(shortcut ? "shortcut session" : onDevice ? "on-device model" : "autoCompactEnabled"))")
            compactAndSend()
        } else {
            showCompactBeforeSendPrompt = true
            logger.info("[Context] Near capacity — prompting user to compact before send")
        }
        return false
    }

    /// The edited message and what follows leave the screen, the history and the database.
    private func replaceEditedMessage(at index: Int) {
        editingMessageIndex = nil
        if index < messages.count { messages.removeSubrange(index...) }
        let remaining = messages.filter { $0.role == .user }.count
        if let keep = HistoryCut.beforeEdited(remainingBubbles: remaining, in: agentHistory, isBubble: Self.isUserBubbleEntry) {
            if keep + 1 < agentHistory.count { agentHistory.removeSubrange((keep + 1)...) }
        } else {
            agentHistory.removeAll()
        }
        let keepCount = agentHistory.count
        logger.info("[DeleteAfter] edit path: sid=\(sessionId?.prefix(8) ?? "nil") keepCount=\(keepCount) hasMarker=\(self.cachedLatestMarker != nil)")
        if let sessionId {
            Task { await ChatStore.shared.deleteMessagesAfter(sessionId: sessionId, keepCount: keepCount) }
        }
        rebuildToolSnapshotsFromMessages()
        logger.info("✏️ send() edit applied: truncated to \(self.messages.count) messages, \(self.agentHistory.count) history entries")
    }

    /// The turn's first step: create the chat if this is a draft, save the
    /// files, build the user turn and store it (its row id goes back into
    /// the history so compaction can find it).
    private func storeUserTurn(text: String, files: [InputAttachment], sourceNote: String?, bubble: ChatMessage) async {
        await ensureSession()
        if let sid = sessionId, isProcessing, !isEmbedded {
            SessionActivityTracker.shared.setActive(sid, source: "vm=\(vmInstanceId) send/ensureSession draft→real")
        }
        let uploads = Self.senkoUploadsDir(for: sessionId ?? "unknown")
        try? FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let now = Date()

        // A reminder as the only text would stop an attachment-only turn counting as a bubble.
        let note = sourceNote ?? WebhookRouter.note(for: text, fileNames: files.map(\.fileName))
        var parts: [AgentContentPart] = note.flatMap { text.isEmpty ? nil : [.text($0)] } ?? []
        var metas: [AttachmentMeta] = []
        let limit = Self.kImageContextKeepCount
        var inlined = 0
        var inlinedBytes = 0
        var uploadedImages = 0
        logger.info("📎[SEND-ASYNC] Processing \(files.count) attachments, imageBudget=\(limit) byteBudget=\(Self.kMessageImageMaxBytes)")
        for (index, file) in files.enumerated() {
            guard let upload = Self.upload(file, index: index, to: uploads, fallbackDate: now, tag: "SEND-ASYNC") else { continue }
            metas.append(upload.meta)
            if file.kind == .image { uploadedImages += 1 }
            guard let data = upload.imageData else { continue }
            let path = upload.meta.path
            guard inlined < limit else {
                parts.append(.text(Self.imagePlaceholderText(data: data, originalPath: path, snapshotPath: nil)))
                logger.info("📎[SEND-ASYNC]   image \(index) not inlined (count budget \(limit) exhausted), placeholder instead")
                continue
            }
            // Resized to 2000 px, then compressed toward the per-image budget.
            let resized = await MainActor.run { Self.resizedImageData(data, maxLongEdge: 2000) } ?? data
            let final = await MainActor.run { Self.compressedImageDataUnderBudget(resized, targetMaxBytes: Self.kPerImageMaxBytes).data }
            switch UserTurnParts.decide(.send, original: data.count, final: final.count, ext: file.cacheURL.pathExtension.lowercased(),
                                        inlined: inlined, inlinedBytes: inlinedBytes, countLimit: limit, byteLimit: Self.kMessageImageMaxBytes) {
            case .inline(let mime):
                parts += UserTurnParts.inlined(final, mime: mime, path: path)
                inlined += 1
                inlinedBytes += final.count
                let oversize = final.count > Self.kPerImageMaxBytes
                logger.info("📎[SEND-ASYNC]   image \(inlined)/\(limit) inlined: orig=\(data.count) resized=\(resized.count) final=\(final.count) cumulative=\(inlinedBytes)/\(Self.kMessageImageMaxBytes) mime=\(mime) stillOversize=\(oversize)")
                if oversize {
                    logger.warning("📎[SEND-ASYNC]   image \(index) still over per-image budget after compression ladder — Provider may 413; sent anyway")
                }
            case .placeholder:
                // The message would pass its image budget (a 413 for all of it); the file stays readable.
                parts.append(.text(Self.imagePlaceholderText(data: data, originalPath: path, snapshotPath: nil)))
                logger.warning("📎[SEND-ASYNC]   image \(index) dropped to placeholder — cumulative \(inlinedBytes) + this \(final.count) > \(Self.kMessageImageMaxBytes) message budget")
            }
        }
        Self.cleanupAttachmentFiles(files)

        // The tiles arrive after the bubble was inserted: invalidate its cached height.
        await MainActor.run {
            bubble.attachments = metas
            if !metas.isEmpty { NotificationCenter.default.post(name: .senkoUserAttachmentsMounted, object: bubble.id) }
        }
        if let listing = UserTurnParts.filesBlock(metas, stamped: formatter.string(from: now)) { parts.append(listing) }
        if let reminder = UserTurnParts.omittedImagesReminder(inlined: inlined, images: uploadedImages, limit: limit) {
            parts.append(reminder)
        }
        if !text.isEmpty { parts.append(.text(PromptTags.neutralizeUserText(text))) }

        let turn = AgentMessage(role: .user, parts: parts)
        let index = agentHistory.count
        agentHistory.append(turn)
        if let row = await persistAgentMessage(turn), index < agentHistory.count {
            agentHistory[index].dbMessageId = row
        }
    }

    /// Re-reads the stored order after the turn, so a sync fetch doesn't take
    /// this chat's own new rows for remote ones (or a fake reorder).
    private func refreshStoredBaseline() async {
        guard let sid = sessionId else { return }
        let rows = await ChatStore.shared.loadMessages(sessionId: sid)
        lastKnownDbSortOrder = rows.last?.sortOrder ?? lastKnownDbSortOrder
        lastKnownDbCount = rows.count
        lastKnownDbOrderHash = Self.computeOrderHash(of: rows)
    }
}
