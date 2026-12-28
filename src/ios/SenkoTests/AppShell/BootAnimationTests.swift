import XCTest
@testable import Senko

@MainActor final class BootAnimationTests: XCTestCase {
    override func setUp() async throws { BootAnimationState.playedThisProcess = false }
    override func tearDown() async throws { BootAnimationState.playedThisProcess = true }

    func testPlaysOnAColdLaunchToHome() {
        XCTAssertTrue(BootAnimation.shouldPlay(.init()))
    }

    func testNeverPlaysOtherwise() {
        let changes: [(inout BootAnimation.Launch) -> Void] = [
            { $0.coldStart = false }, { $0.landsOnHome = false }, { $0.showsIntroduction = true }, { $0.locked = true },
            { $0.mainWindow = false }, { $0.mac = true }, { $0.reduceMotion = true }, { $0.uiTest = true },
        ]
        for change in changes {
            var launch = BootAnimation.Launch()
            change(&launch)
            XCTAssertFalse(BootAnimation.shouldPlay(launch), "\(launch)")
        }
    }

    func testTimingsMatchTheDesign() {
        XCTAssertEqual(BootAnimation.hold, 0.12)
        XCTAssertEqual(BootAnimation.dock, 0.48)
        XCTAssertEqual(BootAnimation.window(.requestEntry).start, 0.28)
        XCTAssertEqual(BootAnimation.window(.requestEntry).duration, 0.32)
        XCTAssertEqual(BootAnimation.window(.header).start, 0.45)
        XCTAssertEqual(BootAnimation.window(.header).duration, 0.22)
        XCTAssertEqual(BootAnimation.window(.tiles).start, 0.50)
        XCTAssertEqual(BootAnimation.window(.tiles).duration, 0.32)
        XCTAssertEqual(BootAnimation.window(.rest).start, 0.65)
        XCTAssertEqual(BootAnimation.window(.rest).duration, 0.32)
        XCTAssertEqual(BootAnimation.tileStagger, 0.045)
        XCTAssertEqual(BootRevealMetrics.rise, 8)
        XCTAssertEqual(BootAnimation.total, 1.045, accuracy: 0.001)
    }

    func testPiecesWaitForTheirTurn() {
        XCTAssertEqual(BootAnimation.progress(.header, at: 0.44), 0)
        XCTAssertEqual(BootAnimation.progress(.rest, at: 0.97), 1)
        XCTAssertEqual(BootAnimation.progress(.tiles, index: 5, at: 0.72), 0)
        XCTAssertEqual(BootAnimation.progress(.tiles, index: 5, at: 1.045), 1, accuracy: 0.001)
        let middle = BootAnimation.progress(.requestEntry, at: 0.44)
        XCTAssertGreaterThan(middle, 0.5) // eased out: most of the way by the halfway point
        XCTAssertLessThan(middle, 1)
    }

    func testTheMarkHoldsThenDocks() {
        XCTAssertEqual(BootAnimation.dockProgress(at: 0.12), 0)
        XCTAssertEqual(BootAnimation.dockProgress(at: 0.60), 1, accuracy: 0.001)
    }

    func testTheLaunchImageIsCentred() {
        let frame = BootAnimation.launchImageFrame(in: CGSize(width: 390, height: 844))
        XCTAssertEqual(frame, CGRect(x: 75, y: 302, width: 240, height: 240))
    }

    func testTheFlightEndsWithTheMarkOverTheHeaderMark() {
        let launch = BootAnimation.launchImageFrame(in: CGSize(width: 390, height: 844))
        let mark = CGRect(x: 20, y: 60, width: 32, height: 32)
        let start = BootAnimation.flight(from: launch, to: mark, progress: 0)
        XCTAssertEqual(start.frame, launch)
        let end = BootAnimation.flight(from: launch, to: mark, progress: 1)
        XCTAssertEqual(end.frame.midX, 36, accuracy: 0.001)
        XCTAssertEqual(end.frame.midY, 76, accuracy: 0.001)
        XCTAssertEqual(end.frame.width, 54, accuracy: 0.001) // 32 × 108 / 64
        XCTAssertEqual(end.opacity, 1)
    }

    func testMissingTargetFallsBackToFade() {
        let launch = CGRect(x: 75, y: 302, width: 240, height: 240)
        let half = BootAnimation.flight(from: launch, to: nil, progress: 0.5)
        XCTAssertEqual(half.frame, launch)
        XCTAssertEqual(half.opacity, 0.5)
        XCTAssertEqual(BootAnimation.flight(from: launch, to: nil, progress: 1).opacity, 0)
    }

    func testPlaysOncePerProcess() {
        let first = BootAnimationState(launch: .init())
        XCTAssertEqual(first.phase, .armed)
        XCTAssertEqual(BootAnimationState(launch: .init()).phase, .idle)
    }

    func testALaunchThatMayNotPlayLeavesTheNextOneFree() {
        XCTAssertEqual(BootAnimationState(launch: .init(reduceMotion: true)).phase, .idle)
        XCTAssertEqual(BootAnimationState(launch: .init()).phase, .armed)
    }

    func testArmedHidesThePiecesAndDoneShowsThem() {
        let state = BootAnimationState(launch: .init())
        XCTAssertTrue(state.isActive)
        XCTAssertEqual(state.progress(.requestEntry), 0)
        XCTAssertEqual(state.dockProgress, 0)
        state.resolve(landsOnHome: true)
        XCTAssertEqual(state.phase, .armed) // still under the system's launch screen
        state.cameOnScreen()
        XCTAssertEqual(state.phase, .playing)
        state.advance(to: 0.44)
        XCTAssertGreaterThan(state.progress(.requestEntry), 0.5)
        XCTAssertEqual(state.progress(.header), 0)
        state.advance(to: BootAnimation.total)
        XCTAssertEqual(state.phase, .done)
        XCTAssertEqual(state.progress(.rest), 1)
        XCTAssertEqual(state.dockProgress, 1)
    }

    func testComingOnScreenFirstWaitsForTheDestination() {
        let state = BootAnimationState(launch: .init())
        state.cameOnScreen()
        XCTAssertEqual(state.phase, .armed)
        state.resolve(landsOnHome: true)
        XCTAssertEqual(state.phase, .playing)
    }

    func testALaunchThatLeavesHomeShowsEverythingAtOnce() {
        let state = BootAnimationState(launch: .init())
        state.resolve(landsOnHome: false)
        XCTAssertEqual(state.phase, .done)
        XCTAssertFalse(state.isActive)
    }

    func testFinishesWhenNavigationLeavesHome() {
        let state = BootAnimationState(launch: .init())
        state.play()
        state.advance(to: 0.3)
        state.navigationChanged(leftHome: false)
        XCTAssertEqual(state.phase, .playing)
        state.navigationChanged(leftHome: true)
        XCTAssertEqual(state.phase, .done)
        XCTAssertEqual(state.progress(.tiles, index: 5), 1)
    }

    func testAStalledFramePausesInsteadOfSkipping() {
        let state = BootAnimationState(launch: .init())
        state.play()
        state.advance(by: 0.5) // the main thread was busy for half a second
        XCTAssertEqual(state.time, BootAnimation.longestStep, accuracy: 0.0001)
        XCTAssertEqual(state.phase, .playing)
    }

    func testAStateWithNoLaunchShowsEverything() {
        XCTAssertEqual(BootAnimationState.finished.progress(.rest), 1)
        XCTAssertFalse(BootAnimationState.finished.isActive)
    }
}
