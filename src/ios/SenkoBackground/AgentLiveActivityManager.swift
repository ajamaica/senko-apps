import Foundation
import os
import UIKit

/// Everything the Live Activity manager reads from or pokes in the rest of
/// the app. `live()` wires the real singletons; tests build their own.
@MainActor
struct LiveActivityEnvironment {
    /// Result of the availability probe. When false the host is never called.
    var isSupported: Bool
    var host: LiveActivityHost
    var clock: LiveActivityClock
    /// The "Live progress" switch (`liveActivityEnabled`, absent = on).
    var isSwitchOn: () -> Bool
    /// "Hide task details" (`liveActivityPrivacyMode`).
    var isPrivacyMode: () -> Bool
    var isSessionActive: (String) -> Bool
    var activeSessionIDs: () -> Set<String>
    /// Sessions iOS already shows as system progress (`IntentAgentRun`).
    var excludedSessionIDs: () -> Set<String>
    var latestToolName: () -> String?
    var soulName: () -> String
    var audio: () -> LiveActivityContent.AudioStamp
    var appState: () -> UIApplication.State
    /// Last stored message per session id, for sessions the caller did not
    /// supply a summary for.
    var storedLastMessages: ([String]) async -> [String: String]
    /// Asks the keep-alive manager to rebuild snapshots and call `updateActivity`.
    var requestKeepAliveRefresh: (String) -> Void
    /// Snapshots of the running sessions, for updates the manager starts itself.
    var currentSnapshots: () -> [LiveSessionSnapshot]

    static func live() -> LiveActivityEnvironment {
        let supported = LiveActivityAvailability.isSupported
        return LiveActivityEnvironment(
            isSupported: supported,
            host: supported ? SystemLiveActivityHost() : UnavailableLiveActivityHost(),
            clock: SystemLiveActivityClock(),
            isSwitchOn: { UserDefaults.standard.object(forKey: "liveActivityEnabled") as? Bool ?? true },
            isPrivacyMode: { UserDefaults.standard.bool(forKey: "liveActivityPrivacyMode") },
            isSessionActive: { SessionActivityTracker.shared.isActive($0) },
            activeSessionIDs: { SessionActivityTracker.shared.activeSessions },
            excludedSessionIDs: { IntentAgentRun.systemProgressSessions },
            latestToolName: { SessionActivityTracker.shared.latestToolName() },
            soulName: { AgentLiveActivityManager.currentSoulName() },
            audio: {
                let voice = VoiceOutputState.shared
                return LiveActivityContent.AudioStamp(isPlaying: voice.isReadingAloud && !voice.speechPaused,
                                                      isLoaded: voice.isReadingAloud, title: "")
            },
            appState: { UIApplication.shared.applicationState },
            storedLastMessages: { ids in
                let wanted = Set(ids)
                var out: [String: String] = [:]
                for session in await ChatStore.shared.listSessions() where wanted.contains(session.id) {
                    if let text = session.lastMessage { out[session.id] = text }
                }
                return out
            },
            requestKeepAliveRefresh: { source in
                BackgroundKeepAliveManager.shared.updateLiveActivityIfNeeded(source: source)
            },
            currentSnapshots: { BackgroundKeepAliveManager.shared.buildLiveSessionSnapshots() }
        )
    }
}

/// Owns the agent-progress Live Activity: creating it, keeping it current
/// within iOS's update budget, renewing it, resting it in a "completed"
/// state and tearing it down.
@MainActor
final class AgentLiveActivityManager {
    static let shared = AgentLiveActivityManager(environment: .live())

    // MARK: Constants

    /// Source string of the user's play/pause tap; bypasses the throttle.
    static let userAudioToggleSource = "liveActivityToggle"
    /// Source string of a foreground return; the only source that renews.
    static let foregroundReturnSource = "scenePhase.active"
    static let foregroundThrottle: TimeInterval = 3
    static let backgroundThrottle: TimeInterval = 5
    static let renewSpacing: TimeInterval = 5
    static let renewRetryDelay: TimeInterval = 0.5

