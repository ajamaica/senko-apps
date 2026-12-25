import Foundation
import UIKit

private let logger = AppLogger(category: "AIChatVM")

// MARK: - Stop

extension AIChatViewModel {
    /// Stop: cancels the turn's task and everything it waits on (command,
    /// session slot, foreground and browser-takeover waits, cache keep-alive)
    /// and frees the UI at once. The reply's blocks are left to the cancelled
    /// task, which may still be writing them; its cleanup decides what stays.
    /// Prompts queued meanwhile keep running in a fresh task.
    func cancel() { cancel(resumingQueue: true) }

    /// `resumingQueue: false` (an editor detaching) leaves queued prompts
    /// queued instead of running them in a fresh task.
    func cancel(resumingQueue: Bool) {
        // Only a Stop that stops something leaves a cancellation behind for the turn's cleanup to read.
        let somethingRuns = isProcessing || isCompacting || isAwaitingQueueResume
        intentRun?.noteCancellation()
        let lastRole = messages.last.map { $0.role == .assistant ? "assistant" : "user" } ?? "nil"
        let lastBlocks = messages.last?.role == .assistant ? messages.last!.blocks.count : -1
        logger.info("⏹️ cancel() START session=\(self.sessionId ?? "nil") isProcessing=\(self.isProcessing) lastRole=\(lastRole) lastBlocks=\(lastBlocks) currentTask=\(self.currentTask != nil)")
        dumpCandidateState("cancel-START")
        // Queue and screen at Stop and half a second later: does a queued prompt that drains after Stop land on screen?
        dumpQueueSnapshot("stop-BEFORE")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.dumpQueueSnapshot("stop-AFTER+500ms") }

