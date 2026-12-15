import Foundation
import UIKit
@testable import Senko

/// Deterministic clock: time only moves in `advance(by:)`, and due work runs
/// in deadline order during that call.
@MainActor
final class ManualLiveActivityClock: LiveActivityClock {
    private final class Work: LiveActivityScheduledWork {
        let deadline: Date
        let order: Int
        let action: @MainActor @Sendable () -> Void
        var cancelled = false
        init(deadline: Date, order: Int, action: @escaping @MainActor @Sendable () -> Void) {
            self.deadline = deadline
            self.order = order
            self.action = action
        }
        func cancel() { cancelled = true }
    }

    private(set) var now: Date
    private var pending: [Work] = []
    private var counter = 0

    init(now: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) {
        self.now = now
    }

    var pendingCount: Int { pending.filter { !$0.cancelled }.count }

    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> LiveActivityScheduledWork {
        counter += 1
        let work = Work(deadline: now.addingTimeInterval(max(0, delay)), order: counter, action: action)
        pending.append(work)
        return work
    }

    func advance(by interval: TimeInterval) {
        let target = now.addingTimeInterval(interval)
        while let next = pending
            .filter({ !$0.cancelled && $0.deadline <= target })
            .min(by: { ($0.deadline, $0.order) < ($1.deadline, $1.order) }) {
            pending.removeAll { $0 === next }
            now = max(now, next.deadline)
            next.action()
        }
        pending.removeAll { $0.cancelled }
        now = target
    }
}

/// Records every ActivityKit call the manager makes.
@MainActor
final class FakeLiveActivityHost: LiveActivityHost {
    enum Call: Equatable {
        case request(id: String, startDate: Date)
        case update(id: String)
        case end(id: String)
    }

    struct Failure: Error {}

    var areActivitiesEnabled = true
    /// Activities the "system" lists. Requests are registered immediately
    /// unless `registerOnRequest` is false.
    var listed: [String] = []
    var registerOnRequest = true
    var failNextRequest = false
    private(set) var calls: [Call] = []
    private(set) var states: [String: AgentActivityAttributes.ContentState] = [:]
    private(set) var startDates: [String: Date] = [:]
    private var nextID = 0
    /// Most recently requested id; survives `resetCalls()`.
    private(set) var lastRequestedID: String?

    func listedActivityIDs() -> [String] { listed }

    func request(startDate: Date, state: AgentActivityAttributes.ContentState) throws -> String {
        if failNextRequest {
            failNextRequest = false
            throw Failure()
        }
        nextID += 1
        let id = "activity-\(nextID)"
        calls.append(.request(id: id, startDate: startDate))
        states[id] = state
        startDates[id] = startDate
        lastRequestedID = id
        if registerOnRequest { listed.append(id) }
        return id
    }

    func update(id: String, state: AgentActivityAttributes.ContentState) {
        calls.append(.update(id: id))
        states[id] = state
    }

    func endImmediately(id: String, state: AgentActivityAttributes.ContentState) {
        calls.append(.end(id: id))
        listed.removeAll { $0 == id }
    }

    var requests: [String] {
        calls.compactMap { if case let .request(id, _) = $0 { return id } else { return nil } }
    }
    var updates: Int { calls.filter { if case .update = $0 { return true } else { return false } }.count }
    var ends: [String] { calls.compactMap { if case let .end(id) = $0 { return id } else { return nil } } }

    /// Latest state of the most recently requested activity (independent of
    /// `resetCalls()`, which only clears the call log).
    var currentState: AgentActivityAttributes.ContentState? {
        lastRequestedID.flatMap { states[$0] }
    }

    func resetCalls() { calls = [] }
}

/// Mutable inputs behind a test `LiveActivityEnvironment`.
@MainActor
final class LiveActivityWorld {
    let host = FakeLiveActivityHost()
    let clock = ManualLiveActivityClock()
    var supported = true
    var switchOn = true
    var privacy = false
    var active: Set<String> = []
    var excluded: Set<String> = []
    var latestTool: String?
    var soul = "Kitsune"
    var audio = LiveActivityContent.AudioStamp()
    var appState: UIApplication.State = .active
    var stored: [String: String] = [:]
    var currentSnapshots: [LiveSessionSnapshot] = []
    /// Runs inside the chat-store lookup of a soft finish, i.e. while the
    /// manager is suspended; lets a test interleave other calls.
    var duringStoredLookup: (() -> Void)?
    private(set) var refreshRequests: [String] = []

    func environment() -> LiveActivityEnvironment {
        LiveActivityEnvironment(
            isSupported: supported,
            host: host,
            clock: clock,
            isSwitchOn: { [unowned self] in switchOn },
            isPrivacyMode: { [unowned self] in privacy },
            isSessionActive: { [unowned self] in active.contains($0) },
            activeSessionIDs: { [unowned self] in active },
            excludedSessionIDs: { [unowned self] in excluded },
            latestToolName: { [unowned self] in latestTool },
            soulName: { [unowned self] in soul },
            audio: { [unowned self] in audio },
            appState: { [unowned self] in appState },
            storedLastMessages: { [unowned self] ids in
                await Task.yield()
                duringStoredLookup?()
                return stored.filter { ids.contains($0.key) }
            },
            requestKeepAliveRefresh: { [unowned self] in refreshRequests.append($0) },
            currentSnapshots: { [unowned self] in currentSnapshots }
        )
    }

    func makeManager() -> AgentLiveActivityManager {
        AgentLiveActivityManager(environment: environment())
    }

    func snapshot(_ id: String, title: String = "Task", status: String = "Shell · ls") -> LiveSessionSnapshot {
        LiveSessionSnapshot(sessionId: id, title: title, toolIcon: "terminal", toolStatus: status, loopIteration: 1)
    }
}
