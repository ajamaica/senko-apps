import UIKit
import XCTest
@testable import Senko

/// Rules L, H and RF1 of `docs/cleanroom/ios/chat-markdown-textview.md`: the layout pass and height reporting.
@MainActor
final class ChatMarkdownTextViewLayoutContractTests: XCTestCase {
    private var windows: [UIWindow] = []
    private var rigs: [TextViewListRig] = []
    private var wasBackgrounded: (() -> Bool)!

    private let paragraph = "Swift is a general-purpose programming language built using a modern approach to safety, performance and software design patterns."

    override func setUp() async throws {
        wasBackgrounded = NoAnimationCollectionView.isBackgrounded
        NoAnimationCollectionView.isBackgrounded = { false }
    }

    override func tearDown() async throws {
        NoAnimationCollectionView.isBackgrounded = wasBackgrounded
        for window in windows { window.isHidden = true }
        for rig in rigs { rig.close() }
        windows = []
        rigs = []
    }

    private func window() -> UIWindow {
        let window = TextViewFixtures.window()
        windows.append(window)
        return window
    }

    private func rig(_ markdown: String, layout: UICollectionViewLayout, cellHeight: CGFloat = 2000) -> TextViewListRig {
        let rig = TextViewListRig(markdown, layout: layout, cellHeight: cellHeight)
        rigs.append(rig)
        return rig
    }

    private func relayout(_ view: UIView) {
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    // MARK: L. The layout pass

    func testL2_AStrayOffsetIsCleared() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        view.contentOffset = CGPoint(x: 0, y: 40)
        relayout(view)
        XCTAssertEqual(view.contentOffset, .zero)
    }