        isSuspended = false
        if let sid = sessionId { SessionConcurrencyManager.shared.cancelWait(sessionId: sid) }
        stopCurrentCommand()
        // Suspended waits are resumed so the cancellation can propagate through them.
        backgroundSuspended = false
        resumeOnce(&foregroundContinuation)
        browserTakeoverActive = false
        takeoverTimeoutTask?.cancel()
        takeoverTimeoutTask = nil
        resumeOnce(&takeoverContinuation)
        resumeOnce(&midActionTakeoverContinuation)
        if let observer = foregroundObserver {
            NotificationCenter.default.removeObserver(observer)
            foregroundObserver = nil
        }
        if somethingRuns { userDidCancel = true }
        // A reply being read aloud stops with its turn; other chats' speech is not this Stop's to end.
        replySpeech.stopForThisSession()
        markEditorRunsStopped()
        currentTask?.cancel()
        currentTask = nil
        isAwaitingQueueResume = false
        // A retry countdown on screen goes now, not when the cancelled task gets round to it.
        autoRetryAttempt = 0
        autoRetryCountdown = 0
        if let sid = sessionId {
            logger.info("⏹️ cancel() — ending cache keep-alive for sid=\(sid.prefix(8))")
            CacheKeepAliveManager.shared.cancelKeepAlive(sessionId: sid)
        }
        isProcessing = false
        if isCompacting {
            // The compact task's own cancellation handler updates its status.
            // Prompts waiting on it go back to the composer (the newest one's text and files).
            compactTask?.cancel()
            compactTask = nil
            let waiting = promptQueue
            for prompt in waiting { messages.removeAll { $0.queuedPromptId == prompt.id } }
            if let newest = waiting.last {
                inputText = newest.text
                attachments = newest.attachments
            }
            promptQueue.removeAll()
        }
        endBackgroundProcessing()
        if !resumingQueue, !promptQueue.isEmpty {
            logger.info("⏹️ cancel() — \(self.promptQueue.count) queued prompt(s) kept for later")
        } else if intentRun == nil, !promptQueue.isEmpty, !isCompacting {
            logger.info("⏹️ cancel() — \(self.promptQueue.count) queued prompt(s) remain, restarting drain")
            resumeQueueAfterCancel()
        }
    }

    private func resumeOnce(_ continuation: inout CheckedContinuation<Void, Never>?) {
        guard let waiting = continuation else { return }
        continuation = nil
        waiting.resume()
    }

    /// Prompts kept queued when an editor detached (`cancel(resumingQueue: false)`) run once the chat is idle again
    /// with its editor attached: nothing runs, compacts or waits on a Shortcut, and something is queued.
    func resumeQueueIfIdle() {
        guard !isProcessing, !isCompacting, !isDrainingQueue, intentRun == nil, !promptQueue.isEmpty else { return }
        logger.info("📨[DRAIN] \(self.promptQueue.count) queued prompt(s) waiting for the editor, resuming")
        resumeQueueAfterCancel()
    }

    /// The wait the queue's task gives the stopped turn before it runs.
    static var queueResumeSleep: (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }

    /// Runs the queued prompts in a fresh (uncancelled) task once the stopped
    /// one has had 200 ms to clean up. The conversation continues, so the
    /// "Interrupted — Resume" state is cleared rather than left over a live run.
    func resumeQueueAfterCancel() {
        isAwaitingQueueResume = true
        currentTask = Task { @MainActor [weak self] in
            // Held from here on, so a chat released during the wait still has its queue run.
            guard let self else { return }
            // The stopped turn gets a moment to finish writing.
            try? await AIChatViewModel.queueResumeSleep(200_000_000)
            // Cancelled meanwhile (a second Stop, or an edit sent): whoever cancelled owns the chat's state now.
            guard !Task.isCancelled else { return }
            self.isAwaitingQueueResume = false
            self.handleUserCancelledCleanup()
            self.userDidCancel = false
            self.canResume = false
            self.isProcessing = true
            self.beginBackgroundProcessing()
            logger.info("⏹️ Queue resume after Stop: \(self.promptQueue.count) queued prompt(s) to run")
            await self.drainQueuedPrompts()
            if Task.isCancelled {
                // A second Stop came while the queued turn ran, and it has set the state.
                logger.info("⏹️ Queue resume was cancelled, session=\(self.sessionId ?? "nil")")
                return
            }
            if let sid = self.sessionId {
                let rows = await ChatStore.shared.loadMessages(sessionId: sid)
                if let last = rows.last { self.lastKnownDbSortOrder = last.sortOrder }
                self.lastKnownDbCount = rows.count
                self.lastKnownDbOrderHash = Self.computeOrderHash(of: rows)
            }
            self.isProcessing = false
            self.endBackgroundProcessing()
        }
    }

    /// Run by the stopped turn once its loop has stopped writing (and by the
    /// queue resume). After a user Stop, keeps what was shown and makes the
    /// chat resumable — see `StopCleanup` for the cases. Any other
    /// cancellation (e.g. the session slot) only drops an empty reply.
    func handleUserCancelledCleanup() {
        let lastIsReply = messages.last?.role == .assistant
        let lastRole = messages.last.map { $0.role == .assistant ? "assistant" : "user" } ?? "nil"
        logger.info("⏹️ handleUserCancelledCleanup userDidCancel=\(self.userDidCancel) lastRole=\(lastRole) blocks=\(lastIsReply ? self.messages.last!.blocks.count : -1) hasContent=\(lastIsReply && self.messages.last!.blocks.contains { !$0.content.isEmpty }) canResume=\(self.canResume) historyLast=\(self.agentHistory.last?.role.rawValue ?? "nil")")
        dumpCandidateState("cleanup-ENTER")
        guard userDidCancel else {
            if let last = messages.last, last.role == .assistant, !last.blocks.contains(where: { !$0.content.isEmpty }) {
                messages.removeLast()
            }
            return
        }
        userDidCancel = false
        // The reply may not be last: a prompt queued mid-tool sits after it.
        guard let index = messages.lastIndex(where: { $0.role == .assistant }) else { return }
        let reply = messages[index]
        let afterTools = StopCleanup.endsWithToolResult(agentHistory)
        logger.info("⏹️[StopDiag] branch-decision lastHistoryIsToolResult=\(afterTools) → \(afterTools ? "Case 1 (tool cancel)" : "Case 2 (text/param cancel)")")

        switch StopCleanup.plan(historyEndsWithToolResult: afterTools, blocks: reply.blocks, previouslyCommitted: prevCommittedBlockCount) {
        case .afterToolResult:
            reply.blocks.forEach(Self.cancelInFlight)
            // One reply collects every iteration, so text streamed after the
            // last result isn't in the history yet; written down, it survives
            // on screen and through a later resume.
            let start = min(committedBlockCount, reply.blocks.count)
            logger.info("⏹️[StopDiag] Case1 flush-scan range=[\(start)..<\(reply.blocks.count)] (committed=\(self.committedBlockCount))")
            if let parts = StopCleanup.interruptedText(reply.blocks, from: start) {
                commitInterrupted(parts)
                prevCommittedBlockCount = committedBlockCount
                committedBlockCount = reply.blocks.count
                logger.info("⏹️ Case 1: flushed \(parts.count) post-tool text part(s) to agentHistory before stopping")
            }
            canResume = true
            logger.info("⏹️ Case 1 (tool cancel): preserved \(reply.blocks.count) blocks, canResume=true")
            dumpCandidateState("cleanup-EXIT-case1")
            return
        case .dropPlaceholder:
            // Not stored yet (only committed iterations are), so removing it from the screen is enough.
            logger.info("⏹️[StopDiag] Case0 REMOVING thinking-only placeholder at idx=\(index) blocks=\(reply.blocks.count) (no text, no tool_use, prevCommitted=0)")
            messages.remove(at: index)
            dumpCandidateState("cleanup-EXIT-case0")
            return
        case .streaming:
            break
        }

        // Half-streamed tool calls go; one a chunk flipped to running has no result, so it is cancelled.
        reply.blocks.removeAll { if case .streaming = $0.toolStatus { return true } else { return false } }
        for block in reply.blocks { if case .running = block.toolStatus { block.toolStatus = .cancelled } }
        logger.info("⏹️[StopDiag] Case2 hasVisibleContent=\(reply.blocks.contains { !$0.content.isEmpty }) prevCommitted=\(self.prevCommittedBlockCount) committed=\(self.committedBlockCount) blocks=\(reply.blocks.count)")

        switch StopCleanup.outcome(blocks: reply.blocks, previouslyCommitted: prevCommittedBlockCount) {
        case .keepPartial:
            // The partial text is written with a note, so the model knows it was cut off.
            let parts = StopCleanup.interruptedText(reply.blocks, from: prevCommittedBlockCount)
            let commit = parts != nil && agentHistory.last?.role != .assistant
            logger.info("⏹️[StopDiag] Case2 collect textParts=\((parts?.count ?? 1) - 1) safeStart=\(min(self.prevCommittedBlockCount, reply.blocks.count)) histLastIsAsst=\(self.agentHistory.last?.role == .assistant) → \(commit ? "WILL COMMIT" : "SKIP commit")")
            if commit, let parts {
                commitInterrupted(parts)
                logger.info("⏹️ Case 2: committed partial text (\(parts.count) parts) with truncation marker to agentHistory")
            }
            prevCommittedBlockCount = committedBlockCount
            committedBlockCount = reply.blocks.count
            canResume = true
            logger.info("⏹️ Case 2 (text cancel): preserved \(reply.blocks.count) blocks, canResume=true")
        case .backToCommitted:
            logger.info("⏹️[StopDiag] Case2-branchB no-visible-content, prevCommitted=\(self.prevCommittedBlockCount)>0 → trim blocks[\(self.prevCommittedBlockCount)...], drop trailing asst history if present")
            if prevCommittedBlockCount < reply.blocks.count { reply.blocks.removeSubrange(prevCommittedBlockCount...) }
            committedBlockCount = prevCommittedBlockCount
            if agentHistory.last?.role == .assistant { agentHistory.removeLast() }
            canResume = true
            logger.info("⏹️ No visible content but prior iterations exist — canResume=true")
        case .dropReply:
            logger.warning("⏹️[StopDiag] Case2-branchC REMOVING empty candidate message at idx=\(index) (no visible content, prevCommitted=0)")
            messages.remove(at: index)
            if agentHistory.last?.role == .assistant { agentHistory.removeLast() }
            logger.info("⏹️ Removed empty assistant message")
        }
        dumpCandidateState("cleanup-EXIT")
    }

    /// Appends the stopped reply's text to the history and stores it; a
    /// Shortcuts run waits for that write before it finishes.
    private func commitInterrupted(_ parts: [AgentContentPart]) {
        let entry = AgentMessage(role: .assistant, parts: parts)
        let index = agentHistory.count
        agentHistory.append(entry)
        let write = Task { @MainActor [weak self] in
            guard let self, let row = await self.persistAgentMessage(entry), index < self.agentHistory.count else { return }
            self.agentHistory[index].dbMessageId = row
        }
        if intentRun != nil { intentPersistenceTasks.append(write) }
    }

    private static func cancelInFlight(_ block: AssistantBlock) {
        switch block.toolStatus {
        case .streaming, .running: block.toolStatus = .cancelled
        default: break
        }
    }

    /// A failure with no reply to show on (it died before the first chunk).
    /// A carrier reply is added and stored so the error survives leaving the
    /// chat; the banner shows it for the live view.
    func reportTurnFailure(_ displayDesc: String) {
        errorMessage = displayDesc
        let carrier = ChatMessage(role: .assistant, content: "", blocks: [])
        carrier.error = displayDesc
        messages.append(carrier)
        Task { await self.persistErrorInfo(displayDesc) }
    }

    func playCompletionHaptic() {
        SenkoHaptics.play(.workFinished)
    }

    // MARK: Diagnostics

    /// `[PairDiag]` around cuts that could strand a tool result.
    func dumpHistoryPairing(_ tag: String) {
        AppLogger(category: "PairDiag").info("\(ToolPairingReport.of(self.agentHistory, tag: tag))")
    }

    /// `[QueueDiag]`: the last 20 queued prompts and on-screen messages.
    func dumpQueueSnapshot(_ tag: String) {
        let tail = messages.suffix(20)
        let first = messages.count - tail.count
        let rows = tail.enumerated().map { offset, message -> String in
            let role: String
            switch message.role {
            case .user: role = "user"
            case .assistant: role = "asst"
            case .compactDivider: role = "divider"
            case .systemInfo: role = "sysinfo"
            }
            let queued = message.isQueued ? " QUEUED(\(message.queuedPromptId?.uuidString.prefix(8) ?? "?"))" : ""
            let text = message.content.isEmpty ? message.blocks.first { !$0.content.isEmpty }?.content ?? "" : message.content
            return "  msg[\(first + offset)] \(role) blocks=\(message.blocks.count)\(queued) id=\(message.id.uuidString.prefix(8)) len=\(text.count)"
        }
        let queue = promptQueue.suffix(20).map { "  q[\($0.id.uuidString.prefix(8))] att=\($0.attachments.count) len=\($0.text.count)" }
        logger.info("📋[QueueDiag] \(tag) — promptQueue=\(self.promptQueue.count) messages=\(self.messages.count) isProcessing=\(self.isProcessing)\nPROMPT-QUEUE (last \(queue.count)):\n\(queue.joined(separator: "\n"))\nMESSAGES (last \(rows.count)):\n\(rows.joined(separator: "\n"))")
    }

    /// `[StopDiag]`: the reply Stop acts on, block by block (C = committed).
    func dumpCandidateState(_ tag: String) {
        let history = agentHistory.last.map { "\($0.role.rawValue)[\($0.parts.count)p]" } ?? "nil"
        guard let index = messages.lastIndex(where: { $0.role == .assistant }) else {
            logger.info("⏹️[StopDiag] \(tag) — no assistant message at all (messagesLast=\(self.messages.last?.role == .user ? "user" : "nil")) committed=\(self.committedBlockCount) prevCommitted=\(self.prevCommittedBlockCount) histLast=\(history) canResume=\(self.canResume)")
            return
        }
        let reply = messages[index]
        logger.info("⏹️[StopDiag] \(tag) — candidate idx=\(index) trailingQueued=\(index < self.messages.count - 1) blocks=\(reply.blocks.count) committed=\(self.committedBlockCount) prevCommitted=\(self.prevCommittedBlockCount) histLast=\(history) canResume=\(self.canResume) msgId=\(reply.id.uuidString.prefix(8))")
        for (i, block) in reply.blocks.enumerated() {
            let status: String
            switch block.toolStatus {
            case nil: status = "-"
            case .streaming?: status = "streaming"
            case .running?: status = "running"
            case .cancelled?: status = "cancelled"
            case let other?: status = "\(other)"
            }
            logger.info("⏹️[StopDiag]   [\(i < self.committedBlockCount ? "C" : "·")] block[\(i)] kind=\(Self.kindName(block.kind)) status=\(status) len=\(block.content.count) tuId=\(block.toolUseId?.prefix(8) ?? "-")")
        }
    }

    private static func kindName(_ kind: AssistantBlockKind) -> String {
        switch kind {
        case .text: return "text"
        case .thinking: return "thinking"
        case .shellTool: return "shellTool"
        case .fileReadTool: return "fileRead"
        case .fileWriteTool: return "fileWrite"
        case .fileEditTool: return "fileEdit"
        case .browserTool: return "browser"
        case .readImageTool: return "readImage"
        case .memoryTool: return "memory"
        case .info: return "info"
        }
    }
}
