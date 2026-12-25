import Metal
import QuartzCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import Senko

/// Stands in for the grid renderer, so these tests need no GPU.
@MainActor
final class RecordingRenderer: TerminalGridDrawing {
    var device: MTLDevice? { nil }
    private(set) var frames: [TerminalGridFrame] = []
    private(set) var scales: [CGFloat] = []

    func setScale(_ scale: CGFloat) { scales.append(scale) }
    /// Whether frames are taken; a real renderer skips one when it gets no drawable.
    var takesFrames = true
    /// Runs inside every draw, to let a test's clock pass the time a draw takes.
    var onDraw: () -> Void = {}

    func draw(_ frame: TerminalGridFrame, in layer: CAMetalLayer) -> Bool {
        frames.append(frame)
        onDraw()
        return takesFrames
    }
}

/// The terminal screen around the grid: when it draws, which lines it shows,
/// and how the transparent text view on top keeps up with them.
@MainActor
final class TerminalGridHostTests: XCTestCase {
    private let host = ChatScreenHost()
    private let app = NotificationCenter()
    private let renderer = RecordingRenderer()
    private let metrics = TerminalCellMetrics.shared

    /// A canvas in a window, settled, with the frames drawn so far.
    private func makeCanvas(_ emulator: TerminalEmulator, isInBackground: Bool = false,
                            height: CGFloat = 300, forcesTextRenderer: Bool = false,
                            isAssisted: @escaping @MainActor () -> Bool = { false },
                            makeRenderer: (@MainActor (CGFloat) -> TerminalGridDrawing?)? = nil) async throws -> (UIWindow, TerminalCanvasHostView) {
        try await host.waitForScene()
        addTeardownBlock { @MainActor [host] in host.tearDown() }
        let window = host.host(Color.clear, width: 390, height: 600)
        let canvas = TerminalCanvasHostView(emulator: emulator, notifications: app, isInBackground: isInBackground,
                                            forcesTextRenderer: forcesTextRenderer,
                                            isAssistiveTechnologyRunning: isAssisted,
                                            makeRenderer: makeRenderer ?? { [renderer] _ in renderer })
        canvas.frame = CGRect(x: 0, y: 0, width: 300, height: height)
        window.addSubview(canvas)
        host.settle(window, 0.2)
        return (window, canvas)
    }

    private func feed(_ emulator: TerminalEmulator, _ text: String) {
        emulator.feed(Data(text.utf8))
    }

    private func feedRows(_ emulator: TerminalEmulator, _ count: Int, name: String = "row") {
        feed(emulator, (0..<count).map { "\(name) \($0)\r\n" }.joined())
    }

    /// Runs frames until the display link pauses itself; a busy machine gives
    /// fewer ticks a second, so there is no fixed time for a number of them.
    private func settleUntilIdle(_ window: UIWindow, _ canvas: TerminalCanvasHostView) {
        let deadline = Date().addingTimeInterval(10)
        repeat { host.settle(window, 0.1) } while canvas.isTicking && Date() < deadline
    }

    private func lines(_ snapshot: TerminalGridSnapshot) -> [String] {
        (0..<snapshot.lineCount).map { TerminalTextStyler.text(of: snapshot.line($0)) }
    }

    private func shows(_ text: String, _ snapshot: TerminalGridSnapshot?) -> Bool {
        snapshot.map { lines($0).contains { $0.hasPrefix(text) } } ?? false
    }

    // MARK: Frames

