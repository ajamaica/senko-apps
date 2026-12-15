import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Rules C of `docs/cleanroom/ios/chat-markdown-wrapper.md`: the coordinator's starting state, what it does
/// with the app's state, and its answers as the text view's delegate.
@MainActor
final class ChatMarkdownWrapperCoordinatorContractTests: XCTestCase {
    private var rigs: [WrapperRig] = []
    private var listRigs: [TextViewListRig] = []

    override func tearDown() {
        StandInAppState.force(nil)
        PresentationCatcher.stop()
        rigs.forEach { $0.close() }
        listRigs.forEach { $0.close() }
        rigs = []
        listRigs = []
        super.tearDown()
    }

    private func rig(_ markdown: String, configure: (WrapperInputs) -> Void = { _ in }) -> WrapperRig {
        let rig = WrapperRig(markdown, configure: configure)
        rigs.append(rig)
        return rig
    }

    private func becomeActive() {
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    private func resignActive() {
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
    }

    // MARK: C1–C2 the object

    func testC1_ANewCoordinatorStartsEmptyAtTheSharedMessageFontSize() {
        let coordinator = SelectableMarkdownView.Coordinator()
        let size = FontSettings.shared.scaledMessage(16.5)
        XCTAssertEqual(coordinator.lastFontSize, size)
        XCTAssertEqual(coordinator.renderer.theme.baseFontSize, size)
        XCTAssertEqual(coordinator.cachedSizes, [:])
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, 0)
        XCTAssertNil(coordinator.openURL)
        XCTAssertNil(coordinator.inactiveEnteredAt)
        XCTAssertNil(coordinator.renderer.messageId)
        XCTAssertTrue((coordinator as AnyObject) is UITextViewDelegate)
        XCTAssertFalse(SelectableMarkdownView.Coordinator().renderer === coordinator.renderer, "a renderer of its own")
    }

    func testC2_NothingKeepsACoordinatorAliveAndItStopsListeningWhenItGoes() {
        weak var gone: SelectableMarkdownView.Coordinator?
        autoreleasepool {
            let coordinator = SelectableMarkdownView.Coordinator()
            gone = coordinator
            resignActive()
            XCTAssertNotNil(coordinator.inactiveEnteredAt)
        }
        XCTAssertNil(gone, "the notification centre does not hold it")
        resignActive()
        becomeActive()
    }

    // MARK: C3–C8 the app's state

    func testC3_LeavingAndEnteringTheActiveStateSetsAndClearsTheTime() throws {
        let coordinator = SelectableMarkdownView.Coordinator()
        let before = Date()
        resignActive()
        let entered = try XCTUnwrap(coordinator.inactiveEnteredAt)
        XCTAssertGreaterThanOrEqual(entered.timeIntervalSince(before), 0)
        XCTAssertLessThan(entered.timeIntervalSince(before), 2)
        becomeActive()
        XCTAssertNil(coordinator.inactiveEnteredAt)
    }

    func testC4_InTheBackgroundARenderIsPutOffAndRunsWhenTheAppIsActiveAgain() {
        let rig = rig("First")
        let view = rig.textView
        rig.watchEdits()
        StandInAppState.force(.background)
        rig.set { $0.markdown = "First and second" }
        XCTAssertEqual(rig.shownText, "First")
        XCTAssertEqual(view.rawMarkdown, "First")
        XCTAssertEqual(rig.edits.edits, [])

        // Still in the background: the notification alone does not run it.
        becomeActive()
        rig.settle()
        XCTAssertEqual(rig.shownText, "First")

        StandInAppState.force(nil)
        becomeActive()
        XCTAssertEqual(rig.shownText, "First and second", "rendered inside the notification, without waiting for SwiftUI")
        XCTAssertEqual(view.rawMarkdown, "First and second")

        // Run once: another notification renders nothing more.
        rig.edits.reset()
        becomeActive()
        rig.settle()
        XCTAssertEqual(rig.edits.characterEdits, [])
    }

