import Foundation
import Observation

/// Something Senko asks the person before doing it, bound to the tool call that wants it (Task 7's card shows it on that
/// tool row). Codable: Task 7 keeps cards across launches.
struct CodeApprovalRequest: Codable, Equatable, Sendable {
    let toolUseID: String
    let kind: Kind
    /// What it is about, as the model sent it: the command line, or the project-relative path.
    let detail: String
    /// The card key the host made for this call (`CodeCardStore.mint`): the request belongs to that call alone, even
    /// when the provider reuses `toolUseID` in a later turn. Its card is kept under it.
    var cardID: String? = nil

    enum Kind: Codable, Equatable, Sendable {
        /// A shell command and what the classifier found in it (never empty; `unparsed` when it couldn't tell).
        case shell([CodeRisk])
        case deleteFile(path: String)
        /// A build machine, asked once per project (Phase 4 uses it).
        case buildMachine(id: String, label: String)
    }
}

/// The approvals of one project's chat, one at a time, in the order they were asked. An answer is Allow or Deny; the
/// 10-minute timeout, a Stop (the waiting tool call's task cancelled), the chat detaching (the app going to the
/// background closes it, which cancels the run), the project closing and the message ending all deny. Nothing is
/// remembered: every request asks (the build-machine grant is kept by `CodeAgentTools`, not here). The gate guards
/// against mistakes and plausible risky commands; it is not a sandbox (project commands run project code without asking).
/// Android twin: code/senko/CodeApprovalBroker.kt.
@MainActor @Observable
final class CodeApprovalBroker {
    /// How long a request waits for an answer before it is denied.
    static let timeout: Duration = .seconds(600)

    /// The request on screen (its tool row's approval card, and the workspace's banner), nil when nothing waits.
    private(set) var current: CodeApprovalRequest?
    /// Requests waiting behind `current`.
    var queued: [CodeApprovalRequest] { waiters.dropFirst().map(\.request) }

    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private var waiters: [Waiter] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var nextID = 0
    #if DEBUG
    /// Tests: every request made, in order.
    @ObservationIgnored private(set) var askedForTests: [CodeApprovalRequest] = []
    #endif

    private struct Waiter {
        let id: Int
        let request: CodeApprovalRequest
        let continuation: CheckedContinuation<Bool, Never>
    }

    init(clock: any Clock<Duration> = ContinuousClock()) {
        self.clock = clock
    }

    /// Waits for the person's answer to `request`: true for Allow. False for Deny, the timeout, a cancelled task and
    /// `denyAll`.
    func request(_ request: CodeApprovalRequest) async -> Bool {
        #if DEBUG
        askedForTests.append(request)
        #endif
        guard !Task.isCancelled else { return false }
        nextID += 1
        let id = nextID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters.append(Waiter(id: id, request: request, continuation: continuation))
                if waiters.count == 1 { show() }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, allowed: false) }
        }
    }

    /// The person's answer to the request on screen for `toolUseID`. Ignored when that isn't the one shown.
    func answer(toolUseID: String, allow: Bool) {
        guard let first = waiters.first, first.request.toolUseID == toolUseID else { return }
        resolve(first.id, allowed: allow)
    }

    /// The person's answer to `request`, as its card showed it: ignored unless it is the one waiting now (a card of an
    /// earlier request, or a second tap, does nothing).
    func answer(_ request: CodeApprovalRequest, allow: Bool) {
        guard let first = waiters.first, first.request == request else { return }
        resolve(first.id, allowed: allow)
    }

    /// Denies everything waiting: the project closed, the chat let go, the message ended.
    func denyAll() {
        timer?.cancel()
        timer = nil
        let all = waiters
        waiters = []
        current = nil
        for waiter in all { waiter.continuation.resume(returning: false) }
    }

    private func resolve(_ id: Int, allowed: Bool) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        if index == 0 {
            timer?.cancel()
            timer = nil
            current = nil
            if !waiters.isEmpty { show() }
        }
        waiter.continuation.resume(returning: allowed)
    }

    /// Shows the first waiting request and starts its timeout, from now.
    private func show() {
        guard let first = waiters.first else { return }
        current = first.request
        let id = first.id
        let wait = clock.codeDeadline(after: Self.timeout)
        timer = Task { [weak self] in
            do { try await wait() } catch { return }
            self?.resolve(id, allowed: false)
        }
    }
}

extension Clock where Duration == Swift.Duration {
    /// A sleep until `duration` from now, the deadline taken at once (so a test clock moved right after still counts).
    func codeDeadline(after duration: Duration) -> @Sendable () async throws -> Void {
        let end = now.advanced(by: duration)
        return { try await self.sleep(until: end, tolerance: nil) }
    }
}
