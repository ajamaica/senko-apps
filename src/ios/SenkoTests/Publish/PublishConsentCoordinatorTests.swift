import XCTest
@testable import Senko

@MainActor
final class PublishConsentCoordinatorTests: XCTestCase {
    private func request(_ folder: String = "/var/senko/workspace/trip", kind: PublishConsentRequest.Kind = .publish) -> PublishConsentRequest {
        PublishConsentRequest(kind: kind, chat: "chat-1", name: "Trip planner", folder: folder, files: 5, bytes: 112)
    }

    private func coordinator(canAsk: Bool = true) -> PublishConsentCoordinator {
        .forTests(canAsk: canAsk)
    }

    /// Gives the tasks started by a test time to reach the coordinator.
    private func wait(_ what: String, until done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2_000 where !done() { try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertTrue(done(), "Timed out waiting for \(what)", file: file, line: line)
    }

    func testNobodyInFrontAnswersNeedsUserWithoutShowing() async {
        let consent = coordinator(canAsk: false)
        let answer = await consent.ask(request())
        XCTAssertEqual(answer, .needsUser)
        XCTAssertNil(consent.current)
        XCTAssertEqual(consent.waitingCount, 0)
    }

    func testPublishTapIsAccepted() async {
        let consent = coordinator()
        let asked = request()
        let task = Task { await consent.ask(asked) }
        await wait("the sheet", until: { consent.current != nil })
        XCTAssertEqual(consent.current, asked)
        consent.answer(asked.id, .accepted)
        let answer = await task.value
        XCTAssertEqual(answer, .accepted)
        XCTAssertNil(consent.current)
    }

    func testCancelTapIsCancelled() async {
        let consent = coordinator()
        let asked = request()
        let task = Task { await consent.ask(asked) }
        await wait("the sheet", until: { consent.current != nil })
        consent.answer(asked.id, .cancelled)
        let answer = await task.value
        XCTAssertEqual(answer, .cancelled)
    }

    func testSecondAnswerToOneRequestIsIgnored() async {
        let consent = coordinator()
        let asked = request()
        let task = Task { await consent.ask(asked) }
        await wait("the sheet", until: { consent.current != nil })
        consent.answer(asked.id, .cancelled)
        // The sheet reports its own disappearance after a button already answered.
        consent.answer(asked.id, .accepted)
        let answer = await task.value
        XCTAssertEqual(answer, .cancelled)
    }

    func testDismissalIsCancelled() async {
        let consent = coordinator()
        let task = Task { await consent.ask(self.request()) }
        await wait("the sheet", until: { consent.current != nil })
        consent.dismissAll()
        let answer = await task.value
        XCTAssertEqual(answer, .cancelled)
        XCTAssertNil(consent.current)
    }

    func testGoingToTheBackgroundIsCancelled() async {
        let consent = PublishConsentCoordinator.forTests(observesApp: true)
        let task = Task { await consent.ask(self.request()) }
        await wait("the sheet", until: { consent.current != nil })
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        let answer = await task.value
        XCTAssertEqual(answer, .cancelled)
        XCTAssertNil(consent.current)
    }

    func testTwoAsksForOneFolderShareOneSheetAndOneAnswer() async {
        let consent = coordinator()
        let first = request()
        let second = request()
        XCTAssertNotEqual(first.id, second.id)
        let one = Task { await consent.ask(first) }
        await wait("the sheet", until: { consent.current != nil })
        let two = Task { await consent.ask(second) }
        // The second ask joins the first; nothing new is queued or shown.
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(consent.waitingCount, 1)
        XCTAssertEqual(consent.current?.id, first.id)
        consent.answer(first.id, .accepted)
        let answers = [await one.value, await two.value]
        XCTAssertEqual(answers, [.accepted, .accepted])
        XCTAssertNil(consent.current)
    }

    func testDifferentFoldersAreAskedOneAfterTheOther() async {
        let consent = coordinator()
        let first = request("/var/senko/workspace/trip")
        let second = request("/var/senko/workspace/game")
        let one = Task { await consent.ask(first) }
        await wait("the first sheet", until: { consent.current?.id == first.id })
        let two = Task { await consent.ask(second) }
        await wait("the second request", until: { consent.waitingCount == 2 })
        XCTAssertEqual(consent.current?.id, first.id)
        consent.answer(first.id, .cancelled)
        // Never swapped in place: the first sheet goes, then the second shows.
        XCTAssertNil(consent.current)
        await wait("the second sheet", until: { consent.current?.id == second.id })
        consent.answer(second.id, .accepted)
        let answers = [await one.value, await two.value]
        XCTAssertEqual(answers, [.cancelled, .accepted])
    }

    func testDeleteAndPublishAreDifferentQuestions() {
        let publish = request()
        let delete = request(kind: .delete(url: "https://trip.apps.example"))
        let replace = request(kind: .replace(url: "https://trip.apps.example"))
        XCTAssertEqual(Set([publish.key, delete.key, replace.key]).count, 3)
        XCTAssertEqual(publish.key, request().key)
    }

    func testUnansweredSheetGivesUpAsNeedsUser() async {
        let consent = coordinator()
        consent.timeout = 0.05
        let answer = await consent.ask(request())
        XCTAssertEqual(answer, .needsUser)
        XCTAssertNil(consent.current)
    }

    func testStoppedCommandTakesItsSheetAway() async {
        let consent = coordinator()
        let task = Task { await consent.ask(self.request()) }
        await wait("the sheet", until: { consent.current != nil })
        task.cancel()
        let answer = await task.value
        XCTAssertEqual(answer, .cancelled)
        await wait("the sheet to close", until: { consent.current == nil })
    }

    func testStoppedCommandLeavesTheSheetForTheOtherOne() async {
        let consent = coordinator()
        let first = request()
        let one = Task { await consent.ask(first) }
        await wait("the sheet", until: { consent.current != nil })
        let two = Task { await consent.ask(self.request()) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        two.cancel()
        let stopped = await two.value
        XCTAssertEqual(stopped, .cancelled)
        XCTAssertEqual(consent.current?.id, first.id)
        consent.answer(first.id, .accepted)
        let answer = await one.value
        XCTAssertEqual(answer, .accepted)
    }

    func testNextSheetWaitsUntilTheFirstIsGoneAndAMomentLonger() async {
        var shown: [UUID] = []
        var finishHiding: (@MainActor @Sendable () -> Void)?
        let consent = PublishConsentCoordinator.forTests { shown.append($0.id); return true }
        consent.hide = { _, done in finishHiding = done }
        consent.gap = 0.2
        let first = request("/var/senko/workspace/trip")
        let second = request("/var/senko/workspace/game")
        let one = Task { await consent.ask(first) }
        await wait("the first sheet", until: { consent.current?.id == first.id })
        let two = Task { await consent.ask(second) }
        await wait("the second request", until: { consent.waitingCount == 2 })

        consent.answer(first.id, .accepted)
        let answer = await one.value
        XCTAssertEqual(answer, .accepted)
        // The first sheet is still animating away: a second tap lands on nothing.
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(shown, [first.id])
        XCTAssertNil(consent.current)

        let hidden = Date()
        finishHiding?()
        await wait("the second sheet", until: { consent.current?.id == second.id })
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(hidden), 0.19)
        XCTAssertEqual(shown, [first.id, second.id])
        consent.answer(second.id, .cancelled)
        let last = await two.value
        XCTAssertEqual(last, .cancelled)
    }

    func testNowhereToShowTheSheetIsNeedsUserAtOnce() async {
        let consent = PublishConsentCoordinator.forTests { _ in false }
        let started = Date()
        let answer = await consent.ask(request())
        XCTAssertEqual(answer, .needsUser)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertNil(consent.current)
        XCTAssertEqual(consent.waitingCount, 0)
    }

    func testQueuedRequestIsNeedsUserWhenThePersonLeftMeanwhile() async {
        var present = true
        let consent = PublishConsentCoordinator(canAsk: { present }, observesApp: false)
        consent.show = { _ in true }
        consent.hide = { _, done in done() }
        consent.isOnScreen = { _ in true }
        consent.gap = 0
        let first = request("/var/senko/workspace/trip")
        let one = Task { await consent.ask(first) }
        await wait("the first sheet", until: { consent.current?.id == first.id })
        let two = Task { await consent.ask(self.request("/var/senko/workspace/game")) }
        await wait("the second request", until: { consent.waitingCount == 2 })
        present = false
        consent.answer(first.id, .accepted)
        let answers = [await one.value, await two.value]
        XCTAssertEqual(answers, [.accepted, .needsUser])
    }

    func testSheetThatNeverGetsOnScreenIsNeedsUserPromptly() async {
        var hidden: [UUID] = []
        let consent = PublishConsentCoordinator.forTests()
        // Presenting was asked for and accepted, but nothing ever showed.
        consent.isOnScreen = { _ in false }
        consent.hide = { id, done in hidden.append(id); done() }
        consent.confirmAfter = 0.1
        let asked = request()
        let started = Date()
        let answer = await consent.ask(asked)
        XCTAssertEqual(answer, .needsUser)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertEqual(hidden, [asked.id])
        XCTAssertNil(consent.current)
    }

    func testSheetOnScreenIsLeftAloneByTheCheck() async {
        let consent = PublishConsentCoordinator.forTests()
        consent.confirmAfter = 0.05
        let asked = request()
        let task = Task { await consent.ask(asked) }
        await wait("the sheet", until: { consent.current != nil })
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(consent.current?.id, asked.id)
        consent.answer(asked.id, .accepted)
        let answer = await task.value
        XCTAssertEqual(answer, .accepted)
    }

    func testButtonsDoNotRespondForTheFirstMomentAfterTheSheetAppears() {
        var taps = PublishConsentTapGuard()
        let shown = Date()
        XCTAssertFalse(taps.responds(at: shown), "Not on screen yet")
        taps.shownAt = shown
        XCTAssertFalse(taps.responds(at: shown))
        XCTAssertFalse(taps.responds(at: shown.addingTimeInterval(0.69)))
        XCTAssertTrue(taps.responds(at: shown.addingTimeInterval(0.7)))
        XCTAssertTrue(taps.responds(at: shown.addingTimeInterval(30)))
    }
}
