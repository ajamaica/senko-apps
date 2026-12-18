import XCTest
@testable import Senko

/// The generic action confirmation on `OffloadPermissionManager` (spec 2026-11-25 §4.4): one card at a time, 120 s by
/// default, an unanswered card counts as Don't allow, and a cancelled wait takes its card away.
@MainActor
final class ActionConfirmationTests: XCTestCase {
    private let manager = OffloadPermissionManager.shared

    private func card(_ title: String) -> ActionConfirmation {
        ActionConfirmation(title: title, app: "Browser", subject: "example.com", detail: "Send")
    }

    /// Waits for `condition` on the main actor (up to 2 s).
    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition())
    }

    override func tearDown() async throws {
        // Answer anything a failed test left up.
        while let pending = manager.pendingConfirmation { manager.respondToConfirmation(id: pending.id, allowed: false) }
    }

    func testUnansweredAfterTimeout() async {
        let answer = await manager.confirm(card("A"), timeout: 0.1)
        XCTAssertEqual(answer, .unanswered)
        XCTAssertNil(manager.pendingConfirmation, "an unanswered card goes away (Review Focus #5)")
    }

    func testRespondAllows() async throws {
        let c = card("A")
        let task = Task { await manager.confirm(c, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == c.id }
        manager.respondToConfirmation(id: c.id, allowed: true)
        let answer = await task.value
        XCTAssertEqual(answer, .allowed)
        XCTAssertNil(manager.pendingConfirmation)
    }

    func testRespondDeclines() async throws {
        let c = card("A")
        let task = Task { await manager.confirm(c, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == c.id }
        manager.respondToConfirmation(id: "someone-else", allowed: true)
        XCTAssertEqual(manager.pendingConfirmation?.id, c.id, "an answer to another card is ignored")
        manager.respondToConfirmation(id: c.id, allowed: false)
        let answer = await task.value
        XCTAssertEqual(answer, .declined)
    }

    func testQueueShowsOneAtATime() async throws {
        let first = card("First"), second = card("Second")
        let a = Task { await manager.confirm(first, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == first.id }
        let b = Task { await manager.confirm(second, timeout: 5) }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(manager.pendingConfirmation?.id, first.id, "the second waits")
        manager.respondToConfirmation(id: second.id, allowed: true)
        XCTAssertEqual(manager.pendingConfirmation?.id, first.id, "a queued card can't be answered before it shows")
        manager.respondToConfirmation(id: first.id, allowed: true)
        try await until { manager.pendingConfirmation?.id == second.id }
        manager.respondToConfirmation(id: second.id, allowed: false)
        let answers = await (a.value, b.value)
        XCTAssertEqual(answers.0, .allowed)
        XCTAssertEqual(answers.1, .declined)
        XCTAssertNil(manager.pendingConfirmation)
    }

    /// Stop while waiting: the run's task is cancelled, the card goes away and the next one shows.
    func testCancelWhileWaitingClearsCard() async throws {
        let first = card("First"), second = card("Second")
        let a = Task { await manager.confirm(first, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == first.id }
        let b = Task { await manager.confirm(second, timeout: 5) }
        try await Task.sleep(nanoseconds: 20_000_000)
        a.cancel()
        let cancelled = await a.value
        XCTAssertEqual(cancelled, .unanswered)
        try await until { manager.pendingConfirmation?.id == second.id }
        b.cancel()
        let queuedCancelled = await b.value
        XCTAssertEqual(queuedCancelled, .unanswered)
        try await until { manager.pendingConfirmation == nil }
    }

    /// A task already cancelled never puts a card up.
    func testAlreadyCancelledNeverShows() async {
        let task = Task { () -> BrowserConfirmationAnswer in
            withUnsafeCurrentTask { $0?.cancel() }
            return await manager.confirm(card("A"), timeout: 5)
        }
        let answer = await task.value
        XCTAssertEqual(answer, .unanswered)
        XCTAssertNil(manager.pendingConfirmation)
    }

    /// Stop on a pool action waiting for its card: the action returns without running and the card goes away.
    func testPoolStopWhileWaitingClearsCard() async throws {
        let pool = BrowserTabPool()
        defer { for t in pool.tabs { _ = pool.closeTab(id: t.id) } }
        // The Browser's own chat: a script asks on its card there.
        pool.followsVisibleTab = true
        _ = pool.newTab(url: nil, forAgent: false)
        let input = BrowserActionInput(action: .executeJS, url: nil, selector: nil, text: nil, coordinateX: nil,
                                       coordinateY: nil, direction: nil, amount: nil, script: "return 1", userAgent: nil,
                                       maxDepth: nil, tabId: nil)
        let run = Task { try await pool.execute(action: input) }
        try await until { manager.pendingConfirmation != nil }
        XCTAssertEqual(manager.pendingConfirmation?.title, "Allow Senko to run a script on this page?")
        run.cancel()
        let result = try await run.value
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.text, BrowserAsk.Outcome.unanswered)
        try await until { manager.pendingConfirmation == nil }
    }

    // MARK: Fix round 1 (I1, I3)

    /// I3: a permission request queued behind a card gets its full time once it shows (time starts on show).
    func testRequestQueuedBehindCardGetsFullTime() async throws {
        let command = try XCTUnwrap(OffloadPermissionManager.allCommands.first { $0.showInSettings }?.name)
        let key = "offloadPermission." + command
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        manager.setPermissionLevel(.askOnce, for: command)
        let session = "action-confirmation-\(UUID().uuidString)"
        defer { manager.resetSessionGrants(for: session) }

        let c = card("Card")
        let cardTask = Task { await manager.confirm(c, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == c.id }
        let requestTask = Task { await manager.checkPermission(for: command, sessionId: session, timeout: 1.5) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertNil(manager.pendingRequest, "the request waits behind the card")
        manager.respondToConfirmation(id: c.id, allowed: true)
        let cardAnswer = await cardTask.value
        XCTAssertEqual(cardAnswer, .allowed)
        try await until { manager.pendingRequest != nil }
        try await Task.sleep(nanoseconds: 800_000_000)
        let request = try XCTUnwrap(manager.pendingRequest, "still up 1.8 s after it was asked: its 1.5 s started when it showed")
        manager.respond(to: request.id, allowed: true)
        let result = await requestTask.value
        guard case .allowed = result else { return XCTFail("\(result)") }
    }

    /// I3: a card queued behind another card also gets its full time once it shows.
    func testCardQueuedBehindCardGetsFullTime() async throws {
        let first = card("First"), second = card("Second")
        let a = Task { await manager.confirm(first, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == first.id }
        let b = Task { await manager.confirm(second, timeout: 1.5) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        manager.respondToConfirmation(id: first.id, allowed: false)
        _ = await a.value
        try await until { manager.pendingConfirmation?.id == second.id }
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(manager.pendingConfirmation?.id, second.id)
        manager.respondToConfirmation(id: second.id, allowed: true)
        let answer = await b.value
        XCTAssertEqual(answer, .allowed)
    }

    // MARK: Final fix wave (minor 9): an absolute not-after for queued prompts

    /// A request still queued behind a card its own time after it was asked never shows: its call has given up, so it
    /// ends expired and an Allow can't record an ask-once grant for it later.
    func testRequestQueuedPastItsTimeNeverShows() async throws {
        let command = try XCTUnwrap(OffloadPermissionManager.allCommands.first { $0.showInSettings }?.name)
        let key = "offloadPermission." + command
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        manager.setPermissionLevel(.askOnce, for: command)
        let session = "action-confirmation-\(UUID().uuidString)"
        defer { manager.resetSessionGrants(for: session) }

        let c = card("Card")
        let cardTask = Task { await manager.confirm(c, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == c.id }
        let started = Date()
        let result = await manager.checkPermission(for: command, sessionId: session, timeout: 0.5)
        guard case .denied(let reason) = result else { return XCTFail("\(result)") }
        XCTAssertTrue(reason.contains("timed out"), reason)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "ended at its own time, not after the card")
        XCTAssertEqual(manager.pendingConfirmation?.id, c.id, "the card ahead is still up")
        manager.respondToConfirmation(id: c.id, allowed: true)
        _ = await cardTask.value
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(manager.pendingRequest, "the expired request never showed")
        let again = await manager.checkPermission(for: command, sessionId: session, timeout: 0.2)
        guard case .denied = again else { return XCTFail("no ask-once grant was recorded: \(again)") }
    }

    /// The same for a card queued behind a card: unanswered at its own time, and it never shows.
    func testCardQueuedPastItsTimeNeverShows() async throws {
        let first = card("First"), second = card("Second")
        let a = Task { await manager.confirm(first, timeout: 5) }
        try await until { manager.pendingConfirmation?.id == first.id }
        let answer = await manager.confirm(second, timeout: 0.5)
        XCTAssertEqual(answer, .unanswered)
        XCTAssertEqual(manager.pendingConfirmation?.id, first.id)
        manager.respondToConfirmation(id: first.id, allowed: false)
        _ = await a.value
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(manager.pendingConfirmation, "the expired card never showed")
    }

    /// Final review I1: the shell command waits for the action plus a card's full time to answer (Android:
    /// ACTION_TIMEOUT_MS + BrowserActionGuard.TIMEOUT_MS), so a card that goes unanswered ends as "The user didn't
    /// answer" at 120 s, never as the command's own timeout. The wait itself is a semaphore around the Rust shell
    /// invocation, which a unit test can't drive, so this pins the bound.
    /// The shell's outer wait covers the action, the tab's serial-gate wait (an action behind another whose card is up),
    /// the time a card may sit in the queue (PermissionGate's not-after for a
    /// browser card, the same timeout it is given) and the card's own answer window. Android twin:
    /// BrowserActionGuardTest.shellWaitCoversActionQueueAndCard.
    func testShellWaitCoversActionAndCard() {
        XCTAssertEqual(BrowserActionGuard.answerSeconds, 120)
        XCTAssertEqual(BrowserActionGuard.queueSeconds, BrowserActionGuard.answerSeconds)
        XCTAssertEqual(BrowserUseTool.actionSeconds, 90)
        XCTAssertEqual(BrowserTabPool.serialWaitSeconds, 60)
        XCTAssertEqual(BrowserUseTool.waitSeconds,
                       BrowserUseTool.actionSeconds + BrowserTabPool.serialWaitSeconds + BrowserActionGuard.queueSeconds
                           + BrowserActionGuard.answerSeconds)
        XCTAssertEqual(BrowserUseTool.waitSeconds, 390)
    }

    /// I1: the shell bridge's watcher cancels its work when the invocation is cancelled, so the card goes away and
    /// the action never runs.
    func testBridgeWatcherClearsCardOnStop() async throws {
        let pool = BrowserTabPool()
        defer { for t in pool.tabs { _ = pool.closeTab(id: t.id) } }
        // The Browser's own chat: a script asks on its card there.
        pool.followsVisibleTab = true
        _ = pool.newTab(url: nil, forAgent: false)
        let input = BrowserActionInput(action: .executeJS, url: nil, selector: nil, text: nil, coordinateX: nil,
                                       coordinateY: nil, direction: nil, amount: nil, script: "return 1", userAgent: nil,
                                       maxDepth: nil, tabId: nil)
        let stopped = StopFlag()
        let box = ResultBox()
        let work = Task { @MainActor in box.result = try? await pool.execute(action: input, singleTab: true) }
        let watcher = BrowserUseOffloadBridge.watchCancellation(of: work, every: 20_000_000) { stopped.value }
        defer { watcher.cancel() }
        try await until { manager.pendingConfirmation != nil }
        stopped.value = true
        await work.value
        XCTAssertEqual(box.result?.text, BrowserAsk.Outcome.unanswered)
        try await until { manager.pendingConfirmation == nil }
    }
}

private final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

@MainActor
private final class ResultBox {
    var result: BrowserActionResult?
}
