import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Rules B and RF4 of `docs/cleanroom/ios/chat-markdown-textview.md`: the bars beside quoted text.
@MainActor
final class ChatMarkdownTextViewBlockquoteContractTests: XCTestCase {
    private var windows: [UIWindow] = []
    private static let arabic = "مرحبا بالعالم"
    private var direction: DirectionStateSnapshot?

    override func setUp() async throws { direction = DirectionStateSnapshot() }

    override func tearDown() async throws {
        direction?.restore()
        for window in windows { window.isHidden = true }
        windows = []
    }

    private func hosted(_ markdown: String, height: CGFloat = 400) -> SelectableMarkdownTextView {
        let window = TextViewFixtures.window()
        windows.append(window)
        let view = TextViewFixtures.hosted(markdown, in: window)
        view.frame.size.height = height
        view.layoutIfNeeded()
        return view
    }

    /// The union of the used rects of the lines holding `text`, in container coordinates.
    private func lines(of text: String, in view: UITextView) -> CGRect {
        let range = (view.textStorage.string as NSString).range(of: text)
        let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var union = CGRect.null
        view.layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in union = union.union(used) }
        return union
    }

    private func rows(_ rect: CGRect) -> ClosedRange<Int> {
        Int(rect.minY.rounded(.up))...Int(rect.maxY.rounded(.down)) - 1
    }

    // MARK: B1–B6

    func testB6_OneBarOfThreePointsOnePointInFromTheStart() throws {
        let view = hosted("Before.\n\n> quoted line\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        let quote = lines(of: "quoted line", in: view)
        let middle = Int(quote.midY)
        XCTAssertEqual(pixels.columns(inRow: middle), [1...3], "x 1 to 4, nothing else is drawn by the view")
        let painted = try XCTUnwrap(pixels.rows(inColumn: 2).first)
        XCTAssertEqual(pixels.rows(inColumn: 2).count, 1)
        XCTAssertEqual(CGFloat(painted.lowerBound), quote.minY, accuracy: 1.01, "container coordinates, no inset added")
        XCTAssertEqual(CGFloat(painted.upperBound + 1), quote.maxY, accuracy: 1.01)
        // Literal rows for this message at 360 wide, default text size.
        XCTAssertEqual(painted, 36...60)
    }

    func testB6_NestedQuotesGetOneBarPerLevelThirteenApart() throws {
        let view = hosted("> outer\n>\n> > inner line\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        let inner = Int(lines(of: "inner line", in: view).midY)
        let outer = Int(lines(of: "outer", in: view).midY)
        XCTAssertEqual(pixels.columns(inRow: inner), [1...3, 14...16])
        XCTAssertEqual(pixels.columns(inRow: outer), [1...3])
    }

    /// One quoted range spanning two paragraphs: one bar, bridging the gap between them.
    func testB4_ParagraphsOfOneQuotedRangeShareOneBar() throws {
        let view = hosted("placeholder")
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 20
        view.attributedText = NSAttributedString(string: "first paragraph\nsecond paragraph", attributes: [
            .font: UIFont.systemFont(ofSize: 16.5), .paragraphStyle: style,
            NSAttributedString.Key("senkoBlockquoteDepth"): 1,
        ])
        view.layoutIfNeeded()
        let bars = try DrawnPixels(drawing: view).rows(inColumn: 2)
        let first = lines(of: "first paragraph", in: view)
        let second = lines(of: "second paragraph", in: view)
        XCTAssertGreaterThan(second.minY, first.maxY + 2, "there is a gap to bridge")
        XCTAssertEqual(bars.count, 1)
        XCTAssertEqual(CGFloat(bars[0].lowerBound), first.minY, accuracy: 1.01)
        XCTAssertEqual(CGFloat(bars[0].upperBound + 1), second.maxY, accuracy: 1.01)
    }

    /// Two quoted ranges: joined only when the second starts at most 2 below the first's end.
    func testB4_SeparateQuotedRangesJoinOnlyWhenTheyTouch() throws {
        func bars(spacing: CGFloat) throws -> Int {
            let view = hosted("placeholder")
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = spacing
            let key = NSAttributedString.Key("senkoBlockquoteDepth")
            let font = UIFont.systemFont(ofSize: 16.5)
            let text = NSMutableAttributedString(string: "first", attributes: [.font: font, .paragraphStyle: style, key: 1])
            text.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: style]))
            text.append(NSAttributedString(string: "second", attributes: [.font: font, .paragraphStyle: style, key: 1]))
            view.attributedText = text
            view.layoutIfNeeded()
            return try DrawnPixels(drawing: view).rows(inColumn: 2).count
        }
        XCTAssertEqual(try bars(spacing: 0), 1)
        XCTAssertEqual(try bars(spacing: 2), 1)
        XCTAssertEqual(try bars(spacing: 3), 2)
    }

    /// As rendered today, each paragraph of a quote is its own quoted range, so the bar breaks between them.
    func testB4_RenderedQuoteParagraphsHaveSeparateBars() throws {
        let joined = hosted("> first paragraph\n>\n> second paragraph\n\nAfter.")
        XCTAssertEqual(try DrawnPixels(drawing: joined).rows(inColumn: 2), [0...23, 36...60])
        let apart = hosted("> first quote\n\nBetween.\n\n> second quote\n\nAfter.")
        XCTAssertEqual(try DrawnPixels(drawing: apart).rows(inColumn: 2).count, 2)
    }

    func testB4_StyledRunsInsideOneQuotedLineStayOneBar() throws {
        let view = hosted("> plain **bold** and *italic* and `code` text\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        XCTAssertEqual(pixels.rows(inColumn: 2).count, 1)
        let line = lines(of: "plain", in: view)
        XCTAssertEqual(CGFloat(pixels.rows(inColumn: 2)[0].lowerBound), line.minY, accuracy: 1.01)
    }

    func testB2_TheBarLeavesOutTheSpacingAfterTheQuote() throws {
        let view = hosted("> quoted line\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        let quote = lines(of: "quoted line", in: view)
        let after = lines(of: "After.", in: view)
        let bar = try XCTUnwrap(pixels.rows(inColumn: 2).first)
        XCTAssertLessThan(CGFloat(bar.upperBound), quote.maxY + 0.5)
        XCTAssertLessThan(CGFloat(bar.upperBound), after.minY - 2)
    }

    func testB1_TextWithoutAQuoteDrawsNothing() throws {
        let view = hosted("Just text.\n\n- item\n\n```\ncode\n```")
        let pixels = try DrawnPixels(drawing: view)
        for y in stride(from: 0, to: pixels.height, by: 3) {
            XCTAssertEqual(pixels.columns(inRow: y), [], "row \(y)")
        }
    }

    func testB7_AQuoteHoldingOnlyACodeBlockHasAnUnbrokenBar() throws {
        let view = hosted("> ```\n> let x = 1\n> let y = 2\n> ```\n\nAfter.")
        let code = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        let bars = try DrawnPixels(drawing: view).rows(inColumn: 2)
        XCTAssertEqual(bars.count, 1)
        XCTAssertGreaterThan(CGFloat(bars[0].count), code.frame.height - 12, "as tall as the code block's line")
        XCTAssertLessThanOrEqual(CGFloat(bars[0].lowerBound), code.frame.minY + 1)
    }

    func testB7_AnAttachmentInsideAQuotedRangeCutsNoHoleInTheBar() throws {
        let view = hosted("placeholder")
        let text = NSMutableAttributedString(attributedString: TextViewFixtures.render("above\n\n```\ncode\n```\n\nbelow"))
        text.addAttribute(NSAttributedString.Key("senkoBlockquoteDepth"), value: 1, range: NSRange(location: 0, length: text.length))
        view.attributedText = text
        view.layoutIfNeeded()
        view.updateAttachmentViews()
        XCTAssertEqual(view.attachmentViews.count, 1)
        let bars = try DrawnPixels(drawing: view).rows(inColumn: 2)
        XCTAssertEqual(bars.count, 1)
        XCTAssertEqual(CGFloat(bars[0].lowerBound), lines(of: "above", in: view).minY, accuracy: 1.01)
        XCTAssertEqual(CGFloat(bars[0].upperBound + 1), lines(of: "below", in: view).maxY, accuracy: 1.01)
    }

    func testB6_TheBarColourIsTheThemes() throws {
        let view = hosted("> quoted line")
        let pixels = try DrawnPixels(drawing: view)
        let row = Int(lines(of: "quoted line", in: view).midY)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let colour = SelectableMarkdownTheme().blockquoteBarColor.resolvedColor(with: view.traitCollection)
        XCTAssertTrue(colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(alpha, 0.5, accuracy: 0.01)
        let expected = [red, green, blue].map { Int(($0 * alpha + (1 - alpha)) * 255) }
        for (seen, wanted) in zip(pixels.rgb(2, row), expected) {
            XCTAssertEqual(seen, wanted, accuracy: 3)
        }
        XCTAssertEqual(pixels.rgb(2, row), pixels.rgb(1, row))
        XCTAssertEqual(pixels.rgb(2, row), pixels.rgb(3, row))
    }

    // MARK: B3, RF4 direction

    func testRF4_ARightToLeftQuoteHasItsBarMirroredOnTheRight() throws {
        let view = hosted("> \(Self.arabic)\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        let row = Int(lines(of: Self.arabic, in: view).midY)
        XCTAssertEqual(pixels.columns(inRow: row), [356...358], "360 − 4 to 360 − 1")
    }

    func testRF4_NestedRightToLeftBarsStepInwardsFromTheRight() throws {
        let view = hosted("> > \(Self.arabic)\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        let row = Int(lines(of: Self.arabic, in: view).midY)
        XCTAssertEqual(pixels.columns(inRow: row), [343...345, 356...358])
    }

    func testRF4_EachParagraphOfAQuoteGoesByItsOwnDirection() throws {
        let view = hosted("> English line\n>\n> \(Self.arabic)\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        let english = Int(lines(of: "English line", in: view).midY)
        let arabic = Int(lines(of: Self.arabic, in: view).midY)
        XCTAssertEqual(pixels.columns(inRow: english), [1...3])
        XCTAssertEqual(pixels.columns(inRow: arabic), [356...358])
        XCTAssertEqual(pixels.rows(inColumn: 2).count, 1)
        XCTAssertEqual(pixels.rows(inColumn: 357).count, 1)
    }

    func testRF4_AnEnglishQuoteKeepsItsBarOnTheLeftInARightToLeftApp() throws {
        AppDirection.apply(.rightToLeft)
        let view = hosted("> English line\n\nAfter.")
        let pixels = try DrawnPixels(drawing: view)
        let row = Int(lines(of: "English line", in: view).midY)
        XCTAssertEqual(pixels.columns(inRow: row), [1...3])
    }

    func testB3_ANaturalParagraphFollowsTheViewsDirection() throws {
        func bar(_ direction: UISemanticContentAttribute) throws -> [ClosedRange<Int>] {
            let view = hosted("placeholder")
            view.semanticContentAttribute = direction
            let text = NSMutableAttributedString(string: "quoted", attributes: [
                .font: UIFont.systemFont(ofSize: 16.5),
                NSAttributedString.Key("senkoBlockquoteDepth"): 1,
            ])
            view.attributedText = text
            view.layoutIfNeeded()
            return try DrawnPixels(drawing: view).columns(inRow: 10)
        }
        XCTAssertEqual(try bar(.forceLeftToRight), [1...3])
        XCTAssertEqual(try bar(.forceRightToLeft), [356...358])
    }

    func testB1_OnlyWholeNumberDepthsAboveZeroCount() throws {
        let view = hosted("placeholder")
        let text = NSMutableAttributedString()
        let key = NSAttributedString.Key("senkoBlockquoteDepth")
        let font = UIFont.systemFont(ofSize: 16.5)
        text.append(NSAttributedString(string: "zero\n", attributes: [.font: font, key: 0]))
        text.append(NSAttributedString(string: "text\n", attributes: [.font: font, key: "1"]))
        text.append(NSAttributedString(string: "three", attributes: [.font: font, key: 3]))
        view.attributedText = text
        view.layoutIfNeeded()
        let pixels = try DrawnPixels(drawing: view)
        let three = lines(of: "three", in: view)
        XCTAssertEqual(pixels.columns(inRow: Int(three.midY)), [1...3, 14...16, 27...29])
        XCTAssertEqual(pixels.rows(inColumn: 2).count, 1)
        XCTAssertEqual(CGFloat(pixels.rows(inColumn: 2)[0].lowerBound), three.minY, accuracy: 1.01)
    }
}
