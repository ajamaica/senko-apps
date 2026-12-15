import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// User and model text reads in its own direction, paragraph by paragraph, whatever the app's direction: SwiftUI leaves
/// through `readsInOwnDirection(_:)`, TextKit text (chat replies, the composer) through
/// `alignParagraphsToContent(otherwise:)`. Rendered pixels and laid-out glyphs, not just attributes.
@MainActor
final class ContentWritingDirectionTests: XCTestCase {
    private let width: CGFloat = 300
    private static let arabic = "مرحبا"

    private var snapshot: DirectionStateSnapshot?

    override func setUp() async throws {
        snapshot = DirectionStateSnapshot()
    }

    override func tearDown() async throws {
        snapshot?.restore()
    }

    // MARK: SwiftUI

    /// Evidence for SenkoHomeTaskFlow: SwiftUI mirrors a custom `Layout`'s placements in right-to-left, so a layout that
    /// flips its own x as well puts its items back on the left.
    func testCustomLayoutPlacementsMirrorInRightToLeft() throws {
        let view = PlaceAtMinX { Color.red.frame(width: 10, height: 10) }.frame(width: width, height: 10)
        XCTAssertEqual(try extent(render(view, direction: .leftToRight), rows: 0..<10, isTarget: Self.isRed), 0...9)
        XCTAssertEqual(try extent(render(view, direction: .rightToLeft), rows: 0..<10, isTarget: Self.isRed), 290...299)
    }

    /// Each paragraph aligns to its own start: in a right-to-left app, an English line under a long Arabic one starts
    /// on the left; in a left-to-right app, an Arabic line over a long English one starts on the right.
    func testEachParagraphAlignsToItsOwnStart() throws {
        let english = try lines("Hi\n\(Self.arabic) \(Self.arabic) \(Self.arabic) \(Self.arabic)", direction: .rightToLeft)
        XCTAssertLessThan(english.top.lowerBound, 5, "English line starts on the left")
        XCTAssertLessThan(english.top.upperBound, english.bottom.upperBound - 100)

        let arabic = try lines("\(Self.arabic)\nHello there my good friend", direction: .leftToRight)
        XCTAssertGreaterThan(arabic.top.lowerBound, arabic.bottom.lowerBound + 100, "Arabic line starts on the right")
        XCTAssertEqual(Double(arabic.top.upperBound), Double(arabic.bottom.upperBound), accuracy: 3)
    }

    /// User bubbles (`OwnDirectionParagraphs`), RTL tour (2026-11-09): a bubble that opens with a long Arabic paragraph, in a right-to-left app, with a short
    /// English paragraph after it (with or without a blank line): the English one starts on the left edge of the text.
    func testEnglishParagraphAfterArabicStartsOnTheLeft() throws {
        let long = "\(Self.arabic) \(Self.arabic) \(Self.arabic) \(Self.arabic)"
        for separator in ["\n", "\n\n"] {
            let text = long + separator + "Hi there."
            let image = try render(OwnDirectionParagraphs(text: text).font(.system(size: 20)).foregroundStyle(.black)
                .fixedSize(), direction: .rightToLeft)
            let third = image.height / 3
            let top = try XCTUnwrap(extent(image, rows: 0..<third, isTarget: Self.isDark))
            let bottom = try XCTUnwrap(extent(image, rows: image.height - third..<image.height, isTarget: Self.isDark))
            XCTAssertLessThan(bottom.lowerBound, top.lowerBound + 5,
                              "English should start where the text box starts: \(bottom) vs \(top), \(separator.debugDescription)")
            XCTAssertLessThan(bottom.upperBound, top.upperBound - 40, "English should not sit on the right")
        }
    }

    /// Without the modifier the same text aligns to the app's start, which is what it fixes.
    func testWithoutItParagraphsFollowTheApp() throws {
        let image = try render(Text(verbatim: "Hi\n\(Self.arabic) \(Self.arabic) \(Self.arabic) \(Self.arabic)")
            .font(.system(size: 20)).foregroundStyle(.black).fixedSize(), direction: .rightToLeft)
        let top = try XCTUnwrap(extent(image, rows: 0..<image.height / 2, isTarget: Self.isDark))
        XCTAssertGreaterThan(top.lowerBound, 100, "English line starts on the right, under the app's direction")
    }

