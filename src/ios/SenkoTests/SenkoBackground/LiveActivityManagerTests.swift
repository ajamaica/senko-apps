import XCTest
@testable import Senko

/// Black-box tests for the Live Activity manager (BI spec §4, gaps 11–20),
/// driven through a fake ActivityKit host and a manual clock.
@MainActor
final class LiveActivityManagerTests: XCTestCase {
    private var world: LiveActivityWorld!
    private var manager: AgentLiveActivityManager!

    override func setUp() async throws {
        world = LiveActivityWorld()
        manager = world.makeManager()
        Bundle.setLanguage("en")
    }

    override func tearDown() async throws {
        manager = nil
        world = nil
        let lang = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        Bundle.setLanguage(lang.isEmpty ? nil : lang)
    }

    private func startOne(_ id: String = "a", title: String = "Task") {
        world.active.insert(id)
        manager.startActivity(sessions: [world.snapshot(id, title: title)])
    }

    // MARK: Throttle timing (gap 13)

    func testForegroundThrottleDefersToTheEndOfTheThreeSecondWindow() {
        startOne()
        world.host.resetCalls()

        world.clock.advance(by: 1)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · one")], source: "t")
        world.clock.advance(by: 0.5)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · two")], source: "t")
        world.clock.advance(by: 0.5)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · three")], source: "t")
        XCTAssertEqual(world.host.updates, 0, "inside the 3 s window nothing is pushed")
        XCTAssertTrue(manager.hasDeferredPush)
        XCTAssertEqual(world.clock.pendingCount, 1, "later requests replace the state, not the timer")

        world.clock.advance(by: 0.99)
        XCTAssertEqual(world.host.updates, 0, "still inside the window at 2.99 s")
        world.clock.advance(by: 0.01)
        XCTAssertEqual(world.host.updates, 1, "one deferred push exactly at 3 s")
        XCTAssertEqual(world.host.currentState?.sessions.first?.toolStatus, "Shell · three", "carries the newest state")
        XCTAssertFalse(manager.hasDeferredPush)
    }

    func testBackgroundThrottleIsFiveSeconds() {
        startOne()
        world.appState = .background
        world.host.resetCalls()

        world.clock.advance(by: 3.5)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · bg")], source: "t")
        XCTAssertEqual(world.host.updates, 0, "3.5 s is inside the 5 s background window")
        world.clock.advance(by: 1.49)
        XCTAssertEqual(world.host.updates, 0)
        world.clock.advance(by: 0.01)
        XCTAssertEqual(world.host.updates, 1, "pushed at 5 s after the last push")
    }

    func testUpdateAfterTheWindowPushesImmediately() {
        startOne()
        world.host.resetCalls()
        world.clock.advance(by: 3)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · late")], source: "t")
        XCTAssertEqual(world.host.updates, 1)
        XCTAssertFalse(manager.hasDeferredPush)

        // The window restarts from that push.
        world.clock.advance(by: 2)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · later")], source: "t")
        XCTAssertEqual(world.host.updates, 1)
        world.clock.advance(by: 1)
        XCTAssertEqual(world.host.updates, 2)
    }