    static var isLiveActivitySupported: Bool { LiveActivityAvailability.isSupported }

    static func sfSymbol(forTool tool: String) -> String { LiveActivityToolTable.symbol(for: tool) }
    static func displayName(forTool tool: String) -> String { LiveActivityToolTable.label(for: tool) }
    static func displayStatus(forToolStatus status: String) -> String { LiveActivityToolTable.status(for: status) }
    static func snapshotStatus(toolName: String, toolStatus: String) -> String {
        LiveActivityToolTable.snapshotStatus(toolName: toolName, toolStatus: toolStatus)
    }

    /// Assistant name for the identity row; "Senko" when the soul has none.
    static func currentSoulName() -> String {
        let name = SoulStore.cachedMetadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Senko" : name
    }

    // MARK: State

    private let env: LiveActivityEnvironment
    private let log = Logger(subsystem: "com.usesenko.app", category: "LiveActivity")

    private var currentID: String?
    private var startDate: Date?
    /// Last state handed to ActivityKit (audio-stamped and redacted).
    private(set) var lastPushedState: AgentActivityAttributes.ContentState?
    /// The same state before stamping, so later edits start from real titles.
    private var lastBuiltState: AgentActivityAttributes.ContentState?
    private var lastPushAt: Date?
    /// Number of pushes (request or update) since launch; diagnostics/tests.
    private(set) var pushCount = 0

    private var deferredWork: LiveActivityScheduledWork?
    private var deferredState: AgentActivityAttributes.ContentState?

    private var carouselIndex = 0
    private var minimalShowsTool = false
    private var keptCompleted: [String: LiveSessionSnapshot] = [:]
    private var deletedSessions: Set<String> = []

    private var awaitingDismissal = false
    private var isFinishing = false

    private var lastRenewAt: Date?
    private var renewRetry: LiveActivityScheduledWork?
    /// A renew ended the old activity but could not request the new one.
    private var pendingRecreate: (startDate: Date, state: AgentActivityAttributes.ContentState)?

    init(environment: LiveActivityEnvironment) {
        env = environment
    }

    /// Start time of the activity on screen; used for elapsed-time text.
    var taskStartTime: Date? { startDate }
    var hasActivity: Bool { currentID != nil }
    var isAwaitingDismissal: Bool { awaitingDismissal }
    var hasDeferredPush: Bool { deferredWork != nil }

    private var canCreate: Bool {
        env.isSupported && env.isSwitchOn() && env.host.areActivitiesEnabled
    }

    // MARK: Start

    /// Ends whatever is listed and requests a fresh activity for `sessions`.
    func startActivity(sessions: [LiveSessionSnapshot]) {
        guard canCreate else { return }
        let audio = env.audio()
        guard !sessions.isEmpty || audio.isLoaded else { return }

        awaitingDismissal = false
        isFinishing = false
        endEveryListed(including: currentID)
        cancelDeferred()
        cancelRenewRetry()
        carouselIndex = 0
        minimalShowsTool = false
        lastPushedState = nil
        lastBuiltState = nil
        lastPushAt = nil
        currentID = nil

        let now = env.clock.now
        // A renew that ended the activity but could not restart it leaves the
        // run's original start in the stash; a start that happens before the
        // next foreground return keeps it, so the elapsed timer is not reset.
        let start = pendingRecreate?.startDate ?? now
        startDate = start
        lastRenewAt = now

        let merged = mergeSessions(sessions, preferKept: false)
        var built = AgentActivityAttributes.ContentState(
            activeSessionCount: LiveActivityContent.runningCount(merged),
            sessions: merged, carouselIndex: 0, soulName: env.soulName(),
            latestToolIcon: latestToolIcon())
        built.minimalShowsTool = false
        guard !merged.isEmpty || audio.isLoaded else {
            startDate = nil
            return
        }
        let stamped = stamp(built)
        do {
            currentID = try env.host.request(startDate: start, state: stamped)
            pendingRecreate = nil
            record(built: built, pushed: stamped)
        } catch {
            // The stash (if any) survives, so the next foreground can recover it.
            log.error("request failed: \(error.localizedDescription, privacy: .public)")
            startDate = nil
        }
    }

