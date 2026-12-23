import SwiftUI
import UIKit
import XCTest
@testable import Senko

final class SessionNavigationTests: XCTestCase {
    /// A layout flip in the background (the Duo's switcher snapshots) waits for the return.
    func testLayoutChangesApplyOnlyWhileActive() {
        XCTAssertTrue(LayoutChangeGate.applies(in: .active, covered: false))
        XCTAssertFalse(LayoutChangeGate.applies(in: .inactive, covered: false))
        XCTAssertFalse(LayoutChangeGate.applies(in: .background, covered: false))
        XCTAssertFalse(LayoutChangeGate.applies(in: .active, covered: true))
    }

    /// Unfolding the Duo rebuilds Home and the chat, which closed any screen they had opened: the layout waits while
    /// one is open, also when a controller inside the window's root opened it.
    @MainActor
    func testWindowIsCoveredWhileSomethingIsPresented() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let window = host.host(Color.clear, width: 390, height: 600)
        let root = try XCTUnwrap(window.rootViewController)
        XCTAssertFalse(LayoutChangeGate.isCovered(nil))
        XCTAssertFalse(LayoutChangeGate.isCovered(window))
        let child = UIViewController()
        child.definesPresentationContext = true
        root.addChild(child)
        root.view.addSubview(child.view)
        child.didMove(toParent: root)
        for (presenter, style) in [(root, UIModalPresentationStyle.fullScreen), (child, .overCurrentContext)] {
            let screen = UIViewController()
            screen.modalPresentationStyle = style
            presenter.present(screen, animated: false)
            host.settle(window, 0.1)
            XCTAssertTrue(LayoutChangeGate.isCovered(window))
            screen.dismiss(animated: false)
            host.settle(window, 0.1)
            XCTAssertFalse(LayoutChangeGate.isCovered(window))
        }
    }

    /// The attachment menu closes before the camera it opens: the short gap between them doesn't count.
    @MainActor
    func testWaitsThroughTheGapBetweenTwoScreens() async {
        var checks = [true, false, true, true, false, false]
        let done = await LayoutChangeGate.uncovered(every: .milliseconds(1)) { checks.removeFirst() }
        XCTAssertTrue(done)
        XCTAssertTrue(checks.isEmpty)
    }

    @MainActor
    func testCancelledWaitAppliesNothing() async {
        let wait = Task { @MainActor in await LayoutChangeGate.uncovered(every: .milliseconds(5)) { true } }
        wait.cancel()
        let done = await wait.value
        XCTAssertFalse(done)
    }

    @MainActor
    private final class PhoneWindow: UIWindow {
        override var traitCollection: UITraitCollection { UITraitCollection(userInterfaceIdiom: .phone) }
    }

    @MainActor
    func testDeferredReturnUsesFoldedWindowInsteadOfCapturedInnerSize() {
        let window = PhoneWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        let resume = { LayoutChangeGate.splitOnReturn(window: window, chatOnly: false) }
        XCTAssertTrue(resume())
        // The return callback was queued on the inner display; geometry has
        // already switched to the outer display when that callback executes.
        window.bounds.size = CGSize(width: 466, height: 678)
        XCTAssertFalse(resume())
    }

    @MainActor
    func testDeferredReturnUsesUnfoldedWindowInEitherOrientation() {
        let window = PhoneWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        let resume = { LayoutChangeGate.splitOnReturn(window: window, chatOnly: false) }
        XCTAssertFalse(resume())
        for size in [CGSize(width: 669, height: 951), CGSize(width: 951, height: 669)] {
            window.bounds.size = size
            XCTAssertTrue(resume())
        }
    }

    @MainActor
    func testDetachedChatKeepsItsRoutingWhenFolded() {
        let window = PhoneWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        XCTAssertTrue(LayoutChangeGate.splitOnReturn(window: window, chatOnly: true))
    }

    /// The split view's own collapse during a background layout pass is undone on the return; the user's choice is
    /// what was showing when the app left.
    func testSplitColumnsHeldAcrossBackground() {
        // Sidebar shown, collapsed by the system while away: shown again.
        XCTAssertEqual(SplitColumnsHold.restore(held: .all, heldWide: true, current: .detailOnly, wide: true), .all)
        // Sidebar hidden by the user before leaving: stays hidden.
        XCTAssertNil(SplitColumnsHold.restore(held: .detailOnly, heldWide: true, current: .detailOnly, wide: true))
        // Nothing changed.
        XCTAssertNil(SplitColumnsHold.restore(held: .all, heldWide: true, current: .all, wide: true))
        // Folded meanwhile, or left from the stack layout: the layout change owns the columns.
        XCTAssertNil(SplitColumnsHold.restore(held: .all, heldWide: true, current: .detailOnly, wide: false))
        XCTAssertNil(SplitColumnsHold.restore(held: .detailOnly, heldWide: false, current: .all, wide: true))
        XCTAssertNil(SplitColumnsHold.restore(held: nil, heldWide: true, current: .detailOnly, wide: true))
    }

    func testDraftIds() {
        let id = DraftSessionID.make()
        XCTAssertTrue(id.hasPrefix("__new__"))
        XCTAssertTrue(DraftSessionID.isDraft(id))
        XCTAssertFalse(DraftSessionID.isDraft("real"))
        XCTAssertFalse(DraftSessionID.isDraft(nil))
        XCTAssertEqual(DraftSessionID.groupId(in: "__new__X__grp__g1"), "g1")
        XCTAssertNil(DraftSessionID.groupId(in: "__new__X__grp__"))
        XCTAssertNil(DraftSessionID.groupId(in: "__new__X"))
    }

    func testSelectionChanges() {
        typealias S = SessionSwitch.Selection
        // Real chat to real chat: suspend and refresh the one left, clear draft tracking.
        XCTAssertEqual(SessionSwitch.selected("b", previous: "a", draftRealId: nil, draftId: nil),
                       S(suspend: "a", redirectTo: nil, clearDraftTracking: true, refreshOutgoingPreview: true))
        // Leaving a draft: suspended, nothing to refresh.
        XCTAssertEqual(SessionSwitch.selected("b", previous: "__new__1", draftRealId: nil, draftId: nil),
                       S(suspend: "__new__1", clearDraftTracking: true, refreshOutgoingPreview: false))
        // Into a draft: tracking kept.
        XCTAssertEqual(SessionSwitch.selected("__new__2", previous: "a", draftRealId: nil, draftId: nil),
                       S(suspend: "a", clearDraftTracking: false, refreshOutgoingPreview: true))
        // Same id again, or first selection: nothing to suspend.
        XCTAssertEqual(SessionSwitch.selected("a", previous: "a", draftRealId: nil, draftId: nil),
                       S(suspend: nil, clearDraftTracking: true, refreshOutgoingPreview: false))
        XCTAssertEqual(SessionSwitch.selected("a", previous: nil, draftRealId: nil, draftId: nil),
                       S(suspend: nil, clearDraftTracking: true, refreshOutgoingPreview: false))
        // Back to the list.
        XCTAssertEqual(SessionSwitch.selected(nil, previous: "a", draftRealId: nil, draftId: nil),
                       S(suspend: "a", clearDraftTracking: true, refreshOutgoingPreview: true))
        // The draft's real row picked: back to the draft id, nothing else.
        XCTAssertEqual(SessionSwitch.selected("real", previous: "__new__1", draftRealId: "real", draftId: "__new__1"),
                       S(suspend: "__new__1", redirectTo: "__new__1"))
        // A real id without a draft id doesn't redirect.
        XCTAssertEqual(SessionSwitch.selected("real", previous: "a", draftRealId: "real", draftId: nil),
                       S(suspend: "a", clearDraftTracking: true, refreshOutgoingPreview: true))
    }

    func testStackLeaving() {
        XCTAssertEqual(SessionSwitch.leftOnStack(previous: "a", now: "b"), "a")
        XCTAssertEqual(SessionSwitch.leftOnStack(previous: "a", now: nil), "a")
        XCTAssertNil(SessionSwitch.leftOnStack(previous: "a", now: "a"))
        XCTAssertNil(SessionSwitch.leftOnStack(previous: nil, now: "b"))
    }

    func testBackgroundNavigation() {
        typealias B = BackgroundNavigation
        XCTAssertEqual(B.commit(animated: true, state: .background, reduceMotion: false), .holdUntilActive)
        XCTAssertEqual(B.commit(animated: true, state: .active, reduceMotion: false), .now(animated: true))
        XCTAssertEqual(B.commit(animated: true, state: .inactive, reduceMotion: false), .now(animated: false))
        XCTAssertEqual(B.commit(animated: true, state: .active, reduceMotion: true), .now(animated: false))
        XCTAssertEqual(B.commit(animated: false, state: .active, reduceMotion: false), .now(animated: false))
        let held = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(B.flush(heldAt: held, state: .background, now: held.addingTimeInterval(500)), .keep)
        XCTAssertEqual(B.flush(heldAt: held, state: .inactive, now: held.addingTimeInterval(90)), .apply(age: 90))
        XCTAssertEqual(B.flush(heldAt: held, state: .active, now: held.addingTimeInterval(90.5)), .drop(age: 90.5))
    }
}
