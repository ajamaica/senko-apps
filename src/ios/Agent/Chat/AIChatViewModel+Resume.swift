import Foundation

private let logger = AppLogger(category: "AIChatVM")

// MARK: - Retry, resume, and the shared turn runner

extension AIChatViewModel {
    /// Retries after a failed reply, keeping what was already done: the failed
    /// iteration's partial blocks and its assistant entry go, finished tool
    /// work stays, and the loop continues in the same reply.
    func retry() {
        // Refused while the queue waits after a Stop: its turn starts in a moment, and a chat runs one turn.
        guard !isProcessing, !isAwaitingQueueResume, let reply = messages.last, reply.role == .assistant else { return }
        // Started by re-running a failure, so its end isn't "a reply arrived" (keyboard stays down).
        turnStartedByRetry = true
        autoRetryAttempt = 0
        autoRetryCountdown = 0
        canResume = false
        userDidCancel = false
        reply.error = nil
        reply.streamInterruptCount = 0
        // The stored error goes too, while the failed entry still links to its
        // row; the retried turn writes new rows, so a stale banner would come back on reload.
        if let row = agentHistory.last(where: { $0.role == .assistant && $0.dbMessageId != nil })?.dbMessageId {
            Task { await ChatStore.shared.updateMessageErrorInfo(messageId: row, errorInfo: nil) }
            logger.info("[ErrorPersist] retry() clearing persisted error_info on msg=\(row.prefix(8))")
        }
        AppLogger(category: "RetryDiag").info("[RetryDiag] retry() pre-trim committedBlockCount=\(self.committedBlockCount) blocks=\(reply.blocks.count) kinds=[\(Self.blockKinds(reply.blocks))]")
        // Drops only the uncommitted tail (the count can lag after an error,
        // and committed output must never vanish), then leftover empty text.
        Self.clearUncommittedStreamTail(reply, committedBlockCount: committedBlockCount)
        reply.blocks.removeAll { $0.kind == .text && $0.content.isEmpty }
        // The request retries with the tool results last.
        if agentHistory.last?.role == .assistant { agentHistory.removeLast() }
        // Results whose call is gone would be a 400 ("unexpected tool_use_id").
        agentHistory = OrphanedToolResults.dropped(from: agentHistory)

        let (index, blocks) = (messages.count - 1, reply.blocks.count)
        errorMessage = nil
        isProcessing = true
        isNearBottom = true
        forceScrollToBottom.send()
        startTurn(label: "retry", resumingAt: index, committedBlocks: blocks)
    }

    /// Continues a reply the user stopped. A history ending in the assistant's
    /// text gets a reminder turn asking the model to pick up where it left
    /// off; one ending in tool results is already a valid request. A chat that
    /// ends on an unanswered user message asks for that reply instead.
    func resume() {
        guard !isProcessing, !isAwaitingQueueResume, canResume, let last = messages.last else { return }
        guard last.role == .assistant else {
            if last.role == .user { resumeUnansweredUserTurn() }
            return
        }
        turnStartedByRetry = true
        canResume = false
        userDidCancel = false
        if committedBlockCount < last.blocks.count {
            logger.info("⏹️[StopDiag] resume() pre-trim committed=\(self.committedBlockCount) blocks=\(last.blocks.count) — preserving committed text/tools via clearUncommittedStreamTail")
            Self.clearUncommittedStreamTail(last, committedBlockCount: committedBlockCount)
        } else {
            logger.info("⏹️[StopDiag] resume() no trim (committed=\(self.committedBlockCount) >= blocks=\(last.blocks.count))")
        }
        for block in last.blocks where block.toolStatus == nil && block.kind != .text {
            block.toolStatus = .cancelled
        }
        if agentHistory.last?.role == .assistant {
            let reminder = AgentMessage(role: .user, parts: [.text(Self.resumeReminder)])
            let index = agentHistory.count
            agentHistory.append(reminder)
            Task { @MainActor [weak self] in
                guard let self, let row = await self.persistAgentMessage(reminder), index < self.agentHistory.count else { return }
                self.agentHistory[index].dbMessageId = row
            }
        }
        let (index, blocks) = (messages.count - 1, last.blocks.count)
        errorMessage = nil
        isProcessing = true
        startTurn(label: "resume", resumingAt: index, committedBlocks: blocks)
    }

    static let resumeReminder = "<system-reminder>The user stopped the previous response but now wants to continue. Pick up exactly where you left off.</system-reminder>"