    // MARK: Update

    /// Refreshes the activity with the current sessions. Starts one when
    /// none exists. Pushes are deduplicated and throttled (3 s foreground,
    /// 5 s background) except for `userAudioToggleSource`.
    func updateActivity(sessions: [LiveSessionSnapshot], source: String = #function) {
        guard canCreate else { return }
        let audio = env.audio()
        guard currentID != nil else {
            if !sessions.isEmpty || audio.isLoaded { startActivity(sessions: sessions) }
            return
        }
        let bypass = source == Self.userAudioToggleSource

        if awaitingDismissal {
            let live = sessions.filter { env.isSessionActive($0.sessionId) && !env.excludedSessionIDs().contains($0.sessionId) }
            if !live.isEmpty {
                // A new run began while the finished state was resting.
                startActivity(sessions: sessions)
            } else if let built = lastBuiltState {
                // Only audio can change in the resting state.
                submit(built, bypass: bypass)
            }
            return
        }

        let merged = mergeSessions(sessions, preferKept: true)
        carouselIndex = merged.count > 1 ? (carouselIndex + 1) % merged.count : 0
        let icon = latestToolIcon()
        minimalShowsTool = icon.isEmpty ? false : !minimalShowsTool
        let built = AgentActivityAttributes.ContentState(
            activeSessionCount: LiveActivityContent.runningCount(merged),
            sessions: merged, carouselIndex: carouselIndex, soulName: env.soulName(),
            latestToolIcon: icon, minimalShowsTool: minimalShowsTool)
        submit(built, bypass: bypass)
    }

    /// Read-aloud state changed. Forwarded even when no run is active, so
    /// narration alone can show (or update) the activity. When narration has
    /// stopped and nothing is running, an audio-only activity is ended; one
    /// resting after completion is left for the user to see.
    func audioStateChanged(source: String) {
        let snapshots = env.currentSnapshots()
        let running = !env.activeSessionIDs().subtracting(env.excludedSessionIDs()).isEmpty
        if currentID != nil, !env.audio().isLoaded, snapshots.isEmpty, !running,
           !awaitingDismissal, lastPushedState?.allCompleted != true {
            endActivity()
            return
        }
        updateActivity(sessions: snapshots, source: source)
    }

    // MARK: Completion

    /// Shows one session as finished while others keep running.
    func markSessionCompleted(sessionId: String, lastMessage: String) {
        guard !deletedSessions.contains(sessionId) else { return }
        let shown = (deferredBuiltSessions() ?? lastBuiltState?.sessions ?? [])
            .first { $0.sessionId == sessionId }
        let base = shown ?? keptCompleted[sessionId] ?? LiveActivityContent.placeholderSnapshot(sessionId: sessionId)
        keptCompleted[sessionId] = LiveActivityContent.completed(base, lastMessage: lastMessage)
        env.requestKeepAliveRefresh("markSessionCompleted")
    }