    func testOutputDrawsOnceOnTheNextFrame() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, _) = try await makeCanvas(emulator)
        let before = renderer.frames.count
        for i in 0..<500 { feed(emulator, "\r\nfeed \(i)") }
        XCTAssertEqual(renderer.frames.count, before, "nothing draws inside the turn")
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.frames.count, before + 1)
        let last = try XCTUnwrap(renderer.frames.last?.snapshot)
        XCTAssertEqual(lines(last).last?.trimmingCharacters(in: .whitespaces), "feed 499")
    }

    func testNothingDrawsWhenNothingChanged() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, _) = try await makeCanvas(emulator)
        feed(emulator, "hello")
        host.settle(window, 0.2)
        let drawn = renderer.frames.count
        XCTAssertGreaterThan(drawn, 0)
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.frames.count, drawn)
    }

    func testCursorHiddenWhenScrolledBack() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, 200)
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.frames.last?.showsCursor, true)
        canvas.scrollView.setContentOffset(.zero, animated: false)
        host.settle(window, 0.1)
        XCTAssertEqual(renderer.frames.last?.showsCursor, false)
        XCTAssertEqual(renderer.frames.last?.top, 0)
        canvas.scrollToBottom()
        host.settle(window, 0.1)
        XCTAssertEqual(renderer.frames.last?.showsCursor, true)
    }

    /// Following with the keyboard up keeps the prompt on the first row: that is not scrolled back.
    func testCursorShowsOnAShortScreenWithTheKeyboardUp() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 16)
        let (window, canvas) = try await makeCanvas(emulator)
        canvas.bottomObstruction = 160
        feed(emulator, "root@senko:~# ")
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.frames.last?.showsCursor, true)
        XCTAssertEqual(renderer.frames.last?.snapshot.cursorVisible, true)
    }

    func testScaleChangeReachesTheRenderer() async throws {
        let (window, canvas) = try await makeCanvas(TerminalEmulator(cols: 20, rows: 5))
        let scale = window.screen.scale
        XCTAssertEqual(renderer.scales.last, scale)
        XCTAssertEqual(canvas.gridView.metalLayer.drawableSize, CGSize(width: 300 * scale, height: 300 * scale))
        let calls = renderer.scales.count, drawn = renderer.frames.count
        canvas.traitOverrides.displayScale = scale + 1
        host.settle(window, 0.2)
        XCTAssertGreaterThan(renderer.scales.count, calls)
        XCTAssertEqual(renderer.scales.last, scale, "the scale is the screen's")
        XCTAssertGreaterThan(renderer.frames.count, drawn, "and the picture is drawn again")
    }

    func testBackgroundDrawsNothingAndReturnDrawsLatest() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        feed(emulator, "before")
        host.settle(window, 0.2)
        let drawn = renderer.frames.count, size = canvas.gridView.metalLayer.drawableSize

        app.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        canvas.frame.size = CGSize(width: 250, height: 400)
        feed(emulator, "\r\nhidden")
        host.settle(window, 0.2)
        canvas.renderNow()
        XCTAssertEqual(renderer.frames.count, drawn)
        XCTAssertEqual(canvas.gridView.metalLayer.drawableSize, size, "the drawable keeps its size")

        app.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        host.settle(window, 0.2)
        XCTAssertGreaterThan(renderer.frames.count, drawn)
        XCTAssertTrue(shows("hidden", renderer.frames.last?.snapshot))
        let scale = window.screen.scale
        XCTAssertEqual(canvas.gridView.metalLayer.drawableSize, CGSize(width: 250 * scale, height: 400 * scale))
    }

    func testAScaleChangeInTheBackgroundWaitsForTheReturn() async throws {
        let (window, canvas) = try await makeCanvas(TerminalEmulator(cols: 20, rows: 5), isInBackground: true)
        XCTAssertEqual(renderer.scales, [], "no renderer is set up in the background")
        app.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.scales, [window.screen.scale])
        XCTAssertGreaterThan(renderer.frames.count, 0)

        app.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        canvas.traitOverrides.displayScale = window.screen.scale + 1
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.scales.count, 1)
        app.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.scales, [window.screen.scale, window.screen.scale])
    }

    func testASkippedFrameIsDrawnOnALaterTick() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        renderer.takesFrames = false
        let before = renderer.frames.count
        feed(emulator, "late")
        canvas.renderNow()
        XCTAssertEqual(renderer.frames.count, before + 1, "not retried at once")
        host.settle(window, 0.1)
        XCTAssertGreaterThan(renderer.frames.count, before + 1)
        renderer.takesFrames = true
        host.settle(window, 0.1)
        let drawn = renderer.frames.count
        XCTAssertTrue(shows("late", renderer.frames.last?.snapshot))
        host.settle(window, 0.1)
        XCTAssertEqual(renderer.frames.count, drawn, "and only until it is taken")
    }

    /// A renderer that never gets a drawable must not keep the display link running for good.
    func testFramesThatAreNeverTakenAreGivenUpUntilTheNextChange() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        renderer.takesFrames = false
        var before = renderer.frames.count
        feed(emulator, "lost")
        settleUntilIdle(window, canvas)
        XCTAssertEqual(renderer.frames.count, before + 30)
        XCTAssertFalse(canvas.isTicking)

        before = renderer.frames.count
        feed(emulator, "!")
        settleUntilIdle(window, canvas)
        XCTAssertEqual(renderer.frames.count, before + 30, "the next change gets as many tries")
        renderer.takesFrames = true
        feed(emulator, "?")
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.frames.count, before + 31)
        XCTAssertTrue(shows("lost!?", renderer.frames.last?.snapshot))
    }

    func testFramesWithoutARendererAreNotCounted() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, counted) = try await makeCanvas(emulator)
        XCTAssertEqual(counted.renderCount, renderer.frames.count)
        let bare = TerminalCanvasHostView(emulator: emulator, notifications: app, isInBackground: false,
                                          makeRenderer: { _ in nil })
        bare.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        window.addSubview(bare)
        host.settle(window, 0.1)
        feed(emulator, "x")
        host.settle(window, 0.1)
        XCTAssertEqual(bare.renderCount, 0)
    }

    func testARemovedScreenStopsDrawingAndIsFreed() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, _) = try await makeCanvas(emulator)
        weak var gone: TerminalCanvasHostView?
        autoreleasepool {
            let canvas = TerminalCanvasHostView(emulator: emulator, notifications: app, isInBackground: false,
                                                makeRenderer: { [renderer] _ in renderer })
            canvas.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
            window.addSubview(canvas)
            host.settle(window, 0.1)
            window.subviews.compactMap { $0 as? TerminalCanvasHostView }.forEach { $0.removeFromSuperview() }
            let drawn = renderer.frames.count
            feed(emulator, "unseen")
            host.settle(window, 0.1)
            XCTAssertEqual(renderer.frames.count, drawn)
            gone = canvas
        }
        host.settle(window, 0.2)
        XCTAssertNil(gone, "the display link does not keep the view")
    }

    func testASlowFailedDrawIsNotRetriedForASecond() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        var time = 100.0
        canvas.drawClock = { time }
        renderer.onDraw = { time += 0.5 } // as long as waiting for a drawable that does not come
        renderer.takesFrames = false
        var before = renderer.frames.count
        feed(emulator, "lost")
        host.settle(window, 0.3)
        feed(emulator, "!")
        host.settle(window, 0.3)
        XCTAssertEqual(renderer.frames.count, before + 1, "held back, output or not")

        time += 1.1
        settleUntilIdle(window, canvas)
        XCTAssertEqual(renderer.frames.count, before + 2, "tried once more, then given up")
        XCTAssertFalse(canvas.isTicking)

        before = renderer.frames.count
        renderer.onDraw = {}
        renderer.takesFrames = true
        feed(emulator, "?")
        host.settle(window, 0.3)
        XCTAssertEqual(renderer.frames.count, before, "the next change waits out the second too")
        time += 1.1
        settleUntilIdle(window, canvas)
        XCTAssertEqual(renderer.frames.count, before + 1)
        XCTAssertTrue(shows("lost!?", renderer.frames.last?.snapshot))
    }

    func testABackgroundSceneDrawsNothingUntilItReturns() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        var isAway = true
        canvas.isSceneInBackground = { isAway }
        let drawn = renderer.frames.count
        feed(emulator, "hidden")
        host.settle(window, 0.2)
        canvas.renderNow()
        XCTAssertEqual(renderer.frames.count, drawn)
        XCTAssertFalse(canvas.isTicking)

        isAway = false
        app.post(name: UIScene.willEnterForegroundNotification, object: nil)
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.frames.count, drawn, "another scene's return")
        app.post(name: UIScene.willEnterForegroundNotification, object: window.windowScene)
        host.settle(window, 0.2)
        XCTAssertGreaterThan(renderer.frames.count, drawn)
        XCTAssertTrue(shows("hidden", renderer.frames.last?.snapshot))
    }

    // MARK: The scroll position

    /// A cleared screen on a short view: the followed line is the cursor's, with
    /// the grid's empty rows still below it to scroll to.
    func testScrollingWithoutOutputLeavesTheScrollPositionAlone() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 40)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, 100)
        feed(emulator, "\u{1B}[H\u{1B}[2J")
        host.settle(window, 0.2)
        let follow = canvas.scrollView.contentOffset.y
        XCTAssertGreaterThan(follow, 100)

        for y in [follow - 1, follow + 40, -30] {
            let drawn = renderer.frames.count
            canvas.scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            host.settle(window, 0.2)
            XCTAssertGreaterThan(renderer.frames.count, drawn, "the scroll is drawn")
            XCTAssertEqual(canvas.scrollView.contentOffset.y, y, accuracy: 0.5)
        }

        canvas.scrollToBottom()
        feed(emulator, String(repeating: "\r\n", count: 5) + "new")
        host.settle(window, 0.2)
        XCTAssertGreaterThan(canvas.scrollView.contentOffset.y, follow, "output at the bottom is still followed")
        XCTAssertTrue(canvas.isAtBottom)
    }

    func testOutputDoesNotMoveAFingerOnTheScrollViewExceptWithItsText() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, 100)
        host.settle(window, 0.2)
        var isTracking = true
        canvas.isScrollTracking = { _ in isTracking }
        let bottom = canvas.scrollView.contentOffset.y

        for y in [bottom, bottom + 40, -30] {
            canvas.scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            feed(emulator, "more\r\n")
            host.settle(window, 0.2)
            XCTAssertEqual(canvas.scrollView.contentOffset.y, y, accuracy: 0.5)
        }

        feedRows(emulator, TerminalEmulator.scrollbackLimit)
        host.settle(window, 0.2)
        canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 16 + 900 * metrics.cellHeight), animated: false)
        feedRows(emulator, 60)
        host.settle(window, 0.2)
        XCTAssertEqual(canvas.scrollView.contentOffset.y, 16 + 840 * metrics.cellHeight, accuracy: 1,
                       "it stays on its text as old lines are dropped")

        isTracking = false
        canvas.scrollToBottom()
        feed(emulator, "after\r\n")
        host.settle(window, 0.2)
        XCTAssertTrue(canvas.isAtBottom)
    }

    /// A canvas at the bottom of some output, with a finger the test puts on and takes off.
    private func makeTrackedCanvas(_ emulator: TerminalEmulator, rows: Int,
                                   isTracking: @escaping () -> Bool) async throws -> (UIWindow, TerminalCanvasHostView) {
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, rows)
        host.settle(window, 0.2)
        canvas.isScrollTracking = { _ in isTracking() }
        return (window, canvas)
    }

    func testOutputIsFollowedAgainAfterAFingerLiftsAtTheBottom() async throws {
        // With full scrollback old lines are dropped under the finger too.
        for rows in [100, TerminalEmulator.scrollbackLimit + 50] {
            let emulator = TerminalEmulator(cols: 20, rows: 10)
            var isTracking = false
            let (window, canvas) = try await makeTrackedCanvas(emulator, rows: rows) { isTracking }
            isTracking = true
            feedRows(emulator, 5, name: "under")
            host.settle(window, 0.2)
            feedRows(emulator, 5, name: "still")
            host.settle(window, 0.2)
            XCTAssertFalse(canvas.isAtBottom, "the finger holds the position")
            isTracking = false
            feed(emulator, "after\r\n")
            host.settle(window, 0.2)
            XCTAssertTrue(canvas.isAtBottom, "\(rows) rows")
        }
    }

    func testADragEndingAtTheBottomFollowsOutputThatHasStopped() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        var isTracking = false
        let (window, canvas) = try await makeTrackedCanvas(emulator, rows: 100) { isTracking }
        for decelerates in [false, true] {
            isTracking = true
            feedRows(emulator, 5, name: "under")
            host.settle(window, 0.2)
            isTracking = false
            canvas.scrollViewDidEndDragging(canvas.scrollView, willDecelerate: decelerates)
            if decelerates {
                XCTAssertFalse(canvas.isAtBottom, "not before the bounce is over")
                canvas.scrollViewDidEndDecelerating(canvas.scrollView)
            }
            XCTAssertTrue(canvas.isAtBottom)
        }
    }

    func testDraggingAwayDuringOutputDoesNotJumpBack() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        var isTracking = false
        let (window, canvas) = try await makeTrackedCanvas(emulator, rows: 100) { isTracking }
        let bottom = canvas.scrollView.contentOffset.y
        for endsWithOutput in [false, true] {
            canvas.scrollToBottom()
            isTracking = true
            feedRows(emulator, 5, name: "under")
            host.settle(window, 0.2)
            canvas.scrollView.setContentOffset(CGPoint(x: 0, y: bottom - 100), animated: false)
            if endsWithOutput {
                feedRows(emulator, 5, name: "still")
                host.settle(window, 0.2)
            }
            isTracking = false
            canvas.scrollViewDidEndDragging(canvas.scrollView, willDecelerate: false)
            feed(emulator, "after\r\n")
            host.settle(window, 0.2)
            XCTAssertEqual(canvas.scrollView.contentOffset.y, bottom - 100, accuracy: 0.5)
        }
    }

    // MARK: The ghost text view

    func testAColumnChangeWidensTheGhostWhenScrollingMovesItsWindow() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, 500)
        host.settle(window, 0.2)
        canvas.syncGhost()
        // More columns than the view's own width would give the text.
        emulator.resize(cols: 60, rows: 5)
        host.settle(window, 0.2)
        let syncs = canvas.ghostSyncCount
        canvas.scrollView.setContentOffset(.zero, animated: false)
        XCTAssertEqual(canvas.ghostSyncCount, syncs, "only the window moved")
        XCTAssertTrue(canvas.textView.textStorage.string.hasPrefix("row 0"))
        XCTAssertEqual(canvas.textView.textContainer.size.width, 61 * metrics.cellWidth, accuracy: 0.01)
        host.settle(window, 0.2)
        XCTAssertEqual(canvas.textView.textContainer.size.width, 61 * metrics.cellWidth, accuracy: 0.01)
    }

    func testGhostIsIdleWhileOutputFlows() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        canvas.syncGhost()
        let length = canvas.textView.textStorage.length
        feedRows(emulator, 40)
        host.settle(window, 0.2)
        XCTAssertTrue(shows("row 39", renderer.frames.last?.snapshot))
        XCTAssertEqual(canvas.textView.textStorage.length, length)
        canvas.syncGhost()
        XCTAssertGreaterThan(canvas.textView.textStorage.length, length)
        XCTAssertTrue(canvas.textView.textStorage.string.contains("row 39"))
    }

    func testGhostTextIsTransparentAndKeepsItsMetrics() {
        let emulator = TerminalEmulator(cols: 10, rows: 1)
        feed(emulator, "\u{1B}[1;4;9;31;44mab\u{1B}[0m中")
        let line = [emulator.activeBuffer.grid[0]]
        let plain = NSMutableAttributedString(), ghost = NSMutableAttributedString()
        TerminalTextStyler().append(line, leadingNewline: true, to: plain)
        TerminalTextStyler(ghost: true).append(line, leadingNewline: true, to: ghost)
        XCTAssertEqual(ghost.string, plain.string)
        for index in 0..<ghost.length {
            let drawn = plain.attributes(at: index, effectiveRange: nil)
            let hidden = ghost.attributes(at: index, effectiveRange: nil)
            XCTAssertEqual((hidden[.foregroundColor] as? UIColor)?.cgColor.alpha, 0)
            for key in [NSAttributedString.Key.backgroundColor, .underlineStyle, .underlineColor,
                        .strikethroughStyle, .strikethroughColor] {
                XCTAssertNil(hidden[key])
            }
            XCTAssertEqual(hidden[.font] as? UIFont, drawn[.font] as? UIFont)
            XCTAssertEqual(hidden[.kern] as? CGFloat, drawn[.kern] as? CGFloat)
            XCTAssertEqual(hidden[.paragraphStyle] as? NSParagraphStyle, drawn[.paragraphStyle] as? NSParagraphStyle)
        }
    }

    /// The ghost's frame is as old as its text, so a touch is given to it by
    /// where the drawn lines are.
    func testTouchesOnDrawnLinesGoToTheGhostWhereverItWasLeft() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        let (window, canvas) = try await makeCanvas(emulator)
        canvas.syncGhost()
        feedRows(emulator, 500)
        host.settle(window, 0.2)
        let point = CGPoint(x: 100, y: 100)
        XCTAssertFalse(canvas.textView.frame.contains(canvas.convert(point, to: canvas.scrollView)))
        XCTAssertTrue(canvas.hitTest(point, with: nil) === canvas.textView)
        canvas.scrollView.setContentOffset(.zero, animated: false)
        XCTAssertTrue(canvas.hitTest(CGPoint(x: 100, y: 4), with: nil) === canvas.scrollView, "the padding is not text")
    }

    /// A cleared screen keeps its scrollback, so following shows that above
    /// the cursor's row, far above where the grid starts.
    func testGhostCoversTheScreenAfterAClear() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 80)
        let (window, canvas) = try await makeCanvas(emulator, height: 1200)
        feedRows(emulator, 400)
        feed(emulator, "\u{1B}[H\u{1B}[2J")
        host.settle(window, 0.2)
        XCTAssertTrue(canvas.isAtBottom)
        canvas.touchDown()
        let top = Int((canvas.scrollView.contentOffset.y - 16) / metrics.cellHeight)
        XCTAssertLessThan(top, canvas.shown.gridStartLine - 64, "more scrollback shows than the ghost's own margin")
        let line = TerminalTextStyler.text(of: canvas.shown.line(top))
        XCTAssertTrue(line.hasPrefix("row "))
        XCTAssertTrue(canvas.textView.textStorage.string.components(separatedBy: "\n").contains(line))
    }

    // MARK: Links

    func testFramesCarryLinksForVisibleLinesOnly() async throws {
        let emulator = TerminalEmulator(cols: 30, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        feed(emulator, "http://old.test\r\n")
        feedRows(emulator, 100)
        feed(emulator, "http://new.test")
        host.settle(window, 0.2)
        let end = canvas.shown.contentEndLine
        XCTAssertEqual(renderer.frames.last?.links, [TerminalGridLink(line: end, columns: 0..<15)])

        canvas.scrollView.setContentOffset(.zero, animated: false)
        host.settle(window, 0.1)
        XCTAssertEqual(renderer.frames.last?.links, [TerminalGridLink(line: 0, columns: 0..<15)])
    }

    func testScrollingWithoutOutputSearchesOnlyNewLines() async throws {
        let emulator = TerminalEmulator(cols: 30, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, 100, name: "http://a.test/")
        host.settle(window, 0.2)

        func scroll(toLine line: Int, plus points: CGFloat) {
            let y = 16 + CGFloat(line) * metrics.cellHeight + points
            canvas.scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            canvas.renderNow()
        }
        scroll(toLine: 3, plus: 1)
        let scans = canvas.linkScanCount, drawn = renderer.frames.count
        scroll(toLine: 3, plus: 2)
        scroll(toLine: 3, plus: 3)
        XCTAssertGreaterThan(renderer.frames.count, drawn + 1)
        XCTAssertEqual(canvas.linkScanCount, scans, "the same lines")
        XCTAssertEqual(renderer.frames.last?.links.first?.line, 3)
        scroll(toLine: 40, plus: 1)
        host.settle(window, 0.2)
        XCTAssertEqual(canvas.linkScanCount, scans + 1, "new lines, searched once and at once")
        XCTAssertEqual(renderer.frames.last?.links.first?.line, 40)
    }

    func testOutputInFullFlowIsSearchedOnceAnInterval() async throws {
        let emulator = TerminalEmulator(cols: 30, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        var time = CACurrentMediaTime() + 1000
        canvas.linkClock = { time }
        let runs = TerminalGridLinks.detectorRuns
        feed(emulator, "http://a.test\r\n")
        canvas.renderNow()
        let scans = canvas.linkScanCount
        XCTAssertEqual(renderer.frames.last?.links.count, 1)

        for i in 0..<20 {
            time += 0.001
            feed(emulator, "\(i) ")
            canvas.renderNow()
            XCTAssertEqual(renderer.frames.last?.links, [TerminalGridLink(line: 0, columns: 0..<13)],
                           "kept while its line stays as it was")
        }
        host.settle(window, 0.1)
        XCTAssertEqual(canvas.linkScanCount, scans, "not before the interval has passed")
        XCTAssertEqual(TerminalGridLinks.detectorRuns, runs + 1)
        XCTAssertTrue(renderer.frames.suffix(20).allSatisfy { $0.links.map(\.line) == [0] })
        XCTAssertTrue(canvas.isTicking, "a frame with the links is still owed")

        time += TerminalCanvasHostView.linkScanInterval
        host.settle(window, 0.2)
        XCTAssertEqual(canvas.linkScanCount, scans + 1)
        XCTAssertEqual(renderer.frames.last?.links, [TerminalGridLink(line: 0, columns: 0..<13)])
        XCTAssertFalse(canvas.isTicking)
    }

    /// A canvas that has just searched `text`, with a clock that stands still, so every later search is put off.
    private func makePacedCanvas(_ emulator: TerminalEmulator, _ text: String) async throws -> TerminalCanvasHostView {
        let (_, canvas) = try await makeCanvas(emulator)
        let time = CACurrentMediaTime() + 1000
        canvas.linkClock = { time }
        feed(emulator, text)
        canvas.renderNow()
        return canvas
    }

    func testAnOverwrittenLineLosesItsLinkAtOnce() async throws {
        let emulator = TerminalEmulator(cols: 30, rows: 5)
        let canvas = try await makePacedCanvas(emulator, "http://a.test\r\nhttp://b.test")
        XCTAssertEqual(renderer.frames.last?.links.map(\.line), [0, 1])
        let scans = canvas.linkScanCount
        feed(emulator, "\u{1B}[Hplain text   ")
        canvas.renderNow()
        XCTAssertEqual(renderer.frames.last?.links, [TerminalGridLink(line: 1, columns: 0..<13)])
        XCTAssertEqual(canvas.linkScanCount, scans)
    }

    func testAKeptLinkMovesUpAsOldLinesAreDropped() async throws {
        let emulator = TerminalEmulator(cols: 30, rows: 5)
        feedRows(emulator, TerminalEmulator.scrollbackLimit + 50)
        let canvas = try await makePacedCanvas(emulator, "http://a.test\r\n")
        let line = try XCTUnwrap(renderer.frames.last?.links.first).line
        let scans = canvas.linkScanCount
        feed(emulator, "one\r\ntwo\r\n")
        canvas.renderNow()
        XCTAssertEqual(renderer.frames.last?.links, [TerminalGridLink(line: line - 2, columns: 0..<13)])
        XCTAssertTrue(renderer.frames.last.map { TerminalTextStyler.text(of: $0.snapshot.line(line - 2)) }?
            .hasPrefix("http://a.test") ?? false)
        XCTAssertEqual(canvas.linkScanCount, scans)
    }

    func testAnotherScreenKeepsNoLinks() async throws {
        let emulator = TerminalEmulator(cols: 30, rows: 5)
        let canvas = try await makePacedCanvas(emulator, "http://a.test")
        let scans = canvas.linkScanCount
        // The same text at the same place, on the alternate screen.
        feed(emulator, "\u{1B}[?1049h\u{1B}[Hhttp://a.test")
        canvas.renderNow()
        XCTAssertEqual(renderer.frames.last?.links, [])
        XCTAssertEqual(canvas.linkScanCount, scans)
    }

    func testOutputWithoutHTTPNeverReachesTheDetector() async throws {
        let emulator = TerminalEmulator(cols: 30, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        let runs = TerminalGridLinks.detectorRuns, scans = canvas.linkScanCount
        for i in 0..<10 {
            feed(emulator, "h t t p www.x.com \(i)\r\n")
            canvas.renderNow()
        }
        host.settle(window, 0.2)
        XCTAssertEqual(TerminalGridLinks.detectorRuns, runs)
        XCTAssertEqual(canvas.linkScanCount, scans)
        XCTAssertFalse(canvas.isTicking, "and no frame is owed")
    }

    /// A tap reaches the ghost, which can only open a link its own text carries.
    func testTouchDownSyncPutsTheLinkOnTheGhostText() async throws {
        let emulator = TerminalEmulator(cols: 40, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        feed(emulator, "open https://example.com/page now")
        host.settle(window, 0.2)
        canvas.touchDown()
        let storage = canvas.textView.textStorage
        let range = (storage.string as NSString).range(of: "https://example.com/page")
        XCTAssertNotEqual(range.location, NSNotFound)
        var found = NSRange()
        let value = storage.attribute(.link, at: range.location, longestEffectiveRange: &found,
                                      in: NSRange(location: 0, length: storage.length))
        XCTAssertEqual(value as? URL, URL(string: "https://example.com/page"))
        XCTAssertEqual(found, range)
    }

    // MARK: Hold

    func testTouchDownSyncsTheGhostAndHoldsThePicture() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, 100)
        host.settle(window, 0.2)
        canvas.touchDown()
        XCTAssertTrue(canvas.isHeldByTouch)
        XCTAssertTrue(canvas.isFrozen)
        host.settle(window, 0.1)
        let held = lines(canvas.shown), drawn = renderer.frames.count
        let ghost = canvas.textView.textStorage.string
        let ghostLines = ghost.components(separatedBy: "\n")
        XCTAssertGreaterThan(ghostLines.count, 5)
        XCTAssertEqual(ghostLines, Array(held.suffix(ghostLines.count)))

        feedRows(emulator, 10, name: "later")
        host.settle(window, 0.2)
        XCTAssertEqual(renderer.frames.count, drawn, "output that is not shown draws nothing")
        XCTAssertEqual(canvas.textView.textStorage.string, ghost)
        canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 200), animated: false)
        host.settle(window, 0.1)
        XCTAssertGreaterThan(renderer.frames.count, drawn)
        for frame in renderer.frames[drawn...] { XCTAssertEqual(lines(frame.snapshot), held) }
        XCTAssertEqual(renderer.frames.last?.top, 200)
    }

    func testPanReleasesTheHold() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        canvas.touchDown()
        feed(emulator, "latest")
        host.settle(window, 0.1)
        XCTAssertFalse(shows("latest", renderer.frames.last?.snapshot))
        // The pan's action, as the scroll view's recogniser sends it.
        let pan = BegunPan()
        canvas.handlePan(pan)
        XCTAssertFalse(canvas.isHeldByTouch)
        host.settle(window, 0.1)
        XCTAssertTrue(shows("latest", renderer.frames.last?.snapshot))
    }

    private final class BegunPan: UIPanGestureRecognizer {
        override var state: UIGestureRecognizer.State {
            get { .began }
            set { super.state = newValue }
        }
    }

    func testTouchUpWithoutSelectionReleasesTheHoldAndDrawsLatest() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        canvas.touchDown()
        feed(emulator, "latest")
        host.settle(window, 0.1)
        canvas.touchEnded()
        XCTAssertFalse(canvas.isFrozen)
        host.settle(window, 0.1)
        XCTAssertTrue(shows("latest", renderer.frames.last?.snapshot))
    }

    /// Another gesture recognising must not take the touch away from the
    /// hold, or its end would never arrive; and the hold blocks nobody.
    func testTheHoldRecogniserStaysOutOfTheWay() throws {
        let canvas = TerminalCanvasHostView(emulator: TerminalEmulator(cols: 20, rows: 5), makeRenderer: { _ in nil })
        let hold = try XCTUnwrap(canvas.gestureRecognizers?.compactMap { $0 as? TerminalTouchHoldRecognizer }.first)
        let other = UIPanGestureRecognizer()
        XCTAssertFalse(hold.canBePrevented(by: other))
        XCTAssertFalse(hold.canPrevent(other))
        XCTAssertFalse(hold.cancelsTouchesInView)
        XCTAssertFalse(hold.delaysTouchesBegan)
        XCTAssertFalse(hold.delaysTouchesEnded)
    }

    private final class FakeTouch: UITouch {
        var current = UITouch.Phase.began
        override var phase: UITouch.Phase { current }
    }

    private final class FakeEvent: UIEvent {
        var all: Set<UITouch> = []
        override func touches(for gesture: UIGestureRecognizer) -> Set<UITouch>? { all }
    }

    func testTheHoldLastsFromTheFirstFingerToTheLast() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        let hold = try XCTUnwrap(canvas.gestureRecognizers?.compactMap { $0 as? TerminalTouchHoldRecognizer }.first)
        let first = FakeTouch(), second = FakeTouch(), event = FakeEvent()
        event.all = [first]
        hold.touchesBegan([first], with: event)
        XCTAssertTrue(canvas.isHeldByTouch)
        first.current = .stationary
        event.all = [first, second]
        hold.touchesBegan([second], with: event)
        first.current = .ended
        hold.touchesEnded([first], with: event)
        XCTAssertTrue(canvas.isHeldByTouch, "a finger is still down")
        feed(emulator, "latest")
        event.all = [second]
        second.current = .cancelled
        hold.touchesCancelled([second], with: event)
        XCTAssertFalse(canvas.isHeldByTouch)
        host.settle(window, 0.1)
        XCTAssertTrue(shows("latest", renderer.frames.last?.snapshot))

        // A finger that joins one already scrolling does not hold the picture.
        first.current = .moved
        second.current = .began
        event.all = [first, second]
        hold.touchesBegan([second], with: event)
        XCTAssertFalse(canvas.isHeldByTouch)
    }

    func testTheHoldFollowsTheScrollViewsPan() async throws {
        let (window, canvas) = try await makeCanvas(TerminalEmulator(cols: 20, rows: 5))
        let hold = try XCTUnwrap(canvas.gestureRecognizers?.compactMap { $0 as? TerminalTouchHoldRecognizer }.first)
        hold.onTouchDown?()
        XCTAssertTrue(canvas.isHeldByTouch)
        canvas.scrollView.panGestureRecognizer.state = .began
        host.settle(window, 0.1)
        XCTAssertFalse(canvas.isHeldByTouch)
        canvas.scrollView.panGestureRecognizer.state = .cancelled
        host.settle(window, 0.1)
    }

    // MARK: Selection

    /// A selection made without a touch lands on the ghost as it was left.
    func testASelectionOnAnOldGhostBringsItsPictureBack() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, TerminalEmulator.scrollbackLimit + 20)
        host.settle(window, 0.2)
        canvas.syncGhost()
        let old = lines(canvas.shown), top = canvas.scrollView.contentOffset.y
        feedRows(emulator, 5, name: "later")
        host.settle(window, 0.1)
        XCTAssertTrue(shows("later", renderer.frames.last?.snapshot))
        let text = canvas.textView
        text.selectedRange = (text.textStorage.string as NSString).range(of: "row 2015")
        host.settle(window, 0.1)
        XCTAssertEqual(lines(canvas.shown), old)
        let frame = try XCTUnwrap(renderer.frames.last)
        XCTAssertEqual(lines(frame.snapshot), old)
        XCTAssertEqual(frame.top, top, accuracy: 1)
        XCTAssertEqual((text.textStorage.string as NSString).substring(with: text.selectedRange), "row 2015")
        text.selectedRange = NSRange(location: 0, length: 0)
        host.settle(window, 0.1)
        XCTAssertTrue(shows("later", renderer.frames.last?.snapshot))
    }

    func testSelectionKeepsThePictureAndScrollRedrawsFromIt() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, 500)
        host.settle(window, 0.2)
        canvas.touchDown()
        canvas.textView.selectedRange = (canvas.textView.textStorage.string as NSString).range(of: "row 495")
        canvas.touchEnded()
        XCTAssertFalse(canvas.isHeldByTouch)
        XCTAssertTrue(canvas.isFrozen)
        let held = lines(canvas.shown), top = canvas.scrollView.contentOffset.y

        host.settle(window, 0.1)
        let drawn = renderer.frames.count
        feedRows(emulator, 10, name: "later")
        host.settle(window, 0.1)
        XCTAssertEqual(renderer.frames.count, drawn, "output that is not shown draws nothing")
        canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 16 + 200 * metrics.cellHeight), animated: false)
        host.settle(window, 0.1)
        XCTAssertGreaterThan(renderer.frames.count, drawn)
        let frame = try XCTUnwrap(renderer.frames.last)
        XCTAssertEqual(lines(frame.snapshot), held)
        XCTAssertNotEqual(frame.top, top)
        XCTAssertEqual(frame.top, 16 + 200 * metrics.cellHeight, accuracy: 1)
        let text = canvas.textView
        XCTAssertEqual((text.textStorage.string as NSString).substring(with: text.selectedRange), "row 495")
        XCTAssertTrue(text.textStorage.string.contains("row 200"), "the ghost covers what is on screen")
    }

    func testClearingTheSelectionDrawsTheLatestState() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        feed(emulator, "first")
        host.settle(window, 0.1)
        canvas.syncGhost()
        canvas.textView.selectedRange = NSRange(location: 0, length: 3)
        feed(emulator, "\r\nsecond")
        host.settle(window, 0.1)
        XCTAssertFalse(shows("second", renderer.frames.last?.snapshot))
        canvas.textView.selectedRange = NSRange(location: 0, length: 0)
        host.settle(window, 0.1)
        XCTAssertTrue(shows("second", renderer.frames.last?.snapshot))
    }

    /// Output that dropped old lines while the picture was held: the view
    /// stays on the same text when it moves on.
    func testReleasingTheHoldStaysOnTheTextWhenLinesWereDropped() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        let (window, canvas) = try await makeCanvas(emulator)
        feedRows(emulator, TerminalEmulator.scrollbackLimit + 20)
        host.settle(window, 0.2)
        canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 16 + 900 * metrics.cellHeight), animated: false)
        host.settle(window, 0.1)
        let line = TerminalTextStyler.text(of: canvas.shown.line(900))
        canvas.touchDown()
        feedRows(emulator, 60, name: "more")
        host.settle(window, 0.1)
        canvas.touchEnded()
        host.settle(window, 0.1)
        XCTAssertEqual(TerminalTextStyler.text(of: canvas.shown.line(840)), line)
        XCTAssertEqual(renderer.frames.last?.top ?? 0, 16 + 840 * metrics.cellHeight, accuracy: 1)
    }

    // MARK: Text fallback

    private func foregroundAlpha(_ canvas: TerminalCanvasHostView, at text: String) throws -> CGFloat {
        let storage = canvas.textView.textStorage
        let range = (storage.string as NSString).range(of: text)
        guard range.location != NSNotFound else { XCTFail("\(text) is not in the text"); return -1 }
        let colour = storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? UIColor
        return try XCTUnwrap(colour).cgColor.alpha
    }

    func testNoRendererFallsBackToVisibleText() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator, makeRenderer: { _ in nil })
        XCTAssertTrue(canvas.usesTextFallback)
        XCTAssertTrue(canvas.gridView.isHidden)
        XCTAssertEqual(canvas.textView.backgroundColor, TerminalPalette.defaultBackground)
        feedRows(emulator, 100)
        host.settle(window, 0.6)
        let text = canvas.textView
        XCTAssertTrue(text.textStorage.string.contains("row 99"))
        XCTAssertEqual(try foregroundAlpha(canvas, at: "row 99"), 1)
        XCTAssertTrue(canvas.isAtBottom)
        XCTAssertTrue(text.frame.intersects(canvas.scrollView.bounds), "the text is where the screen looks")
        XCTAssertFalse(canvas.isTicking, "and nothing runs once it is shown")
        canvas.scrollView.setContentOffset(.zero, animated: false)
        host.settle(window, 0.3)
        XCTAssertTrue(text.textStorage.string.hasPrefix("row 0 "))
    }

    func testDefaultsKeyForcesTextFallback() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        var made = 0
        let (window, canvas) = try await makeCanvas(emulator, forcesTextRenderer: true, makeRenderer: { [renderer] _ in
            made += 1
            return renderer
        })
        feed(emulator, "visible")
        host.settle(window, 0.4)
        XCTAssertTrue(canvas.usesTextFallback)
        XCTAssertEqual(made, 0, "Metal is not set up")
        XCTAssertEqual(renderer.frames.count, 0)
        XCTAssertEqual(try foregroundAlpha(canvas, at: "visible"), 1)

        let defaults = UserDefaults.standard, key = "terminalRenderer", old = defaults.object(forKey: key)
        defer { defaults.set(old, forKey: key) }
        defaults.set("text", forKey: key)
        XCTAssertTrue(TerminalCanvasHostView(emulator: emulator).usesTextFallback)
        defaults.set("metal", forKey: key)
        XCTAssertFalse(TerminalCanvasHostView(emulator: emulator).usesTextFallback)
        defaults.removeObject(forKey: key)
        XCTAssertFalse(TerminalCanvasHostView(emulator: emulator).usesTextFallback)
    }

    func testTextFallbackHoldsStillForATouchAndASelection() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator, forcesTextRenderer: true)
        let text = canvas.textView
        feed(emulator, "first")
        host.settle(window, 0.4)
        canvas.touchDown()
        feed(emulator, "\r\nsecond")
        host.settle(window, 0.4)
        XCTAssertFalse(text.textStorage.string.contains("second"))
        text.selectedRange = NSRange(location: 0, length: 5)
        canvas.touchEnded()
        host.settle(window, 0.4)
        XCTAssertFalse(text.textStorage.string.contains("second"))
        XCTAssertFalse(canvas.isTicking)
        text.selectedRange = NSRange(location: 0, length: 0)
        host.settle(window, 0.4)
        XCTAssertTrue(text.textStorage.string.contains("second"))
    }

    func testTextFallbackStaysStillInTheBackground() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator, forcesTextRenderer: true)
        app.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        let syncs = canvas.ghostSyncCount
        feed(emulator, "hidden")
        app.post(name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        _ = canvas.textView.accessibilityValue
        host.settle(window, 0.3)
        XCTAssertEqual(canvas.ghostSyncCount, syncs)
        XCTAssertFalse(canvas.isTicking)
        app.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        host.settle(window, 0.4)
        XCTAssertTrue(canvas.textView.textStorage.string.contains("hidden"))
    }

    // MARK: Assistive technology

    func testAccessibilityQuerySyncsTheGhost() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try await makeCanvas(emulator)
        let text = canvas.textView
        let queries: [(String, () -> Void)] = [
            ("value", { _ = text.accessibilityValue }),
            ("count", { _ = text.accessibilityElementCount() }),
            ("elements", { _ = text.accessibilityElements }),
        ]
        for (name, query) in queries {
            feed(emulator, "\r\n\(name)")
            host.settle(window, 0.2)
            XCTAssertFalse(text.textStorage.string.contains(name), "idle until asked")
            query()
            XCTAssertEqual(text.textStorage.string, lines(canvas.shown).joined(separator: "\n"))
            XCTAssertTrue(text.textStorage.string.contains(name))
        }
        feed(emulator, "\r\nlast")
        host.settle(window, 0.2)
        XCTAssertEqual(text.accessibilityValue, lines(canvas.shown).joined(separator: "\n"))
        XCTAssertTrue(text.accessibilityValue?.contains("last") == true)

        let syncs = canvas.ghostSyncCount
        for (_, query) in queries { query() }
        XCTAssertEqual(canvas.ghostSyncCount, syncs, "nothing changed, nothing to do")

        // While the picture is held, a query reads what is on screen.
        canvas.touchDown()
        feed(emulator, "\r\nlater")
        host.settle(window, 0.1)
        XCTAssertTrue(text.accessibilityValue?.contains("last") == true)
        XCTAssertFalse(text.textStorage.string.contains("later"))
        text.selectedRange = NSRange(location: 0, length: 2)
        canvas.touchEnded()
        host.settle(window, 0.1)
        _ = text.accessibilityValue
        XCTAssertFalse(text.textStorage.string.contains("later"))
        XCTAssertEqual(text.selectedRange, NSRange(location: 0, length: 2))
    }

    @MainActor private final class Assistive { var isRunning = true }

    func testAssistiveModeKeepsTheGhostCurrent() async throws {
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let assistive = Assistive()
        let (window, canvas) = try await makeCanvas(emulator, isAssisted: { assistive.isRunning })
        let text = canvas.textView.textStorage
        for i in 0..<20 {
            feedRows(emulator, 10, name: "burst \(i) row")
            host.settle(window, 0.02)
        }
        host.settle(window, 0.6)
        XCTAssertTrue(text.string.contains("burst 19 row 9"))
        XCTAssertEqual(try foregroundAlpha(canvas, at: "burst 19 row 9"), 0, "the grid is what is seen")
        XCTAssertFalse(canvas.isTicking, "the owed sync happened and frames stop")

        // Turned off, the ghost is idle again; turned on, it catches up without any output.
        assistive.isRunning = false
        feed(emulator, "unread")
        host.settle(window, 0.4)
        XCTAssertFalse(text.string.contains("unread"))
        for name in [UIAccessibility.voiceOverStatusDidChangeNotification,
                     UIAccessibility.switchControlStatusDidChangeNotification] {
            assistive.isRunning = false
            feed(emulator, "\r\nunread")
            host.settle(window, 0.4)
            let old = text.string
            assistive.isRunning = true
            app.post(name: name, object: nil)
            host.settle(window, 0.4)
            XCTAssertNotEqual(text.string, old)
            XCTAssertEqual(text.string, lines(canvas.shown).suffix(canvas.textView.textStorage.string
                .components(separatedBy: "\n").count).joined(separator: "\n"))
        }
    }

    func testSyncsAreSpacedByTheirCost() {
        XCTAssertEqual(TerminalCanvasHostView.ghostSyncInterval(lastCost: 0), 1.0 / 60)
        XCTAssertEqual(TerminalCanvasHostView.ghostSyncInterval(lastCost: 0.02), 0.06, accuracy: 0.0001)
        XCTAssertEqual(TerminalCanvasHostView.ghostSyncInterval(lastCost: 2), 0.25)
    }
}
