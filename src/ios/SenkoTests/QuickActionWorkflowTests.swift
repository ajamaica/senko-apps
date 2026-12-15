import Combine
import XCTest
@testable import Senko

/// Timers that fire when the test says so. A cancelled timer's sleep still ends here, which is
/// the worst case: the task wakes up after its flow has gone. Sleeps reach this class through the
/// thread pool, so timers armed together can arrive in any order; pick them by delay.
@MainActor
private final class ManualTimers {
    private var sleepers: [(delay: Duration, resume: CheckedContinuation<Void, Never>)] = []

    nonisolated var sleep: @Sendable (Duration) async throws -> Void {
        { delay in await self.wait(delay) }
    }

    private func wait(_ delay: Duration) async {
        await withCheckedContinuation { sleepers.append((delay, $0)) }
    }

    var delays: [Duration] { sleepers.map(\.delay) }

    /// Wakes the timer armed `index` places in, oldest first, and lets the main actor run it.
    func fire(_ index: Int = 0) async {
        await settle()
        sleepers.remove(at: index).resume.resume()
        await settle()
    }

    /// The newest timer of this length that isn't a cancelled one, when flows are `settle`d apart.
    func fireNewest(_ delay: Duration) async {
        await settle()
        guard let index = delays.lastIndex(of: delay) else { return XCTFail("no \(delay) timer") }
        sleepers.remove(at: index).resume.resume()
        await settle()
    }

    func fireOldest(_ delay: Duration) async {
        await settle()
        guard let index = delays.firstIndex(of: delay) else { return XCTFail("no \(delay) timer") }
        sleepers.remove(at: index).resume.resume()
        await settle()
    }

    func settle() async {
        try? await Task.sleep(for: .milliseconds(20))
        for _ in 0..<20 { await Task.yield() }
    }

    func releaseAll() async {
        await settle()
        while !sleepers.isEmpty { sleepers.removeFirst().resume.resume() }
        await settle()
    }
}

@MainActor
final class QuickActionWorkflowTests: XCTestCase {
    private typealias State = QuickActionWorkflow.State
    private let timing = QuickActionWorkflow.Timing(homeTimeout: .seconds(1), coverRetry: .milliseconds(250),
                                                    coverSettle: .seconds(2))
    private var timers = ManualTimers()
    private var clock = ContinuousClock.now
    private var subscriptions: Set<AnyCancellable> = []

    private func make() -> QuickActionWorkflow {
        timers = ManualTimers()
        clock = ContinuousClock.now
        return QuickActionWorkflow(timing: timing, sleep: timers.sleep, now: { [unowned self] in clock })
    }

    override func tearDown() async throws {
        subscriptions = []
        await timers.releaseAll()
    }

    private func toChatReady(_ workflow: QuickActionWorkflow, _ action: ChatLaunchAction = .startVoice,
                             id: String = "chat") {
        workflow.start(action)
        workflow.markHome()
        workflow.attachTargetSession(id)
        workflow.markChatReady(sessionId: id)
    }

    // MARK: Transition table

    func testHappyPathWalksEveryCheckpoint() {
        let workflow = make()
        XCTAssertEqual(workflow.state, .idle)
        workflow.start(.openCamera)
        XCTAssertEqual(workflow.state, .ensuringHome(.openCamera))
        workflow.markHome()
        XCTAssertEqual(workflow.state, .pendingDispatch(.openCamera))
        workflow.attachTargetSession("a")
        XCTAssertEqual(workflow.state, .waitingForChatMount(.openCamera, targetSessionId: "a"))
        workflow.markChatReady(sessionId: "a")
        XCTAssertEqual(workflow.state, .chatReady(.openCamera, targetSessionId: "a"))
        workflow.markCoverPresented()
        XCTAssertEqual(workflow.state, .coverPresenting(.openCamera, targetSessionId: "a"))
    }

    func testEventsOutsideTheTableAreIgnored() {
        let workflow = make()
        workflow.markHome()
        workflow.attachTargetSession("a")
        workflow.markChatReady(sessionId: "a")
        workflow.markCoverPresented()
        XCTAssertEqual(workflow.state, .idle)

        workflow.start(.startVoice)
        workflow.attachTargetSession("a")
        workflow.markChatReady(sessionId: "a")
        workflow.markCoverPresented()
        XCTAssertEqual(workflow.state, .ensuringHome(.startVoice))

        workflow.markHome()
        workflow.markHome()
        workflow.markCoverPresented()
        XCTAssertEqual(workflow.state, .pendingDispatch(.startVoice))

        workflow.attachTargetSession("a")
        workflow.attachTargetSession("b")
        workflow.markCoverPresented()
        workflow.markChatReady(sessionId: "other")
        XCTAssertEqual(workflow.state, .waitingForChatMount(.startVoice, targetSessionId: "a"))
    }

