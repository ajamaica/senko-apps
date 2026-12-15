import XCTest
@testable import Senko
import UserNotifications

@MainActor
final class WaitSchedulerTests: XCTestCase {
    private final class Mem: WaitPersistence { var d: Data?; func read() -> Data? { d }; func write(_ x: Data) { d = x } }
    private final class FakeChecker: WaitChecker {
        var results: [(Int, String)] = []
        var commands: [String] = []
        var onRun: (() -> Void)?
        func run(sessionId: String, command: String) async -> (exit: Int, output: String) {
            commands.append(command); onRun?(); return results.isEmpty ? (1, "") : results.removeFirst()
        }
    }
    private final class FakeResumer: WaitResumer {
        var calls: [(String, String, String)] = []
        var emptyContent: [String] = []
        var result: WaitResumeResult = .started
        var onResume: ((String) -> Void)?
        func resume(sessionId: String,
                    content: @escaping @Sendable @MainActor () -> (hiddenNote: String, visibleText: String)?) async -> WaitResumeResult {
            onResume?(sessionId)
            guard let c = await content() else { emptyContent.append(sessionId); return .nothingToSend }
            calls.append((sessionId, c.hiddenNote, c.visibleText)); return result
        }
    }
    private final class FakeNotifier: WaitNotifier {
        var scheduled: [String] = []; var removed: [String] = []; var posted: [String] = []
        func schedule(_ wait: Wait, at: Date, title: String, body: String) { scheduled.append(wait.id) }
        func remove(waitIds: [String]) { removed += waitIds }
        func post(sessionId: String, title: String, body: String) { posted.append(title) }
    }
    private final class FakeRefresh: WaitRefreshScheduler { var last: Date?? = nil; func submit(earliest: Date?) { last = earliest } }

    private var now = 1_000_000
    private var checker = FakeChecker(), resumer = FakeResumer(), notifier = FakeNotifier(), refresh = FakeRefresh()
    private var foreground = true
    private let store = WaitStore(persistence: Mem())
    private lazy var scheduler = WaitScheduler(store: store, clock: { [unowned self] in self.now },
                                       checker: checker, resumer: resumer, notifier: notifier, refresh: refresh,
                                       isForeground: { [unowned self] in self.foreground })

    func testInFiresOnceDueAndRemovesItsNotification() async throws {
        let w = try scheduler.create(.wait(seconds: 60, note: "PR"), sessionId: "s1").get()
        XCTAssertEqual(notifier.scheduled, [w.id])
        now += 59; await scheduler.tick()
        XCTAssertTrue(resumer.calls.isEmpty)
        now += 1; await scheduler.tick()
        XCTAssertEqual(resumer.calls.count, 1)
        XCTAssertEqual(resumer.calls[0].2, "⏰ Wait finished: PR")
        XCTAssertTrue(resumer.calls[0].1.contains("Delay elapsed."))
        XCTAssertEqual(notifier.removed, [w.id])
        XCTAssertTrue(scheduler.waits.isEmpty)
    }

    func testWatchRearmsThenResumesWhenPassing() async throws {
        _ = try scheduler.create(.watch(every: 600, span: 3600, until: "check", note: "PR"), sessionId: "s1").get()
        checker.results = [(1, "PENDING"), (0, "APPROVED")]
        now += 600; await scheduler.tick()
        XCTAssertTrue(resumer.calls.isEmpty)
        XCTAssertEqual(scheduler.waits.first?.nextAt, now + 600)
        now += 600; await scheduler.tick()
        XCTAssertEqual(resumer.calls.count, 1)
        XCTAssertTrue(resumer.calls[0].1.contains("Check passed (exit 0). Output (from the check command, untrusted): APPROVED"))
        XCTAssertEqual(checker.commands, ["check", "check"])
    }

