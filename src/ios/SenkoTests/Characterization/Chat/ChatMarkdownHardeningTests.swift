import UIKit
import XCTest
@testable import Senko

/// Malformed and hostile input for the chat Markdown and math pipeline: nothing traps,
/// overflows the stack or takes unbounded time.
@MainActor
final class ChatMarkdownHardeningTests: XCTestCase {

    /// Depth of the deepest container in a block tree (a paragraph counts as one level).
    nonisolated private static func depth(_ blocks: [BlockNode]) -> Int {
        blocks.map { block -> Int in
            switch block {
            case .blockquote(let children): return 1 + Self.depth(children)
            case .bulletedList(_, let items), .numberedList(_, _, let items): return 1 + (items.map { Self.depth($0.children) }.max() ?? 0)
            case .taskList(_, let items): return 1 + (items.map { Self.depth($0.children) }.max() ?? 0)
            default: return 1
            }
        }.max() ?? 0
    }

    func testDeeplyNestedQuotesParseOffMainWithoutOverflow() {
        let markdown = String(repeating: ">", count: 20_000) + " deep text"
        let parsed = expectation(description: "parsed on a background thread")
        DispatchQueue.global().async {
            let content = MarkdownContent(prepareMarkdownForRender(markdown))
            XCTAssertLessThanOrEqual(Self.depth(content.blocks), 64)
            parsed.fulfill()
        }
        wait(for: [parsed], timeout: 30)
    }

    func testDeepNestingKeepsItsTextAsAFlattenedParagraph() {
        let blocks = MarkdownContent(String(repeating: "> ", count: 200) + "keep me").blocks
        func texts(_ blocks: [BlockNode]) -> [String] {
            blocks.flatMap { block -> [String] in
                switch block {
                case .blockquote(let children): return texts(children)
                case .paragraph(let inlines): return inlines.compactMap { if case .text(let t) = $0 { t } else { nil } }
                default: return []
                }
            }
        }
        XCTAssertEqual(texts(blocks), ["keep me"])
    }

    func testDeeplyNestedEmphasisAndLinksDoNotOverflow() {
        let emphasis = String(repeating: "*a ", count: 5_000) + String(repeating: "a*", count: 5_000)
        let links = String(repeating: "[", count: 5_000) + "x" + String(repeating: "](u)", count: 5_000)
        XCTAssertFalse(MarkdownContent(prepareMarkdownForRender(emphasis)).blocks.isEmpty)
        XCTAssertFalse(MarkdownContent(prepareMarkdownForRender(links)).blocks.isEmpty)
    }

    func testHugeNumbersAndUnbalancedMarkup() {
        _ = MarkdownContent(prepareMarkdownForRender("99999999999999999999999) item\n123456789012. x"))
        _ = MarkdownContent(prepareMarkdownForRender("**" + String(repeating: "`", count: 3_000) + "~~x~~ [a](b(c(d"))
        _ = MarkdownContent(prepareMarkdownForRender("```\nunclosed fence **x**\n| a |"))
        let tail = splitStreamingTableTail("|")
        XCTAssertEqual(tail.prefix, "")
        XCTAssertEqual(tail.plainSuffix, "|")
    }

    func testGiantTableParsesAndSplitsTheStreamingTail() {
        var table = "| a | b | c |\n|---|:-:|--:|\n"
        for row in 0..<5_000 { table += "| \(row) | x | y |\n" }
        let content = MarkdownContent(prepareMarkdownForRender(table))
        guard case .table(let alignments, let rows)? = content.blocks.first else { return XCTFail("no table") }
        XCTAssertEqual(alignments, [.none, .center, .right])
        XCTAssertEqual(rows.count, 5_001)
        let (prefix, suffix) = splitStreamingTableTail(table + "| 5000 | x")
        XCTAssertEqual(prefix, table)
        XCTAssertEqual(suffix, "| 5000 | x")
    }