    /// Resume on a user message whose reply never reached the store (the app
    /// was killed in between): nothing to continue and no reminder to add — a
    /// fresh reply is requested for the history as it stands.
    private func resumeUnansweredUserTurn() {
        guard let last = messages.last, last.role == .user else { return }
        logger.info("[OrphanTail] resume on unanswered user turn — requesting a fresh reply session=\(self.sessionId ?? "nil") history=\(self.agentHistory.count)")
        turnStartedByRetry = true
        canResume = false
        userDidCancel = false
        errorMessage = nil
        committedBlockCount = 0
        isProcessing = true
        isNearBottom = true
        forceScrollToBottom.send()
        startTurn(label: "orphan-tail resume", plainErrors: true)
    }

    /// Runs a turn that isn't a new send (re-run, retry, resume): once the
    /// kernel is up and a session slot is free, runs the agent loop (into the
    /// reply at `resumingAt` when given), shows any failure on the reply, then
    /// drains queued prompts. Stop's `cancel()` owns the ending when it
    /// supersedes this task. `plainErrors` leaves tool blocks as they are on
    /// failure. `prepare` runs first (send stores
    /// the user turn there) and `finish` after the drain; `taggedLoopLogs`
    /// false keeps send's loop log lines without the label.
    func startTurn(label: String, resumingAt: Int? = nil, committedBlocks: Int? = nil, plainErrors: Bool = false,
                   taggedLoopLogs: Bool = true, prepare: (@MainActor () async -> Void)? = nil,
                   finish: (@MainActor () async -> Void)? = nil) {
        // A turn that replaces the queue's waiting task after a Stop takes over its queue (answered after this
        // turn); the waiting task must not start a second turn beside it.
        if isAwaitingQueueResume {
            currentTask?.cancel()
            isAwaitingQueueResume = false
        }
        ensureKernelBooted()
        beginBackgroundProcessing()
        currentTask = Task { [weak self] in
            guard let self else { return }
            await prepare?()
            guard await self.waitForKernel() else { return }
            let sid = self.sessionId ?? "unknown"
            let slots = SessionConcurrencyManager.shared
            self.isSuspended = slots.runningSessions.count >= slots.maxConcurrent
            let ticket: UUID
            do {
                ticket = try await slots.acquireSlot(sessionId: sid)
                self.isSuspended = false
            } catch {
                self.isSuspended = false
                self.isProcessing = false
                self.endBackgroundProcessing()
                return
            }
            defer { slots.releaseSlot(sessionId: sid, ticket: ticket) }

            do {
                try await self.runAgentLoop(resumingAt: resumingAt, committedBlocks: committedBlocks)
            } catch is CancellationError {
                logger.info("Agent loop cancelled\(taggedLoopLogs ? " (\(label))" : "")")
                self.handleUserCancelledCleanup()
            } catch {
                self.presentTurnFailure(error, label: taggedLoopLogs ? " (\(label))" : "", plain: plainErrors)
            }
            if self.userDidCancel { self.handleUserCancelledCleanup() }
            if Task.isCancelled {
                // Stop already set the state, and a later task owns the chat now.
                logger.info("🔄SESSION [vm=\(self.vmInstanceId)] \(label) task was cancelled — leaving the ending to Stop, session=\(self.sessionId ?? "nil")")
                return
            }
            await self.drainQueuedPrompts()
            // A Stop during a drained turn ends this task here too; the Stop has set the state.
            if Task.isCancelled {
                logger.info("🔄SESSION [vm=\(self.vmInstanceId)] \(label) task was stopped in its queue — leaving the ending to Stop")
                return
            }
            await finish?()
            logger.info("🔄SESSION [vm=\(self.vmInstanceId)] \(label) turn done, session=\(self.sessionId ?? "nil")")
            self.playCompletionHaptic()
            self.isProcessing = false
            self.endBackgroundProcessing()
        }
    }

