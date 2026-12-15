import UIKit
import XCTest
@testable import Senko

/// Task 7a fix round 1: values the person compares glyph by glyph (host-key fingerprints, the public key) are drawn
/// with character wrapping and hyphenation off, so a wrap never draws a "-" the value doesn't have.
@MainActor
final class CodeExactTextTests: XCTestCase {
    func testExactTextNeverHyphenates() throws {
        let fingerprint = "SHA256:JpmCQnaylH37qPdioWeZ3Vzfk0Kziy21v9qz+wmVSvU"
        for style in [UIFont.TextStyle.body, .footnote, .caption2] {
            let text = CodeExactText.attributed(fingerprint, textStyle: style, color: .black)
            XCTAssertEqual(text.string, fingerprint, "the drawn string is the value, nothing inserted")
            var covered = 0
            text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                guard let paragraph = value as? NSParagraphStyle else { return XCTFail("no paragraph style at \(range)") }
                XCTAssertEqual(paragraph.hyphenationFactor, 0, "hyphenation is off")
                XCTAssertEqual(paragraph.lineBreakMode, .byCharWrapping, "wraps between characters only")
                XCTAssertEqual(paragraph.baseWritingDirection, .leftToRight)
                covered += range.length
            }
            XCTAssertEqual(covered, text.length, "the whole value has the style")
            let font = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace), "monospaced")
        }
        XCTAssertEqual(CodeExactText.paragraphStyle.hyphenationFactor, 0)
    }

    /// Laid out narrow, the lines together are exactly the value: every break falls between two of its characters.
    func testNarrowLayoutBreaksBetweenCharactersOnly() {
        let key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1AF8PoQ4lakrcKp00bfrycmCzPLsSWjMDNVfEq9GYM senko-test"
        let storage = NSTextStorage(attributedString: CodeExactText.attributed(key, textStyle: .footnote, color: .black))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 120, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var lines: [String] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, _, _, glyphs, _ in
            let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            lines.append((key as NSString).substring(with: chars))
        }
        XCTAssertGreaterThan(lines.count, 3, "it wraps")
        XCTAssertEqual(lines.joined(), key)
        XCTAssertEqual(layout.numberOfGlyphs, (key as NSString).length, "no hyphen glyph was added")
    }
}