    /// A full-width leaf (`frame(maxWidth:alignment: .leading)` before the modifier) sits on its text's start edge; text
    /// with no strong character keeps the surrounding direction.
    func testFullWidthLeafSitsOnItsTextsStartEdge() throws {
        func leaf(_ text: String, _ direction: LayoutDirection) throws -> ClosedRange<Int> {
            let view = Text(verbatim: text).font(.system(size: 20)).foregroundStyle(.black)
                .frame(maxWidth: .infinity, alignment: .leading)
                .readsInOwnDirection(text)
                .frame(width: width)
            let image = try render(view, direction: direction)
            return try XCTUnwrap(extent(image, rows: 0..<image.height, isTarget: Self.isDark))
        }
        XCTAssertGreaterThan(try leaf(Self.arabic, .leftToRight).lowerBound, 200)
        XCTAssertLessThan(try leaf("Hello", .rightToLeft).upperBound, 100)
        XCTAssertGreaterThan(try leaf("42", .rightToLeft).lowerBound, 200)
        XCTAssertLessThan(try leaf("42", .leftToRight).upperBound, 100)
    }

    // MARK: TextKit

    /// Evidence for the explicit pass: TextKit lays a `.natural` Arabic paragraph out on the left in a left-to-right
    /// (English) test host, even in a view forced right-to-left. Alignment follows the system language, not content.
    /// Assumes the test host runs in a left-to-right language (the simulator's English default); under an Arabic or
    /// Hebrew host language `.natural` would resolve to the right and this evidence would not hold.
    func testNaturalParagraphsDoNotAlignByContent() {
        let view = textView(NSAttributedString(string: Self.arabic, attributes: [.font: UIFont.systemFont(ofSize: 16)]))
        view.semanticContentAttribute = .forceRightToLeft
        XCTAssertLessThan(glyphBounds(view, of: Self.arabic).minX, 10)
    }

    func testAlignParagraphsToContentSetsEachParagraphsDirection() throws {
        let style = NSMutableParagraphStyle()
        style.headIndent = 13
        let string = NSMutableAttributedString(string: "\(Self.arabic)\nHello\n123",
                                               attributes: [.font: UIFont.systemFont(ofSize: 16), .paragraphStyle: style])
        string.alignParagraphsToContent(otherwise: .rightToLeft)
        func paragraph(at index: Int) throws -> NSParagraphStyle {
            try XCTUnwrap(string.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)
        }
        XCTAssertEqual(try paragraph(at: 0).baseWritingDirection, .rightToLeft)
        XCTAssertEqual(try paragraph(at: 0).alignment, .right)
        XCTAssertEqual(try paragraph(at: 6).baseWritingDirection, .leftToRight)
        XCTAssertEqual(try paragraph(at: 6).alignment, .left)
        XCTAssertEqual(try paragraph(at: 12).baseWritingDirection, .leftToRight, "no strong character: continues Hello")
        XCTAssertEqual(try paragraph(at: 12).headIndent, 13, "other paragraph attributes are kept")
        XCTAssertEqual(style.alignment, .natural, "the caller's style object is copied, not changed")

        let view = textView(string)
        XCTAssertGreaterThan(glyphBounds(view, of: Self.arabic).minX, 200)
        XCTAssertLessThan(glyphBounds(view, of: "Hello").minX, 20)
        XCTAssertLessThan(glyphBounds(view, of: "123").minX, 20)
    }

