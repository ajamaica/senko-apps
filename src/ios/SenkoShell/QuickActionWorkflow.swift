//
//  QuickActionWorkflow.swift
//  SenkoApp
//
//  Voice and camera quick actions go Home, open a new chat, then show a cover. SwiftUI rebuilds
//  the chat while the stack changes, so a fixed delay isn't reliable: each step waits for the
//  screen to report a checkpoint, and a short timer covers the checkpoint that never comes.
//

import Combine
import SwiftUI

private let logger = AppLogger(category: "QuickAction")

@MainActor
final class QuickActionWorkflow: ObservableObject {
    enum State: Equatable {
        case idle
        case ensuringHome(ChatLaunchAction)
        case pendingDispatch(ChatLaunchAction)
        case waitingForChatMount(ChatLaunchAction, targetSessionId: String)
        case chatReady(ChatLaunchAction, targetSessionId: String)
        case coverPresenting(ChatLaunchAction, targetSessionId: String)
    }

    struct Timing: Sendable {
        /// How long Home gets to report itself before the flow carries on without it.
        var homeTimeout: Duration = .seconds(1)
        /// How long a ready chat gets to show its cover before the view is asked again.
        var coverRetry: Duration = .milliseconds(250)
        /// How long a presented cover keeps the flow alive, so launch code sees it as busy.
        var coverSettle: Duration = .seconds(1)
    }

    static let shared = QuickActionWorkflow()
    private static let maxCoverRetries = 2

    /// Stored before anyone hears about it, so a subscriber can read it from its callback. A
    /// `@Published` property sends first and stores second, and the chat's callbacks read this.
    private(set) var state: State = .idle
    /// Sends the current state on subscribing: a chat that mounts late relies on that. Stored, so
    /// SwiftUI's `onReceive` keeps one subscription rather than replaying the state each render.
    let statePublisher: AnyPublisher<State, Never>

    private let subject = CurrentValueSubject<State, Never>(.idle)
    private let timing: Timing
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @MainActor () -> ContinuousClock.Instant
    private var changedAt: ContinuousClock.Instant
    private var coverRetries = 0
    /// The current state's timer. Every state has at most one, and leaving it cancels it.
    private var timer: Task<Void, Never>?
    private var undelivered: [State] = []
    private var isDelivering = false

    init(timing: Timing = Timing(),
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.timing = timing
        self.sleep = sleep
        self.now = now
        changedAt = now()
        statePublisher = subject.eraseToAnyPublisher()
    }

    /// The flow has opened its chat, so a new-chat trigger it raised has nothing left to do.
    var hasOpenedItsChat: Bool {
        switch state {
        case .waitingForChatMount, .chatReady, .coverPresenting: true
        case .idle, .ensuringHome, .pendingDispatch: false
        }
    }

    // MARK: Events

    func start(_ action: ChatLaunchAction) {
        coverRetries = 0
        enter(.ensuringHome(action))
    }

    func markHome() {
        guard case .ensuringHome(let action) = state else { return ignored("markHome") }
        enter(.pendingDispatch(action))
    }

    func attachTargetSession(_ id: String) {
        guard case .pendingDispatch(let action) = state else { return ignored("attachTargetSession") }
        enter(.waitingForChatMount(action, targetSessionId: id))
    }

    func markChatReady(sessionId: String) {
        guard case .waitingForChatMount(let action, let target) = state, target == sessionId else {
            return ignored("markChatReady")
        }
        enter(.chatReady(action, targetSessionId: target))
    }

    func markCoverPresented() {
        guard case .chatReady(let action, let target) = state else { return ignored("markCoverPresented") }
        coverRetries = 0
        enter(.coverPresenting(action, targetSessionId: target))
    }

    func reset(reason: String) {
        coverRetries = 0
        guard state != .idle else { return }
        logger.info("reset: \(reason)")
        enter(.idle)
    }