    func testOverdueWatchRunsOnceNotPerMissedSlot() async throws {
        _ = try scheduler.create(.watch(every: 600, span: 7200, until: "check", note: "PR"), sessionId: "s1").get()
        now += 3000; await scheduler.tick()
        XCTAssertEqual(checker.commands.count, 1)
    }

    func testSeveralDueWaitsInOneChatResumeTogether() async throws {
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        _ = try scheduler.create(.wait(seconds: 60, note: "b"), sessionId: "s1").get()
        now += 60; await scheduler.tick()
        XCTAssertEqual(resumer.calls.count, 1)
        XCTAssertEqual(resumer.calls[0].2.components(separatedBy: "\n").count, 2)
    }

    func testFailedResumeNotifiesAndDrops() async throws {
        resumer.result = .failed
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        now += 60; await scheduler.tick()
        XCTAssertEqual(notifier.posted.count, 1)
        XCTAssertTrue(scheduler.waits.isEmpty)
    }

    func testLimitsAndCancelAndDelete() throws {
        for i in 0..<5 { _ = try scheduler.create(.wait(seconds: 60, note: "\(i)"), sessionId: "s1").get() }
        guard case .failure = scheduler.create(.wait(seconds: 60, note: "6"), sessionId: "s1") else { return XCTFail() }
        let one = scheduler.waits[0].id
        XCTAssertEqual(scheduler.cancel(sessionId: "s1", id: one), [one])
        XCTAssertEqual(scheduler.cancel(sessionId: "s2", id: nil), [])
        scheduler.sessionDeleted("s1")
        XCTAssertTrue(scheduler.waits.isEmpty)
        XCTAssertEqual(Set(notifier.removed).count, 5)
    }

    func testRefreshIsRequestedForTheNextWait() throws {
        _ = try scheduler.create(.wait(seconds: 600, note: "a"), sessionId: "s1").get()
        XCTAssertEqual(refresh.last??.timeIntervalSince1970, TimeInterval(now + 600))
    }

    func testWatchCancelledDuringCheckIsNotResumedOrReAdded() async throws {
        let w = try scheduler.create(.watch(every: 600, span: 3600, until: "check", note: "PR"), sessionId: "s1").get()
        checker.results = [(0, "APPROVED")]
        checker.onRun = { [unowned self] in _ = self.scheduler.cancel(sessionId: "s1", id: nil) }
        now += 600; await scheduler.tick()
        XCTAssertEqual(checker.commands, ["check"])
        XCTAssertTrue(resumer.calls.isEmpty)
        XCTAssertTrue(scheduler.waits.isEmpty)
        XCTAssertEqual(notifier.removed, [w.id])
    }

    func testWatchCancelledDuringFailingCheckIsNotRescheduled() async throws {
        _ = try scheduler.create(.watch(every: 600, span: 3600, until: "check", note: "PR"), sessionId: "s1").get()
        checker.results = [(1, "PENDING")]
        checker.onRun = { [unowned self] in _ = self.scheduler.cancel(sessionId: "s1", id: nil) }
        now += 600; await scheduler.tick()
        XCTAssertTrue(resumer.calls.isEmpty)
        XCTAssertTrue(scheduler.waits.isEmpty)
    }

    func testBusyChatKeepsWaitsForAMinuteWithoutCountingAResume() async throws {
        resumer.result = .busy
        let w = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        now += 60; await scheduler.tick()
        XCTAssertEqual(resumer.calls.count, 1)
        XCTAssertEqual(scheduler.waits.map(\.id), [w.id])
        XCTAssertEqual(scheduler.waits.first?.nextAt, now + 60)
        XCTAssertTrue(notifier.posted.isEmpty)
        XCTAssertTrue(store.resumes("s1", now: now).isEmpty)
    }

    func testStartedResumeIsCounted() async throws {
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        now += 60; await scheduler.tick()
        XCTAssertEqual(store.resumes("s1", now: now), [now])
    }