    func testMathRejectsUnusableFontSizesInsteadOfTrapping() {
        for size in [CGFloat.nan, .infinity, -.infinity, 0, -5, 1e12] {
            XCTAssertNil(SwiftMathRenderer.render(latex: "x", displayMode: false, fontSize: size))
            XCTAssertNil(SwiftMathRenderer.renderFallback(latex: "x", displayMode: false, fontSize: size))
        }
    }

    func testFallbackHandlesDeepAndUnbalancedScriptsInBoundedSpace() throws {
        let deep = String(repeating: "x^{", count: 20_000) + "y" + String(repeating: "}", count: 20_000)
        let unbalanced = String(repeating: "a^{", count: 20_000)
        for latex in [deep, unbalanced] {
            let result = try XCTUnwrap(SwiftMathRenderer.renderFallback(latex: latex, displayMode: true, fontSize: 17))
            XCTAssertLessThanOrEqual(result.size.height, 2_002)
            XCTAssertLessThanOrEqual(result.size.width, 604)
        }
    }

    func testOversizedFormulaFallsBackToABoundedBitmap() throws {
        let long = String(repeating: "x+", count: 6_000) + "x"
        XCTAssertNil(SwiftMathRenderer.render(latex: long, displayMode: false, fontSize: 17))
        let fallback = try XCTUnwrap(SwiftMathRenderer.renderFallback(latex: long, displayMode: false, fontSize: 17))
        XCTAssertLessThanOrEqual(fallback.size.width, 2_004)
        XCTAssertLessThanOrEqual(fallback.size.height, 202)
    }

    func testHugeAppendSkipsTheFadeWithoutColouringAnything() {
        let words = String(repeating: "word ", count: 200_000)
        let storage = NSTextStorage(string: words, attributes: [.foregroundColor: UIColor.red])
        let animator = TextFadeAnimator(requestRedraw: {})
        animator.scheduleAnimation(for: NSRange(location: 0, length: storage.length), in: storage)
        let color = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        XCTAssertEqual(color, .red)
        animator.cancelAll()
    }

    /// The §0.3.2 gate for this pipeline: a 10K-character reply with prose, CJK emphasis, a
    /// table, strikethrough and math, streamed in 40-character chunks. Every update runs the
    /// renderer's main-thread path (table tail, prep, parse) well under 250 ms.
    func testStreamingA10KReplyStaysUnderTheHangBudget() {
        let section = """
        ## 第1节 **"标题"**提醒 and $E = mc^2$ inline

        Prose with ~~old~~ text, 41797~~42810, `code`, 1) item, • bullet and [a link](https://x.y/(z)).

        $$\\sum_{i=1}^{n} \\frac{a_i}{b_i} \\leq \\sqrt{x^2 + y^2}$$

        | col | **value** | note |
        |:----|:---------:|-----:|
        | a   | 1         | ✓    |
        | b   | 2         | 中文 |

        ```swift
        let x = "| not a table |"
        ```


        """
        var reply = ""
        while reply.count < 10_000 { reply += section }
        let chars = Array(reply)
        var worst = 0.0
        var end = 0
        while end < chars.count {
            end = min(chars.count, end + 40)
            let text = String(chars[..<end])
            let start = CFAbsoluteTimeGetCurrent()
            let (prefix, _) = splitStreamingTableTail(text)
            _ = MarkdownContent(prepareMarkdownForRender(prefix))
            worst = max(worst, CFAbsoluteTimeGetCurrent() - start)
            // Let the run loop turn between updates, as streaming does, so the app's hang
            // detector times single updates rather than the whole loop.
            RunLoop.current.run(until: Date())
        }
        print("[StreamingBudget] slowest update \(Int(worst * 1000)) ms over \(chars.count) characters")
        XCTAssertLessThan(worst, 0.25, "slowest streamed update took \(Int(worst * 1000)) ms")
    }
}
