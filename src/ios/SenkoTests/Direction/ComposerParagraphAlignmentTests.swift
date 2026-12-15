import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The composer aligns only the paragraphs an edit touches (and the neutral ones after them), not the whole text, on
/// every keystroke; the inherited direction still comes from the nearest strong paragraph before the edit.
@MainActor
final class ComposerParagraphAlignmentTests: XCTestCase {
    private static let arabic = "مرحبا"

    private func composer(_ text: String) -> PastableUITextView {
        let composer = PastableUITextView()
        composer.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        composer.semanticContentAttribute = .forceLeftToRight
        composer.replaceText(with: text)
        return composer
    }

    private func paragraphRange(_ composer: PastableUITextView, _ index: Int) -> NSRange {
        let text = composer.textStorage.string as NSString
        var location = 0
        for _ in 0..<index { location = NSMaxRange(text.paragraphRange(for: NSRange(location: location, length: 0))) }
        return text.paragraphRange(for: NSRange(location: location, length: 0))
    }

    private func style(_ composer: PastableUITextView, paragraph index: Int) -> NSParagraphStyle? {
        composer.textStorage.attribute(.paragraphStyle, at: paragraphRange(composer, index).location, effectiveRange: nil)
            as? NSParagraphStyle
    }

    /// Edit `index`'s paragraph: type `insert` at its start.
    private func type(_ insert: String, atParagraph index: Int, in composer: PastableUITextView) {
        composer.selectedRange = NSRange(location: paragraphRange(composer, index).location, length: 0)
        composer.insertText(insert)
        composer.editedByUser()
    }

    /// A paragraph far from the edit keeps its style object untouched: a marker style set on it (an attribute-only
    /// change, which needs no aligning) survives a keystroke elsewhere, while the edited paragraph is aligned.
    func testEditingOneParagraphLeavesTheOthersUntouched() throws {
        let lines = (0..<200).map { $0 % 2 == 0 ? "Line \($0)" : "\(Self.arabic) \($0)" }
        let composer = composer(lines.joined(separator: "\n"))
        let far = paragraphRange(composer, 150)
        let marker = NSMutableParagraphStyle()
        marker.alignment = .center
        composer.textStorage.addAttribute(.paragraphStyle, value: marker, range: far)
        let untouched = (0..<200).filter { $0 != 10 && $0 != 150 }.map { style(composer, paragraph: $0) }

        type(Self.arabic + " ", atParagraph: 10, in: composer)

        XCTAssertTrue(style(composer, paragraph: 150) === marker, "a paragraph far from the edit was re-aligned")
        let edited = try XCTUnwrap(style(composer, paragraph: 10))
        XCTAssertEqual(edited.alignment, .right)
        XCTAssertEqual(edited.baseWritingDirection, .rightToLeft)
        let after = (0..<200).filter { $0 != 10 && $0 != 150 }.map { style(composer, paragraph: $0) }
        XCTAssertTrue(zip(untouched, after).allSatisfy { $0 === $1 }, "untouched paragraphs kept identical style objects")

        // A change of the view's direction re-aligns everything (the marker goes).
        composer.semanticContentAttribute = .forceRightToLeft
        composer.editedByUser()
        XCTAssertFalse(style(composer, paragraph: 150) === marker)
        XCTAssertEqual(style(composer, paragraph: 150)?.alignment, .left, "Line 150 reads left to right")
    }

    /// A neutral paragraph typed into after a strong one inherits from the nearest strong paragraph before it, even
    /// across blank and numeric paragraphs.
    func testNeutralEditInheritsFromTheNearestStrongParagraphBefore() {
        let composer = composer("Hello\n\(Self.arabic)\n\n12")
        type("3", atParagraph: 3, in: composer)
        XCTAssertEqual(style(composer, paragraph: 3)?.alignment, .right)
        XCTAssertEqual(style(composer, paragraph: 3)?.baseWritingDirection, .rightToLeft)
    }

    /// Changing a strong paragraph's direction carries to the neutral paragraphs after it, up to the next strong one.
    func testDirectionChangeCarriesToTheNeutralParagraphsAfter() {
        let composer = composer("Hello\n123\n\nWorld\n456")
        XCTAssertEqual(style(composer, paragraph: 1)?.alignment, .left)
        type(Self.arabic + " ", atParagraph: 0, in: composer)
        // "مرحبا Hello" now reads right to left, and so do "123" and the blank line after it.
        XCTAssertEqual(style(composer, paragraph: 0)?.alignment, .right)
        XCTAssertEqual(style(composer, paragraph: 1)?.alignment, .right)
        XCTAssertEqual(style(composer, paragraph: 2)?.alignment, .right)
        XCTAssertEqual(style(composer, paragraph: 3)?.alignment, .left)
        XCTAssertEqual(style(composer, paragraph: 4)?.alignment, .left)
    }

    /// Return in the middle of a paragraph splits it; the new paragraph reads by its own text.
    func testSplittingAParagraphAlignsBothHalves() {
        let composer = composer("\(Self.arabic) Hello")
        composer.selectedRange = NSRange(location: (Self.arabic as NSString).length + 1, length: 0)
        composer.insertText("\n")
        composer.editedByUser()
        XCTAssertEqual(style(composer, paragraph: 0)?.alignment, .right)
        XCTAssertEqual(style(composer, paragraph: 1)?.alignment, .left)
    }

    /// The in-place scan agrees with the string one, surrogate pairs included (𝐀 is a strong left-to-right letter
    /// outside the BMP).
    func testInPlaceScanMatchesTheStringScan() {
        for text in ["", "123", "Hello", Self.arabic, "12 \(Self.arabic)", "😀 𝐀", "😀 \(Self.arabic)", "\u{200F}x"] {
            XCTAssertEqual(ContentDirection.of(text as NSString, in: NSRange(location: 0, length: (text as NSString).length)),
                           ContentDirection.of(text), text)
        }
        XCTAssertEqual(ContentDirection.of("Hi \(Self.arabic)" as NSString, in: NSRange(location: 3, length: 5)), .rightToLeft)
    }
}