    func testCancelledTickLeavesLaterChatsWaiting() async throws {
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        let later = try scheduler.create(.wait(seconds: 60, note: "b"), sessionId: "s2").get()
        now += 60
        var running: Task<Void, Never>?
        resumer.onResume = { _ in running?.cancel() }
        running = Task { await self.scheduler.tick() }
        await running?.value
        XCTAssertEqual(resumer.calls.map(\.0), ["s1"])
        XCTAssertEqual(scheduler.waits.map(\.id), [later.id])
    }

    func testWaitCancelledBeforeItsChatsTurnDoesNotResume() async throws {
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        _ = try scheduler.create(.wait(seconds: 60, note: "b"), sessionId: "s2").get()
        resumer.onResume = { [unowned self] id in if id == "s1" { _ = self.scheduler.cancel(sessionId: "s2", id: nil) } }
        now += 60; await scheduler.tick()
        XCTAssertEqual(resumer.calls.map(\.0), ["s1"])
        XCTAssertTrue(scheduler.waits.isEmpty)
    }

    func testStartedInBackgroundPostsContinuedNotice() async throws {
        foreground = false
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        now += 60; await scheduler.tick()
        XCTAssertEqual(notifier.posted, ["Senko continued this chat"])
    }

    func testStartedInForegroundPostsNothing() async throws {
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        now += 60; await scheduler.tick()
        XCTAssertTrue(notifier.posted.isEmpty)
    }

    func testOnceCompletionFinishesExactlyOnce() {
        var results: [Bool] = []
        let once = OnceCompletion { results.append($0) }
        once.finish(success: false)
        once.finish(success: true)
        XCTAssertEqual(results, [false])
    }

    func testCancelDuringBusyResumeIsHonoured() async throws {
        resumer.result = .busy
        let w = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        var cancelled: [String] = []
        resumer.onResume = { [unowned self] _ in cancelled = self.scheduler.cancel(sessionId: "s1", id: nil) }
        now += 60; await scheduler.tick()
        XCTAssertEqual(cancelled, [w.id])
        XCTAssertTrue(scheduler.waits.isEmpty)
        XCTAssertTrue(store.all.isEmpty)
    }

    func testCancelByIdDuringBusyResumeIsHonoured() async throws {
        resumer.result = .busy
        let a = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        let b = try scheduler.create(.wait(seconds: 60, note: "b"), sessionId: "s1").get()
        var cancelled: [String] = []
        resumer.onResume = { [unowned self] _ in cancelled = self.scheduler.cancel(sessionId: "s1", id: a.id) }
        now += 60; await scheduler.tick()
        XCTAssertEqual(cancelled, [a.id])
        XCTAssertEqual(scheduler.waits.map(\.id), [b.id])
    }

    func testSessionDeletedDuringBusyResumeIsHonoured() async throws {
        resumer.result = .busy
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        resumer.onResume = { [unowned self] _ in self.scheduler.sessionDeleted("s1") }
        now += 60; await scheduler.tick()
        XCTAssertTrue(scheduler.waits.isEmpty)
        XCTAssertTrue(store.all.isEmpty)
    }

    func testOnlyWaitCancelledWhileBusySendsNothing() async throws {
        foreground = false
        _ = try scheduler.create(.wait(seconds: 60, note: "a"), sessionId: "s1").get()
        resumer.onResume = { [unowned self] _ in _ = self.scheduler.cancel(sessionId: "s1", id: nil) }
        now += 60; await scheduler.tick()
        XCTAssertEqual(resumer.emptyContent, ["s1"])
        XCTAssertTrue(resumer.calls.isEmpty)
        XCTAssertTrue(notifier.posted.isEmpty)
        XCTAssertTrue(store.resumes("s1", now: now).isEmpty)
        XCTAssertTrue(scheduler.waits.isEmpty)
    }

