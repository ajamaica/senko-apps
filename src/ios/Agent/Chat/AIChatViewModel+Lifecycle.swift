import Combine
import Foundation
import UIKit

private let logger = AppLogger(category: "AIChatVM")

// MARK: - Lifecycle: observers, loop start/stop, interruption, sync hold

extension AIChatViewModel {
    /// Everything this chat listens to. Call once, from `init`: a second call registers everything again.
    func startObserving() {
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ handle: @escaping @MainActor (AIChatViewModel, Notification) -> Void) {
            lifecycleObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { if let self { handle(self, note) } }
            })
        }
        // These act on the next main-actor turn, after the notification is delivered.
        on(.fontSettingsMessageBaseChanged) { vm, _ in Task { @MainActor in vm.invalidateAttributedStringCaches() } }
        on(UIApplication.didEnterBackgroundNotification) { vm, _ in
            vm.bgHintBackgroundEntryDate = Date()
            Task { @MainActor in vm.releasePostStopSyncHold(reason: "background") }
        }
        on(UIApplication.willEnterForegroundNotification) { vm, _ in Task { @MainActor in vm.markLongBackgroundBrowserTasks() } }
        // Not willEnterForeground: an inactive → active return (Control Center, notifications) must replay too.
        on(UIApplication.didBecomeActiveNotification) { vm, _ in
            Task { @MainActor in vm.replaySnapshotOnScreenIfNeeded(trigger: "app became active") }
        }
        on(.sessionAgentLoopDidEnd) { vm, note in vm.loopEndedOnAnotherViewModel(sessionId: note.object as? String) }
        on(.cloudSyncDidFetchChanges) { vm, _ in vm.cloudSyncFetchedChanges() }

        // `@Published` sends before the property changes, so this runs ahead
        // of `isProcessing`'s didSet (the stop below sees no new sync hold yet).
        $isProcessing.removeDuplicates()
            .sink { [weak self] processing in self?.trackActivity(processing: processing) }
            .store(in: &lifecycleCancellables)

        VoiceOutputPlayer.shared.$isPlaying.combineLatest(VoiceOutputPlayer.shared.$isSynthesizing)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                guard let self, self.replySpeech.usesCloudEngine else { return }
                self.replySpeech.finishIfIdle()
            }
            .store(in: &lifecycleCancellables)
        // Speaking and listening exclude each other: the mic silences a reply.
        VoiceModePreference.shared.$isCapturing.removeDuplicates()
            .sink { [weak self] capturing in if capturing { self?.stopSpeech() } }
            .store(in: &lifecycleCancellables)
        // A media attachment took the audio over; reply speech doesn't come back on its own.
        center.publisher(for: AudioSessionCoordinator.replyTTSPreemptedNotification)
            .sink { [weak self] _ in self?.replySpeech.handlePreemption() }
            .store(in: &lifecycleCancellables)
        // Read-replies is app-wide; views watching `speakEnabled` here need the change too.
        // The starting value is dropped, then repeats of the last delivered value are skipped; the
        // first assignment after subscribing therefore always arrives, on the caller's thread.
        VoiceOutputState.shared.$isEnabled.dropFirst().removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                self.objectWillChange.send()
                if !enabled { self.stopSpeech() }
            }
            .store(in: &lifecycleCancellables)
    }

    // MARK: Loop start and stop

    /// The session list's spinner and badges follow the loop. The key is the
    /// session, or the draft until the session exists.
    private func trackActivity(processing: Bool) {
        guard let key = sessionId ?? draftId else { return }
        let source = "vm=\(vmInstanceId) isProcessing=\(processing)"
        logger.info("🔄SESSION [vm=\(vmInstanceId)] isProcessing=\(processing) key=\(key) draftId=\(draftId ?? "nil") sessionId=\(sessionId ?? "nil")")
        let tracker = SessionActivityTracker.shared
        if processing {
            // An editor-hosted chat isn't a session the list tracks.
            if !isEmbedded { tracker.setActive(key, source: source) }
            if let sessionId {
                if !isEmbedded {
                    Task {
                        if let title = await ChatStore.shared.getSession(sessionId)?.title, !title.isEmpty {
                            tracker.updateSessionTitle(sessionId, title: title)
                        }
                    }
                }
                // A running session isn't paused, whatever badge is left over.
                SessionBadgeStore.shared.remove(.paused, for: sessionId)
            }
            // iPad's sidebar still shows a new chat under its draft id, and
            // stopping drops the draft alias, so it is set again on every start.
            if !isEmbedded, let draftId, draftId != key, sessionId != nil {
                tracker.setDraftAlias(draft: draftId, real: key)
            }
            return
        }
        tracker.setInactive(key, source: source)
        // Ending without being resumable means it finished: no pause badge.
        if !canResume, let sessionId { SessionBadgeStore.shared.remove(.paused, for: sessionId) }
        if let draftId, draftId != key { tracker.setInactive(draftId, source: source + " (stray draftId)") }
        // Only the chat's own tabs: a borrowed pool belongs to the Home browser.
        ownBrowserTabPool.releaseAllTabs()
        // A sync that arrived mid-turn is shown now, unless sync is held.
        if pendingSyncReloadOnIdle, let sessionId {
            if isSyncHeld {
                logger.info("[ReloadTrace] HOLD reason=isProcessing→false sid=\(sessionId.prefix(8)) — waiting for the post-stop hold")
            } else {
                pendingSyncReloadOnIdle = false
                logger.info("[ReloadTrace] DRAIN reason=isProcessing→false sid=\(sessionId.prefix(8)) — replaying deferred sync reload")
                Task { @MainActor in await self.reloadMessagesFromDB(reason: "deferredSyncReloadOnIdle") }
            }
        }
    }

    /// From `isProcessing`'s didSet.
    func processingChanged(from wasProcessing: Bool) {
        _deinitSnapshot = "isProcessing=\(isProcessing) session=\(sessionId ?? "nil") draft=\(draftId ?? "nil")"
        if isProcessing && !wasProcessing {
            loopStarted()
        } else if !isProcessing && wasProcessing {
            loopStopped()
        }
    }

    /// iCloud pushes wait for the turn; a new turn also ends any post-stop
    /// hold without its catch-up sync. In DEBUG, main-thread hangs are watched while it runs.
    private func loopStarted() {
        Task { await ChatStore.shared.setSyncSendDeferred(true) }
        if postStopSyncHoldUntil != nil {
            endPostStopSyncHold()
            logger.info("[SyncHold] CLEAR — new turn started")
        }
        // The hang detector suspends the main thread, so it only runs in DEBUG.
        #if DEBUG
        StreamingHangLogger.shared.acquire(reason: "isProcessing=true session=\(sessionId ?? "nil")")
        #endif
    }

    /// Sync stays held for a while so it can't overwrite what was just
    /// written. The list is redrawn from memory (tool blocks added to the
    /// last reply don't change the messages array, so the list can miss
    /// them), now if it is safe, else when it becomes so. A view model the
    /// user isn't looking at tells the one they are to reload.
    private func loopStopped() {
        // The Home tabs this run held go back now, not after their grace (C2).
        releaseBorrowedTabs()
        // Nothing left to pause, and the next turn must not wait for the shop's page to close (`checkoutHold` stays).
        if browserTakeoverIsCheckout { browserTakeoverActive = false }
        beginPostStopSyncHold()
        recordRepeatableTaskUseIfApplicable()
        Task { @MainActor in await SuggestionScheduler.replan() }
        #if DEBUG
        StreamingHangLogger.shared.release(reason: "isProcessing=false session=\(sessionId ?? "nil")")
        #endif
        if let reason = snapshotDeferral() {
            needsSnapshotReloadOnResume = true
            logger.info("[BlocksLost] DEFERRED retrySnapshot — \(reason) at loop end. sid=\(sessionId?.prefix(8) ?? "nil") vm=\(vmInstanceId) blocks=\(messages.reduce(0) { $0 + $1.blocks.count }) msgCount=\(messages.count)")
        } else {
            retrySnapshotReloadSignal.send()
        }
        if let sessionId, !Self.isOnScreen(sessionId) {
            logger.info("[BlocksLost] DETACHED loop end — posting reload for sid=\(sessionId.prefix(8)) (active=\(Self.activeSessionId?.prefix(8) ?? "nil"))")
            NotificationCenter.default.post(name: .sessionAgentLoopDidEnd, object: sessionId)
        }
        // Skill folder changes made by the turn's commands are picked up once, now.
        SkillFilesystemNotifier.shared.drainIfDirty(reason: "chat turn ended")
    }

    /// Why the list can't be redrawn right now: a session switch is
    /// animating, list updates are suspended (redrawing while in the
    /// background risks the watchdog), the app isn't active, or the list on
    /// screen belongs to another session. Nil when it can.
    private func snapshotDeferral() -> String? {
        if streamingUIUpdatesSuspended { return "suspended" }
        return backgroundOrElsewhere() ?? (transitionSuspended ? "transition window" : nil)
    }

    private func backgroundOrElsewhere() -> String? {
        if UIApplication.shared.applicationState != .active { return "backgrounded" }
        guard let sessionId else { return "transition window" }
        return Self.isOnScreen(sessionId) ? nil : "no subscriber (active=\(Self.activeSessionId?.prefix(8) ?? "nil"))"
    }

    /// The deferred redraw, once the app is active and this session is on
    /// screen; otherwise it waits for the user to come back to the session.
    private func replaySnapshotOnScreenIfNeeded(trigger: String) {
        logger.info("[BlocksLost] \(trigger) gate sid=\(sessionId?.prefix(8) ?? "nil") vm=\(vmInstanceId) active=\(Self.activeSessionId?.prefix(8) ?? "nil") needsFlag=\(needsSnapshotReloadOnResume)")
        guard needsSnapshotReloadOnResume, let sessionId, Self.isOnScreen(sessionId) else { return }
        needsSnapshotReloadOnResume = false
        logger.info("[BlocksLost] REPLAY retrySnapshot — \(trigger). sid=\(sessionId.prefix(8)) msgCount=\(messages.count)")
        retrySnapshotReloadSignal.send()
    }

    /// The other view model wrote the end of the turn; the one on screen loads it.
    private func loopEndedOnAnotherViewModel(sessionId ended: String?) {
        guard let sessionId, ended == sessionId, Self.isOnScreen(sessionId), !isProcessing else { return }
        logger.info("[BlocksLost] DETACHED reload sid=\(sessionId.prefix(8)) vm=\(vmInstanceId)")
        Task { @MainActor in await self.reloadMessagesFromDB(reason: "detachedVMLoopEnd") }
    }

    /// Only the session on screen reloads (every cached view model hears
    /// this; the others check when shown). Mid-turn, the reload waits for the turn.
    private func cloudSyncFetchedChanges() {
        guard let sessionId, Self.isOnScreen(sessionId) else { return }
        if isProcessing {
            pendingSyncReloadOnIdle = true
            logger.info("[ReloadTrace] DEFER reason=cloudSyncDidFetchChanges sid=\(sessionId.prefix(8)) — will reload on idle")
            return
        }
        Task { @MainActor in await self.reloadMessagesFromDB(reason: "cloudSyncDidFetchChanges") }
    }

    // MARK: Interruption

    /// From `canResume`'s didSet. The pause badge follows it (only a new
    /// interruption, not one found again on load, restamps the badge's time).
    /// Once interrupted content is no longer at risk, a sync reload held for
    /// it runs — except during a retry's truncation, which would race it.
    func canResumeChanged(from wasResumable: Bool) {
        if wasResumable != canResume, let sessionId {
            if canResume {
                SessionBadgeStore.shared.pushFront(.paused, for: sessionId, restamp: !isRedetectingInterruptedTail,
                                                   source: isRedetectingInterruptedTail ? .redetect : .push)
            } else {
                SessionBadgeStore.shared.remove(.paused, for: sessionId)
            }
        }
        guard wasResumable, !canResume, pendingSyncReloadOnIdle, sessionId != nil else { return }
        if isTruncatingForRetry {
            logger.info("[ReloadTrace] SKIP reason=canResume→false — retry truncation in progress")
            return
        }
        pendingSyncReloadOnIdle = false
        logger.info("[ReloadTrace] DRAIN reason=canResume→false — replaying deferred sync reload after interrupted state cleared")
        Task { @MainActor [weak self] in await self?.reloadMessagesFromDB(reason: "deferredAfterResumeCleared") }
    }

    // MARK: Post-stop sync hold

    /// For `postStopSyncHoldSeconds` after a turn both sync directions wait
    /// (field repro: a sync right after Stop replaced the reply just written).
    func beginPostStopSyncHold() {
        let seconds = Self.postStopSyncHoldSeconds
        let deadline = Date().addingTimeInterval(seconds)
        postStopSyncHoldUntil = deadline
        SyncCore.shared.holdSends(for: seconds)
        postStopSyncHoldTimer?.invalidate()
        postStopSyncHoldTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.releasePostStopSyncHold(reason: "timer-60s") }
        }
        logger.info("[SyncHold] BEGIN — sync waits until \(deadline) sid=\(sessionId?.prefix(8) ?? "none")")
    }

    /// At the deadline, on leaving the session or on going to the
    /// background: sync resumes, pending pushes go out and a held reload
    /// runs. Does nothing when there is no hold.
    func releasePostStopSyncHold(reason: String) {
        guard postStopSyncHoldUntil != nil else { return }
        endPostStopSyncHold()
        logger.info("[SyncHold] RELEASE — reason=\(reason) sid=\(sessionId?.prefix(8) ?? "none")")
        SyncCore.shared.releaseSendHold()
        Task { await ChatStore.shared.flushPendingSyncDirty() }
        // A turn still running takes the held reload itself when it ends.
        guard pendingSyncReloadOnIdle, !isProcessing, sessionId != nil else { return }
        pendingSyncReloadOnIdle = false
        Task { @MainActor in await self.reloadMessagesFromDB(reason: "syncHoldReleased(\(reason))") }
    }

    private func endPostStopSyncHold() {
        postStopSyncHoldUntil = nil
        postStopSyncHoldTimer?.invalidate()
        postStopSyncHoldTimer = nil
    }

    /// Logs repeated manual asks (first user turn in a non-proactive chat) so "Offer routines"
    /// can notice habits even when the person types in chat rather than tapping an Explore chip.
    private func recordRepeatableTaskUseIfApplicable() {
        guard sessionSource == nil else { return }
        let userMessages = messages.filter { $0.role == .user }
        guard userMessages.count == 1, let prompt = userMessages.first?.content else { return }
        let customPrompts = SenkoCustomTasks.load().map { (id: $0.id, prompt: $0.prompt) }
        guard let taskId = SuggestionTaskFacts.inferredRoutineTaskId(fromUserPrompt: prompt, customPrompts: customPrompts) else { return }
        TaskUseLog().recordFromChat(taskId)
    }

    // MARK: App lifecycle

    /// Back from the background: a browser call still running after more
    /// than `bgHintBrowserThreshold` likely stalled while away, so it gets the
    /// "enhanced background" hint (unless that is already on).
    func markLongBackgroundBrowserTasks() {
        defer { bgHintBackgroundEntryDate = nil }
        guard bgHintBackgroundEntryDate != nil, !BackgroundKeepAliveManager.shared.enhancedBackgroundEffective else { return }
        let now = Date()
        for message in messages where message.role == .assistant {
            for block in message.blocks {
                guard case .browserTool = block.kind, case .running = block.toolStatus,
                      let start = block.toolStartTime, now.timeIntervalSince(start) > Self.bgHintBrowserThreshold else { continue }
                block.wasBackgroundSuspended = true
            }
        }
    }

    /// After a font size change, so text is drawn again at the new size.
    func invalidateAttributedStringCaches() {
        for message in messages {
            for block in message.blocks where block.cachedAttributedString != nil {
                block.cachedAttributedString = nil
            }
        }
        if !transitionSuspended { objectWillChange.send() }
    }
}