    func testL3_TheContainerHeightIsUnlimitedAfterLayout() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        view.textContainer.size.height = 50
        relayout(view)
        XCTAssertEqual(view.textContainer.size.height, 10_000_000, "what UIKit keeps of an unlimited height")
        XCTAssertEqual(view.textContainer.size.width, 360)
    }

    func testL4_AWidthChangeWithoutAttachmentsMeasuresAgainAtOnce() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        let coordinator = SelectableMarkdownView.Coordinator()
        view.delegate = coordinator
        view.rawMarkdown = paragraph
        let wide = view.lastComputedHeight
        XCTAssertEqual(wide, 100.333, accuracy: 0.01, "the first layout pass with a width already measured")
        coordinator.cachedSizes = [1: 2]

        view.frame.size.width = 200
        view.layoutIfNeeded()
        let narrow = TextViewFixtures.fits(view, width: 200)
        XCTAssertGreaterThan(narrow, wide + 20)
        XCTAssertEqual(view.lastComputedHeight, narrow, accuracy: 0.01)
        XCTAssertEqual(coordinator.cachedSizes, [200: narrow], "emptied, then filled by the height check")
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, (paragraph as NSString).length)
        withExtendedLifetime(coordinator) {}
    }

    func testL4_AChangeOfHalfAPointOrLessIsNotAWidthChange() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        let coordinator = SelectableMarkdownView.Coordinator()
        view.delegate = coordinator
        coordinator.cachedSizes = [1: 2]
        view.frame.size.width = 360.5
        view.layoutIfNeeded()
        XCTAssertEqual(coordinator.cachedSizes, [1: 2])
        view.frame.size.width = 361.25
        view.layoutIfNeeded()
        XCTAssertNotEqual(coordinator.cachedSizes, [1: 2], "more than half a point from the remembered 360")
        withExtendedLifetime(coordinator) {}
    }

    func testL4_AWidthChangeTellsEveryTableAndRefreshesTheViews() throws {
        let view = TextViewFixtures.hosted("| A | B |\n|---|---|\n| 1 | 2 |\n\n---", in: window())
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        let generation = table.contentGeneration
        let before = view.attachmentViews
        view.lastComputedHeight = 7
        view.frame.size.width = 300
        view.layoutIfNeeded()
        XCTAssertEqual(table.contentGeneration, generation &+ 1)
        XCTAssertEqual(view.attachmentViews.map(ObjectIdentifier.init), before.map(ObjectIdentifier.init),
                       "the refresh comes later")
        XCTAssertEqual(view.lastComputedHeight, 7, "the layout pass leaves the committed height alone")
        TextViewFixtures.spin(0.2)
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertFalse(view.attachmentViews[0] === before[0])
        XCTAssertFalse(view.attachmentViews[1] === before[1])
        XCTAssertEqual(view.attachmentViews[1].frame.width, 300, accuracy: 0.01)
        XCTAssertTrue(table.needsViewRebuild, "a rebuilt table's flag stays set until a pass meets its view again")
        XCTAssertEqual(view.lastComputedHeight, TextViewFixtures.fits(view, width: 300), accuracy: 1)
    }

    func testL4_TheFirstLayoutWithAWidthHostsAttachmentsThatHaveNoViews() {
        let view = TextViewFixtures.hosted("text\n\n---\n\n```\ncode\n```", in: window(), pass: false)
        XCTAssertTrue(view.attachmentViews.isEmpty)
        view.layoutIfNeeded()
        XCTAssertEqual(view.attachmentViews.count, 2, "a pass ran inside the layout pass")
        XCTAssertEqual(view.lastComputedHeight, TextViewFixtures.fits(view, width: 360), accuracy: 0.01)
    }

    func testL5_AnUnchangedWidthPutsViewsBackOnTheirBoxes() throws {
        let view = TextViewFixtures.hosted("text\n\n---\n\n```\ncode\n```", in: window())
        let rule = view.attachmentViews[0]
        let code = view.attachmentViews[1]
        let ruleOrigin = rule.frame.origin
        let codeFrame = code.frame
        TextViewFixtures.assertPoint(ruleOrigin, try TextViewFixtures.box(of: ThematicBreakAttachment.self, in: view).origin)
        rule.frame.origin = CGPoint(x: 9, y: 300)
        code.frame = CGRect(x: 0, y: 0, width: 50, height: 60)
        relayout(view)
        TextViewFixtures.assertPoint(rule.frame.origin, ruleOrigin)
        TextViewFixtures.assertPoint(code.frame.origin, codeFrame.origin)
        XCTAssertEqual(code.frame.size, CGSize(width: 50, height: 60), "sizes are not touched")
        XCTAssertEqual(view.attachmentViews.map(ObjectIdentifier.init), [rule, code].map(ObjectIdentifier.init))
    }

    func testL5_ViewsFollowTextThatMoved() throws {
        let view = TextViewFixtures.hosted("text\n\n---", in: window())
        let rule = view.attachmentViews[0]
        let before = rule.frame.minY
        // Same length, taller first line: the pass would be skipped, the layout pass still moves the view.
        view.textStorage.addAttribute(.font, value: UIFont.systemFont(ofSize: 40), range: NSRange(location: 0, length: 4))
        relayout(view)
        XCTAssertGreaterThan(rule.frame.minY, before + 15)
        TextViewFixtures.assertPoint(rule.frame.origin, try TextViewFixtures.box(of: ThematicBreakAttachment.self, in: view).origin)
    }

    func testL6_ALayoutPassNeverBuildsViews() {
        let view = TextViewFixtures.hosted("text\n\n---", in: window())
        view.clearAllAttachmentViews()
        relayout(view)
        XCTAssertTrue(view.attachmentViews.isEmpty, "the width did not change")
        XCTAssertTrue(view.needsAttachmentRecovery)
    }

    func testL8_LiteralLayoutAt360() throws {
        let markdown = """
        # Title

        \(paragraph)

        - first item
        - second item

        > quoted line

        ```
        code
        ```
        """
        let view = TextViewFixtures.hosted(markdown, in: window())
        XCTAssertEqual(TextViewFixtures.fits(view, width: 360), 349.667, accuracy: 0.01)
        XCTAssertEqual(TextViewFixtures.glyphs(of: "Title", in: view).minX, 0, accuracy: 0.01)
        XCTAssertEqual(TextViewFixtures.glyphs(of: "first item", in: view).minX, 17.995, accuracy: 0.01)
        XCTAssertEqual(TextViewFixtures.glyphs(of: "quoted line", in: view).minX, 13, accuracy: 0.01)
        let code = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        TextViewFixtures.assertRect(code.frame, 0, 274.671, 360, 66.667, "code block")
    }

    // MARK: H. Telling the list about a new height

    func testH1_NothingWithoutAWidth() {
        let view = SelectableMarkdownTextView()
        view.attributedText = TextViewFixtures.render(paragraph)
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(view.lastComputedHeight, 0)
    }

    func testH8_ACommitRecordsTheHeightAndFillsTheCoordinator() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        let coordinator = SelectableMarkdownView.Coordinator()
        view.delegate = coordinator
        coordinator.cachedSizes = [1: 2, 360: 3, 362: 4]
        view.rawMarkdown = "**ab** \u{1F600}"
        view.lastComputedHeight = 0
        view.invalidateCellSizeIfNeeded()
        let height = TextViewFixtures.fits(view, width: 360)
        XCTAssertEqual(view.lastComputedHeight, height, accuracy: 0.01)
        XCTAssertEqual(height, 100.333, accuracy: 0.01)
        XCTAssertEqual(coordinator.cachedSizes, [360: view.lastComputedHeight], "replaced, not merged")
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, 9, "UTF-16 length of the raw markdown")
        XCTAssertEqual(view.textContainer.size.height, 10_000_000)
        withExtendedLifetime(coordinator) {}
    }

    func testH8_WithoutRawMarkdownTheCountIsTheStorageLength() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        let coordinator = SelectableMarkdownView.Coordinator()
        view.delegate = coordinator
        view.lastComputedHeight = 0
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, view.textStorage.length)
        withExtendedLifetime(coordinator) {}
    }

    func testH3_TheMeasureWidthIsTheBoundsWidth() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        let coordinator = SelectableMarkdownView.Coordinator()
        view.delegate = coordinator
        view.bounds.size.width = 359.6
        view.lastComputedHeight = 0
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(Array(coordinator.cachedSizes.keys), [360], "359.6 rounds to 360")
        withExtendedLifetime(coordinator) {}
    }

    func testH4_TheSameLengthAndWidthIsNotMeasuredAgain() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        let committed = view.lastComputedHeight
        XCTAssertEqual(committed, 100.333, accuracy: 0.01, "measured by the first layout pass")
        // The same characters, much larger: a different height at the same length.
        view.textStorage.addAttribute(.font, value: UIFont.systemFont(ofSize: 40),
                                      range: NSRange(location: 0, length: view.textStorage.length))
        XCTAssertGreaterThan(TextViewFixtures.fits(view, width: 360), committed + 100)
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(view.lastComputedHeight, committed, "not measured (Known bugs 8)")
        // One more character: measured.
        view.textStorage.append(NSAttributedString(string: "!", attributes: [.font: UIFont.systemFont(ofSize: 40)]))
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(view.lastComputedHeight, TextViewFixtures.fits(view, width: 360), accuracy: 0.01)
    }

    func testH4_ACodeBlockThatChangedIsMeasuredAgainAtTheSameLength() throws {
        let view = TextViewFixtures.hosted("text\n\n```\none\n```", in: window())
        view.invalidateCellSizeIfNeeded()
        let committed = view.lastComputedHeight
        let length = view.textStorage.length
        TextViewFixtures.show("text\n\n```\none\ntwo\nthree\nfour\n```", in: view)
        XCTAssertEqual(view.textStorage.length, length, "a code block is one character")
        view.invalidateCellSizeIfNeeded()
        XCTAssertGreaterThan(view.lastComputedHeight, committed + 30)
    }

    func testH4_AZeroCommittedHeightIsAlwaysMeasured() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        view.invalidateCellSizeIfNeeded()
        let committed = view.lastComputedHeight
        view.lastComputedHeight = 0
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(view.lastComputedHeight, committed)
    }

    func testH5_WithinOnePointNothingIsCommitted() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        let coordinator = SelectableMarkdownView.Coordinator()
        view.delegate = coordinator
        let height = TextViewFixtures.fits(view, width: 360)
        view.lastComputedHeight = height + 1
        coordinator.cachedSizes = [1: 2]
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(view.lastComputedHeight, height + 1, "keeps the old value")
        XCTAssertEqual(coordinator.cachedSizes, [1: 2])
        view.lastComputedHeight = height + 1.5
        view.textStorage.append(NSAttributedString(string: " "))
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(view.lastComputedHeight, height, accuracy: 0.01, "more than one point: committed")
        withExtendedLifetime(coordinator) {}
    }

    func testH6_WhileTheListDefersAChangeIsOwedAndPaidAtSettle() {
        let layout = MessageListLayout()
        let rig = rig(paragraph, layout: layout)
        let coordinator = SelectableMarkdownView.Coordinator()
        rig.text.delegate = coordinator
        rig.text.lastComputedHeight = 0
        rig.text.invalidateCellSizeIfNeeded()
        let short = rig.text.lastComputedHeight
        XCTAssertEqual(coordinator.cachedSizes, [360: short])

        layout.deferSelfSizing = true
        rig.text.consumeDeferredCorrectionIfNeeded()
        TextViewFixtures.show(paragraph + "\n\n" + paragraph + "\n\n" + paragraph, in: rig.text)
        let tall = TextViewFixtures.fits(rig.text, width: 360)
        XCTAssertGreaterThan(tall, short + 100)
        rig.text.invalidateCellSizeIfNeeded()
        XCTAssertEqual(rig.text.lastComputedHeight, short, "nothing is recorded while the list defers")
        XCTAssertEqual(coordinator.cachedSizes, [360: short])
        rig.text.consumeDeferredCorrectionIfNeeded()
        XCTAssertEqual(rig.text.lastComputedHeight, short, "still deferring")

        layout.deferSelfSizing = false
        rig.text.consumeDeferredCorrectionIfNeeded()
        XCTAssertEqual(rig.text.lastComputedHeight, tall, accuracy: 0.01)
        XCTAssertEqual(coordinator.cachedSizes, [360: rig.text.lastComputedHeight])
        withExtendedLifetime(coordinator) {}
    }

    func testH7_ConsumeDoesNothingWhenNothingIsOwed() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        view.invalidateCellSizeIfNeeded()
        let committed = view.lastComputedHeight
        view.textStorage.append(NSAttributedString(string: "\n\nmore\n\nand more"))
        view.consumeDeferredCorrectionIfNeeded()
        XCTAssertEqual(view.lastComputedHeight, committed, "no height check ran")
    }

    func testH7_AnOwedCorrectionIsPaidByTheTimerOnceTheListStopsDeferring() {
        let layout = MessageListLayout()
        let rig = rig(paragraph, layout: layout)
        rig.text.invalidateCellSizeIfNeeded()
        let short = rig.text.lastComputedHeight
        layout.deferSelfSizing = true
        TextViewFixtures.show(paragraph + "\n\n" + paragraph, in: rig.text)
        rig.text.invalidateCellSizeIfNeeded()
        XCTAssertEqual(rig.text.lastComputedHeight, short)
        TextViewFixtures.spin(0.3)
        layout.deferSelfSizing = false
        XCTAssertEqual(rig.text.lastComputedHeight, short, "0.3 s: the timer has not fired")
        XCTAssertTrue(TextViewFixtures.spin(until: 1.0) { rig.text.lastComputedHeight != short }, "fires at 0.6 s")
        XCTAssertEqual(rig.text.lastComputedHeight, TextViewFixtures.fits(rig.text, width: 360), accuracy: 0.01)
    }

    func testH7_AnOwedCorrectionIsPaidWhenTheViewEntersAWindow() {
        let layout = MessageListLayout()
        let rig = rig(paragraph, layout: layout)
        rig.text.invalidateCellSizeIfNeeded()
        let short = rig.text.lastComputedHeight
        layout.deferSelfSizing = true
        TextViewFixtures.show(paragraph + "\n\n" + paragraph, in: rig.text)
        rig.text.invalidateCellSizeIfNeeded()
        rig.cell.removeFromSuperview()
        layout.deferSelfSizing = false
        rig.list.addSubview(rig.cell)
        XCTAssertEqual(rig.text.lastComputedHeight, short, "not in the turn it comes back")
        TextViewFixtures.spin(0.1)
        XCTAssertEqual(rig.text.lastComputedHeight, TextViewFixtures.fits(rig.text, width: 360), accuracy: 0.01)
    }

    func testH6_ALargeGrowthWithAPictureOrVideoIsCommittedEvenWhileDeferring() {
        let layout = MessageListLayout()
        for (markdown, escapes) in [("![](file:///no/such/picture.png)", true), ("![](file:///no/such/movie.mp4)", true),
                                    ("---", false)] {
            let rig = rig(markdown + "\n\nshort", layout: layout)
            layout.deferSelfSizing = false
            rig.text.invalidateCellSizeIfNeeded()
            let short = rig.text.lastComputedHeight
            layout.deferSelfSizing = true
            // Thirty points or less: owed, also with a picture.
            rig.text.textStorage.append(NSAttributedString(string: "\nline", attributes: [.font: UIFont.systemFont(ofSize: 16.5)]))
            rig.text.invalidateCellSizeIfNeeded()
            XCTAssertEqual(rig.text.lastComputedHeight, short, markdown)
            // More than thirty.
            rig.text.textStorage.append(NSAttributedString(string: "\nline\nline\nline", attributes: [.font: UIFont.systemFont(ofSize: 16.5)]))
            let tall = TextViewFixtures.fits(rig.text, width: 360)
            XCTAssertGreaterThan(tall, short + 30)
            rig.text.invalidateCellSizeIfNeeded()
            XCTAssertEqual(rig.text.lastComputedHeight, escapes ? tall : short, accuracy: 0.01, markdown)
        }
    }

    func testH9_ACommitInvalidatesTheListsLayout() {
        let layout = CountingListLayout()
        let rig = rig(paragraph, layout: layout, cellHeight: 2000)
        rig.text.textStorage.append(NSAttributedString(string: "\n\n" + paragraph, attributes: [.font: UIFont.systemFont(ofSize: 16.5)]))
        layout.invalidations = 0
        rig.text.invalidateCellSizeIfNeeded()
        XCTAssertEqual(layout.invalidations, 1)
        rig.text.invalidateCellSizeIfNeeded()
        XCTAssertEqual(layout.invalidations, 1, "nothing changed")
        rig.text.textStorage.append(NSAttributedString(string: "\n\n" + paragraph, attributes: [.font: UIFont.systemFont(ofSize: 16.5)]))
        rig.text.invalidateCellSizeIfNeeded()
        XCTAssertEqual(layout.invalidations, 2)
    }

    func testH9_AFirstMeasurementOnlyInvalidatesWhenTheRowDisagrees() {
        let height = TextViewFixtures.fits(TextViewFixtures.hosted(paragraph, in: window()), width: 360)
        for (cellHeight, expected) in [(height + 8, 0), (height - 8, 0), (height + 8.5, 1), (height - 8.5, 1), (4, 0), (3, 0)]
            as [(CGFloat, Int)] {
            let layout = CountingListLayout()
            let rig = rig(paragraph, layout: layout, cellHeight: cellHeight)
            rig.text.lastComputedHeight = 0
            layout.invalidations = 0
            rig.text.invalidateCellSizeIfNeeded()
            XCTAssertEqual(rig.text.lastComputedHeight, height, accuracy: 0.01, "committed either way")
            XCTAssertEqual(layout.invalidations, expected, "row \(cellHeight) against \(height)")
        }
    }

    func testH9_OutsideARowAFirstMeasurementInvalidatesNothing() {
        let layout = CountingListLayout()
        let host = window()
        let list = NoAnimationCollectionView(frame: host.bounds, collectionViewLayout: layout)
        host.addSubview(list)
        let view = SelectableMarkdownTextView()
        view.frame = CGRect(x: 0, y: 0, width: 360, height: 400)
        list.addSubview(view)
        view.attributedText = TextViewFixtures.render(paragraph)
        view.layoutIfNeeded()
        layout.invalidations = 0
        view.lastComputedHeight = 0
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(layout.invalidations, 0)
        view.textStorage.append(NSAttributedString(string: "\n\n" + paragraph, attributes: [.font: UIFont.systemFont(ofSize: 16.5)]))
        view.invalidateCellSizeIfNeeded()
        XCTAssertEqual(layout.invalidations, 1, "later changes invalidate the list also without a row")
    }

    // MARK: RF1

    func testRF1_AGrowingReplyKeepsItsHeightSelectionAndOffset() {
        let layout = CountingListLayout()
        let rig = rig("First sentence of the reply.", layout: layout)
        let view = rig.text
        view.invalidateCellSizeIfNeeded()
        view.selectedRange = NSRange(location: 6, length: 8)
        layout.invalidations = 0
        var heights: [CGFloat] = [view.lastComputedHeight]
        for step in 1...4 {
            // The wrapper appends to the storage while a reply streams; the selection is never set again here.
            let chunk = NSMutableAttributedString(string: "\n")
            chunk.append(TextViewFixtures.render(step == 2 ? "```\nlet x = 2\n```" : paragraph))
            view.textStorage.append(chunk)
            view.layoutIfNeeded()
            view.updateAttachmentViews()
            view.invalidateCellSizeIfNeeded()
            XCTAssertEqual(view.lastComputedHeight, TextViewFixtures.fits(view, width: 360), accuracy: 1, "step \(step)")
            XCTAssertEqual(view.contentOffset, .zero, "step \(step)")
            heights.append(view.lastComputedHeight)
        }
        XCTAssertEqual(heights, heights.sorted(), "never shrinks while growing")
        XCTAssertEqual(view.selectedRange, NSRange(location: 6, length: 8))
        XCTAssertEqual(view.attachmentViews.count, 1)
        XCTAssertEqual(layout.invalidations, 4, "one invalidation per step that changed the height")
    }
}
