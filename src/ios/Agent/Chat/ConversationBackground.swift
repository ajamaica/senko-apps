import Foundation
import UIKit

private let conversationBackgroundLog = AppLogger(category: "AIChatVM")

extension AIChatViewModel {
    static var completionNotifier: (String, String, String, Bool, Bool) -> Void = { title, summary, session, failed, background in
        BackgroundKeepAliveManager.shared.postBackgroundTaskNotification(sessionTitle: title, responseSummary: summary,
            sessionId: session, isError: failed, wasBackground: background)
    }

    /// Finishes the run's Live Activity (`othersRunning`: mark this session
    /// completed instead of ending the activity). Tests swap it.
    static var liveActivityFinisher: (_ sid: String, _ summary: String, _ othersRunning: Bool) async -> Void = { sid, summary, othersRunning in
        if othersRunning {
            AgentLiveActivityManager.shared.markSessionCompleted(sessionId: sid, lastMessage: summary)
        } else {
            await AgentLiveActivityManager.shared.finishActivity(lastMessages: sid.isEmpty ? [:] : [sid: summary])
        }
    }

    /// An editor-hosted (embedded) run asks for nothing: the editor is on
    /// screen, and the run has no notification or Live Activity to keep alive.
    func beginBackgroundProcessing() {
        // Remembered for the run's end, which must stay quiet even if the
        // editor detaches in between. Cleared by `endBackgroundProcessing`.
        runBeganEmbedded = runBeganEmbedded || isEmbedded
        if isEmbedded { return }
        if intentRun?.progress != nil { backgroundSuspended = false; return }
        guard backgroundTaskID == .invalid else { return }
        backgroundSuspended = false
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "AgentLoop") { [weak self] in
            guard let self else { return }
            if BackgroundKeepAliveManager.shared.enhancedBackgroundEffective {
                let expiring = self.backgroundTaskID
                self.backgroundTaskID = .invalid
                if expiring != .invalid {
                    Self.noteBackgroundTaskEnded()
                    UIApplication.shared.endBackgroundTask(expiring)
                }
                self.beginBackgroundProcessing()
            } else {
                self.backgroundSuspended = true
                BackgroundInterruptionTracker.shared.recordInterruption()
                for message in self.messages where message.role == .assistant {
                    for block in message.blocks {
                        switch block.toolStatus {
                        case .streaming?, .running?: block.wasBackgroundSuspended = true
                        default: break
                        }
                    }
                }
                self.stopCurrentCommand()
                self.endBackgroundProcessing()
            }
        }
        if backgroundTaskID != .invalid { Self.noteBackgroundTaskBegan() }
        scheduleConversationBackgroundStatus()
    }

    func endBackgroundProcessing() {
        // Embedded at the start of the run or now: no badge, notification or
        // Live Activity. A grant taken before an attach is still given back.
        let embeddedRun = runBeganEmbedded || isEmbedded
        runBeganEmbedded = false
        if !embeddedRun, let sessionId {
            let count = agentHistory.filter { $0.role == .assistant }.count
            // On screen covers every visible chat (other windows, editors), not only the active one.
            if Self.isOnScreen(sessionId) {
                lastBadgedAssistantTurnCount = max(lastBadgedAssistantTurnCount, count)
            } else if count > lastBadgedAssistantTurnCount {
                SessionBadgeStore.shared.pushFront(.unread, for: sessionId)
                lastBadgedAssistantTurnCount = count
            }
        }
        guard backgroundTaskID != .invalid else { return }
        let grant = backgroundTaskID
        backgroundTaskID = .invalid
        backgroundStatusTimer?.invalidate()
        backgroundStatusTimer = nil
        let session = sessionId ?? ""
        let background = UIApplication.shared.applicationState != .active
        let failed = messages.last?.error != nil || errorMessage != nil
        let summary = CompletionSummary.text(agentHistory)
        let fallback = messages.first(where: { $0.role == .user }).map { String($0.content.prefix(60)) } ?? AppLocalized("Agent Task")
        Self.noteBackgroundTaskEnded()
        let suppress = suppressGeneralCompletionNotification
        suppressGeneralCompletionNotification = false
        if embeddedRun {
            UIApplication.shared.endBackgroundTask(grant)
            return
        }
        let othersRunning = SessionActivityTracker.shared.activeSessions.contains { $0 != session }
        Task {
            await Self.liveActivityFinisher(session, summary, othersRunning)
            let title = await ChatStore.shared.getSession(session)?.title ?? fallback
            if !suppress { Self.completionNotifier(title, summary, session, failed, background) }
            UIApplication.shared.endBackgroundTask(grant)
        }
    }

    private func scheduleConversationBackgroundStatus() {
        backgroundStatusTimer?.invalidate()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                guard UIApplication.shared.applicationState != .active else { return }
                let remaining = UIApplication.shared.backgroundTimeRemaining
                if remaining >= 99_999 {
                    timer.invalidate()
                    self.backgroundStatusTimer = nil
                    return
                }
                let message = "Background time \(ToolStatusLine.remaining(remaining)); \(self.backgroundToolStatusSummary())"
                if remaining <= 15 { conversationBackgroundLog.warning(message) }
                else { conversationBackgroundLog.info(message) }
            }
        }
        backgroundStatusTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func backgroundToolStatusSummary() -> String {
        guard let message = messages.last, message.role == .assistant else { return "no active tool" }
        guard let block = message.blocks.last(where: { $0.kind != .text }) else {
            return "streaming text (\(message.blocks.last?.content.count ?? 0) chars)"
        }
        let name = ToolStatusLine.name(block.kind)
        if !isEmbedded { SessionActivityTracker.shared.currentToolStatus = "\(name): \(ToolStatusLine.status(block.toolStatus))" }
        if let sessionId, !isEmbedded {
            SessionActivityTracker.shared.updateToolInfo(sessionId: sessionId, toolName: name, toolStatus: ToolStatusLine.description(block))
        }
        let browser = browserTabPool.activeManager.map { (url: $0.currentURL, loading: $0.isLoading) }
        return ToolStatusLine.line(block, pids: runningCommandPids, browser: browser)
    }

    func waitIfBackgroundSuspended() async {
        guard intentRun?.progress == nil, !BackgroundKeepAliveManager.shared.enhancedBackgroundEffective,
              backgroundSuspended else { return }
        if UIApplication.shared.applicationState == .active {
            resumeConversationFromBackground()
            return
        }
        await withCheckedContinuation { continuation in
            foregroundContinuation = continuation
            foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.resumeConversationFromBackground() }
                }
            if UIApplication.shared.applicationState != .background { resumeConversationFromBackground() }
        }
    }

    private func resumeConversationFromBackground() {
        backgroundSuspended = false
        if let observer = foregroundObserver { NotificationCenter.default.removeObserver(observer) }
        foregroundObserver = nil
        beginBackgroundProcessing()
        let continuation = foregroundContinuation
        foregroundContinuation = nil
        continuation?.resume()
    }

    func waitIfBrowserTakeover() async {
        guard browserTakeoverActive else { return }
        let watch = CheckoutWatch(browserTabPool, takeover: browserTakeoverIsCheckout)
        await withCheckedContinuation { takeoverContinuation = $0 }
        let shot = watch.covered ? nil : await conversationTakeoverSnapshot()
        // Asked again after the picture: "Pay in browser" may have been tapped while it was taken.
        if watch.covered {
            // A Stop ends the wait too, and leaves nothing in the chat.
            if !Task.isCancelled { agentHistory.append(AgentMessage(role: .user, parts: [.text(CheckoutHold.resumed)])) }
            return
        }
        guard let encoded = shot?.base64Image,
              let data = Data(base64Encoded: encoded), let sessionId else { return }
        let name = "takeover_\(Int(Date().timeIntervalSince1970)).jpg"
        let directory = Self.senkoBrowserPersistentDir(for: sessionId)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name))
        } catch { conversationBackgroundLog.warning("Could not save takeover screenshot: \(error.localizedDescription)") }
        agentHistory.append(AgentMessage(role: .user, parts: [
            .text("[Browser takeover] The user manually operated the browser. Here is a screenshot of the current browser state after their interaction."),
            .imageData(data: data, mimeType: "image/jpeg", linuxPath: "/var/senko/browser/\(name)")
        ]))
    }

    /// A checkout card's "Pay in browser": the page in this chat's browser, with the person in control. A running turn
    /// pauses as with "Take control" (closing the browser resumes it), and the agent leaves the browser alone until the
    /// person's next message.
    func showCheckout(_ url: URL) {
        let pool = browserTabPool
        pool.noteCheckoutTap()
        // Without a turn there is nothing to pause: the flag would make the next one wait.
        if isProcessing {
            browserTakeoverActive = true
            browserTakeoverIsCheckout = true
        }
        if isProcessing || pool.isAgentBrowsing {
            releaseBorrowedTabs()
            pool.takeOver()
        }
        pool.showCheckout(url)
    }

    /// The person's message goes out (its turn starts): the one place the hold ends, so a message that waits, is taken
    /// back or returns to the composer leaves it.
    func endCheckoutHold(answersTap: Int?) {
        browserTabPool.endCheckoutHold(answering: answersTap)
    }

    /// The page as the person left it; nil after a checkout, which the agent does not see.
    func waitForMidActionTakeover() async -> BrowserActionResult? {
        let watch = CheckoutWatch(browserTabPool, takeover: browserTakeoverIsCheckout)
        await withCheckedContinuation { continuation in
            guard midActionTakeoverContinuation == nil else { return otherTakeoverWaits.append(continuation) }
            midActionTakeoverContinuation = continuation
            takeoverTimeoutTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
                guard let self else { return }
                self.browserTakeoverActive = false
                self.resumeMidActionWaits()
            }
        }
        takeoverTimeoutTask?.cancel()
        takeoverTimeoutTask = nil
        guard !watch.covered else { return nil }
        return await conversationTakeoverSnapshot()
    }

    func resumeMidActionWaits() {
        let waits = [midActionTakeoverContinuation].compactMap { $0 } + otherTakeoverWaits
        midActionTakeoverContinuation = nil
        otherTakeoverWaits = []
        waits.forEach { $0.resume() }
    }

    private func conversationTakeoverSnapshot() async -> BrowserActionResult? {
        guard let input = BrowserActionInput.parse(from: "{\"action\":\"screenshot\"}") else { return nil }
        return try? await browserTabPool.execute(action: input)
    }

    func resumeFromBrowserTakeover() {
        browserTakeoverActive = false
        takeoverTimeoutTask?.cancel()
        takeoverTimeoutTask = nil
        let between = takeoverContinuation
        takeoverContinuation = nil
        resumeMidActionWaits()
        between?.resume()
    }

    /// The person is back where they can write to Senko: a reply that waited while they were at a checkout goes on. The
    /// tabs stay held, and "Take control" still ends only where it began.
    func resumeFromCheckout() {
        if browserTakeoverIsCheckout { resumeFromBrowserTakeover() }
    }

    func stopCurrentCommand() {
        // A borrowed (Home) pool: only the agent's tabs; the user's own page loads keep going (C1).
        let agentOnly = borrowedBrowserPool != nil
        let loading = browserTabPool.tabs.contains { $0.manager.isLoading && (!agentOnly || $0.inUse) }
        guard !runningCommandPids.isEmpty || toolDelayWaitCount > 0 || loading else { return }
        commandCancelledByUser = true
        _ = browserTabPool.stopAllLoading(inUseOnly: agentOnly)
        ExecutionCoordinator.stopAllNonisolated(sessionId: sessionId)
        runningCommandPids = []
        commandStartTime = nil
    }

    func clearChat() {
        messages = []
        agentHistory = []
        toolSnapshots = []
        errorMessage = nil
        cachedLatestMarker = nil
        contextReading = nil
        toolLoopDetector.reset()
        pendingCardActionNotes = []
        historicalMessageIds = []
        guard let sessionId else { return }
        ExecutionCoordinator.stopAllNonisolated(sessionId: sessionId)
        BrowserTabPool.deletePersistedData(for: sessionId)
        // Only the chat's own tabs: a borrowed pool belongs to the Home browser.
        ownBrowserTabPool.releaseAllTabs()
        Task {
            await ExecutionCoordinator.shared.sessionDidTerminate(sessionId: sessionId)
            await ChatStore.shared.deleteMessages(sessionId: sessionId)
            await ChatStore.shared.deleteCompactMarkers(sessionId: sessionId)
        }
    }
}