    func testStartFromAnyStateBeginsAgain() {
        let workflow = make()
        toChatReady(workflow, .startVoice)
        workflow.start(.openCamera)
        XCTAssertEqual(workflow.state, .ensuringHome(.openCamera))
        workflow.markHome()
        workflow.attachTargetSession("b")
        workflow.markChatReady(sessionId: "b")
        workflow.markCoverPresented()
        workflow.start(.startVoice)
        XCTAssertEqual(workflow.state, .ensuringHome(.startVoice))
    }

    func testResetFromAnyStateGoesIdle() {
        let workflow = make()
        toChatReady(workflow)
        workflow.reset(reason: "test")
        XCTAssertEqual(workflow.state, .idle)
        workflow.reset(reason: "already idle")
        XCTAssertEqual(workflow.state, .idle)
    }

    func testHomeTimeoutCarriesOnSoTheUserIsNeverStranded() async {
        let workflow = make()
        workflow.start(.startVoice)
        await timers.settle()
        XCTAssertEqual(timers.delays, [.seconds(1)])
        await timers.fire()
        XCTAssertEqual(workflow.state, .pendingDispatch(.startVoice))
    }

    func testCoverRetryGoesBackToWaitingThenGivesUpAfterTwo() async {
        let workflow = make()
        toChatReady(workflow)
        await timers.settle()
        XCTAssertTrue(timers.delays.contains(.milliseconds(250)))
        for _ in 0..<2 {
            await timers.fireNewest(.milliseconds(250))
            XCTAssertEqual(workflow.state, .waitingForChatMount(.startVoice, targetSessionId: "chat"))
            workflow.markChatReady(sessionId: "chat")
            XCTAssertEqual(workflow.state, .chatReady(.startVoice, targetSessionId: "chat"))
            await timers.settle()
        }
        await timers.fireNewest(.milliseconds(250))
        XCTAssertEqual(workflow.state, .idle)
    }

    func testPresentingTheCoverResetsRetriesAndSettlesToIdle() async {
        let workflow = make()
        toChatReady(workflow)
        await timers.fireNewest(.milliseconds(250))
        workflow.markChatReady(sessionId: "chat")
        workflow.markCoverPresented()
        await timers.settle()
        XCTAssertTrue(timers.delays.contains(.seconds(2)))
        await timers.fireNewest(.seconds(2))
        XCTAssertEqual(workflow.state, .idle)

        // A later flow has its full two retries.
        toChatReady(workflow)
        for _ in 0..<2 {
            await timers.fireNewest(.milliseconds(250))
            workflow.markChatReady(sessionId: "chat")
        }
        XCTAssertEqual(workflow.state, .chatReady(.startVoice, targetSessionId: "chat"))
    }

    // MARK: Delivery

    func testSubscriberReadingStateSeesTheEmittedValue() {
        let workflow = make()
        var pairs: [(State, State)] = []
        workflow.statePublisher.sink { pairs.append(($0, workflow.state)) }.store(in: &subscriptions)
        toChatReady(workflow)
        workflow.markCoverPresented()
        workflow.reset(reason: "test")
        XCTAssertEqual(pairs.count, 7, "the value on subscribing, then six changes")
        for (emitted, read) in pairs { XCTAssertEqual(emitted, read) }
    }

    func testSubscribingLateReceivesTheCurrentState() {
        let workflow = make()
        workflow.start(.startVoice)
        workflow.markHome()
        workflow.attachTargetSession("late")
        var received: [State] = []
        workflow.statePublisher.sink { received.append($0) }.store(in: &subscriptions)
        XCTAssertEqual(received, [.waitingForChatMount(.startVoice, targetSessionId: "late")])
    }

    func testObjectWillChangeStillFiresForSwiftUI() {
        let workflow = make()
        var changes = 0
        workflow.objectWillChange.sink { changes += 1 }.store(in: &subscriptions)
        workflow.start(.startVoice)
        workflow.markHome()
        XCTAssertEqual(changes, 2)
    }

