import XCTest
@testable import Senko

final class AgentActivityPresentationTests: XCTestCase {
    private typealias State = AgentActivityAttributes.ContentState
    private typealias Shown = AgentActivityPresentation

    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private let working = "Working on your task"

    private func session(_ id: String = "a", status: String = "Shell · ls", done: Bool = false,
                         last: String = "", icon: String = "terminal") -> LiveSessionSnapshot {
        LiveSessionSnapshot(sessionId: id, title: "Title \(id)", toolIcon: icon, toolStatus: status,
                            loopIteration: 1, isCompleted: done, lastMessage: last)
    }
    private func state(_ sessions: [LiveSessionSnapshot], index: Int = 0, active: Int = 1, name: String = "Kit",
                       allCompleted: Bool = false, finishedAt: Date? = nil, privacy: Bool = false,
                       audioLoaded: Bool = false, audioPlaying: Bool = false) -> State {
        State(activeSessionCount: active, sessions: sessions, carouselIndex: index, soulName: name,
              allCompleted: allCompleted, isAudioPlaying: audioPlaying, isAudioLoaded: audioLoaded,
              finishedAt: finishedAt, privacyMode: privacy)
    }
    private func shown(_ state: State, stale: Bool = false) -> Shown {
        Shown(startDate: start, state: state, isStale: stale)
    }
    private func status(_ state: State, stale: Bool = false) -> String { Shown.statusLine(state, isStale: stale) }

    // MARK: Current session

    func testIndexWrapsWithATrueModulo() {
        let list = [session("a"), session("b"), session("c")]
        let expected = [(0, "a"), (2, "c"), (3, "a"), (7, "b"), (-1, "c"), (-3, "a"), (-4, "c"),
                        (Int.max, "b"), (Int.min, "b")]
        for (index, id) in expected {
            XCTAssertEqual(Shown.currentSession(state(list, index: index))?.sessionId, id, "index \(index)")
        }
    }

    func testNoSessionsHasNoCurrentSession() {
        for index in [0, -1, 5] { XCTAssertNil(Shown.currentSession(state([], index: index))) }
        let empty = shown(state([]))
        XCTAssertNil(empty.title)
        XCTAssertNil(empty.symbol)
    }

    // MARK: Status line, first match wins

    func testNoSessionOpensSenko() {
        XCTAssertEqual(status(state([])), "Open Senko")
        XCTAssertEqual(status(state([]), stale: true), "Open Senko")
    }

    func testStaleAsksForAnUpdateUnlessAllCompleted() {
        XCTAssertEqual(status(state([session(done: true, last: "Done")]), stale: true), "Open Senko for an update")
        XCTAssertEqual(status(state([session(done: true, last: "Done")], allCompleted: true), stale: true), "Done")
    }

    func testCompletedShowsTheLastMessageOrCompleted() {
        XCTAssertEqual(status(state([session(done: true, last: "Report ready")])), "Report ready")
        XCTAssertEqual(status(state([session(done: true)])), "Completed")
        XCTAssertEqual(status(state([session(done: true, last: "Report ready")], privacy: true)), "Report ready")
    }

    func testPrivacyModeHidesTheToolStatus() {
        XCTAssertEqual(status(state([session()], privacy: true)), working)
    }

    func testDetailIsTheTextAfterTheFirstSeparator() {
        XCTAssertEqual(status(state([session(status: "Shell ·  rm -rf build ")])), "rm -rf build")
        XCTAssertEqual(status(state([session(status: "Shell · a · b")])), "a · b")
    }

    func testBlankDetailFallsBack() {
        XCTAssertEqual(status(state([session(status: "Shell ·   ")])), working)
        XCTAssertEqual(status(state([session(status: "Shell · \n")])), working)
    }

    func testNoSeparatorShowsTheWholeStatusTrimmed() {
        XCTAssertEqual(status(state([session(status: "  Browser\n")])), "Browser")
        XCTAssertEqual(status(state([session(status: "Thinking…")])), "Thinking…")
    }

    func testBlankStatusFallsBack() {
        XCTAssertEqual(status(state([session(status: "")])), working)
        XCTAssertEqual(status(state([session(status: " \n ")])), working)
    }

    // MARK: Run time

    func testRunTimeUsesMinutesAndSecondsBelowAnHour() {
        XCTAssertEqual(Shown.totalRunTime(from: start, to: start.addingTimeInterval(125)), "2m 5s")
        XCTAssertEqual(Shown.totalRunTime(from: start, to: start.addingTimeInterval(3_599)), "59m 59s")
    }

    func testRunTimeUsesHoursAndMinutesFromAnHour() {
        XCTAssertEqual(Shown.totalRunTime(from: start, to: start.addingTimeInterval(3_600)), "1h")
        XCTAssertEqual(Shown.totalRunTime(from: start, to: start.addingTimeInterval(3_660)), "1h 1m")
    }