    /// A paragraph with no strong character continues the nearest earlier paragraph's direction; the fallback applies
    /// only before the first strong paragraph.
    func testNeutralParagraphsContinueThePreviousDirection() throws {
        let string = NSMutableAttributedString(string: "123\n\(Self.arabic)\n😀\n\nHello\n42",
                                               attributes: [.font: UIFont.systemFont(ofSize: 16)])
        string.alignParagraphsToContent(otherwise: .leftToRight)
        let text = string.string as NSString
        func direction(_ needle: String) throws -> NSWritingDirection {
            let at = text.range(of: needle).location
            return try XCTUnwrap(string.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)
                .baseWritingDirection
        }
        XCTAssertEqual(try direction("123"), .leftToRight, "before any strong paragraph: the fallback")
        XCTAssertEqual(try direction(Self.arabic), .rightToLeft)
        XCTAssertEqual(try direction("😀"), .rightToLeft, "emoji continues the Arabic paragraph")
        XCTAssertEqual(try direction("\n\nHello"), .rightToLeft, "the blank line too")
        XCTAssertEqual(try direction("Hello"), .leftToRight)
        XCTAssertEqual(try direction("42"), .leftToRight)

        XCTAssertEqual(string.paragraphDirection(at: text.range(of: "😀").location, otherwise: .leftToRight), .rightToLeft)
        XCTAssertEqual(string.paragraphDirection(at: 0, otherwise: .rightToLeft), .rightToLeft)
        XCTAssertEqual(NSAttributedString(string: "\(Self.arabic)\n").paragraphDirection(at: 6, otherwise: .leftToRight),
                       .rightToLeft, "the empty paragraph after a trailing line break")
        XCTAssertEqual(NSAttributedString(string: "").paragraphDirection(at: 0, otherwise: .rightToLeft), .rightToLeft)
    }

    /// In a reply, an emoji-only paragraph and a quote holding only an emoji stay on the Arabic side.
    func testNeutralReplyParagraphsStayOnTheArabicSide() {
        let view = SelectableMarkdownTextView()
        view.frame = CGRect(x: 0, y: 0, width: width, height: 300)
        view.attributedText = MarkdownNSRenderer(baseFontSize: 16.5)
            .render(blocks: MarkdownContent("\(Self.arabic)\n\n12345").blocks)
        layOut(view)
        XCTAssertGreaterThan(glyphBounds(view, of: "12345").minX, 200)
    }