    func testNestedTransitionStoresAtOnceAndEverySubscriberHearsEveryStateInOrder() {
        let workflow = make()
        var first: [State] = []
        var second: [State] = []
        var readAfterNestedCall: State?
        workflow.statePublisher.sink { state in
            first.append(state)
            if case .waitingForChatMount(_, let id) = state {
                workflow.markChatReady(sessionId: id)
                readAfterNestedCall = workflow.state
            }
        }.store(in: &subscriptions)
        workflow.statePublisher.sink { second.append($0) }.store(in: &subscriptions)
        workflow.start(.startVoice)
        workflow.markHome()
        workflow.attachTargetSession("nested")
        let expected: [State] = [.idle, .ensuringHome(.startVoice), .pendingDispatch(.startVoice),
                                 .waitingForChatMount(.startVoice, targetSessionId: "nested"),
                                 .chatReady(.startVoice, targetSessionId: "nested")]
        XCTAssertEqual(readAfterNestedCall, .chatReady(.startVoice, targetSessionId: "nested"))
        XCTAssertEqual(first, expected)
        XCTAssertEqual(second, expected)
    }

    /// The chat's two steps from AIChatView: re-read `state`, mark ready, mark the cover from
    /// inside the chatReady callback.
    private func observeLikeTheChat(_ workflow: QuickActionWorkflow, id: String, applied: @escaping () -> Void) {
        workflow.statePublisher.sink { state in
            switch QuickActionObserverModifier.reaction(to: state, live: workflow.state, sessionId: id) {
            case .none: break
            case .waitingMatch:
                if case .waitingForChatMount(_, let target) = workflow.state, target == id {
                    workflow.markChatReady(sessionId: id)
                }
            case .chatReady:
                applied()
                workflow.markCoverPresented()
            }
        }.store(in: &subscriptions)
    }

    func testVoiceFlowReachesTheCoverExactlyOnce() async {
        let workflow = make()
        var covers = 0
        var applied = 0
        workflow.statePublisher.sink {
            if case .coverPresenting = $0 { covers += 1 }
        }.store(in: &subscriptions)
        observeLikeTheChat(workflow, id: "voice") { applied += 1 }
        workflow.start(.startVoice)
        workflow.markHome()
        workflow.attachTargetSession("voice")
        XCTAssertEqual(workflow.state, .coverPresenting(.startVoice, targetSessionId: "voice"))
        await timers.releaseAll()
        XCTAssertEqual(workflow.state, .idle)
        XCTAssertEqual(applied, 1)
        XCTAssertEqual(covers, 1)
    }

    /// Two live views can stand for one chat while the stack rebuilds. The first starts the action;
    /// the second still receives chatReady, and must not start it again.
    func testTwoViewsOfOneChatStartTheActionOnce() async {
        let workflow = make()
        var applied = 0
        observeLikeTheChat(workflow, id: "voice") { applied += 1 }
        observeLikeTheChat(workflow, id: "voice") { applied += 1 }
        workflow.start(.startVoice)
        workflow.markHome()
        workflow.attachTargetSession("voice")
        XCTAssertEqual(applied, 1)
    }

    /// The camera marks the cover from the cover's `onAppear`, later than chatReady.
    func testCameraRetryDoesNotStrandWhileTheCoverAnimatesIn() async {
        let workflow = make()
        var applied = 0
        workflow.statePublisher.sink { state in
            switch QuickActionObserverModifier.reaction(to: state, live: workflow.state, sessionId: "camera") {
            case .none: break
            case .waitingMatch: workflow.markChatReady(sessionId: "camera")
            case .chatReady: applied += 1
            }
        }.store(in: &subscriptions)
        toChatReady(workflow, .openCamera, id: "camera")
        await timers.fireNewest(.milliseconds(250))
        XCTAssertEqual(workflow.state, .chatReady(.openCamera, targetSessionId: "camera"))
        XCTAssertEqual(applied, 2, "the view is asked again; setting the cover twice is harmless")
        workflow.markCoverPresented()
        XCTAssertEqual(workflow.state, .coverPresenting(.openCamera, targetSessionId: "camera"))
    }

