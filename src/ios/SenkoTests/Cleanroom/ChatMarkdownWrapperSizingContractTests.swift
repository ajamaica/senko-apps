import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Rules Z and RF5 of `docs/cleanroom/ios/chat-markdown-wrapper.md`: the size the wrapper gives SwiftUI.
/// Sizes are points on the iOS 27.1 simulator, system font. "Default" is the content size category Large
/// (message font 16.67); "largest" is Accessibility 5 (message font 46.67). 669 is the iPhone Duo's inner
/// display width, 466 its outer one.
@MainActor
final class ChatMarkdownWrapperSizingContractTests: XCTestCase {
    private var rigs: [WrapperRig] = []

    override func tearDown() {
        StandInAppState.force(nil)
        SnapshotPhases.stop()
        rigs.forEach { $0.close() }
        rigs = []
        super.tearDown()
    }

    private func rig(_ markdown: String, width: CGFloat = 360, category: UIContentSizeCategory = .large,
                     configure: (WrapperInputs) -> Void = { _ in }) -> WrapperRig {
        let rig = WrapperRig(markdown, width: width, category: category, configure: configure)
        rigs.append(rig)
        return rig
    }

    private let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    private let paragraph = "The quick brown fox jumps over the lazy dog while the band plays on and the rain keeps falling over the quiet town."
    private let mixed = """
    # Title

    Text with `code` and inline $a^2 + b^2$ math.

    $$E = mc^2$$

    ```swift
    let a = 1
    let b = 2
    ```

    | A | B |
    |---|---|
    | one | two |

    End.
    """

    // MARK: Z1 the CoreText measure

    func testZ1_CoreTextHeightIsTheSuggestedFrameHeightRoundedUp() {
        let font = UIFont.systemFont(ofSize: 17)
        let text = NSAttributedString(string: paragraph, attributes: [.font: font])
        XCTAssertEqual(SelectableMarkdownView.ctFramesetterHeight(for: text, width: 360), 61)
        XCTAssertEqual(SelectableMarkdownView.ctFramesetterHeight(for: text, width: 669), 41)
        XCTAssertEqual(SelectableMarkdownView.ctFramesetterHeight(for: NSAttributedString(string: "x", attributes: [.font: font]), width: 360), 21)
        XCTAssertEqual(SelectableMarkdownView.ctFramesetterHeight(for: text, width: 0), 0)
        XCTAssertEqual(SelectableMarkdownView.ctFramesetterHeight(for: text, width: -5), 0)
        XCTAssertEqual(SelectableMarkdownView.ctFramesetterHeight(for: NSAttributedString(), width: 360), 0)
    }

    // MARK: Z2 width

    func testZ2_TheProposedWidthIsReturnedAndWithoutOneTheWindowWidth() {
        let proposed = rig("Short", width: 412)
        XCTAssertEqual(proposed.size.width, 412)
        let free = rig("Short") { $0.fixedHorizontally = true }
        XCTAssertEqual(free.window.bounds.width, 700)
        XCTAssertEqual(free.size, CGSize(width: 700, height: 29), "not the text's own width: the window's")
        XCTAssertEqual(free.coordinator.cachedSizes, [700: 29])
    }

    // MARK: Z4–Z6 the size cache the text view also writes

    func testZ4_AHeightCachedForThisLengthAndWidthIsReturnedWithoutMeasuring() {
        let rig = rig("Plain words only")
        XCTAssertEqual(rig.size.height, 29)
        let coordinator = rig.coordinator
        XCTAssertEqual(coordinator.cachedSizes, [360: 29])
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, 16)

        coordinator.cachedSizes = [360: 321]
        rig.textView.invalidateIntrinsicContentSize()
        rig.settle()
        XCTAssertEqual(rig.size, CGSize(width: 360, height: 321))
        XCTAssertEqual(rig.textView.lastComputedHeight, 29, "a cached answer commits nothing")