    func testUserAudioToggleBypassesTheThrottleAndCancelsTheDeferredPush() {
        startOne()
        world.host.resetCalls()
        world.clock.advance(by: 1)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · queued")], source: "t")
        XCTAssertTrue(manager.hasDeferredPush)

        world.audio = .init(isPlaying: true, isLoaded: true, title: "")
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · queued")],
                               source: AgentLiveActivityManager.userAudioToggleSource)
        XCTAssertEqual(world.host.updates, 1, "pushed at once")
        XCTAssertFalse(manager.hasDeferredPush, "deferred push cancelled")
        XCTAssertEqual(world.host.currentState?.isAudioPlaying, true)
        world.clock.advance(by: 10)
        XCTAssertEqual(world.host.updates, 1, "no stale deferred push fires later")
    }

    // MARK: Dedup (gap 12)

    func testIdenticalStateIsNotPushedButAnAudioChangeIs() {
        startOne()
        world.host.resetCalls()
        world.clock.advance(by: 10)
        manager.updateActivity(sessions: [world.snapshot("a")], source: "t")
        XCTAssertEqual(world.host.updates, 0, "same state → no push")

        world.audio = .init(isPlaying: false, isLoaded: true, title: "")
        manager.updateActivity(sessions: [world.snapshot("a")], source: "t")
        XCTAssertEqual(world.host.updates, 1, "audio-only change → push")
        XCTAssertEqual(world.host.currentState?.isAudioLoaded, true)
    }

    // MARK: Start filtering (gap 11)

    func testStartKeepsTrackedNonSystemSessionsAndCountsRunningOnly() {
        world.active = ["live", "system", "done"]
        world.excluded = ["system"]
        manager.markSessionCompleted(sessionId: "done", lastMessage: "Finished")
        manager.startActivity(sessions: [world.snapshot("live"), world.snapshot("gone"), world.snapshot("system")])
        let state = try? XCTUnwrap(world.host.currentState)
        XCTAssertEqual(state?.sessions.map(\.sessionId), ["live", "done"])
        XCTAssertEqual(state?.activeSessionCount, 1, "completed entries are not counted")
        XCTAssertEqual(state?.soulName, "Kitsune")
        XCTAssertEqual(world.refreshRequests, ["markSessionCompleted"])
    }

    func testStartEndsLeftoverActivitiesFirst() {
        world.host.listed = ["old-1", "old-2"]
        startOne()
        XCTAssertEqual(Array(world.host.ends.prefix(2)), ["old-1", "old-2"])
        XCTAssertEqual(world.host.requests.count, 1)
    }

    // MARK: Carousel and minimal toggle (gap 14)

    func testCarouselAdvancesModuloCountAndMinimalTogglesOnlyWithATool() {
        world.active = ["a", "b", "c"]
        let three = [world.snapshot("a"), world.snapshot("b"), world.snapshot("c")]
        manager.startActivity(sessions: three)
        XCTAssertEqual(world.host.currentState?.carouselIndex, 0)
        var indexes: [Int] = []
        var minimal: [Bool] = []
        for _ in 0..<4 {
            world.clock.advance(by: 3)
            manager.updateActivity(sessions: three, source: "t")
            indexes.append(world.host.currentState?.carouselIndex ?? -1)
            minimal.append(world.host.currentState?.minimalShowsTool ?? true)
        }
        XCTAssertEqual(indexes, [1, 2, 0, 1])
        XCTAssertEqual(minimal, [false, false, false, false], "no tool icon → toggle forced off")

        world.latestTool = "shell"
        minimal = []
        for _ in 0..<3 {
            world.clock.advance(by: 3)
            manager.updateActivity(sessions: three, source: "t")
            minimal.append(world.host.currentState?.minimalShowsTool ?? false)
            XCTAssertEqual(world.host.currentState?.latestToolIcon, "terminal")
        }
        XCTAssertEqual(minimal, [true, false, true])
    }

    // MARK: Soft finish and foreground dismissal (gap 15)

    func testSoftFinishRestsInTheCompletedStateAndForegroundClearsIt() async {
        world.active = ["a", "b"]
        manager.startActivity(sessions: [world.snapshot("a", title: "One"), world.snapshot("b", title: "Two")])
        world.stored = ["b": RawMessage.internalBridgeTexts[0]]
        world.clock.advance(by: 42)
        let long = "Line one\nline two " + String(repeating: "y", count: 300)

        await manager.finishActivity(lastMessages: ["a": long])
        let state = world.host.currentState
        XCTAssertEqual(state?.allCompleted, true)
        XCTAssertEqual(state?.finishedAt, world.clock.now)
        XCTAssertEqual(state?.activeSessionCount, 2)
        XCTAssertEqual(state?.carouselIndex, 0)
        XCTAssertEqual(state?.latestToolIcon, "checkmark.circle.fill")
        XCTAssertEqual(state?.minimalShowsTool, false)
        let a = state?.sessions.first { $0.sessionId == "a" }
        XCTAssertEqual(a?.lastMessage.count, 120)
        XCTAssertTrue(a?.lastMessage.hasPrefix("Line one line two yyy") == true)
        XCTAssertEqual(a?.toolStatus, "Completed")
        XCTAssertEqual(state?.sessions.first { $0.sessionId == "b" }?.lastMessage, "Task interrupted by a new message")
        XCTAssertTrue(manager.isAwaitingDismissal)

        // Foreground: ended, and restarted through keep-alive while work remains.
        world.active = ["c"]
        manager.dismissFinishedActivityOnForeground()
        XCTAssertFalse(manager.hasActivity)
        XCTAssertEqual(world.refreshRequests.last, "dismissFinishedActivityOnForeground")
    }

    func testSoftFinishWithSwitchOffEndsHard() async {
        startOne()
        world.switchOn = false
        await manager.finishActivity(lastMessages: [:])
        XCTAssertFalse(manager.hasActivity)
        XCTAssertEqual(world.host.ends.last, "activity-1")
    }

    // MARK: Deletion (gap 16)

    func testDeletingDuringSoftFinishTrimsAndDeletingTheLastEnds() async {
        world.active = ["a", "b"]
        manager.startActivity(sessions: [world.snapshot("a"), world.snapshot("b")])
        await manager.finishActivity(lastMessages: ["a": "done a", "b": "done b"])
        world.active = []

        manager.handleSessionDeleted("a")
        XCTAssertEqual(world.host.currentState?.sessions.map(\.sessionId), ["b"])
        XCTAssertEqual(world.host.currentState?.activeSessionCount, 1)
        XCTAssertTrue(manager.hasActivity)

        manager.handleSessionDeleted("b")
        XCTAssertFalse(manager.hasActivity, "nothing left → hard end")

        // A late completion for a deleted id is ignored.
        manager.markSessionCompleted(sessionId: "a", lastMessage: "late")
        XCTAssertFalse(world.refreshRequests.contains("markSessionCompleted"))
    }

    // MARK: Renew timing (gap 17)

    func testRenewOnlyOnForegroundReturnAndAtMostEveryFiveSeconds() {
        startOne()
        let start = world.clock.now
        world.clock.advance(by: 10)

        manager.cleanupStaleActivities(source: "BKA.setup")
        XCTAssertEqual(world.host.requests.count, 1, "other sources never renew")

        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.requests.count, 2, "renewed on foreground")
        XCTAssertEqual(world.host.ends.last, "activity-1")
        XCTAssertEqual(world.host.startDates["activity-2"], start, "renew keeps the original start date")

        world.clock.advance(by: 4.9)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.requests.count, 2, "4.9 s later: too soon")
        world.clock.advance(by: 0.1)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.requests.count, 3, "5 s later: renewed again")
    }

    func testRenewSkipsAnActivityTheSystemDoesNotListYet() {
        world.host.registerOnRequest = false
        startOne()
        world.clock.advance(by: 10)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.requests.count, 1)
        XCTAssertTrue(world.host.ends.isEmpty)
    }

    func testRenewDropsSessionsThatAreNoLongerActive() {
        world.active = ["a", "b"]
        manager.startActivity(sessions: [world.snapshot("a"), world.snapshot("b")])
        world.active = ["b"]
        world.clock.advance(by: 6)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.currentState?.sessions.map(\.sessionId), ["b"])

        world.active = []
        world.clock.advance(by: 6)
        world.host.resetCalls()
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertTrue(world.host.calls.isEmpty, "nothing left to renew → skip")
    }

    func testRenewWhileNotActiveRetriesOnceAfterHalfASecond() {
        startOne()
        world.clock.advance(by: 10)
        world.appState = .inactive
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.requests.count, 1, "old activity kept while not active")

        world.appState = .active
        world.clock.advance(by: 0.49)
        XCTAssertEqual(world.host.requests.count, 1)
        world.clock.advance(by: 0.01)
        XCTAssertEqual(world.host.requests.count, 2, "retried at 0.5 s")
    }

    func testRenewRetryGivesUpWhenStillNotActive() {
        startOne()
        world.clock.advance(by: 10)
        world.appState = .background
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        world.clock.advance(by: 1)
        XCTAssertEqual(world.host.requests.count, 1)
        XCTAssertTrue(manager.hasActivity)
        XCTAssertEqual(world.clock.pendingCount, 0, "only one retry")
    }

    func testRenewRestartFailureIsRecoveredOnTheNextForegroundWithTheOriginalStart() {
        startOne()
        let start = world.clock.now
        world.clock.advance(by: 10)
        world.host.failNextRequest = true
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertFalse(manager.hasActivity, "old one ended, new one failed")

        world.clock.advance(by: 30)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertTrue(manager.hasActivity)
        let id = world.host.requests.last!
        XCTAssertEqual(world.host.startDates[id], start)
        XCTAssertEqual(world.host.currentState?.sessions.map(\.sessionId), ["a"])
    }

    func testCleanupWithoutAnActivityEndsLeftovers() {
        world.host.listed = ["ghost"]
        manager.cleanupStaleActivities(source: "SenkoApp.init")
        XCTAssertEqual(world.host.ends, ["ghost"])
    }

    // MARK: Privacy (gap 18)

    func testPrivacyRedactionFieldByField() async {
        world.privacy = true
        world.latestTool = "browser"
        world.audio = .init(isPlaying: true, isLoaded: true, title: "Reply")
        world.active = ["a", "b"]
        manager.markSessionCompleted(sessionId: "b", lastMessage: "secret result")
        manager.startActivity(sessions: [world.snapshot("a", title: "Bank login")])
        let state = world.host.currentState
        XCTAssertEqual(state?.privacyMode, true)
        XCTAssertEqual(state?.soulName, "Kitsune")
        XCTAssertEqual(state?.latestToolIcon, "circle.dashed")
        XCTAssertEqual(state?.minimalShowsTool, false)
        XCTAssertEqual(state?.isAudioPlaying, true)
        XCTAssertEqual(state?.audioTitle, "Reply")
        let running = state?.sessions.first { $0.sessionId == "a" }
        XCTAssertEqual(running?.title, "Agent Task")
        XCTAssertEqual(running?.toolStatus, "Working…")
        XCTAssertEqual(running?.toolIcon, "circle.dashed")
        XCTAssertEqual(running?.lastMessage, "")
        let done = state?.sessions.first { $0.sessionId == "b" }
        XCTAssertEqual(done?.title, "Agent Task")
        XCTAssertEqual(done?.toolStatus, "")
        XCTAssertEqual(done?.toolIcon, "checkmark.circle.fill")
        XCTAssertEqual(done?.lastMessage, "Completed")

        await manager.finishActivity(lastMessages: [:])
        XCTAssertEqual(world.host.currentState?.latestToolIcon, "checkmark.circle.fill",
                       "all completed → checkmark even in privacy mode")
        XCTAssertNotNil(world.host.currentState?.finishedAt)
    }

    // MARK: Switch and availability (gaps 19, 20)

    func testSwitchOffBlocksCreationAndEndStillTearsDown() {
        startOne()
        world.switchOn = false
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · x")], source: "t")
        manager.endActivity()
        XCTAssertFalse(manager.hasActivity)
        XCTAssertEqual(world.host.ends, ["activity-1"])

        manager.startActivity(sessions: [world.snapshot("a")])
        XCTAssertEqual(world.host.requests.count, 1, "no new activity while the switch is off")
        world.switchOn = true
        manager.updateActivity(sessions: [world.snapshot("a")], source: "t")
        XCTAssertEqual(world.host.requests.count, 2, "switch on → re-created on the next update")
    }

    func testUnsupportedNeverCallsTheHost() async {
        world.supported = false
        manager = world.makeManager()
        world.active = ["a"]
        world.host.listed = ["x"]
        manager.startActivity(sessions: [world.snapshot("a")])
        manager.updateActivity(sessions: [world.snapshot("a")], source: "t")
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        await manager.finishActivity(lastMessages: [:])
        manager.handleSessionDeleted("a")
        manager.endActivity()
        XCTAssertTrue(world.host.calls.isEmpty)
    }

    // MARK: Audio

    func testAudioAloneStartsAnActivityAndToggleUpdatesItAtOnce() {
        world.audio = .init(isPlaying: true, isLoaded: true, title: "")
        manager.audioStateChanged(source: "readAloud")
        XCTAssertEqual(world.host.requests.count, 1, "read-aloud alone shows an activity")
        XCTAssertEqual(world.host.currentState?.sessions, [])
        XCTAssertEqual(world.host.currentState?.isAudioPlaying, true)

        world.clock.advance(by: 0.5)
        world.audio = .init(isPlaying: false, isLoaded: true, title: "")
        manager.audioStateChanged(source: AgentLiveActivityManager.userAudioToggleSource)
        XCTAssertEqual(world.host.updates, 1, "user toggle is not throttled")
        XCTAssertEqual(world.host.currentState?.isAudioPlaying, false)
    }

    // MARK: Content state decoding

    func testContentStateDecodesFromAMinimalOldPayload() throws {
        let json = #"{"activeSessionCount":1,"sessions":[{"sessionId":"s","title":"T","toolIcon":"globe","toolStatus":"x","loopIteration":2}],"carouselIndex":0,"soulName":"Senko"}"#
        let state = try JSONDecoder().decode(AgentActivityAttributes.ContentState.self, from: Data(json.utf8))
        XCTAssertEqual(state.sessions.first?.isCompleted, false)
        XCTAssertEqual(state.sessions.first?.lastMessage, "")
        XCTAssertEqual(state.privacyMode, false)
        XCTAssertEqual(state.latestToolIcon, "")
        XCTAssertNil(state.finishedAt)
        let empty = try JSONDecoder().decode(AgentActivityAttributes.ContentState.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, LiveActivityContent.emptyState)
    }

    func testContentStateSurvivesNullAndMistypedFieldsAndBadSessions() throws {
        let json = #"""
        {"activeSessionCount":null,"sessions":[null,"junk",{"sessionId":"s","title":7,"loopIteration":2.5,"isCompleted":null},{"sessionId":"t","title":"Two"}],
         "carouselIndex":"1","soulName":"Senko","finishedAt":"yesterday","privacyMode":1,"allCompleted":true}
        """#
        let state = try JSONDecoder().decode(AgentActivityAttributes.ContentState.self, from: Data(json.utf8))
        XCTAssertEqual(state.sessions.map(\.sessionId), ["s", "t"], "unreadable entries skipped, the rest kept")
        XCTAssertEqual(state.sessions.first?.title, "", "mistyped field → default")
        XCTAssertEqual(state.sessions.first?.loopIteration, 0, "non-integer number → default")
        XCTAssertEqual(state.sessions.first?.isCompleted, false)
        XCTAssertEqual(state.sessions.last?.title, "Two")
        XCTAssertEqual(state.activeSessionCount, 0)
        XCTAssertEqual(state.carouselIndex, 0)
        XCTAssertEqual(state.soulName, "Senko")
        XCTAssertNil(state.finishedAt)
        XCTAssertEqual(state.privacyMode, false)
        XCTAssertEqual(state.allCompleted, true, "valid fields next to bad ones still decode")
        XCTAssertThrowsError(try JSONDecoder().decode(AgentActivityAttributes.ContentState.self, from: Data("[]".utf8)),
                             "a payload that is not an object still fails")
    }

    func testSystemClockDelayConversionNeverTraps() {
        XCTAssertEqual(SystemLiveActivityClock.nanoseconds(.nan), 0)
        XCTAssertEqual(SystemLiveActivityClock.nanoseconds(-3), 0)
        XCTAssertEqual(SystemLiveActivityClock.nanoseconds(0.5), 500_000_000)
        let cap = UInt64(SystemLiveActivityClock.maximumDelay * 1_000_000_000)
        XCTAssertEqual(SystemLiveActivityClock.nanoseconds(.infinity), 0)
        XCTAssertEqual(SystemLiveActivityClock.nanoseconds(1e300), cap)
    }

    // MARK: Self-review regressions

    func testDeferredPushQueuedDuringSoftFinishDoesNotUndoTheRestingState() async {
        startOne()
        world.clock.advance(by: 1)
        world.duringStoredLookup = { [unowned self] in
            // Audio changes while the finish is suspended: a throttled update
            // of the old running state is queued.
            world.audio = .init(isPlaying: true, isLoaded: true, title: "")
            manager.updateActivity(sessions: [], source: "t")
        }
        await manager.finishActivity(lastMessages: [:])
        XCTAssertEqual(world.host.currentState?.allCompleted, true)
        XCTAssertFalse(manager.hasDeferredPush)
        world.clock.advance(by: 10)
        XCTAssertEqual(world.host.currentState?.allCompleted, true, "nothing reverts the resting state later")
    }

    func testDeleteDuringSoftFinishLookupIsNotRevived() async {
        world.active = ["a", "b"]
        manager.startActivity(sessions: [world.snapshot("a"), world.snapshot("b")])
        world.duringStoredLookup = { [unowned self] in manager.handleSessionDeleted("a") }
        await manager.finishActivity(lastMessages: [:])
        XCTAssertEqual(world.host.currentState?.sessions.map(\.sessionId), ["b"])
        XCTAssertEqual(world.host.currentState?.activeSessionCount, 1)
    }

    func testDeletingTheOnlySessionDuringSoftFinishLookupEnds() async {
        startOne()
        world.duringStoredLookup = { [unowned self] in
            world.active = []
            manager.handleSessionDeleted("a")
        }
        await manager.finishActivity(lastMessages: [:])
        XCTAssertFalse(manager.hasActivity)
        XCTAssertEqual(world.host.requests.count, 1, "no activity re-created")
    }

    func testDeferredPushDoesNotResurrectADeletedSession() {
        world.active = ["a", "b"]
        manager.startActivity(sessions: [world.snapshot("a"), world.snapshot("b")])
        world.clock.advance(by: 1)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · x"), world.snapshot("b", status: "Shell · y")],
                               source: "t")
        XCTAssertTrue(manager.hasDeferredPush)
        world.active = ["b"]
        manager.handleSessionDeleted("a")
        XCTAssertEqual(world.refreshRequests.last, "handleSessionDeleted")
        world.clock.advance(by: 3)
        XCTAssertEqual(world.host.currentState?.sessions.map(\.sessionId), ["b"])
        XCTAssertEqual(world.host.currentState?.sessions.first?.toolStatus, "Shell · y")
    }

    func testEndCancelsTheDeferredPushAndTheRenewRetry() {
        startOne()
        world.clock.advance(by: 10)
        world.appState = .inactive
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        world.clock.advance(by: 0.1)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · z")], source: "t")
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · zz")], source: "t")
        XCTAssertTrue(manager.hasDeferredPush)
        manager.endActivity()
        world.appState = .active
        world.host.resetCalls()
        world.clock.advance(by: 10)
        XCTAssertTrue(world.host.calls.isEmpty, "nothing revives an ended activity")
        XCTAssertFalse(manager.hasActivity)
    }

    func testRenewRetryUsesTheNewestState() {
        startOne()
        world.clock.advance(by: 10)
        world.appState = .inactive
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        world.clock.advance(by: 0.1)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · newer")], source: "t")
        world.appState = .active
        world.clock.advance(by: 0.45)
        XCTAssertEqual(world.host.requests.count, 2)
        XCTAssertEqual(world.host.currentState?.sessions.first?.toolStatus, "Shell · newer")
    }

    func testRenewPicksUpAThrottledStateInsteadOfDroppingIt() {
        startOne()
        world.clock.advance(by: 10)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · one")], source: "t")
        world.clock.advance(by: 1)
        manager.updateActivity(sessions: [world.snapshot("a", status: "Shell · two")], source: "t")
        XCTAssertTrue(manager.hasDeferredPush)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.requests.count, 2)
        XCTAssertEqual(world.host.currentState?.sessions.first?.toolStatus, "Shell · two")
    }

    func testStartAfterAFailedRenewKeepsTheOriginalStartDate() {
        startOne()
        let start = world.clock.now
        world.clock.advance(by: 10)
        world.host.failNextRequest = true
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertFalse(manager.hasActivity)

        // A background update fails to start (iOS refuses) — the stash survives.
        world.clock.advance(by: 10)
        world.host.failNextRequest = true
        manager.updateActivity(sessions: [world.snapshot("a")], source: "t")
        XCTAssertFalse(manager.hasActivity)
        XCTAssertNil(manager.taskStartTime)

        // The next start succeeds and keeps the run's original start.
        world.clock.advance(by: 10)
        manager.updateActivity(sessions: [world.snapshot("a")], source: "t")
        XCTAssertTrue(manager.hasActivity)
        XCTAssertEqual(world.host.startDates[world.host.requests.last!], start)
        XCTAssertEqual(manager.taskStartTime, start)

        // Once recovered the stash is gone; a hard end and a new run start fresh.
        manager.endActivity()
        manager.updateActivity(sessions: [world.snapshot("a")], source: "t")
        XCTAssertEqual(manager.taskStartTime, world.clock.now)
    }

    func testRecreateDropsSessionsThatEndedWhileStashed() {
        world.active = ["a", "b"]
        manager.startActivity(sessions: [world.snapshot("a"), world.snapshot("b")])
        world.clock.advance(by: 10)
        world.host.failNextRequest = true
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        world.active = ["b"]
        world.clock.advance(by: 10)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertEqual(world.host.currentState?.sessions.map(\.sessionId), ["b"])

        // Nothing left at all → no activity is revived.
        world.host.failNextRequest = true
        world.clock.advance(by: 10)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        world.active = []
        world.host.resetCalls()
        world.clock.advance(by: 10)
        manager.cleanupStaleActivities(source: AgentLiveActivityManager.foregroundReturnSource)
        XCTAssertTrue(world.host.requests.isEmpty)
        XCTAssertFalse(manager.hasActivity)
    }

    // MARK: PR #510 review

    func testCompletedSnapshotShowsOnTheRefreshAfterItsRunLeftTheTracker() {
        world.active = ["a", "b"]
        manager.startActivity(sessions: [world.snapshot("a"), world.snapshot("b")])
        // Real completion order: the run leaves the tracker, then it is marked.
        world.active = ["b"]
        manager.markSessionCompleted(sessionId: "a", lastMessage: "All done")
        XCTAssertEqual(world.refreshRequests.last, "markSessionCompleted")

        world.clock.advance(by: 10)
        manager.updateActivity(sessions: [world.snapshot("b")], source: "keepAlive")
        let state = world.host.currentState
        XCTAssertEqual(Set(state?.sessions.map(\.sessionId) ?? []), ["a", "b"])
        let a = state?.sessions.first { $0.sessionId == "a" }
        XCTAssertEqual(a?.isCompleted, true)
        XCTAssertEqual(a?.lastMessage, "All done")
        XCTAssertEqual(state?.activeSessionCount, 1, "only b is running")

        // Pruned after that refresh, as the spec orders it.
        world.clock.advance(by: 10)
        manager.updateActivity(sessions: [world.snapshot("b", status: "Shell · next")], source: "keepAlive")
        XCTAssertEqual(world.host.currentState?.sessions.map(\.sessionId), ["b"])
    }

    func testNarrationStoppingWithNothingRunningEndsTheAudioOnlyActivity() {
        world.audio = .init(isPlaying: true, isLoaded: true, title: "")
        manager.audioStateChanged(source: "readAloud")
        XCTAssertTrue(manager.hasActivity)

        world.audio = .init()
        manager.audioStateChanged(source: "readAloud")
        XCTAssertFalse(manager.hasActivity, "no audio, no sessions → ended")
        XCTAssertEqual(world.host.ends, ["activity-1"])
    }

    func testNarrationStoppingKeepsAnActivityWithRunningWork() {
        world.audio = .init(isPlaying: true, isLoaded: true, title: "")
        startOne()
        world.currentSnapshots = [world.snapshot("a")]
        world.clock.advance(by: 10)
        world.audio = .init()
        manager.audioStateChanged(source: "readAloud")
        XCTAssertTrue(manager.hasActivity)
        XCTAssertEqual(world.host.currentState?.isAudioLoaded, false, "audio fields cleared by an update")
    }

    func testNarrationStoppingKeepsTheRestingCompletedActivity() async {
        world.audio = .init(isPlaying: true, isLoaded: true, title: "")
        startOne()
        await manager.finishActivity(lastMessages: ["a": "done"])
        world.active = []
        world.audio = .init()
        world.clock.advance(by: 10)
        manager.audioStateChanged(source: "readAloud")
        XCTAssertTrue(manager.hasActivity, "the resting state stays until the user returns")
        XCTAssertEqual(world.host.currentState?.allCompleted, true)
        XCTAssertEqual(world.host.currentState?.isAudioLoaded, false)
    }

    func testRestartEndsAJustRequestedActivityTheSystemDoesNotListYet() {
        world.host.registerOnRequest = false
        startOne()
        manager.startActivity(sessions: [world.snapshot("a")])
        XCTAssertEqual(world.host.ends, ["activity-1"], "unlisted current activity ended by id")
        XCTAssertEqual(world.host.requests, ["activity-1", "activity-2"])

        manager.endActivity()
        XCTAssertEqual(world.host.ends, ["activity-1", "activity-2"])
    }

    func testRestartEndsAListedCurrentActivityOnce() {
        startOne()
        manager.startActivity(sessions: [world.snapshot("a")])
        XCTAssertEqual(world.host.ends, ["activity-1"])
    }

    func testSnapshotStatusText() {
        XCTAssertEqual(AgentLiveActivityManager.snapshotStatus(toolName: "", toolStatus: ""), "Working...")
        XCTAssertEqual(AgentLiveActivityManager.snapshotStatus(toolName: "browser", toolStatus: ""), "Browser")
        XCTAssertEqual(AgentLiveActivityManager.snapshotStatus(toolName: "text", toolStatus: "streaming"),
                       "Responding · Streaming")
    }
}