    func testObserverReactions() {
        let reaction = QuickActionObserverModifier.reaction
        let ready = State.chatReady(.openCamera, targetSessionId: "a")
        XCTAssertEqual(reaction(.waitingForChatMount(.openCamera, targetSessionId: "a"), .idle, "a"), .waitingMatch)
        XCTAssertEqual(reaction(.waitingForChatMount(.openCamera, targetSessionId: "a"), .idle, "b"), .none)
        XCTAssertEqual(reaction(.waitingForChatMount(.openCamera, targetSessionId: "a"), .idle, nil), .none)
        XCTAssertEqual(reaction(ready, ready, "a"), .chatReady(.openCamera))
        XCTAssertEqual(reaction(ready, ready, "b"), .none)
        XCTAssertEqual(reaction(ready, .coverPresenting(.openCamera, targetSessionId: "a"), "a"), .none)
        for state: State in [.idle, .ensuringHome(.startVoice), .pendingDispatch(.startVoice),
                             .coverPresenting(.startVoice, targetSessionId: "a")] {
            XCTAssertEqual(reaction(state, state, "a"), .none)
        }
    }

    // MARK: Timers belong to one flow

    func testOldTimersDoNothingAfterReset() async {
        let workflow = make()
        workflow.start(.startVoice)
        await timers.settle()
        workflow.reset(reason: "test")
        await timers.fire()
        XCTAssertEqual(workflow.state, .idle)
    }

    func testOldHomeTimerDoesNotActOnANewerFlowWithTheSameAction() async {
        let workflow = make()
        workflow.start(.startVoice)
        await timers.settle()
        workflow.start(.startVoice)
        await timers.fire(0)
        XCTAssertEqual(workflow.state, .ensuringHome(.startVoice), "the first flow's timer has gone")
        await timers.fire(0)
        XCTAssertEqual(workflow.state, .pendingDispatch(.startVoice))
    }

    func testOldSettleTimerDoesNotEndASecondCoverEarly() async {
        let workflow = make()
        toChatReady(workflow)
        workflow.markCoverPresented()
        await timers.settle()
        toChatReady(workflow)
        workflow.markCoverPresented()
        await timers.fireOldest(.seconds(2))
        XCTAssertEqual(workflow.state, .coverPresenting(.startVoice, targetSessionId: "chat"))
        await timers.fireNewest(.seconds(2))
        XCTAssertEqual(workflow.state, .idle)
    }

    func testOldRetryTimerDoesNothingOnceTheCoverIsUp() async {
        let workflow = make()
        toChatReady(workflow)
        await timers.settle()
        workflow.markCoverPresented()
        await timers.fireNewest(.milliseconds(250))
        XCTAssertEqual(workflow.state, .coverPresenting(.startVoice, targetSessionId: "chat"))
    }

    // MARK: resetIfStale

    func testResetIfStale() {
        let workflow = make()
        XCTAssertFalse(workflow.resetIfStale(olderThan: 10, reason: "idle"))

        workflow.start(.startVoice)
        clock += .seconds(10)
        XCTAssertFalse(workflow.resetIfStale(olderThan: 10, reason: "exactly at the limit is live"))
        XCTAssertEqual(workflow.state, .ensuringHome(.startVoice))

        clock += .seconds(1)
        workflow.markHome()
        clock += .seconds(9)
        XCTAssertFalse(workflow.resetIfStale(olderThan: 10, reason: "a transition keeps it fresh"))

        clock += .seconds(2)
        XCTAssertTrue(workflow.resetIfStale(olderThan: 10, reason: "old"))
        XCTAssertEqual(workflow.state, .idle)
    }

    func testResetIfStaleWithANonFiniteAgeLeavesTheFlowAlone() {
        let workflow = make()
        workflow.start(.startVoice)
        clock += .seconds(1000)
        XCTAssertFalse(workflow.resetIfStale(olderThan: .nan, reason: "test"))
        XCTAssertFalse(workflow.resetIfStale(olderThan: .infinity, reason: "test"))
        XCTAssertEqual(workflow.state, .ensuringHome(.startVoice))
    }

    func testStrandedWaitIsClearedByStaleCheckAndByTheNextStart() {
        let workflow = make()
        workflow.start(.startVoice)
        workflow.markHome()
        workflow.attachTargetSession("gone")
        clock += .seconds(60)
        XCTAssertEqual(workflow.state, .waitingForChatMount(.startVoice, targetSessionId: "gone"))
        XCTAssertTrue(workflow.resetIfStale(olderThan: 10, reason: "test"))

        workflow.start(.startVoice)
        workflow.markHome()
        workflow.attachTargetSession("gone")
        workflow.start(.openCamera)
        XCTAssertEqual(workflow.state, .ensuringHome(.openCamera))
    }

    // MARK: Launch routing

