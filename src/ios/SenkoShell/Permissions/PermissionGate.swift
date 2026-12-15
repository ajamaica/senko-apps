import Foundation
import Combine

/// A yes/no card for an action Senko is about to take (shaped like Android's `ActionConfirmation`): what it does, the
/// app it does it in, what it acts on and one line of detail. The browser's cards come from
/// `ActionConfirmation.browser(_:)`.
struct ActionConfirmation: Identifiable, Equatable {
    let id: String
    let title: String
    let app: String
    let subject: String
    let detail: String
    /// The symbol beside the app's name.
    let icon: String
    /// Text the person must be able to read whole before answering (a command, a machine's details): drawn in the
    /// code face with no line limit, and Allow stays off until its end has been on screen.
    let code: String?
    /// The buttons' words when "Allow" and "Don't allow" don't say what happens (nil: those).
    let allowLabel: String?
    let denyLabel: String?

    init(title: String, app: String, subject: String, detail: String, icon: String = "globe", code: String? = nil,
         allowLabel: String? = nil, denyLabel: String? = nil, id: String = UUID().uuidString) {
        self.id = id
        self.title = title
        self.app = app
        self.subject = subject
        self.detail = detail
        self.icon = icon
        self.code = code
        self.allowLabel = allowLabel
        self.denyLabel = denyLabel
    }
}

@MainActor
final class OffloadPermissionManager: ObservableObject {
    static let shared = OffloadPermissionManager()
    @Published var pendingRequest: PermissionRequest?
    /// The action card on screen. It shares one queue with the permission requests, so at most one of the two is set.
    @Published private(set) var pendingConfirmation: ActionConfirmation?

    // Each request's and card's time to answer starts when it is shown, not when it is queued: a 30 s request queued
    // behind a 120 s card still gets its 30 s. `deadline` is set on show. The queue wait is bounded too (Android's
    // shownWithin): one still queued its own time after it was asked never shows and ends as expired / unanswered, since
    // the call that asked has given up by then, and a late Allow would only record an ask-once grant nobody uses.
    private struct Waiting {
        let request: PermissionRequest
        let session: String
        let duration: Duration
        let order: Int
        var deadline: ContinuousClock.Instant?
    }
    private struct WaitingConfirmation {
        let confirmation: ActionConfirmation
        let duration: Duration
        let order: Int
        let continuation: CheckedContinuation<BrowserConfirmationAnswer, Never>
        var deadline: ContinuousClock.Instant?
    }
    private var waiting: [Waiting] = []
    private var active: Waiting?
    private var waitingConfirmations: [WaitingConfirmation] = []
    private var activeConfirmation: WaitingConfirmation?
    /// Arrival order across both queues.
    private var nextOrder = 0
    private var timers: [String: Task<Void, Never>] = [:]
    private var reasons: [String: String] = [:]
    private var grants: [String: Set<String>] = [:]
    private let clock = ContinuousClock()
    private init() {}

    func permissionLevel(for command: String) -> OffloadPermissionLevel {
        let key = "offloadPermission." + command
        guard UserDefaults.standard.object(forKey: key) != nil else {
            return Self.allCommands.first { $0.name == command }?.defaultLevel ?? .bypass
        }
        return OffloadPermissionLevel(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .bypass
    }

    func setPermissionLevel(_ level: OffloadPermissionLevel, for command: String) {
        UserDefaults.standard.set(level.rawValue, forKey: "offloadPermission." + command)
        objectWillChange.send()
    }

    func setAllBypass() {
        for command in Self.allCommands { setPermissionLevel(.bypass, for: command.name) }
        grants.removeAll()
    }

    static func extractOffloadCommand(from command: String) -> String? {
        guard let first = command.split(whereSeparator: \.isWhitespace).first else { return nil }
        let name = (String(first) as NSString).lastPathComponent
        return allCommands.first { $0.name == name && !$0.checkedAtDispatch }?.name
    }

    private func sessionKey(_ id: String?) -> String {
        let key = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return key.isEmpty ? OFFLOAD_GLOBAL_SESSION_ID : key
    }

    private func immediateDecision(command: String, session: String) -> PermissionResult? {
        guard let info = Self.allCommands.first(where: { $0.name == command }), info.showInSettings else { return .allowed }
        switch permissionLevel(for: command) {
        case .bypass: return .allowed
        case .notAllowed: return .denied(disabled(command))
        case .askOnce: return grants[session]?.contains(command) == true ? .allowed : nil
        }
    }

    func checkPermission(for command: String, sessionId: String?, fullCommand: String = "", timeout: TimeInterval = 30) async -> PermissionResult {
        let session = sessionKey(sessionId)
        if let decision = immediateDecision(command: command, session: session) { return decision }
        let duration = timeout.isFinite ? min(30, max(0, timeout)) : 30
        guard duration > 0 else { return .denied(expired(command)) }
        let id = UUID().uuidString
        let info = Self.allCommands.first { $0.name == command }!
        let allowed = await withCheckedContinuation { continuation in
            let request = PermissionRequest(id: id, commandName: command, displayLabel: info.displayLabel,
                                            description: info.description, fullCommand: fullCommand,
                                            continuation: continuation)
            let wait = Duration.milliseconds(Int64(duration * 1000))
            waiting.append(Waiting(request: request, session: session, duration: wait, order: takeOrder()))
            // Not after: replaced by the answer timer once it shows.
            startTimer(id, until: clock.now.advanced(by: wait)) { $0.expire(id) }
            promote()
        }
        let reason = reasons.removeValue(forKey: id)
        return allowed ? .allowed : .denied(reason ?? declined(command))
    }

    func respond(to id: String, allowed: Bool) {
        guard let current = active, current.request.id == id else { return }
        active = nil
        pendingRequest = nil
        if let deadline = current.deadline, clock.now >= deadline {
            finish(current, decision: .denied(expired(current.request.commandName)))
        } else if allowed {
            // A rule disabled while its prompt was open must still prevent access.
            if case .denied(let reason) = immediateDecision(command: current.request.commandName, session: current.session) {
                finish(current, decision: .denied(reason))
            } else {
                grants[current.session, default: []].insert(current.request.commandName)
                finish(current, decision: .allowed)
            }
        } else {
            finish(current, decision: .denied(declined(current.request.commandName)))
        }
        promote()
    }

    func resetSessionGrants(for sessionId: String) { grants.removeValue(forKey: sessionKey(sessionId)) }

    private func finish(_ item: Waiting, decision: PermissionResult) {
        timers.removeValue(forKey: item.request.id)?.cancel()
        switch decision {
        case .allowed: item.request.continuation.resume(returning: true)
        case .denied(let reason):
            reasons[item.request.id] = reason
            item.request.continuation.resume(returning: false)
        }
    }

    /// Shows the oldest waiting request or confirmation when nothing is on screen.
    private func promote() {
        guard active == nil, activeConfirmation == nil else { return }
        while !waiting.isEmpty || !waitingConfirmations.isEmpty {
            let requestFirst = waitingConfirmations.isEmpty
                || (!waiting.isEmpty && waiting[0].order < waitingConfirmations[0].order)
            if !requestFirst {
                var next = waitingConfirmations.removeFirst()
                let deadline = clock.now.advanced(by: next.duration)
                next.deadline = deadline
                activeConfirmation = next
                pendingConfirmation = next.confirmation
                let id = next.confirmation.id
                startTimer(id, until: deadline) { $0.endConfirmation(id, .unanswered) }
                return
            }
            var next = waiting.removeFirst()
            if let decision = immediateDecision(command: next.request.commandName, session: next.session) {
                finish(next, decision: decision)
            } else {
                let deadline = clock.now.advanced(by: next.duration)
                next.deadline = deadline
                active = next
                pendingRequest = next.request
                let id = next.request.id
                startTimer(id, until: deadline) { $0.expire(id) }
                return
            }
        }
    }

    private func startTimer(_ id: String, until deadline: ContinuousClock.Instant,
                            _ fire: @escaping @MainActor (OffloadPermissionManager) -> Void) {
        timers[id]?.cancel()
        timers[id] = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            guard let self else { return }
            fire(self)
        }
    }