    func testC5_OfSeveralRendersPutOffOnlyTheLastOneRuns() {
        let rig = rig("First")
        rig.watchEdits()
        StandInAppState.force(.background)
        rig.set { $0.markdown = "Second" }
        rig.set { $0.markdown = "Third" }
        StandInAppState.force(nil)
        becomeActive()
        XCTAssertEqual(rig.shownText, "Third")
        XCTAssertEqual(rig.edits.characterEdits.count, 1)
    }

    func testC6_WhileInactiveARenderIsPutOffOnlyAfterThirtySeconds() {
        let rig = rig("First")
        // No "will resign" was seen by this coordinator: counted as inactive for no time at all.
        StandInAppState.force(.inactive)
        rig.set { $0.markdown = "Second" }
        XCTAssertEqual(rig.shownText, "Second")

        resignActive()
        rig.set { $0.markdown = "Third" }
        XCTAssertEqual(rig.shownText, "Third", "inactive for a moment")

        rig.coordinator.inactiveEnteredAt = Date().addingTimeInterval(-29)
        rig.set { $0.markdown = "Fourth" }
        XCTAssertEqual(rig.shownText, "Fourth", "inactive for 29 seconds")

        rig.coordinator.inactiveEnteredAt = Date().addingTimeInterval(-31)
        rig.set { $0.markdown = "Fifth" }
        XCTAssertEqual(rig.shownText, "Fourth", "inactive for 31 seconds: put off")

        // "Did become active" while the state still reads inactive clears the time but runs nothing.
        becomeActive()
        rig.settle()
        XCTAssertNil(rig.coordinator.inactiveEnteredAt)
        XCTAssertEqual(rig.shownText, "Fourth")

        // With the time cleared, the next update while inactive renders.
        rig.updateAgain()
        XCTAssertEqual(rig.shownText, "Fifth")
    }

    func testC7_ARenderPutOffIsNotForgottenWhenALaterUpdateRendersNewerText() {
        // Kept bug: the stored render is only dropped when it runs.
        let rig = rig("First")
        StandInAppState.force(.background)
        rig.set { $0.markdown = "Older" }
        StandInAppState.force(.inactive)
        rig.set { $0.markdown = "Newer" }
        XCTAssertEqual(rig.shownText, "Newer")

        StandInAppState.force(nil)
        becomeActive()
        XCTAssertEqual(rig.shownText, "Older", "the stored render ran with the inputs it was stored with")
        XCTAssertEqual(rig.textView.rawMarkdown, "Older")
        XCTAssertEqual(rig.inputs.markdown, "Newer")

        // SwiftUI's next update puts the current text back.
        rig.updateAgain()
        XCTAssertEqual(rig.shownText, "Newer")
    }

    func testC8_APutOffRenderRunsEvenWhenTheSameCachedBlocksWereLastRendered() {
        let blocks = MarkdownContent("Fixed blocks")
        let rig = rig("Fixed blocks") { $0.cachedContent = blocks }
        StandInAppState.force(.background)
        rig.set { $0.markdown = "Fixed blocks again" }
        XCTAssertEqual(rig.textView.rawMarkdown, "Fixed blocks")
        StandInAppState.force(nil)
        becomeActive()
        XCTAssertEqual(rig.textView.rawMarkdown, "Fixed blocks again",
                       "rendered; without the put-off this update would have been skipped (rule U6)")
    }

    func testC8_APutOffRenderDoesNothingOnceItsTextViewIsGone() {
        let rig = rig("First")
        StandInAppState.force(.background)
        rig.set { $0.markdown = "Second" }
        rig.set { $0.mounted = false }
        rig.settle(0.3)
        StandInAppState.force(nil)
        becomeActive()
        rig.settle()
        XCTAssertNil(rig.textViewIfAny)
    }

    // MARK: C9, C12 delegate

