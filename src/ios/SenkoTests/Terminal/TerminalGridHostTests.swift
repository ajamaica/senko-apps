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

    func draw(_ frame: TerminalGridFrame, in layer: CAMetalLayer) -> Bool {
        frames.append(frame)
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
                            height: CGFloat = 300) async throws -> (UIWindow, TerminalCanvasHostView) {
        try await host.waitForScene()
        addTeardownBlock { @MainActor [host] in host.tearDown() }
        let window = host.host(Color.clear, width: 390, height: 600)
        let canvas = TerminalCanvasHostView(emulator: emulator, notifications: app, isInBackground: isInBackground,
                                            makeRenderer: { [renderer] _ in renderer })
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

    // MARK: The ghost text view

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
}
