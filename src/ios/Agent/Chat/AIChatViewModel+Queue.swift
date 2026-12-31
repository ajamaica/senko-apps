import Foundation
import UIKit

private let logger = AppLogger(category: "AIChatVM")

// MARK: - Prompts queued while a turn runs

extension AIChatViewModel {
    /// Sending while a turn runs: the prompt shows at once (dashed, with a
    /// withdraw button) and joins the queue the loop answers next.
    func enqueuePrompt(byPerson: Bool = false) {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        guard isProcessing || isAwaitingQueueResume, !(text.isEmpty && files.isEmpty) else { return }
        SenkoHaptics.play(.lightTap)

        let prompt = QueuedPrompt(text: text, attachments: files, answersTap: byPerson ? browserTabPool.checkoutTap : nil)
        promptQueue.append(prompt)
        let bubble = ChatMessage(role: .user, content: text, isQueued: true)
        bubble.queuedPromptId = prompt.id
        bubble.inputAttachments = files
        messages.append(bubble)
        scrollToBottomSignal.send()
        // The files stay on disk; they are saved into the chat when the prompt runs.
        inputText = ""
        attachments = []

        logger.info("📨[QUEUE] Prompt queued: \(text.count) chars, \(files.count) attachment(s), queue size \(self.promptQueue.count)")
        logger.info("📨[QUEUE] Queued prompt id=\(prompt.id.uuidString.prefix(8)) chars=\(text.count)")
        dumpQueueSnapshot("after enqueue")
    }

    /// Takes a queued prompt back before the loop reaches it.
    func withdrawQueuedMessage(_ messageId: UUID) {
        guard let bubble = messages.first(where: { $0.id == messageId }), bubble.isQueued, let promptId = bubble.queuedPromptId else { return }
        promptQueue.removeAll { $0.id == promptId }
        messages.removeAll { $0.id == messageId }
        logger.info("📨[QUEUE] Queued prompt withdrawn, queue size \(self.promptQueue.count)")
    }

    /// Answers prompts still queued when a turn ends. Only one drain runs at a
    /// time: after a Stop, the resume task's drain would otherwise race the
    /// stopped task's and send every queued turn twice. (Also used by
    /// `compactAndSend`.)
    func drainQueuedPrompts() async {
        guard !isDrainingQueue else {
            logger.info("📨[DRAIN] Already draining in another task — skipping duplicate drain")
            return
        }
        isDrainingQueue = true
        defer { isDrainingQueue = false }
        await drainQueue()
    }

    /// Each pass takes the whole queue as one user turn and runs the loop on
    /// it. A cancelled task leaves the queue for the resume task; a failure
    /// stops the drain. Prompts that arrive during the last reply are caught
    /// after one yield.
    private func drainQueue() async {
        while !userDidCancel && !promptQueue.isEmpty {
            if Task.isCancelled {
                logger.info("📨[DRAIN] Task cancelled — \(self.promptQueue.count) prompt(s) stay queued for the resume task")
                break
            }
            let prompts = takeQueue()
            logger.info("📨[DRAIN] Draining \(prompts.count) queued prompt(s)")
            scrollToBottomSignal.send()
            // One stored user message per prompt, in order, as their bubbles show; one reply answers them all.
            for prompt in prompts {
                let parts = queuedParts([prompt])
                guard !parts.isEmpty else { continue }
                endCheckoutHold(answersTap: prompt.answersTap)
                await appendStoredEntry(AgentMessage(role: .user, parts: parts))
            }
            do {
                try await runAgentLoop()
            } catch is CancellationError {
                logger.info("Agent loop (queued-drain) cancelled")
                handleUserCancelledCleanup()
                break
            } catch {
                presentQueuedFailure(error)
                break
            }
        }
        await Task.yield()
        if !Task.isCancelled && !userDidCancel && !promptQueue.isEmpty {
            logger.info("📨[DRAIN] Late arrivals after yield: \(self.promptQueue.count)")
            // The inner loop, so this pass's own reentrancy guard doesn't stop it.
            await drainQueue()
        }
    }