    func testOnlyAFlowPastDispatchOwnsItsChat() {
        let workflow = make()
        XCTAssertFalse(workflow.hasOpenedItsChat)
        workflow.start(.startVoice)
        XCTAssertFalse(workflow.hasOpenedItsChat)
        workflow.markHome()
        XCTAssertFalse(workflow.hasOpenedItsChat)
        workflow.attachTargetSession("a")
        XCTAssertTrue(workflow.hasOpenedItsChat)
        workflow.markChatReady(sessionId: "a")
        XCTAssertTrue(workflow.hasOpenedItsChat)
        workflow.markCoverPresented()
        XCTAssertTrue(workflow.hasOpenedItsChat)
        workflow.reset(reason: "test")
        XCTAssertFalse(workflow.hasOpenedItsChat)
    }

    /// Cold launch: the action arrives before any view exists, and Home may never report in.
    func testColdStartWaitsWithNoObserverAndALateRootStillSeesTheState() async {
        let workflow = make()
        workflow.start(.startVoice)
        await timers.fire()
        var seenByRoot: State?
        workflow.statePublisher.sink { seenByRoot = $0 }.store(in: &subscriptions)
        XCTAssertEqual(seenByRoot, .pendingDispatch(.startVoice))
    }

    private func lockedStore() -> SessionLockStore {
        let defaults = UserDefaults(suiteName: "quick-action-\(UUID().uuidString)")!
        defaults.set(true, forKey: SessionLockDefaultsKey.appLockEnabled)
        defaults.set(-1, forKey: SessionLockDefaultsKey.appLockIdleSeconds)
        let store = SessionLockStore(defaults: defaults)
        let launch = Date(timeIntervalSince1970: 21_000_000)
        store.now = { launch }
        store.isForeground = { true }
        store.evaluateAppLock()
        return store
    }

    private func shortcut(_ type: String) -> UIApplicationShortcutItem {
        UIApplicationShortcutItem(type: type, localizedTitle: type)
    }

    func testLockedShortcutStartsNoFlowUntilUnlockThenOnlyTheLatestOnce() {
        let shared = QuickActionWorkflow.shared
        shared.reset(reason: "test")
        addTeardownBlock { await MainActor.run { QuickActionWorkflow.shared.reset(reason: "test") } }
        let store = lockedStore()
        XCTAssertTrue(store.appIsLocked)
        let router = QuickActionRouter(lockStore: store)
        let before = router.newChatTrigger
        XCTAssertTrue(router.handle(shortcut(QuickActionRouter.ShortcutType.voiceChat)))
        XCTAssertTrue(router.handle(shortcut(QuickActionRouter.ShortcutType.cameraChat)))
        XCTAssertEqual(shared.state, .idle, "no microphone or camera flow starts under the lock")
        XCTAssertEqual(router.newChatTrigger, before)

        store.noteAppUnlock()
        router.releaseHeld()
        XCTAssertEqual(shared.state, .ensuringHome(.openCamera))
        XCTAssertEqual(router.newChatTrigger, before + 1)
        router.releaseHeld()
        XCTAssertEqual(router.newChatTrigger, before + 1, "released once")
    }

    func testDoubleTapOnAShortcutLeavesOneFlow() {
        let shared = QuickActionWorkflow.shared
        shared.reset(reason: "test")
        addTeardownBlock { await MainActor.run { QuickActionWorkflow.shared.reset(reason: "test") } }
        let router = QuickActionRouter(lockStore: SessionLockStore(defaults: UserDefaults(suiteName: "quick-action-\(UUID().uuidString)")!))
        var starts = 0
        shared.statePublisher.dropFirst().sink { if case .ensuringHome = $0 { starts += 1 } }.store(in: &subscriptions)
        let shortcut = shortcut(QuickActionRouter.ShortcutType.voiceChat)
        XCTAssertTrue(router.handle(shortcut))
        shared.markHome()
        XCTAssertTrue(router.handle(shortcut))
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(shared.state, .ensuringHome(.startVoice), "the second tap restarts it, one flow is live")
    }

    func testNewChatShortcutCancelsARunningFlow() {
        let shared = QuickActionWorkflow.shared
        addTeardownBlock { await MainActor.run { QuickActionWorkflow.shared.reset(reason: "test") } }
        shared.start(.startVoice)
        let router = QuickActionRouter(lockStore: SessionLockStore(defaults: UserDefaults(suiteName: "quick-action-\(UUID().uuidString)")!))
        XCTAssertTrue(router.handle(shortcut(QuickActionRouter.ShortcutType.newChat)))
        XCTAssertEqual(shared.state, .idle)
    }
}