    /// Clears a flow nothing has moved for more than `seconds`. A newer one is live: leave it.
    @discardableResult
    func resetIfStale(olderThan seconds: TimeInterval, reason: String) -> Bool {
        guard state != .idle else { return false }
        let (whole, attoseconds) = changedAt.duration(to: now()).components
        let age = Double(whole) + Double(attoseconds) / 1e18
        guard age > seconds else { return false }
        reset(reason: reason)
        return true
    }

    private func ignored(_ event: String) {
        logger.info("\(event) ignored in \(String(describing: self.state))")
    }

    // MARK: Transitions

    /// A transition made while subscribers are running stores at once and is sent after the
    /// current delivery ends, so every subscriber hears every state in order.
    private func enter(_ next: State) {
        timer?.cancel()
        timer = nil
        objectWillChange.send()
        state = next
        changedAt = now()
        logger.info("state \(String(describing: next))")
        armTimer(for: next)
        undelivered.append(next)
        guard !isDelivering else { return }
        isDelivering = true
        while !undelivered.isEmpty { subject.send(undelivered.removeFirst()) }
        isDelivering = false
    }

    private func armTimer(for state: State) {
        switch state {
        case .ensuringHome(let action):
            runAfter(timing.homeTimeout, in: state) { workflow in
                logger.warning("Home didn't report in, carrying on")
                workflow.enter(.pendingDispatch(action))
            }
        case .chatReady(let action, let target):
            runAfter(timing.coverRetry, in: state) { workflow in
                guard workflow.coverRetries < Self.maxCoverRetries else {
                    logger.warning("cover never appeared, giving up")
                    workflow.coverRetries = 0
                    return workflow.enter(.idle)
                }
                workflow.coverRetries += 1
                workflow.enter(.waitingForChatMount(action, targetSessionId: target))
            }
        case .coverPresenting:
            runAfter(timing.coverSettle, in: state) { $0.enter(.idle) }
        case .idle, .pendingDispatch, .waitingForChatMount:
            break
        }
    }

    private func runAfter(_ delay: Duration, in expected: State,
                          perform: @escaping @MainActor (QuickActionWorkflow) -> Void) {
        let sleep = sleep
        timer = Task { [weak self] in
            try? await sleep(delay)
            guard !Task.isCancelled, let self, self.state == expected else { return }
            perform(self)
        }
    }
}

// MARK: - Chat side

struct QuickActionObserverModifier: ViewModifier {
    enum Reaction: Equatable {
        case none
        case waitingMatch
        case chatReady(ChatLaunchAction)
    }

    let sessionId: String?
    let isVisible: Bool
    let onWaitingMatch: () -> Void
    let onChatReady: (ChatLaunchAction) -> Void
    var workflow: QuickActionWorkflow = .shared

    /// What this chat does about a delivered state. `live` is the workflow's state now: a chatReady
    /// another view has already acted on is over, and acting again would start the action twice.
    static func reaction(to delivered: QuickActionWorkflow.State, live: QuickActionWorkflow.State,
                         sessionId: String?) -> Reaction {
        switch delivered {
        case .waitingForChatMount(_, let target) where target == sessionId:
            .waitingMatch
        case .chatReady(let action, let target) where target == sessionId && live == delivered:
            .chatReady(action)
        default:
            .none
        }
    }

    func body(content: Content) -> some View {
        // `isVisible` is not read here: in a publisher callback this struct may be an old copy.
        // The chat's closures read the live value themselves.
        content
            .onReceive(workflow.statePublisher) { delivered in
                switch Self.reaction(to: delivered, live: workflow.state, sessionId: sessionId) {
                case .none: break
                case .waitingMatch: onWaitingMatch()
                case .chatReady(let action): onChatReady(action)
                }
            }
            .onChange(of: isVisible) { _, visible in
                if visible { onWaitingMatch() }
            }
            .onChange(of: sessionId) { _, _ in onWaitingMatch() }
    }
}

extension View {
    /// Type-erased: `AIChatView.body` once crashed decoding its type on cold launch without it.
    func observingQuickActions(modifier: QuickActionObserverModifier) -> AnyView {
        AnyView(self.modifier(modifier))
    }
}