    func testC9_TheTextViewsDelegateIsTheCoordinatorAndSelectionChangesReachTheTextView() throws {
        let rig = rig("Some words to select")
        XCTAssertTrue(rig.textView.delegate === rig.coordinator)

        // In a list, a selection change is passed on to the text view, which tells the list.
        let hosted = TextViewListRig("Some words to select", layout: CountingListLayout())
        listRigs.append(hosted)
        let coordinator = SelectableMarkdownView.Coordinator()
        hosted.text.delegate = coordinator
        XCTAssertFalse(hosted.list.hasActiveTextSelection)
        hosted.text.selectedRange = NSRange(location: 0, length: 4)
        coordinator.textViewDidChangeSelection(hosted.text)
        XCTAssertTrue(hosted.list.hasActiveTextSelection)
        hosted.text.selectedRange = NSRange(location: 0, length: 0)
        coordinator.textViewDidChangeSelection(hosted.text)
        XCTAssertFalse(hosted.list.hasActiveTextSelection)

        // Any other text view: nothing happens.
        coordinator.textViewDidChangeSelection(UITextView())
    }

    func testC12_ALinkIsOpenedThroughTheEnvironmentsActionAndTheTextViewNeverOpensItItself() throws {
        let rig = rig("A [link](https://example.com/a) here")
        let coordinator = rig.coordinator
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))
        let range = NSRange(location: 2, length: 4)
        XCTAssertFalse(coordinator.textView(rig.textView, shouldInteractWith: url, in: range, interaction: .invokeDefaultAction))
        XCTAssertEqual(rig.inputs.opened, ["first https://example.com/a"])
        XCTAssertFalse(coordinator.textView(rig.textView, shouldInteractWith: url, in: range, interaction: .preview))
        XCTAssertEqual(rig.inputs.opened, ["first https://example.com/a", "first https://example.com/a"])

        // The action is read when the link is used: the one of the latest update.
        rig.set { $0.linkTag = "second" }
        XCTAssertFalse(coordinator.textView(rig.textView, shouldInteractWith: url, in: range, interaction: .invokeDefaultAction))
        XCTAssertEqual(rig.inputs.opened.last, "second https://example.com/a")
    }

    func testC12_AskingForALinksActionsPresentsASheetFromTheTopControllerOfTheFirstWindow() throws {
        let rig = rig("A [link](https://example.com/a) here")
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))
        let range = NSRange(location: 2, length: 4)
        PresentationCatcher.start()
        XCTAssertFalse(rig.coordinator.textView(rig.textView, shouldInteractWith: url, in: range, interaction: .presentActions))
        XCTAssertEqual(rig.inputs.opened, [], "the link is not opened")
        XCTAssertEqual(PresentationCatcher.caught.count, 1)
        let caught = try XCTUnwrap(PresentationCatcher.caught.first)
        XCTAssertTrue(caught.animated)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var top = try XCTUnwrap(scene.windows.first?.rootViewController)
        while let next = top.presentedViewController { top = next }
        XCTAssertTrue(caught.presenter === top)

        let sheet = try XCTUnwrap(caught.presented as? UIAlertController)
        XCTAssertEqual(sheet.title, "https://example.com/a")
        XCTAssertNil(sheet.message)
        XCTAssertEqual(sheet.preferredStyle, .actionSheet)
        XCTAssertEqual(sheet.actions.map(\.title), [AppLocalized("Copy Link"), AppLocalized("Open in Safari"), AppLocalized("Cancel")])
        XCTAssertEqual(sheet.actions.map(\.style), [.default, .default, .cancel])
        let popover = try XCTUnwrap(sheet.popoverPresentationController)
        XCTAssertTrue(popover.sourceView === rig.textView)
        let glyphs = rig.textView.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let box = rig.textView.layoutManager.boundingRect(forGlyphRange: glyphs, in: rig.textView.textContainer)
        XCTAssertEqual(popover.sourceRect, box, "the link's box in container coordinates, used as view coordinates")
        TextViewFixtures.assertRect(popover.sourceRect, 15.14, 0, 25.55, 19.89, accuracy: 0.05)
    }
}