    /// Rests the activity in its "all completed" state until the user comes
    /// back. Falls back to a hard end when there is nothing to show.
    func finishActivity(lastMessages: [String: String] = [:]) async {
        guard env.isSwitchOn() else { endActivity(); return }
        guard !isFinishing else { return }
        isFinishing = true
        defer { isFinishing = false }

        guard let id = currentID, let built = lastBuiltState, !built.sessions.isEmpty else {
            endActivity()
            return
        }
        let sessions = built.sessions.filter { !deletedSessions.contains($0.sessionId) }
        guard !sessions.isEmpty else { endActivity(); return }

        cancelDeferred()
        awaitingDismissal = true

        let missing = sessions.map(\.sessionId).filter { lastMessages[$0] == nil }
        let stored = missing.isEmpty ? [:] : await env.storedLastMessages(missing)

        let finished = sessions.map { snap -> LiveSessionSnapshot in
            if let provided = lastMessages[snap.sessionId] ?? stored[snap.sessionId] {
                return LiveActivityContent.completed(snap, lastMessage: provided)
            }
            if snap.isCompleted { return snap }
            return LiveActivityContent.completed(snap, lastMessage: "")
        }
        carouselIndex = 0
        minimalShowsTool = false
        var resting = built
        resting.sessions = finished
        resting.allCompleted = true
        resting.activeSessionCount = finished.count
        resting.carouselIndex = 0
        resting.latestToolIcon = LiveActivityContent.completedSymbol
        resting.minimalShowsTool = false
        resting.finishedAt = env.clock.now

        // The chat-store read suspended: an end, a new start, a delete or a
        // throttled update may have run meanwhile.
        guard awaitingDismissal, currentID == id else { return }
        let survivors = finished.filter { !deletedSessions.contains($0.sessionId) }
        guard !survivors.isEmpty else { endActivity(); return }
        resting.sessions = survivors
        resting.activeSessionCount = survivors.count
        // A deferred push queued during the await holds the running state and
        // would overwrite the resting one when it fires.
        cancelDeferred()
        push(resting)
    }

    /// Foreground return: clear a finished activity and, when work is still
    /// running, let the keep-alive manager start a fresh one.
    func dismissFinishedActivityOnForeground() {
        guard awaitingDismissal || lastPushedState?.allCompleted == true else { return }
        endActivity()
        if !env.activeSessionIDs().subtracting(env.excludedSessionIDs()).isEmpty {
            env.requestKeepAliveRefresh("dismissFinishedActivityOnForeground")
        }
    }

    /// Removes a deleted session from the activity for the rest of the process.
    func handleSessionDeleted(_ sessionId: String) {
        deletedSessions.insert(sessionId)
        keptCompleted[sessionId] = nil
        guard currentID != nil, let built = lastBuiltState else { return }

        let othersRunning = !env.activeSessionIDs()
            .subtracting(env.excludedSessionIDs()).subtracting([sessionId]).isEmpty
        if othersRunning && !awaitingDismissal {
            env.requestKeepAliveRefresh("handleSessionDeleted")
            return
        }
        let remaining = built.sessions.filter { $0.sessionId != sessionId }
        if remaining.isEmpty && keptCompleted.isEmpty {
            endActivity()
            return
        }
        guard remaining.count != built.sessions.count else { return }

        cancelDeferred()
        carouselIndex = 0
        minimalShowsTool = false
        var trimmed = built
        trimmed.sessions = remaining
        trimmed.carouselIndex = 0
        trimmed.minimalShowsTool = false
        trimmed.activeSessionCount = built.allCompleted ? remaining.count : LiveActivityContent.runningCount(remaining)
        push(trimmed)
    }

    // MARK: End

    /// Ends every agent activity at once and forgets all state.
    func endActivity() {
        awaitingDismissal = false
        isFinishing = false
        cancelDeferred()
        cancelRenewRetry()
        lastPushedState = nil
        lastBuiltState = nil
        lastPushAt = nil
        keptCompleted = [:]
        pendingRecreate = nil
        endEveryListed(including: currentID)
        currentID = nil
        startDate = nil
        carouselIndex = 0
        minimalShowsTool = false
    }

    // MARK: Renew / stale cleanup

