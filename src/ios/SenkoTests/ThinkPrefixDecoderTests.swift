import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class ThinkPrefixDecoderTests: XCTestCase {
    func testPlainContentIsVerbatimIncludingWhitespaceAndInlineTags() {
        var parser = ThinkPrefixDecoder()
        XCTAssertEqual(parser.consume(" \n").visible, "")
        XCTAssertEqual(parser.consume("hello <think>literal</think>  ").visible, " \nhello <think>literal</think>  ")
        XCTAssertEqual(parser.consume("  ").visible, "  ")
        XCTAssertEqual(parser.finishTurn().visible, "")
    }
    func testEverySingleSplitOfThinkPrefixAndCloseTag() {
        let input = " \n<think>reasoning 🧠</think> \nanswer! \t"
        let chars = Array(input)
        for split in 0...chars.count {
            var parser = ThinkPrefixDecoder()
            let a = parser.consume(String(chars[..<split]))
            let b = parser.consume(String(chars[split...]))
            let c = parser.finishTurn()
            XCTAssertEqual(a.thinking + b.thinking + c.thinking, "reasoning 🧠", "split \(split)")
            XCTAssertEqual(a.visible + b.visible + c.visible, "answer!", "split \(split)")
        }
    }
    func testCharacterFragmentsPreserveInteriorWhitespace() {
        var parser = ThinkPrefixDecoder(), thinking = "", visible = ""
        for ch in "<think>a</think> \tfirst \n second \n" {
            let part = parser.consume(String(ch)); thinking += part.thinking; visible += part.visible
        }
        let tail = parser.finishTurn(); thinking += tail.thinking; visible += tail.visible
        XCTAssertEqual(thinking, "a")
        XCTAssertEqual(visible, "first \n second")
    }
    func testThinkingDeltaRetainsTheSameEightCharacterTail() {
        var parser = ThinkPrefixDecoder()
        XCTAssertEqual(parser.consume("<think>123456789").thinking, "1")
        XCTAssertEqual(parser.consume("0").thinking, "2")
        let end = parser.consume("</think>done")
        XCTAssertEqual(end.thinking, "34567890")
        XCTAssertEqual(end.visible, "done")
    }
    func testUnclosedThinkingAndFinishAreIdempotent() {
        var parser = ThinkPrefixDecoder()
        let a = parser.consume("<think>123456789")
        let b = parser.finishTurn()
        XCTAssertEqual(a.thinking + b.thinking, "123456789")
        XCTAssertEqual(b.visible, "")
        XCTAssertEqual(parser.finishTurn().thinking, "")
    }
    func testPartialPrefixBecomesVisibleAtFinishOrToolBoundary() {
        for text in [" \n", "<", "<thin", " <think"] {
            var a = ThinkPrefixDecoder(), b = ThinkPrefixDecoder()
            XCTAssertEqual(a.consume(text).visible, ""); XCTAssertEqual(b.consume(text).visible, "")
            XCTAssertEqual(a.finishTurn().visible, text)
            XCTAssertEqual(b.resolveAtToolBoundary().visible, text)
            XCTAssertEqual(b.consume("<think>literal").visible, "<think>literal")
        }
    }
    func testEmptyToolBoundaryDoesNotCommitPrefixDecision() {
        var parser = ThinkPrefixDecoder()
        XCTAssertEqual(parser.resolveAtToolBoundary().visible, "")
        XCTAssertEqual(parser.consume("<think>a</think>b").thinking, "a")
    }
    func testToolBoundaryDoesNotFlushThinkingOrTrailingBodyWhitespace() {
        var parser = ThinkPrefixDecoder()
        XCTAssertEqual(parser.consume("<think>short").thinking, "")
        XCTAssertEqual(parser.resolveAtToolBoundary().thinking, "")
        XCTAssertEqual(parser.consume("</think> body ").visible, "body")
        XCTAssertEqual(parser.resolveAtToolBoundary().visible, "")
        XCTAssertEqual(parser.consume("next").visible, " next")
    }
    func testOnlyOneLeadingSectionIsSpecial() {
        var parser = ThinkPrefixDecoder()
        let part = parser.consume("<think>a</think><think>b</think>")
        XCTAssertEqual(part.thinking, "a")
        XCTAssertEqual(part.visible, "<think>b</think>")
    }
    func testMismatchedPrefixIsLiteral() {
        for input in ["<Think>body", "<thinking>", "<thinkx>", "</think>", "text"] {
            var parser = ThinkPrefixDecoder()
            let part = parser.consume(input)
            XCTAssertEqual(part.thinking, "")
            XCTAssertEqual(part.visible + parser.finishTurn().visible, input)
        }
    }
}
