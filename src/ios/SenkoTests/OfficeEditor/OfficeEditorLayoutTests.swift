import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// A view with the editor's format sheet wiring (`formatSheet`), for the real-sheet queue test.
private struct SheetProbe: View {
    @Observable final class State { var shown = false }
    let state: State
    let queue: OfficeFormatQueue

    var body: some View {
        Color.white.formatSheet(isPresented: Binding(get: { state.shown }, set: { state.shown = $0 }), queue: queue) {
            Text("Format")
        }
    }
}

/// Phase 5 Task 2 (plan rulings 7–9): the WordCraft page's own keyboard inset, the keyboard height the
/// layout uses, and the format sheet's action queue.
@MainActor
final class OfficeEditorLayoutTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var window: UIWindow?

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    // MARK: Helpers

    /// 60 lines of text in the editor, its page in a window `size` big.
    private func openLines(size: CGSize = CGSize(width: 402, height: 874)) async throws -> (OfficeEditorModel, DocsCanvasView) {
        let markdown = (1...60).map { "Line \($0)" }.joined(separator: "\n\n")
        let model = try await WordCraftTestEditor.open(markdown, store: store)
        let (window, canvas) = WordCraftTestEditor.showCanvas(model, size: size)
        self.window = window
        await model.wordcraft?.idle()
        settle(canvas)
        return (model, canvas)
    }

    private func settle(_ view: UIView) {
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            view.setNeedsLayout()
            view.layoutIfNeeded()
        }
    }

    private func tick() {
        for _ in 0..<2 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func postKeyboard(_ frame: CGRect, hide: Bool = false) {
        NotificationCenter.default.post(name: hide ? UIResponder.keyboardWillHideNotification
                                            : UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [
            UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame),
            UIResponder.keyboardAnimationDurationUserInfoKey: 0.0,
        ])
        tick()
    }

    /// Scrolls as far as the insets allow and returns where the last page ends, in window coordinates.
    private func lastPageBottom(_ view: DocsCanvasView) -> CGFloat {
        settle(view)
        let bottom = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        view.setContentOffset(CGPoint(x: 0, y: max(0, bottom)), animated: false)
        settle(view)
        return view.convert(CGPoint(x: 0, y: view.contentSize.height), to: view.window).y
    }

    // MARK: The keyboard

    func testTheCanvasInsetFollowsTheKeyboard() async throws {
        let (_, view) = try await openLines()
        let window = try XCTUnwrap(view.window)
        let keyboard = OfficeKeyboard()
        keyboard.start(window: { window }, accessoryHeight: { 60 })

        postKeyboard(CGRect(x: 0, y: 538, width: 402, height: 336))
        // Edge to edge the canvas's insets are all its own: the keyboard's cover, or the home indicator when more.
        XCTAssertEqual(view.adjustedContentInset, view.contentInset)
        let expected = max(336, view.safeAreaInsets.bottom)
        XCTAssertEqual(view.contentInset.bottom, expected, accuracy: 0.5)
        XCTAssertEqual(view.verticalScrollIndicatorInsets.bottom, expected, accuracy: 0.5)
        XCTAssertEqual(keyboard.height, 336 - 60, accuracy: 0.5, "the keyboard alone, without the accessory")
        XCTAssertLessThanOrEqual(lastPageBottom(view), 538.5, "the end of the document shows above the keyboard")

        postKeyboard(CGRect(x: 0, y: 874, width: 402, height: 336), hide: true)
        XCTAssertEqual(view.contentInset.bottom, view.safeAreaInsets.bottom, accuracy: 0.5)
        XCTAssertEqual(view.verticalScrollIndicatorInsets.bottom, view.safeAreaInsets.bottom, accuracy: 0.5)
        XCTAssertEqual(keyboard.height, 0)
    }

    /// Review I1: a rotation or resize with the keyboard up measures the last keyboard frame again
    /// against the canvas's new frame, whichever reaches the canvas first.
    func testTheCanvasInsetFollowsAResizeWithTheKeyboardUp() async throws {
        let (_, view) = try await openLines()
        let window = try XCTUnwrap(view.window)
        postKeyboard(CGRect(x: 0, y: 538, width: 402, height: 336))
        XCTAssertEqual(view.contentInset.bottom, max(336, view.safeAreaInsets.bottom), accuracy: 0.5)

        for size in [CGSize(width: 874, height: 402), CGSize(width: 402, height: 874)] {
            window.frame = CGRect(origin: .zero, size: size)
            view.frame = window.bounds
            settle(view)
            // The keyboard frame is still the portrait one at y 538: it covers what lies below it.
            let covered = max(0, size.height - 538)
            XCTAssertEqual(view.contentInset.bottom, max(covered, view.safeAreaInsets.bottom), accuracy: 0.5, "\(size)")
            XCTAssertEqual(view.verticalScrollIndicatorInsets.bottom, view.contentInset.bottom, "\(size)")
            XCTAssertLessThanOrEqual(lastPageBottom(view), min(size.height, 538) + 0.5, "\(size)")
        }
    }

    /// Task 2 re-review Minor 3: the other order. The window turns first, and only then
    /// does the keyboard say where it went.
    func testTheCanvasInsetFollowsAKeyboardNotificationThatComesAfterTheResize() async throws {
        let (_, view) = try await openLines()
        let window = try XCTUnwrap(view.window)
        postKeyboard(CGRect(x: 0, y: 538, width: 402, height: 336))

        for (size, keyboard) in [(CGSize(width: 874, height: 402), CGRect(x: 0, y: 193, width: 874, height: 209)),
                                 (CGSize(width: 402, height: 874), CGRect(x: 0, y: 538, width: 402, height: 336))] {
            window.frame = CGRect(origin: .zero, size: size)
            view.frame = window.bounds
            settle(view)
            postKeyboard(keyboard)
            settle(view)
            XCTAssertEqual(view.contentInset.bottom, max(keyboard.height, view.safeAreaInsets.bottom), accuracy: 0.5, "\(size)")
            XCTAssertEqual(view.verticalScrollIndicatorInsets.bottom, view.contentInset.bottom, "\(size)")
            XCTAssertLessThanOrEqual(lastPageBottom(view), keyboard.minY + 0.5, "\(size)")
        }
    }

    /// Review M1: a floating or split keyboard (its bottom short of the window's) covers nothing.
    func testAFloatingKeyboardLeavesThePageAlone() async throws {
        let (_, view) = try await openLines()
        let window = try XCTUnwrap(view.window)
        let keyboard = OfficeKeyboard()
        keyboard.start(window: { window }, accessoryHeight: { 0 })
        postKeyboard(CGRect(x: 40, y: 400, width: 320, height: 250))
        XCTAssertEqual(view.contentInset.bottom, view.safeAreaInsets.bottom, accuracy: 0.5, "only the home indicator")
        XCTAssertEqual(keyboard.height, 0)
        postKeyboard(CGRect(x: 0, y: 538, width: 402, height: 336))
        XCTAssertEqual(view.contentInset.bottom, max(336, view.safeAreaInsets.bottom), accuracy: 0.5)
        XCTAssertEqual(keyboard.height, 336, accuracy: 0.5)
    }

    /// Task 2 re-review Minor 2: the keyboard height the layout uses is what it covers of the canvas,
    /// as the canvas's own inset measures it, not of the whole window (they differ once something
    /// sits above the canvas and the keyboard reaches past its top).
    func testTheKeyboardIsMeasuredAgainstTheCanvasLikeItsInset() async throws {
        let (_, view) = try await openLines()
        let window = try XCTUnwrap(view.window)
        view.frame = CGRect(x: 0, y: 400, width: 402, height: 474)
        settle(view)
        let keyboard = OfficeKeyboard()
        keyboard.start(window: { window }, area: { [weak view] in view.map { $0.convert($0.bounds, to: window) } },
                       accessoryHeight: { 0 })
        let frame = CGRect(x: 0, y: 300, width: 402, height: 574)
        postKeyboard(frame)
        let canvas = OfficeKeyboard.covered(by: frame, in: window, of: view.convert(view.bounds, to: window))
        XCTAssertEqual(canvas, 474, accuracy: 0.5)
        XCTAssertEqual(keyboard.height, Double(canvas), accuracy: 0.5)
    }

    // MARK: The format queue (Review Focus 1, review M2 and M4)

    /// An action asked for while the sheet is up, or still leaving after a rotation made Format the
    /// panel, waits for the sheet's onDismiss and runs once; with no sheet on screen it runs at once.
    func testAQueuedActionRunsOnceAcrossASheetToPanelRotation() {
        let queue = OfficeFormatQueue()
        var formatOpen = true
        var runs: [String] = []
        let leave = { formatOpen = false }
        queue.sheetAppeared()
        // Portrait, sheet up: queued.
        queue.run(formatOpen: formatOpen, asPanel: false, leave: leave, sheetWanted: { false }) { runs.append("share") }
        XCTAssertEqual(runs, [])
        XCTAssertFalse(formatOpen)
        // Rotated: Format is the panel now, but the old sheet is still animating out.
        formatOpen = true
        queue.run(formatOpen: formatOpen, asPanel: true, leave: leave, sheetWanted: { false }) { runs.append("rename") }
        XCTAssertEqual(runs, [], "nothing presents over the leaving sheet")
        queue.sheetDismissed()
        XCTAssertEqual(runs, ["share", "rename"])
        queue.sheetDismissed()
        XCTAssertEqual(runs, ["share", "rename"], "each runs exactly once")
        // The panel alone: it closes and the action runs now.
        formatOpen = true
        queue.run(formatOpen: formatOpen, asPanel: true, leave: leave, sheetWanted: { false }) { runs.append("find") }
        XCTAssertEqual(runs, ["share", "rename", "find"])
        XCTAssertFalse(formatOpen)
        // Nothing open: at once.
        queue.run(formatOpen: false, asPanel: false, leave: leave, sheetWanted: { false }) { runs.append("info") }
        XCTAssertEqual(runs, ["share", "rename", "find", "info"])
    }

    /// Task 2 re-review Minor 1: SwiftUI need not call onDismiss for a sheet that never appeared, or
    /// may miss it after onAppear. Once the sheet has had time to go, whatever waits runs, once,
    /// and the queue isn't left thinking a sheet is up.
    func testAQueuedActionIsNeverLostOrStuckWithoutOnDismiss() {
        let queue = OfficeFormatQueue(grace: 0.05)
        var wanted = true
        var runs: [String] = []
        let leave = { wanted = false }
        // Format was opened, and an action came before its sheet appeared: no onDismiss follows.
        queue.run(formatOpen: true, asPanel: false, leave: leave, sheetWanted: { wanted }) { runs.append("share") }
        XCTAssertEqual(runs, [])
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(runs, ["share"])
        queue.sheetDismissed()
        XCTAssertEqual(runs, ["share"], "a late onDismiss runs nothing again")

        // The sheet appeared, but its onDismiss never came.
        wanted = true
        queue.sheetAppeared()
        queue.run(formatOpen: true, asPanel: false, leave: leave, sheetWanted: { wanted }) { runs.append("find") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(runs, ["share", "find"])
        XCTAssertFalse(queue.sheetOnScreen, "not stuck")
        queue.run(formatOpen: false, asPanel: false, leave: leave, sheetWanted: { wanted }) { runs.append("info") }
        XCTAssertEqual(runs, ["share", "find", "info"], "the next action runs at once")

        // Format opened again before the grace ran out: its sheet's own onDismiss runs what waits.
        wanted = true
        queue.sheetAppeared()
        queue.run(formatOpen: true, asPanel: false, leave: leave, sheetWanted: { wanted }) { runs.append("rename") }
        wanted = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(runs, ["share", "find", "info"], "the sheet is up again")
        queue.sheetDismissed()
        XCTAssertEqual(runs, ["share", "find", "info", "rename"])
    }

    /// Task 4 review Minor 4: the fallback runs what waits only once the sheet is really gone; a sheet
    /// still on screen after the grace (a slow dismissal) keeps it waiting, never presented over.
    func testTheFallbackWaitsForASheetStillOnScreen() {
        let queue = OfficeFormatQueue(grace: 0.05)
        var shown = true
        queue.sheetStillShown = { shown }
        var runs: [String] = []
        queue.sheetAppeared()
        queue.run(formatOpen: true, asPanel: false, leave: {}, sheetWanted: { false }) { runs.append("share") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(runs, [], "the sheet is still on screen")
        shown = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(runs, ["share"])
        queue.sheetDismissed()
        XCTAssertEqual(runs, ["share"], "once")
    }

    /// The same with a real SwiftUI sheet: an action that closes Format in the same update that
    /// opened it (the sheet never appears), and one that waits for a sheet that did appear.
    func testARealSheetRunsEachQueuedActionOnce() throws {
        let queue = OfficeFormatQueue(grace: 0.3)
        let state = SheetProbe.State()
        let controller = UIHostingController(rootView: SheetProbe(state: state, queue: queue))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        func wait(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        wait(0.3)
        var runs = 0
        state.shown = true
        queue.run(formatOpen: true, asPanel: false, leave: { state.shown = false }, sheetWanted: { state.shown }) { runs += 1 }
        wait(2) { runs > 0 && controller.presentedViewController == nil }
        XCTAssertEqual(runs, 1, "the action ran though the sheet never appeared")
        XCTAssertFalse(queue.sheetOnScreen)

        state.shown = true
        wait(3) { queue.sheetOnScreen }
        XCTAssertTrue(queue.sheetOnScreen, "the sheet appeared")
        queue.run(formatOpen: true, asPanel: false, leave: { state.shown = false }, sheetWanted: { state.shown }) { runs += 1 }
        XCTAssertEqual(runs, 1, "it waits for the sheet to go")
        wait(3) { !queue.sheetOnScreen }
        wait(0.6)
        XCTAssertEqual(runs, 2, "once, from onDismiss or the fallback")
        XCTAssertNil(controller.presentedViewController)
    }

}