    /// Called at launch, from keep-alive setup and on every foreground return.
    /// Clears activities left by a killed process and, on a foreground return,
    /// renews the current one to reset its update budget.
    func cleanupStaleActivities(source: String) {
        guard env.isSupported else { return }
        let foreground = source == Self.foregroundReturnSource

        if foreground, currentID == nil, let stash = pendingRecreate {
            recreate(stash)
        }

        if currentID != nil {
            guard !awaitingDismissal, foreground else { return }
            renewIfDue()
        } else {
            endEveryListed()
        }
    }

    private func renewIfDue() {
        // A just-requested activity is registered asynchronously; renewing one
        // the system does not list yet churns endlessly.
        guard !env.host.listedActivityIDs().isEmpty, renewedState() != nil else { return }
        let now = env.clock.now
        if let last = lastRenewAt, now.timeIntervalSince(last) < Self.renewSpacing { return }
        lastRenewAt = now

        guard env.appState() == .active else {
            // Not active yet: keep the old activity and try once more shortly.
            // The state is rebuilt when the retry fires, so updates pushed in
            // the meantime are not rolled back.
            cancelRenewRetry()
            renewRetry = env.clock.schedule(after: Self.renewRetryDelay) { [weak self] in
                guard let self else { return }
                self.renewRetry = nil
                guard self.env.appState() == .active, !self.awaitingDismissal, self.currentID != nil,
                      let renewed = self.renewedState() else { return }
                self.performRenew(renewed)
            }
            return
        }
        if let renewed = renewedState() { performRenew(renewed) }
    }

    /// The state a renew restarts with: the newest built state (a throttled
    /// one waiting for its window counts), minus deleted sessions and sessions
    /// that are neither active nor held as completed. Nil when nothing is left.
    private func renewedState() -> AgentActivityAttributes.ContentState? {
        guard let base = deferredState ?? lastBuiltState, !base.sessions.isEmpty else { return nil }
        let kept = base.sessions.filter {
            !deletedSessions.contains($0.sessionId)
                && (env.isSessionActive($0.sessionId) || keptCompleted[$0.sessionId] != nil)
        }
        guard !kept.isEmpty else { return nil }
        var renewed = base
        renewed.sessions = kept
        renewed.carouselIndex = 0
        renewed.activeSessionCount = base.allCompleted ? kept.count : LiveActivityContent.runningCount(kept)
        return renewed
    }

    private func performRenew(_ built: AgentActivityAttributes.ContentState) {
        guard let id = currentID, let start = startDate else { return }
        carouselIndex = 0
        cancelDeferred()
        env.host.endImmediately(id: id, state: LiveActivityContent.emptyState)
        currentID = nil
        let stamped = stamp(built)
        do {
            currentID = try env.host.request(startDate: start, state: stamped)
            record(built: built, pushed: stamped)
        } catch {
            // The app slipped to the background mid-renew; the next foreground
            // return re-requests it with the original start date.
            log.error("renew restart failed: \(error.localizedDescription, privacy: .public)")
            pendingRecreate = (start, built)
        }
    }