        // The same entry under another count is not an answer: the text is measured and the cache starts again.
        coordinator.cachedSizes = [360: 321]
        coordinator.cachedSizeMarkdownCount = 15
        rig.textView.invalidateIntrinsicContentSize()
        rig.settle()
        XCTAssertEqual(rig.size.height, 29)
        XCTAssertEqual(coordinator.cachedSizes, [360: 29])
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, 16)
    }

    func testZ4_TheCountTheTextViewWritesAfterARefreshNeverMatches() {
        let rig = rig("Plain words only")
        let coordinator = rig.coordinator
        // What the text view leaves behind when attachment views were refreshed.
        coordinator.cachedSizes = [:]
        coordinator.cachedSizeMarkdownCount = -1
        rig.textView.invalidateIntrinsicContentSize()
        rig.settle()
        XCTAssertEqual(rig.size.height, 29)
        XCTAssertEqual(coordinator.cachedSizes, [360: 29])
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, 16)
    }

    func testZ5_AHeightCachedWithinTwoPointsOfTheWidthIsReusedWhenTheShownTextIsAsLongAsTheMarkdown() {
        let rig = rig("Plain words only")
        let coordinator = rig.coordinator
        XCTAssertEqual(rig.textView.textStorage.length, 16, "markdown and shown text are equally long")

        coordinator.cachedSizes = [362: 222]
        rig.textView.invalidateIntrinsicContentSize()
        rig.settle()
        XCTAssertEqual(rig.size.height, 222)
        XCTAssertEqual(coordinator.cachedSizes, [360: 222, 362: 222], "and it is kept under the asked width as well")

        coordinator.cachedSizes = [358: 111]
        rig.textView.invalidateIntrinsicContentSize()
        rig.settle()
        XCTAssertEqual(rig.size.height, 111)

        coordinator.cachedSizes = [363: 111]
        rig.textView.invalidateIntrinsicContentSize()
        rig.settle()
        XCTAssertEqual(rig.size.height, 29, "three away is measured")
        XCTAssertEqual(coordinator.cachedSizes, [360: 29, 363: 111])
    }

    func testZ5_NotWhenTheShownTextAndTheMarkdownDifferInLength() {
        let rig = rig("Some **bold** words")
        let coordinator = rig.coordinator
        XCTAssertEqual(rig.textView.textStorage.length, 15)
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, 19)
        coordinator.cachedSizes = [362: 222]
        rig.textView.invalidateIntrinsicContentSize()
        rig.settle()
        XCTAssertEqual(rig.size.height, 29)
        XCTAssertEqual(coordinator.cachedSizes, [360: 29, 362: 222])
    }

    func testZ6_TheCountIsTheMarkdownLengthInUTF16Units() {
        let markdown = "Wave 👋 **now**"
        XCTAssertEqual(markdown.count, 14)
        let rig = rig(markdown)
        rig.measureAgain()
        XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, 15)
    }

    // MARK: Z7–Z10 what is measured, and how

    func testZ7_TheSizeFollowsTheMarkdownWhileTheViewStillShowsOlderText() {
        let rig = rig("First")
        XCTAssertEqual(rig.size.height, 29)
        rig.watchEdits()
        let views = rig.textView.subviews.count
        // In the background the update is put off, but SwiftUI still asks for the size of the new markdown.
        StandInAppState.force(.background)
        rig.set { $0.markdown = self.paragraph + "\n\n" + self.paragraph }
        XCTAssertEqual(rig.shownText, "First")
        XCTAssertEqual(rig.size.height, 161, "the height of the two paragraphs, measured from a render of the markdown")
        XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, 232)
        XCTAssertEqual(rig.edits.edits, [], "measuring did not touch the shown text")
        XCTAssertEqual(rig.textView.subviews.count, views)
        XCTAssertEqual(rig.textView.lastComputedHeight, 161, "the measured height is committed to the text view")
    }

    func testZ8_StreamingTextWithoutAttachmentsIsMeasuredByCoreTextPlusTheInsets() {
        // CoreText's height rounded up, plus 4 above and 4 below.
        for (width, expected) in [(CGFloat(360), CGFloat(77)), (466, 53), (669, 53)] {
            let rig = rig(paragraph, width: width)
            rig.measureAgain()
            XCTAssertEqual(rig.size, CGSize(width: width, height: expected), "width \(width)")
            XCTAssertEqual(rig.coordinator.cachedSizes, [Int(width): expected], "width \(width)")
            XCTAssertEqual(rig.textView.lastComputedHeight, expected, "width \(width)")
        }
        let short = rig("Hi")
        short.measureAgain()
        XCTAssertEqual(short.size.height, 29)
        XCTAssertEqual(short.fittedHeight, 28, "one more than the text view itself needs")

        // The same when the markdown has markup, so that a fresh render is measured instead of the shown text.
        let markup = rig("Some **bold** words")
        markup.measureAgain()
        XCTAssertEqual(markup.size.height, 29)
    }

    func testZ8_FinalisedTextWithoutAttachmentsIsMeasuredByAHiddenTextView() {
        // The text view's own answer, rounded up.
        for (width, expected) in [(CGFloat(360), CGFloat(77)), (466, 52), (669, 52)] {
            let rig = rig(paragraph, width: width) { $0.cachedContent = MarkdownContent(self.paragraph) }
            rig.measureAgain()
            XCTAssertEqual(rig.size, CGSize(width: width, height: expected), "width \(width)")
            XCTAssertEqual(rig.coordinator.cachedSizes, [Int(width): expected], "width \(width)")
        }
        let short = rig("Hi") { $0.cachedContent = MarkdownContent("Hi") }
        short.measureAgain()
        XCTAssertEqual(short.size.height, 28)
        let prebuilt = rig("Hi") { $0.cachedAttributedString = renderMarkdownBlocks(MarkdownContent("Hi").blocks) }
        prebuilt.measureAgain()
        XCTAssertEqual(prebuilt.size.height, 28)
        let markup = rig("Some **bold** words") { $0.cachedContent = MarkdownContent("Some **bold** words") }
        markup.measureAgain()
        XCTAssertEqual(markup.size.height, 28)
    }

    func testZ8_FinalisedTextLongerThan8000IsMeasuredByCoreTextAgain() {
        // One paragraph of single-letter words: rendered length is the markdown's.
        func words(_ length: Int) -> String {
            String(repeating: "a ", count: 3999) + String(repeating: "b", count: length - 7998)
        }
        let atLimit = words(8000)
        let overLimit = words(8001)
        XCTAssertEqual(renderMarkdownBlocks(MarkdownContent(atLimit).blocks).length, 8000)
        XCTAssertEqual(renderMarkdownBlocks(MarkdownContent(overLimit).blocks).length, 8001)

        let hidden = rig(atLimit, width: 669) { $0.cachedContent = MarkdownContent(atLimit) }
        hidden.measureAgain()
        XCTAssertEqual(hidden.size.height, 1905, "8000 characters: the hidden text view")

        let coreText = rig(overLimit, width: 669) { $0.cachedContent = MarkdownContent(overLimit) }
        coreText.measureAgain()
        XCTAssertEqual(coreText.size.height, 1914, "8001 characters: CoreText plus 8")
    }

    func testZ8_TheLimitOf8000CountsTheMeasuredTextNotTheMarkdown() {
        // 8003 units of markdown that render to 8000 characters: still the hidden text view.
        let markdown = String(repeating: "a ", count: 3999) + "bb\n\n\n"
        XCTAssertEqual(markdown.utf16.count, 8003)
        XCTAssertEqual(renderMarkdownBlocks(MarkdownContent(markdown).blocks).length, 8000)
        let rig = rig(markdown, width: 669) { $0.cachedContent = MarkdownContent(markdown) }
        rig.measureAgain()
        XCTAssertEqual(rig.size.height, 1905)
        XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, 8003)
    }

    func testZ8_StreamingMarkdownThatRendersToNothingIsAsHighAsTheInsets() {
        let rig = rig("\n")
        XCTAssertEqual(rig.shownText, "")
        rig.measureAgain()
        XCTAssertEqual(rig.size.height, 8, "CoreText's 0 plus 4 above and 4 below")
        XCTAssertEqual(rig.coordinator.cachedSizes, [360: 8])
        XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, 1)
    }

    func testZ9_TextWithAttachmentsIsMeasuredByTheTextSystemAndNotRounded() {
        let markdown = "Intro\n\n```swift\nlet a = 1\n```\n\nTail"
        let rig = rig(markdown)
        rig.settle(0.3)
        SnapshotPhases.start()
        rig.measureAgain()
        XCTAssertEqual(rig.size.height, 134.67, accuracy: 0.01)
        XCTAssertEqual(rig.coordinator.cachedSizes[360] ?? 0, 134.67, accuracy: 0.01)
        XCTAssertEqual(rig.textView.lastComputedHeight, 134.67, accuracy: 0.01)
        XCTAssertEqual(SnapshotPhases.recorded.filter { $0.contains("SizeThatFits") || $0.contains("Mtv") },
                       ["afterMtv.setAttributedText measure", "afterSizeThatFits.mtv measure"],
                       "markdown and shown text differ in length: a fresh render on the hidden view")
    }

    func testZ9_WhenTheShownTextIsAsLongAsTheMarkdownTheShownViewIsMeasuredWhateverItShows() {
        // The view shows a code block: 12 characters. In the background the markdown becomes 12 other
        // characters and the update is put off. The lengths agree, so the shown view is measured, and the
        // answer is the old text's height, not the 29 the new markdown needs.
        let rig = rig("Intro\n\n```swift\nlet a = 1\n```\n\nTail")
        rig.settle(0.3)
        XCTAssertEqual(rig.textView.textStorage.length, 12)
        StandInAppState.force(.background)
        SnapshotPhases.start()
        rig.set { $0.markdown = "Twelve chars" }
        XCTAssertEqual(rig.shownText.hasPrefix("Intro"), true)
        XCTAssertEqual(SnapshotPhases.recorded.filter { $0.contains("SizeThatFits") || $0.contains("Mtv") },
                       ["afterSizeThatFits.live shown"])
        XCTAssertEqual(rig.size.height, 134.67, accuracy: 0.01)
        XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, 12)
    }

    func testZ10_MeasuringIgnoresTheCachedBlocks() {
        // The view shows the cached blocks (rule U8); the size is that of the markdown.
        let rig = rig(paragraph + "\n\n" + paragraph) { $0.cachedContent = MarkdownContent("Blocks say that") }
        XCTAssertEqual(rig.shownText, "Blocks say that")
        rig.measureAgain()
        XCTAssertEqual(rig.size.height, 161)
    }

    func testZ11_EmptyMarkdownStillHasTheHeightOfAnEmptyTextView() {
        let rig = rig("")
        XCTAssertEqual(rig.shownText, "")
        XCTAssertEqual(rig.size, CGSize(width: 360, height: 22))
        XCTAssertEqual(rig.coordinator.cachedSizes, [360: 22])
        XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, 0)
        // Nothing to render and nothing shown: the shown view itself is asked.
        SnapshotPhases.start()
        rig.measureAgain()
        XCTAssertEqual(SnapshotPhases.recorded, ["afterSizeThatFits.live shown"])
        XCTAssertEqual(rig.size.height, 22)
    }

    func testZ12_AFontSizeChangeIsMeasuredAtTheNewSizeFromAFreshRender() {
        let rig = rig(paragraph)
        XCTAssertEqual(rig.size.height, 77)
        rig.fontSettings.messageBaseScale = .extraLarge
        rig.settle(0.5)
        XCTAssertEqual(rig.fontSettings.scaledMessage(16.5), 20.17, accuracy: 0.01)
        XCTAssertEqual(rig.size.height, 90)
        XCTAssertEqual(rig.fittedHeight, rig.size.height, accuracy: 1)
    }

    // MARK: RF5 sizes at the largest text size and the Duo's inner width

    func testRF5_PlainParagraphSizes() {
        let expected: [(UIContentSizeCategory, CGFloat, CGFloat)] = [
            (.large, 360, 77), (.large, 466, 53), (.large, 669, 53),
            (largest, 360, 468), (largest, 466, 400.67), (largest, 669, 266),
        ]
        for (category, width, height) in expected {
            let rig = rig(paragraph, width: width, category: category)
            XCTAssertEqual(rig.size.width, width)
            XCTAssertEqual(rig.size.height, height, accuracy: 0.01, "\(category.rawValue) \(width)")
            XCTAssertGreaterThanOrEqual(rig.size.height, rig.fittedHeight - 0.01, "\(category.rawValue) \(width): nothing is cut off")
        }
    }

    func testRF5_MixedMessageSizesAndNothingClipsOrOverlaps() throws {
        let expected: [(UIContentSizeCategory, CGFloat, CGFloat)] = [
            (.large, 360, 312.67), (.large, 669, 312.67), (largest, 360, 808.33), (largest, 669, 741),
        ]
        for (category, width, height) in expected {
            let note = "\(category.rawValue) \(width)"
            let rig = rig(mixed, width: width, category: category)
            rig.settle(0.5)
            let view = rig.textView
            XCTAssertEqual(rig.size.height, height, accuracy: 0.01, note)
            XCTAssertEqual(rig.size.height, rig.fittedHeight, accuracy: 0.01, "\(note): exactly what the laid-out text needs")
            XCTAssertEqual(view.lastComputedHeight, rig.fittedHeight, accuracy: 1, note)
            XCTAssertEqual(rig.attachments(NSTextAttachment.self).map { String(describing: type(of: $0)) },
                           ["MathAttachment", "MathAttachment", "CodeBlockAttachment", "TableAttachment"], note)
            XCTAssertEqual(view.attachmentViews.count, 4, note)

            // Every attachment view lies inside the wrapper, and ends above the text that follows it.
            let storage = view.textStorage
            var checked = 0
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                guard let attachment = value as? NSTextAttachment, let hosted = rig.view(for: attachment) else { return }
                checked += 1
                let kind = String(describing: type(of: attachment))
                XCTAssertGreaterThanOrEqual(hosted.frame.minX, 0, "\(note) \(kind)")
                XCTAssertLessThanOrEqual(hosted.frame.maxX, width + 0.01, "\(note) \(kind)")
                XCTAssertGreaterThanOrEqual(hosted.frame.minY, 0, "\(note) \(kind)")
                XCTAssertLessThanOrEqual(hosted.frame.maxY, rig.size.height + 0.01, "\(note) \(kind)")
                if let math = attachment as? MathAttachment, !math.isBlock { return }
                // The first character after the attachment's own line.
                let line = (storage.string as NSString).paragraphRange(for: range)
                let next = NSMaxRange(line)
                guard next < storage.length else { return }
                let glyph = view.layoutManager.glyphIndexForCharacter(at: next)
                let following = view.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                XCTAssertLessThanOrEqual(hosted.frame.maxY, following.minY + 0.01, "\(note) \(kind) ends above what follows")
            }
            XCTAssertEqual(checked, 4, note)

            // The last line of text ends inside the wrapper.
            let last = TextViewFixtures.glyphs(of: "End.", in: view)
            XCTAssertLessThanOrEqual(last.maxY + 4, rig.size.height + 0.01, note)
        }
    }

    func testRF5_AttachmentViewFramesAtTheLargestSizeOnTheInnerDisplay() throws {
        let rig = rig(mixed, width: 669, category: largest)
        rig.settle(0.5)
        let frames = rig.textView.attachmentViews.map(\.frame)
        XCTAssertEqual(frames.count, 4)
        TextViewFixtures.assertRect(frames[0], 0, 207.08, 142, 43, accuracy: 0.05, "inline formula")
        TextViewFixtures.assertRect(frames[1], 0, 276.92, 669, 40, accuracy: 0.05, "display formula")
        TextViewFixtures.assertRect(frames[2], 0, 328.58, 669, 146.67, accuracy: 0.05, "code block")
        TextViewFixtures.assertRect(frames[3], 0, 503.26, 668, 144, accuracy: 0.05, "table")
    }
}