    /// Waits out a booting kernel; false (with the error shown) when it failed.
    private func waitForKernel() async -> Bool {
        while kernelStatus == .booting { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard case .failed(let reason) = kernelStatus else { return true }
        errorMessage = "Kernel not available: \(reason)"
        isProcessing = false
        endBackgroundProcessing()
        return false
    }

    /// A failed turn shows on the reply it was streaming into — the last
    /// assistant message, since a queued prompt may sit after it — else on the banner.
    /// `tag` is " (<label>)" or empty.
    private func presentTurnFailure(_ error: Error, label tag: String, plain: Bool) {
        let raw = String(describing: error)
        // The kind only: a provider's error text can quote the request or the user's words.
        logger.error("Agent loop error\(tag): \(Self.loggedErrorKind(error))")
        if userDidCancel {
            handleUserCancelledCleanup()
            return
        }
        let shown = Self.friendlyErrorMessage((error as? LocalizedError)?.errorDescription ?? raw)
        guard let reply = messages.last(where: { $0.role == .assistant }) else {
            reportTurnFailure(shown)
            return
        }
        reply.error = shown
        Task { await self.persistErrorInfo(shown) }
        reply.blocks.removeAll { $0.kind == .text && $0.content.isEmpty }
        if plain { return }
        for block in reply.blocks {
            switch block.toolStatus {
            case .streaming, .running: block.toolStatus = .cancelled
            default: break
            }
        }
    }

    /// What a log line may say about a turn's error: the `LLMError` case, an underlying error's domain and code,
    /// and an HTTP status a provider's message names. Never a message, an address or a body.
    static func loggedErrorKind(_ error: Error) -> String {
        func code(_ underlying: Error) -> String {
            let bridged = underlying as NSError
            return "\(bridged.domain) \(bridged.code)"
        }
        func status(_ message: String) -> String {
            httpStatus(in: message).map { " HTTP \($0)" } ?? ""
        }
        guard let llm = error as? LLMError else {
            if error is CancellationError { return "CancellationError" }
            // The domain names the kind (NSURLErrorDomain, a Swift error's type), the code the case.
            return code(error)
        }
        switch llm {
        case .invalidAPIKey: return "LLMError.invalidAPIKey"
        case .networkError(let underlying): return "LLMError.networkError (\(code(underlying)))"
        case .providerError(let message): return "LLMError.providerError" + status(message)
        case .transientError(let message): return "LLMError.transientError" + status(message)
        case .decodingError(let underlying): return "LLMError.decodingError (\(code(underlying)))"
        case .rateLimited: return "LLMError.rateLimited"
        case .cancelled: return "LLMError.cancelled"
        case .unknown(let underlying): return "LLMError.unknown" + (underlying.map { " (\(code($0)))" } ?? "")
        }
    }

    /// The first three-digit HTTP status (100 to 599) named after "HTTP" or "status" in `message`.
    static func httpStatus(in message: String) -> Int? {
        let pattern = #"(?i)\b(?:http|status)(?:\s*code)?[\s:=(]*([1-5][0-9]{2})\b"#
        guard let found = message.range(of: pattern, options: .regularExpression) else { return nil }
        let digits = message[found].suffix(3)
        return Int(digits)
    }

    /// Whether a user-role history entry is a bubble on screen: typed text,
    /// or an attachment without injected text. Tool-result carriers, the
    /// resume reminder and the browser-takeover note are user-role but not
    /// bubbles; counting them made retry and edit cut one message too early.
    static func isUserBubbleEntry(_ entry: AgentMessage) -> Bool {
        guard entry.role == .user else { return false }
        var typed = false
        var injected = false
        var attachment = false
        for part in entry.parts {
            switch part {
            case .text(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                if trimmed.hasPrefix("<system-reminder>") || trimmed.hasPrefix("[Browser takeover]") { injected = true } else { typed = true }
            case .imageData:
                attachment = true
            case .toolUse, .toolResult:
                continue
            }
        }
        return typed || (attachment && !injected)
    }

    /// "t0", "t12" for text (by length) and "tool(<status>)" per block, for the retry log.
    private static func blockKinds(_ blocks: [AssistantBlock]) -> String {
        blocks.map { block in
            block.kind == .text ? "t\(block.content.isEmpty ? "0" : "\(block.content.count)")"
                : "tool(\(block.toolStatus.map { String(describing: $0) } ?? "nil"))"
        }.joined(separator: ",")
    }
}

/// Tool results must answer a call still in the history.
enum OrphanedToolResults {
    /// Drops results whose call is gone; a user entry left empty goes too,
    /// and one that lost results is rebuilt from its remaining parts.
    static func dropped(from history: [AgentMessage]) -> [AgentMessage] {
        var calls = Set<String>()
        for case .toolUse(let id, _, _) in history.flatMap(\.parts) { calls.insert(id) }
        return history.compactMap { entry in
            guard entry.role == .user else { return entry }
            let kept = entry.parts.filter { part in
                if case .toolResult(let id, _, _, _, _, _, _, _) = part { return calls.contains(id) }
                return true
            }
            if kept.isEmpty { return nil }
            return kept.count < entry.parts.count ? AgentMessage(role: .user, parts: kept) : entry
        }
    }
}