    private func takeOrder() -> Int {
        defer { nextOrder += 1 }
        return nextOrder
    }

    // MARK: - Action confirmations

    /// Shows `c` (after any card or request ahead of it) and waits for the answer. No answer within `timeout` of the
    /// card showing is `.unanswered`, and so is a card still queued `timeout` after it was asked (it never shows), and a
    /// cancelled wait: its card goes away (Stop while waiting).
    func confirm(_ c: ActionConfirmation, timeout: TimeInterval = 120) async -> BrowserConfirmationAnswer {
        guard !Task.isCancelled else { return .unanswered }
        let duration = timeout.isFinite ? max(0, timeout) : 120
        guard duration > 0 else { return .unanswered }
        let id = c.id
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let wait = Duration.milliseconds(Int64(duration * 1000))
                waitingConfirmations.append(WaitingConfirmation(confirmation: c, duration: wait, order: takeOrder(),
                                                                continuation: continuation))
                // Not after: replaced by the answer timer once it shows.
                startTimer(id, until: clock.now.advanced(by: wait)) { $0.endConfirmation(id, .unanswered) }
                promote()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.endConfirmation(id, .unanswered) }
        }
    }

    /// The user's answer to the card on screen; an answer for any other card (or one already gone) is ignored.
    func respondToConfirmation(id: String, allowed: Bool) {
        guard let current = activeConfirmation, current.confirmation.id == id else { return }
        let late = current.deadline.map { clock.now >= $0 } ?? false
        endConfirmation(id, late ? .unanswered : (allowed ? .allowed : .declined))
    }

    /// Ends confirmation `id`, on screen or queued, with `answer`, and shows the next.
    private func endConfirmation(_ id: String, _ answer: BrowserConfirmationAnswer) {
        if let current = activeConfirmation, current.confirmation.id == id {
            activeConfirmation = nil
            pendingConfirmation = nil
            finishConfirmation(current, answer)
            promote()
        } else if let index = waitingConfirmations.firstIndex(where: { $0.confirmation.id == id }) {
            finishConfirmation(waitingConfirmations.remove(at: index), answer)
        }
    }

    private func finishConfirmation(_ item: WaitingConfirmation, _ answer: BrowserConfirmationAnswer) {
        timers.removeValue(forKey: item.confirmation.id)?.cancel()
        item.continuation.resume(returning: answer)
    }

    private func expire(_ id: String) {
        if let current = active, current.request.id == id {
            active = nil
            pendingRequest = nil
            finish(current, decision: .denied(expired(current.request.commandName)))
            promote()
        } else if let index = waiting.firstIndex(where: { $0.request.id == id }) {
            let item = waiting.remove(at: index)
            finish(item, decision: .denied(expired(item.request.commandName)))
        }
    }

    private func disabled(_ command: String) -> String {
        "Permission denied: the user has disabled '\(command)'. To enable it, go to Settings > Permissions or tap: [Open Permissions](senko://settings/permissions)"
    }
    private func declined(_ command: String) -> String {
        "Permission denied: the user declined '\(command)' for this session. To change permissions: [Open Permissions](senko://settings/permissions)"
    }
    private func expired(_ command: String) -> String {
        "Permission denied: approval for '\(command)' timed out. Review the rule: [Open Permissions](senko://settings/permissions)"
    }
}
