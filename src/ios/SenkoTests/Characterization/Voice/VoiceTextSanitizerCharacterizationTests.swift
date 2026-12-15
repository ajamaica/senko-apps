import XCTest
@testable import Senko

/// Voice spec §9.3 / §17.3 G10: reply text → speakable text. Replaces the
/// OpenMinis `VoiceTextSanitizerTests` with black-box input/output pairs.
final class VoiceTextSanitizerCharacterizationTests: XCTestCase {

    private func s(_ text: String) -> String { VoiceTextSanitizer.sanitize(text) }

    /// The link phrase is always Chinese today (R6c): "<host> 的链接", or "链接".
    private let linkSuffix = " 的链接"

    func testEmphasisMarkersAreUnwrapped() {
        XCTAssertEqual(s("**bold** and _it_ read_image_file"), "bold and it read_image_file")
        XCTAssertEqual(s("__strong__ *em* ~~gone~~"), "strong em gone")
    }

    func testSnakeCaseIdentifiersSurvive() {
        XCTAssertEqual(s("call read_image_file now"), "call read_image_file now")
        XCTAssertEqual(s("use snake_case_name and __init__ here"), "use snake_case_name and init here")
        XCTAssertEqual(s("set MAX_RETRY_COUNT"), "set MAX_RETRY_COUNT")
    }

    func testUnderscoresNotBetweenWordCharactersAreDropped() {
        XCTAssertEqual(s("_private value"), "private value")
        XCTAssertEqual(s("value_ end"), "value end")
        XCTAssertEqual(s("a ___ b"), "a b")
    }

    func testInlineCodeIsUnwrappedFencedCodeDropped() {
        XCTAssertEqual(s("run `ls -la` please"), "run ls -la please")
        XCTAssertEqual(s("before\n```swift\nlet x = 1\n```\nafter"), "before\n\nafter", "the block's line breaks remain")
        XCTAssertEqual(s("use `read_image_file`"), "use read_image_file")
    }

    func testLineLeadingMarkdownIsRemoved() {
        XCTAssertEqual(s("# Title\n- item"), "Title\nitem")
        XCTAssertEqual(s("### Deep\n> quoted\n* star\n+ plus\n1. one\n2) two"), "Deep\nquoted\nstar\nplus\none\ntwo")
        XCTAssertEqual(s("   - indented bullet"), "indented bullet")
    }

    func testTablesAndRules() {
        XCTAssertEqual(s("|a|b|\n|-|-|"), "a b")
        XCTAssertEqual(s("above\n---\nbelow"), "above\n\nbelow", "a rule becomes an empty line")
    }

    func testUnwrappedTableRulesAndURLCellBoundaries() {
        XCTAssertEqual(s("a | b\n--- | ---\n1 | 2"), "a b\n\n1 2")
        XCTAssertEqual(s("a | b\n: : | : :\n1 | 2"), "a b\n\n1 2")
        XCTAssertEqual(s("a | b\n\t---\t | \t---\t\n1 | 2"), "a b\n--- ---\n1 2")
        XCTAssertEqual(s("| https://a.com/x|next |"), "a.com" + linkSuffix + " next")
        XCTAssertEqual(s("|before|https://a.com/x||next|last|"), "before a.com" + linkSuffix + " next last")
    }

    func testParagraphBreaksAndTabIndentedMarkers() {
        XCTAssertEqual(s("Para.\n\n- word\nTail."), "Para.\n\nword\nTail.")
        XCTAssertEqual(s("Para.\n\n### word\nTail."), "Para.\n\nword\nTail.")
        XCTAssertEqual(s("Para.\n\n\t- word\nTail."), "Para.\n\n- word\nTail.")
        XCTAssertEqual(s("Para.\n\n\t# word\nTail."), "Para.\n\n# word\nTail.")
    }

    func testRuleOrderingAndLineEndingWhitespace() {
        XCTAssertEqual(s("Before.\n\n\n\n--- | ---\nAfter."), "Before.\n\nAfter.")
        XCTAssertEqual(s("a | b\n--- | ___\n1 | 2"), "a b\n---\n1 2")
        XCTAssertEqual(s("__- item__\nAfter."), "item\nAfter.")
        XCTAssertEqual(s("x |\r\n y"), "x \r\ny")
        XCTAssertEqual(s("x |\r y"), "x \r y")
        XCTAssertEqual(s("x\u{00A0}\n\u{00A0}y"), "x\u{00A0}\n\u{00A0}y")
    }

    func testLinksBecomeTheirDescriptionOrALinkPhrase() {
        XCTAssertEqual(s("see [docs](https://www.apple.com/x)"), "see docs")
        XCTAssertEqual(s("![chart](https://example.com/c.png) here"), "chart here")
        XCTAssertEqual(s("[](https://www.apple.com/x)"), "apple.com" + linkSuffix)
        XCTAssertEqual(s("https://www.apple.com/x"), "apple.com" + linkSuffix)
        XCTAssertEqual(s("open http://example.org:8080/a?b=c now"), "open example.org" + linkSuffix + " now")
    }

    func testEmojiAndSymbolsBecomeSpaces() {
        XCTAssertEqual(s("ok ✅🔥 done"), "ok done")
        XCTAssertEqual(s("go → there"), "go there")
        XCTAssertEqual(s("flag 🇯🇵 keycap 1\u{FE0F}\u{20E3}"), "flag keycap 1")
        XCTAssertEqual(s("box ─│ drawing"), "box drawing")
    }

    func testCJKAndAccentedTextIsKept() {
        XCTAssertEqual(s("你好，世界！"), "你好，世界！")
        XCTAssertEqual(s("café naïve"), "café naïve")
    }

    func testWhitespaceIsCollapsedAndTrimmed() {
        XCTAssertEqual(s("  a  \t b  \n   c  "), "a b\nc")
        XCTAssertEqual(s(""), "")
        XCTAssertEqual(s("**  **"), "")
    }
}