    private func recreate(_ stash: (startDate: Date, state: AgentActivityAttributes.ContentState)) {
        guard canCreate else { return }
        // Sessions may have ended or been deleted while the stash waited.
        let kept = stash.state.sessions.filter {
            !deletedSessions.contains($0.sessionId)
                && (env.isSessionActive($0.sessionId) || keptCompleted[$0.sessionId] != nil)
        }
        guard !kept.isEmpty else {
            pendingRecreate = nil
            return
        }
        var state = stash.state
        state.sessions = kept
        state.carouselIndex = 0
        state.activeSessionCount = state.allCompleted ? kept.count : LiveActivityContent.runningCount(kept)
        let stamped = stamp(state)
        do {
            currentID = try env.host.request(startDate: stash.startDate, state: stamped)
            startDate = stash.startDate
            pendingRecreate = nil
            lastRenewAt = env.clock.now
            carouselIndex = 0
            record(built: state, pushed: stamped)
        } catch {
            log.error("recreate failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Push pipeline

    private func submit(_ built: AgentActivityAttributes.ContentState, bypass: Bool) {
        let stamped = stamp(built)
        if stamped == lastPushedState {
            cancelDeferred()
            return
        }
        if bypass {
            cancelDeferred()
            push(built)
            return
        }
        let window = env.appState() == .background ? Self.backgroundThrottle : Self.foregroundThrottle
        let now = env.clock.now
        if let last = lastPushAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed < window {
                deferredState = built
                if deferredWork == nil {
                    deferredWork = env.clock.schedule(after: window - elapsed) { [weak self] in
                        self?.flushDeferred()
                    }
                }
                return
            }
        }
        cancelDeferred()
        push(built)
    }

    private func flushDeferred() {
        deferredWork = nil
        guard let queued = deferredState else { return }
        deferredState = nil
        let built = removingDeleted(queued)
        guard currentID != nil, !built.sessions.isEmpty || env.audio().isLoaded,
              stamp(built) != lastPushedState else { return }
        push(built)
    }

    private func push(_ built: AgentActivityAttributes.ContentState) {
        guard let id = currentID else { return }
        let stamped = stamp(built)
        record(built: built, pushed: stamped)
        env.host.update(id: id, state: stamped)
    }

    private func record(built: AgentActivityAttributes.ContentState, pushed: AgentActivityAttributes.ContentState) {
        lastBuiltState = built
        lastPushedState = pushed
        lastPushAt = env.clock.now
        pushCount += 1
    }

    private func stamp(_ state: AgentActivityAttributes.ContentState) -> AgentActivityAttributes.ContentState {
        LiveActivityContent.stamped(state, audio: env.audio(), privacy: env.isPrivacyMode())
    }

    private func cancelDeferred() {
        deferredWork?.cancel()
        deferredWork = nil
        deferredState = nil
    }

    private func cancelRenewRetry() {
        renewRetry?.cancel()
        renewRetry = nil
    }

    // MARK: Helpers

    private func mergeSessions(_ input: [LiveSessionSnapshot], preferKept: Bool) -> [LiveSessionSnapshot] {
        let merged = LiveActivityContent.merge(
            input: input.filter { !deletedSessions.contains($0.sessionId) },
            kept: keptCompleted, preferKept: preferKept,
            isActive: env.isSessionActive, excluded: env.excludedSessionIDs())
        keptCompleted = merged.kept
        return merged.sessions
    }

    /// `state` without sessions deleted since it was built.
    private func removingDeleted(_ state: AgentActivityAttributes.ContentState) -> AgentActivityAttributes.ContentState {
        let remaining = state.sessions.filter { !deletedSessions.contains($0.sessionId) }
        guard remaining.count != state.sessions.count else { return state }
        var trimmed = state
        trimmed.sessions = remaining
        trimmed.carouselIndex = remaining.isEmpty ? 0 : min(max(0, state.carouselIndex), remaining.count - 1)
        trimmed.activeSessionCount = state.allCompleted ? remaining.count : LiveActivityContent.runningCount(remaining)
        return trimmed
    }

    private func deferredBuiltSessions() -> [LiveSessionSnapshot]? {
        deferredState?.sessions
    }

    private func latestToolIcon() -> String {
        guard let tool = env.latestToolName(), !tool.isEmpty else { return "" }
        return LiveActivityToolTable.symbol(for: tool)
    }

    /// Ends every listed activity, plus `current` when the system does not
    /// list it yet (a just-requested activity registers asynchronously).
    private func endEveryListed(including current: String? = nil) {
        guard env.isSupported else { return }
        let listed = env.host.listedActivityIDs()
        for id in listed {
            env.host.endImmediately(id: id, state: LiveActivityContent.emptyState)
        }
        if let current, !listed.contains(current) {
            env.host.endImmediately(id: current, state: LiveActivityContent.emptyState)
        }
    }
}