    /// Prompts queued during a turn, once its tools have settled into a
    /// final reply, become one new user turn with its own reply — never folded
    /// into a tool result, where the model read them as part of the previous
    /// task. True when a turn was added; `msgIdx` and `committedBlockCount`
    /// then point at the new reply. The finished reply is already stored.
    func injectQueuedPromptsAsNewTurn(msgIdx: inout Int, committedBlockCount: inout Int, turnUsage: TokenUsage) async -> Bool {
        guard !promptQueue.isEmpty else { return false }
        let prompts = takeQueue()
        let parts = queuedParts(prompts)
        // Empty prompts would make an empty user message, which providers reject.
        guard !parts.isEmpty else {
            logger.warning("injectQueuedPromptsAsNewTurn: \(prompts.count) queued prompt(s) produced no content, skipping")
            return false
        }
        prompts.forEach { endCheckoutHold(answersTap: $0.answersTap) }
        // Interrupting right after a tool result: without a reply in between,
        // the two user entries would merge and the prompt would read as the
        // tool's context. The bridge text must stay identical to
        // RawMessage.internalBridgeText, which keeps it off screen on reload.
        if agentHistory.last?.role == .user {
            await appendStoredEntry(AgentMessage(role: .assistant, parts: [.text(RawMessage.internalBridgeText)]))
        }
        await appendStoredEntry(AgentMessage(role: .user, parts: parts))
        if msgIdx < messages.count {
            let finished = messages[msgIdx]
            for block in finished.blocks where block.kind == .text && !block.content.isEmpty {
                block.cachedMarkdown = MarkdownContent(prepareMarkdownForRender(block.content))
                cacheAttributedString(for: block)
            }
            finished.isAwaitingModelResponse = false
            finished.usage = turnUsage
        }
        // The answer gets its own reply below the queued prompt.
        messages.append(ChatMessage(role: .assistant, content: "", blocks: []))
        msgIdx = messages.count - 1
        committedBlockCount = 0
        self.committedBlockCount = 0
        scrollToBottomSignal.send()
        logger.info("Injected \(prompts.count) queued prompt(s) as new turn after tool loop, new msgIdx=\(msgIdx)")
        return true
    }

    /// Empties the queue; its bubbles stop being dashed (and lose the withdraw button).
    private func takeQueue() -> [QueuedPrompt] {
        let prompts = promptQueue
        promptQueue.removeAll()
        let ids = Set(prompts.map(\.id))
        for bubble in messages where bubble.isQueued {
            if let id = bubble.queuedPromptId, ids.contains(id) { bubble.isQueued = false }
        }
        return prompts
    }

    /// The queued prompts' turn. Their files are saved now; each bubble swaps
    /// its pending chips for the saved files (and re-measures, as its height changes).
    private func queuedParts(_ prompts: [QueuedPrompt]) -> [AgentContentPart] {
        let uploads = Self.senkoUploadsDir(for: sessionId ?? "unknown")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let now = formatter.string(from: Date())
        try? FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
        return QueuedTurn.parts(prompts) { prompt in
            let (parts, metas) = processAttachments(prompt.attachments, uploadsDir: uploads, nowStr: now)
            Self.cleanupAttachmentFiles(prompt.attachments)
            if let bubble = messages.first(where: { $0.queuedPromptId == prompt.id }) {
                bubble.attachments = metas
                bubble.inputAttachments = []
                NotificationCenter.default.post(name: .senkoUserAttachmentsMounted, object: bubble.id)
            }
            return parts
        }
    }

    /// Appends an entry and stores it, writing its row id back for compaction.
    private func appendStoredEntry(_ entry: AgentMessage) async {
        let index = agentHistory.count
        agentHistory.append(entry)
        if let row = await persistAgentMessage(entry), index < agentHistory.count { agentHistory[index].dbMessageId = row }
    }

    /// A queued turn's failure shows on the last reply (or the banner), with
    /// `[StreamError]` lines saying which, to trace errors that lost their bubble.
    private func presentQueuedFailure(_ error: Error) {
        let raw = String(describing: error)
        logger.error("Agent loop (queued-drain) error: \(Self.loggedErrorKind(error))")
        if userDidCancel {
            handleUserCancelledCleanup()
            return
        }
        let shown = Self.friendlyErrorMessage((error as? LocalizedError)?.errorDescription ?? raw)
        let streamLog = AppLogger(category: "StreamError")
        let tail = messages.suffix(3).map { "\($0.role)(\($0.blocks.count)blk err=\($0.error == nil ? "no" : "yes"))" }.joined(separator: " > ")
        streamLog.error("[StreamError] catch displayLen=\(shown.count) msgCount=\(self.messages.count) lastRole=\(self.messages.last.map { "\($0.role)" } ?? "nil") lastBlocks=\(self.messages.last?.blocks.count ?? -1) lastErr=\(self.messages.last?.error == nil ? "no" : "yes") tail=\(tail)")
        if let reply = messages.last(where: { $0.role == .assistant }) {
            reply.error = shown
            Task { await self.persistErrorInfo(shown) }
            streamLog.error("[StreamError] → bubble path (set last.error)")
        } else {
            reportTurnFailure(shown)
            streamLog.error("[StreamError] → banner path (carrier row + vm.errorMessage set)")
        }
    }
}