    /// A chat reply: an Arabic paragraph sits on the right and an English one on the left, in a left-to-right app and in
    /// a right-to-left one.
    func testChatReplyParagraphsAlignByTheirOwnText() {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            AppDirection.apply(direction)
            let view = SelectableMarkdownTextView()
            view.frame = CGRect(x: 0, y: 0, width: width, height: 300)
            view.attributedText = MarkdownNSRenderer(baseFontSize: 16.5)
                .render(blocks: MarkdownContent("\(Self.arabic)\n\nHello there\n\n- \(Self.arabic)").blocks)
            layOut(view)
            XCTAssertGreaterThan(glyphBounds(view, of: Self.arabic).minX, 200, "\(direction)")
            XCTAssertLessThan(glyphBounds(view, of: "Hello").minX, 20, "\(direction)")
            XCTAssertGreaterThan(glyphBounds(view, of: Self.arabic, backwards: true).minX, 200, "list item, \(direction)")
        }
    }

    /// A quote's bar is drawn on its paragraph's start edge: the right for an Arabic quote, the left for an English one.
    func testQuoteBarSitsOnTheQuotesStartEdge() throws {
        func barColumns(_ markdown: String) throws -> (left: Bool, right: Bool) {
            let view = SelectableMarkdownTextView()
            view.frame = CGRect(x: 0, y: 0, width: width, height: 60)
            view.attributedText = MarkdownNSRenderer(baseFontSize: 16.5).render(blocks: MarkdownContent(markdown).blocks)
            layOut(view)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
                UIColor.white.setFill()
                context.fill(view.bounds)
                view.draw(view.bounds)
            }
            let pixels = try DirectionPixels(try XCTUnwrap(image.cgImage))
            func painted(_ x: Int) -> Bool {
                (0..<pixels.height).contains { y in pixels.rgb(x: x, y: y).map { $0.0 < 250 || $0.1 < 250 || $0.2 < 250 } ?? false }
            }
            return (painted(2), painted(Int(width) - 3))
        }
        let arabic = try barColumns("> \(Self.arabic)")
        XCTAssertFalse(arabic.left)
        XCTAssertTrue(arabic.right)
        let english = try barColumns("> Hello")
        XCTAssertTrue(english.left)
        XCTAssertFalse(english.right)
    }

    /// The composer aligns each paragraph by its own text after a replacement and after typing.
    func testComposerParagraphsAlignByTheirOwnText() {
        let composer = PastableUITextView()
        composer.frame = CGRect(x: 0, y: 0, width: width, height: 200)
        composer.replaceText(with: "\(Self.arabic)\nHello")
        layOut(composer)
        XCTAssertGreaterThan(glyphBounds(composer, of: Self.arabic).minX, 200)
        XCTAssertLessThan(glyphBounds(composer, of: "Hello").minX, 20)

        composer.replaceText(with: "Hi")
        composer.selectedRange = NSRange(location: 2, length: 0)
        composer.insertText("\n\(Self.arabic)")
        composer.editedByUser()
        layOut(composer)
        XCTAssertGreaterThan(glyphBounds(composer, of: Self.arabic).minX, 200)
        XCTAssertLessThan(glyphBounds(composer, of: "Hi").minX, 20)
    }

    /// The caret on the empty line after Return continues the paragraph above (right for Arabic); an emptied field
    /// takes the app's direction, as the placeholder does.
    func testComposerCaretOnAnEmptyLineFollowsItsParagraph() throws {
        let composer = PastableUITextView()
        composer.frame = CGRect(x: 0, y: 0, width: width, height: 200)
        composer.replaceText(with: Self.arabic)
        composer.selectedRange = NSRange(location: (Self.arabic as NSString).length, length: 0)
        composer.insertText("\n")
        composer.editedByUser()
        layOut(composer)
        let style = try XCTUnwrap(composer.typingAttributes[.paragraphStyle] as? NSParagraphStyle)
        XCTAssertEqual(style.alignment, .right)
        XCTAssertEqual(style.baseWritingDirection, .rightToLeft)
        XCTAssertGreaterThan(composer.caretRect(for: composer.endOfDocument).minX, 200)

        composer.semanticContentAttribute = .forceRightToLeft
        composer.replaceText(with: "")
        let empty = try XCTUnwrap(composer.typingAttributes[.paragraphStyle] as? NSParagraphStyle)
        XCTAssertEqual(empty.alignment, .right, "an empty field follows the app (right-to-left here)")
        composer.semanticContentAttribute = .forceLeftToRight
        composer.replaceText(with: "")
        XCTAssertEqual((composer.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.alignment, .left)
    }

    /// The placeholder sits on the app's start edge whatever its own words (RTL tour: an English hint sat on the left).
    func testComposerPlaceholderFollowsTheApp() {
        let composer = PastableUITextView()
        composer.frame = CGRect(x: 0, y: 0, width: width, height: 100)
        composer.setPlaceholder("Ask Senko…", lines: 1)
        composer.semanticContentAttribute = .forceRightToLeft
        composer.layoutIfNeeded()
        composer.setNeedsLayout(); composer.layoutIfNeeded()
        XCTAssertEqual(composer.placeholderLabel.textAlignment, .right)
        composer.semanticContentAttribute = .forceLeftToRight
        composer.setNeedsLayout(); composer.layoutIfNeeded()
        XCTAssertEqual(composer.placeholderLabel.textAlignment, .left)
    }

    // MARK: Helpers

    func testRectFromStartEdge() {
        let rect = CGRect(x: 1, y: 5, width: 3, height: 10)
        XCTAssertEqual(rect.fromStartEdge(width: 100, startsOnRight: false), rect)
        XCTAssertEqual(rect.fromStartEdge(width: 100, startsOnRight: true), CGRect(x: 96, y: 5, width: 3, height: 10))
    }

    func testWritingDirectionStartsOnRight() {
        XCTAssertTrue(NSWritingDirection.rightToLeft.startsOnRight(otherwise: .leftToRight))
        XCTAssertFalse(NSWritingDirection.leftToRight.startsOnRight(otherwise: .rightToLeft))
        XCTAssertTrue(NSWritingDirection.natural.startsOnRight(otherwise: .rightToLeft))
        XCTAssertFalse(NSWritingDirection.natural.startsOnRight(otherwise: .leftToRight))
    }

    func testLayoutDirectionFromUIKit() {
        XCTAssertEqual(LayoutDirection(UIUserInterfaceLayoutDirection.rightToLeft), .rightToLeft)
        XCTAssertEqual(LayoutDirection(UIUserInterfaceLayoutDirection.leftToRight), .leftToRight)
    }

    func testAppDirectionRemembersTheAppliedDirection() {
        AppDirection.apply(.rightToLeft)
        XCTAssertEqual(AppDirection.current, .rightToLeft)
        AppDirection.apply(.leftToRight)
        XCTAssertEqual(AppDirection.current, .leftToRight)
    }

    // MARK: Harness

    private struct PlaceAtMinX: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            CGSize(width: proposal.width ?? 0, height: 10)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(width: 10, height: 10)) }
        }
    }

    /// Dark-pixel extents of a two-line text's top and bottom line.
    private func lines(_ text: String, direction: LayoutDirection) throws -> (top: ClosedRange<Int>, bottom: ClosedRange<Int>) {
        let view = Text(verbatim: text).font(.system(size: 20)).foregroundStyle(.black)
            .readsInOwnDirection(text)
            .fixedSize()
        let image = try render(view, direction: direction)
        let half = image.height / 2
        return (try XCTUnwrap(extent(image, rows: 0..<half, isTarget: Self.isDark)),
                try XCTUnwrap(extent(image, rows: half..<image.height, isTarget: Self.isDark)))
    }

    private func textView(_ string: NSAttributedString) -> UITextView {
        let view = UITextView(usingTextLayoutManager: false)
        view.textContainer.lineFragmentPadding = 0
        view.frame = CGRect(x: 0, y: 0, width: width, height: 200)
        view.attributedText = string
        layOut(view)
        return view
    }

    private func layOut(_ view: UITextView) {
        view.layoutIfNeeded()
        view.layoutManager.ensureLayout(for: view.textContainer)
    }

    /// Where TextKit drew `text`'s glyphs, in text-container coordinates.
    private func glyphBounds(_ view: UITextView, of text: String, backwards: Bool = false) -> CGRect {
        let range = (view.textStorage.string as NSString).range(of: text, options: backwards ? .backwards : [])
        let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
    }

    private func render<V: View>(_ view: V, direction: LayoutDirection) throws -> CGImage {
        let renderer = ImageRenderer(content: view.background(Color.white).environment(\.layoutDirection, direction))
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage)
    }

    private func extent(_ image: CGImage, rows: Range<Int>, isTarget: (UInt8, UInt8, UInt8) -> Bool) throws -> ClosedRange<Int>? {
        let pixels = try DirectionPixels(image)
        var low = Int.max, high = Int.min
        for y in rows {
            for x in 0..<pixels.width {
                if let p = pixels.rgb(x: x, y: y), isTarget(p.0, p.1, p.2) { low = min(low, x); high = max(high, x) }
            }
        }
        return low <= high ? low...high : nil
    }

    nonisolated private static func isRed(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { r > 200 && g < 80 && b < 80 }
    nonisolated private static func isDark(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { r < 120 && g < 120 && b < 120 }
}

final class OwnDirectionParagraphsTests: XCTestCase {
    func testNeutralParagraphsContinueThePreviousOne() {
        let parts = OwnDirectionParagraphs.paragraphs("42\nمرحبا\n\nHello\n123", otherwise: .leftToRight)
        XCTAssertEqual(parts.map(\.text), ["42", "مرحبا", "", "Hello", "123"])
        XCTAssertEqual(parts.map(\.direction), [.leftToRight, .rightToLeft, .rightToLeft, .leftToRight, .leftToRight])
        XCTAssertEqual(OwnDirectionParagraphs.paragraphs("42", otherwise: .rightToLeft).map(\.direction), [.rightToLeft])
    }
}
