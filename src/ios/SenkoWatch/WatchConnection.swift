import Observation
import WatchConnectivity
import WatchKit

@MainActor @Observable
final class WatchConnection: NSObject, WCSessionDelegate {
    static let shared = WatchConnection()

    /// Whether the last request reached the iPhone.
    enum Link { case connecting, live, offline }

    var snapshot = SenkoWatchProtocol.Snapshot()
    var isSending = false
    var error: String?
    var selectedRunID: String?
    var pendingCommand: SenkoWatchProtocol.Command?
    private(set) var link = Link.connecting
    /// The iPhone has sent its state at least once, now or before this launch.
    private(set) var hasPhoneState = false
    var hasConnected: Bool { link == .live }
    /// Poll faster while a task runs or the iPhone has just gone quiet.
    var refreshInterval: Duration {
        if missedRefreshes == 1 { return .seconds(2) }
        if snapshot.runs.contains(where: \.isActive) { return .seconds(3) }
        return link == .offline ? .seconds(5) : .seconds(10)
    }
    /// The first request often fails while the iPhone app is still being woken.
    /// Only a second miss in a row counts as out of reach.
    @ObservationIgnored private var missedRefreshes = 0
    @ObservationIgnored private var inFlightRefresh: Task<Void, Never>?
    @ObservationIgnored private var lastPhoneUpdate = Date.distantPast

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Siri can launch the app straight into an intent, before activation finishes.
    func waitUntilActivated(timeout: Duration = .seconds(5)) async -> Bool {
        guard WCSession.isSupported() else { return false }
        let deadline = ContinuousClock.now + timeout
        while WCSession.default.activationState != .activated, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return WCSession.default.activationState == .activated
    }

    /// Concurrent callers share one round trip, and all of them see its result.
    /// An intent must not read a stale snapshot because the UI refresh got there first.
    func refresh() async {
        if let inFlightRefresh { return await inFlightRefresh.value }
        guard WCSession.default.activationState == .activated else { return }
        let task = Task { await performRefresh() }
        inFlightRefresh = task
        await task.value
        inFlightRefresh = nil
    }

    private func performRefresh() async {
        do {
            let reply = try await send(.init(action: .refresh), timeout: .seconds(10))
            apply(reply.snapshot)
            link = .live
            missedRefreshes = 0
        } catch {
            // Keep what the iPhone last sent: one missed request must not empty
            // the screen. The view says the iPhone is out of reach.
            missedRefreshes += 1
            if missedRefreshes > 1 { link = .offline }
            // Do not overwrite an explicit task-send error during background refresh.
        }
    }

    func submit(_ prompt: String, sessionID: String?) async {
        guard !isSending else { return }
        if let pendingCommand,
           pendingCommand.prompt != prompt || pendingCommand.sessionID != sessionID {
            error = "Check delivery of your previous task before starting another."
            return
        }
        // Keep the same ID if an acknowledgement is lost. A retry must not run twice.
        if pendingCommand == nil {
            pendingCommand = .init(action: .submit, prompt: prompt, sessionID: sessionID)
        }
        guard let command = pendingCommand else { return }
        isSending = true
        error = nil
        defer { isSending = false }
        do {
            let reply = try await send(command, timeout: .seconds(20))
            apply(reply.snapshot)
            link = .live
            if let failure = reply.error {
                error = failure
                // The phone explicitly rejected this request. A new send is safe.
                pendingCommand = nil
                return
            }
            selectedRunID = reply.acceptedRunID
            pendingCommand = nil
            WKInterfaceDevice.current().play(.success)
        } catch {
            self.error = "Couldn’t confirm delivery. Keep your iPhone nearby, then retry. Retrying won’t send the task twice."
        }
    }

    func stop(_ id: String) async {
        do {
            let reply = try await send(.init(action: .cancel, runID: id), timeout: .seconds(15))
            apply(reply.snapshot)
            link = .live
            error = reply.error
        } catch { self.error = "Couldn’t stop this task. Stop it in Senko on your iPhone." }
    }

    /// WatchConnectivity may never call back when the iPhone drops out mid-request.
    /// Without a deadline one lost request would block every later refresh.
    private func send(_ command: SenkoWatchProtocol.Command, timeout: Duration) async throws -> SenkoWatchProtocol.Reply {
        guard WCSession.default.activationState == .activated else {
            throw SenkoWatchProtocol.Failure("Connect to your iPhone first.")
        }
        let data = try JSONEncoder().encode(command)
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            // Unlike phone-to-Watch messaging, this can wake the paired phone.
            // Commands are never queued for delayed background execution.
            WCSession.default.sendMessageData(data, replyHandler: { response in
                once.resume(with: Result { try JSONDecoder().decode(SenkoWatchProtocol.Reply.self, from: response) })
            }, errorHandler: { once.resume(with: .failure($0)) })
            Task {
                try? await Task.sleep(for: timeout)
                once.resume(with: .failure(SenkoWatchProtocol.Failure("Your iPhone did not answer.")))
            }
        }
    }

    private func apply(_ state: SenkoWatchProtocol.Snapshot) {
        guard state.version == SenkoWatchProtocol.version, state.updatedAt >= lastPhoneUpdate else { return }
        let wasActive = Set(snapshot.runs.filter(\.isActive).map(\.id))
        lastPhoneUpdate = state.updatedAt
        snapshot = state
        hasPhoneState = true
        if state.blocked { selectedRunID = nil }
        // A tap on the wrist when a task that was running ends.
        for run in state.runs where wasActive.contains(run.id) && !run.isActive {
            WKInterfaceDevice.current().play(run.state == .completed ? .success : .failure)
        }
    }

    /// The system keeps the last state the iPhone pushed. Showing it at launch
    /// fills the screen before the first request returns, or when it cannot.
    private func applyPushedState(_ context: [String: Any]) {
        guard let data = context[SenkoWatchProtocol.contextKey] as? Data,
              let state = try? JSONDecoder().decode(SenkoWatchProtocol.Snapshot.self, from: data) else { return }
        apply(state)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let pushed = session.receivedApplicationContext[SenkoWatchProtocol.contextKey] as? Data
        Task { @MainActor in
            if let pushed { applyPushedState([SenkoWatchProtocol.contextKey: pushed]) }
            await refresh()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[SenkoWatchProtocol.contextKey] as? Data else { return }
        Task { @MainActor in applyPushedState([SenkoWatchProtocol.contextKey: data]) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in await refresh() }
    }
}

/// Lets a reply, an error and a deadline race for one continuation.
private final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?

    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }

    func resume(with result: Result<Value, Error>) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }
}