    func testBackwardsDatesClampToZero() {
        let zero = Shown.totalRunTime(from: start, to: start)
        XCTAssertEqual(Shown.totalRunTime(from: start, to: start.addingTimeInterval(-500)), zero)
    }

    func testHugeDatesClampToTheMaximum() {
        let limit = Shown.totalRunTime(from: start, to: start.addingTimeInterval(Shown.maximumRunTime))
        XCTAssertEqual(Shown.totalRunTime(from: .distantPast, to: .distantFuture), limit)
        XCTAssertEqual(Shown.totalRunTime(from: start, to: Date(timeIntervalSinceReferenceDate: 1e300)), limit)
        XCTAssertEqual(Shown.totalRunTime(from: Date(timeIntervalSinceReferenceDate: 1e300),
                                          to: Date(timeIntervalSinceReferenceDate: -1e300)),
                       Shown.totalRunTime(from: start, to: start))
    }

    func testNonFiniteDatesCountAsZero() {
        let zero = Shown.totalRunTime(from: start, to: start)
        for value in [Double.nan, .infinity, -.infinity] {
            let odd = Date(timeIntervalSinceReferenceDate: value)
            XCTAssertEqual(Shown.totalRunTime(from: start, to: odd), zero, "\(value)")
            XCTAssertEqual(Shown.totalRunTime(from: odd, to: start), zero, "\(value)")
        }
    }

    // MARK: Elapsed

    func testElapsedIsTheTotalOnlyWhenAllCompletedWithAFinishDate() {
        let finished = start.addingTimeInterval(125)
        XCTAssertEqual(shown(state([], allCompleted: true, finishedAt: finished)).elapsed, .total("2m 5s"))
        XCTAssertEqual(shown(state([], allCompleted: true, finishedAt: finished), stale: true).elapsed, .total("2m 5s"))
        XCTAssertEqual(shown(state([], allCompleted: true)).elapsed, .live)
        XCTAssertEqual(shown(state([], finishedAt: finished)).elapsed, .live)
        XCTAssertEqual(shown(state([]), stale: true).elapsed, .hidden)
    }

    // MARK: Compact trailing

    func testIndicatorOrder() {
        XCTAssertEqual(shown(state([], active: 3, allCompleted: true), stale: true).indicator, .finished)
        XCTAssertEqual(shown(state([], active: 3), stale: true).indicator, .stale)
        XCTAssertEqual(shown(state([], active: 3)).indicator, .tasks(3))
        XCTAssertEqual(shown(state([], active: 1)).indicator, .working)
        XCTAssertEqual(shown(state([], active: 0)).indicator, .working)
    }

    func testIndicatorLabels() {
        XCTAssertEqual(shown(state([], allCompleted: true)).indicatorLabel, "Completed")
        XCTAssertEqual(shown(state([]), stale: true).indicatorLabel, "Open Senko for an update")
        XCTAssertEqual(shown(state([], active: 3)).indicatorLabel, "3 tasks")
        XCTAssertEqual(shown(state([])).indicatorLabel, working)
    }

    func testIndicatorCountsActiveSessionsWhileTheTasksLineCountsTheList() {
        let two = [session("a"), session("b")]
        let resting = shown(state(two, active: 1))
        XCTAssertEqual(resting.indicator, .working)
        XCTAssertEqual(resting.tasksLine, "2 tasks")
        let wide = shown(state([session("a")], active: 5))
        XCTAssertEqual(wide.indicator, .tasks(5))
        XCTAssertNil(wide.tasksLine)
    }

    func testTasksLineSkipsCompletedSessions() {
        XCTAssertNil(shown(state([session("a"), session("b", done: true)])).tasksLine)
    }

    // MARK: Identity, symbol, privacy, audio

    func testIdentityFallsBackToSenko() {
        XCTAssertEqual(shown(state([], name: "")).name, "Senko")
        XCTAssertEqual(shown(state([], name: "Kit")).name, "Kit")
    }

    func testSymbolFallsBackWhenTheToolHasNone() {
        XCTAssertEqual(shown(state([session(icon: "")])).symbol, "ellipsis.circle")
        XCTAssertEqual(shown(state([session(icon: "globe")])).symbol, "globe")
    }

    func testPrivateTextIsHiddenUnlessPrivacyModeAlreadyMadeItGeneric() {
        XCTAssertTrue(shown(state([session()])).marksTextPrivate)
        XCTAssertFalse(shown(state([session()], privacy: true)).marksTextPrivate)
    }

    func testAudioAppearsOnlyWhenLoadedAndLabelsTheAction() {
        XCTAssertFalse(shown(state([])).showsAudio)
        let playing = shown(state([], audioLoaded: true, audioPlaying: true))
        XCTAssertTrue(playing.showsAudio)
        XCTAssertEqual(playing.audioLabel, "Pause reading")
        XCTAssertEqual(shown(state([], audioLoaded: true)).audioLabel, "Resume reading")
    }
}