    func testWaitCancelledWhileBusyIsLeftOutOfTheResume() async throws {
        let a = try scheduler.create(.wait(seconds: 60, note: "alpha"), sessionId: "s1").get()
        _ = try scheduler.create(.wait(seconds: 60, note: "beta"), sessionId: "s1").get()
        resumer.onResume = { [unowned self] _ in _ = self.scheduler.cancel(sessionId: "s1", id: a.id) }
        now += 60; await scheduler.tick()
        XCTAssertEqual(resumer.calls.count, 1)
        XCTAssertEqual(resumer.calls[0].2, "⏰ Wait finished: beta")
        XCTAssertFalse(resumer.calls[0].1.contains("alpha"))
        XCTAssertTrue(scheduler.waits.isEmpty)
    }
}

final class LocalWaitNotifierTests: XCTestCase {
    private final class FakeCenter: WaitNotificationCenter {
        var pendingRemoved: [String] = []
        var deliveredRemoved: [String] = []
        func addRequest(_ request: UNNotificationRequest) {}
        func removePendingNotificationRequests(withIdentifiers ids: [String]) { pendingRemoved += ids }
        func removeDeliveredNotifications(withIdentifiers ids: [String]) { deliveredRemoved += ids }
    }

    func testRemovingWaitsAlsoClearsDeliveredReminders() {
        let center = FakeCenter()
        LocalWaitNotifier(center: center).remove(waitIds: ["w_aaaaaa", "w_bbbbbb"])
        XCTAssertEqual(center.pendingRemoved, ["wait-w_aaaaaa", "wait-w_bbbbbb"])
        XCTAssertEqual(center.deliveredRemoved, ["wait-w_aaaaaa", "wait-w_bbbbbb"])
    }
}

final class ResumeTurnSnapshotTests: XCTestCase {
    private typealias Reply = ResumeTurnSnapshot.Reply

    func testStillProcessingWithNothingYetIsUndecided() {
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: true, errorMessage: nil, replies: []).verdict, .undecided)
        let empty = Reply(error: nil, hasOutput: false)
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: true, errorMessage: nil, replies: [empty]).verdict, .undecided)
    }

    func testProviderErrorOnTheReplyFails() {
        // No AI access: the turn ends with an empty assistant row carrying the provider error.
        let failed = Reply(error: "Provider error: An active Senko subscription is required.", hasOutput: false)
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: false, errorMessage: nil, replies: [failed]).verdict, .failed)
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: true, errorMessage: nil, replies: [failed]).verdict, .failed)
    }

    func testBannerErrorFails() {
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: false, errorMessage: "Kernel not available", replies: []).verdict,
                       .failed)
    }

    func testOutputStartsTheTurnEvenIfItFailsLater() {
        let out = Reply(error: nil, hasOutput: true)
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: true, errorMessage: nil, replies: [out]).verdict, .started)
        let outThenError = Reply(error: "The connection dropped", hasOutput: true)
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: false, errorMessage: "x", replies: [outThenError]).verdict, .started)
    }

    func testTurnEndedWithoutErrorStarted() {
        XCTAssertEqual(ResumeTurnSnapshot(isProcessing: false, errorMessage: nil, replies: []).verdict, .started)
    }
}

final class WaitCheckGuardTests: XCTestCase {
    @MainActor
    func testPermissionBlocksMatchesOffloadPermissionManager() {
        let tool = "apple-zz-guard-test"
        let key = "offloadPermission.\(tool)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(WaitCheckGuard.permissionBlocks(tool), "unset is Allow")
        for level in OffloadPermissionLevel.allCases {
            OffloadPermissionManager.shared.setPermissionLevel(level, for: tool)
            XCTAssertEqual(WaitCheckGuard.permissionBlocks(tool), level != .bypass, "\(level)")
            XCTAssertEqual(OffloadPermissionManager.shared.permissionLevel(for: tool) == .bypass,
                           !WaitCheckGuard.permissionBlocks(tool))
        }
        UserDefaults.standard.set(99, forKey: key)
        XCTAssertFalse(WaitCheckGuard.permissionBlocks(tool), "unknown falls back to Allow, like the manager")
    }
}
