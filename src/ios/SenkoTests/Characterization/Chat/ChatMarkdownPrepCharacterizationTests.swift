import XCTest
@testable import Senko

/// Chat spec part C (§C.4, §C.5, test gaps C.12 1–10): goldens for the
/// Markdown preprocessing pipeline that runs on every streamed update, and
/// for the node tree the parser hands the Senko renderer.
///
/// Expected strings are exact. U+200B is spelled out as `zw` below.
final class ChatMarkdownPrepCharacterizationTests: XCTestCase {

    private let zw = "\u{200B}"

    // MARK: - prepareMarkdownForRender

    func testBlankLineIsInsertedAfterATableFollowedByProse() {
        XCTAssertEqual(prepareMarkdownForRender("| a |\n|---|\n| 1 |\nAfter."),
                       "| a |\n|---|\n| 1 |\n\nAfter.")
        XCTAssertEqual(prepareMarkdownForRender("x | y\nprose"), "x | y\nprose",
                       "a line that does not start with a pipe is not a table line")
        XCTAssertEqual(prepareMarkdownForRender("| a |\n\nAfter."), "| a |\n\nAfter.")
        XCTAssertEqual(prepareMarkdownForRender("| a |"), "| a |", "single line is unchanged")
    }

    func testTableInsideAFenceIsUntouched() {
        XCTAssertEqual(prepareMarkdownForRender("```\n| a |\nx\n```"), "```\n| a |\nx\n```")
        XCTAssertEqual(prepareMarkdownForRender("~~~\n| a |\nx\n~~~"), "~~~\n| a |\nx\n~~~")
    }

    func testListMarkersAreNormalised() {
        XCTAssertEqual(prepareMarkdownForRender("1) one\n2) two"), "1. one\n2. two")
        XCTAssertEqual(prepareMarkdownForRender("  2)   bar"), "  2. bar")
        XCTAssertEqual(prepareMarkdownForRender("• a\n· b\n● c"), "- a\n- b\n- c")
        XCTAssertEqual(prepareMarkdownForRender("text 1) here"), "text 1) here")
        XCTAssertEqual(prepareMarkdownForRender("```\n1) code\n```"), "```\n1) code\n```")
    }

    func testCJKEmphasisPairsGetZeroWidthSpaces() {
        XCTAssertEqual(prepareMarkdownForRender("建一个**\"标题\"**提醒"),
                       "建一个**\(zw)\"标题\"\(zw)**提醒")
        XCTAssertEqual(prepareMarkdownForRender("**要点：**内容"), "**要点：\(zw)**内容")
    }

    func testCJKEmphasisFixIsIdempotent() {
        for input in ["建一个**\"标题\"**提醒", "**要点：**内容", "a **b** c"] {
            let once = prepareMarkdownForRender(input)
            XCTAssertEqual(prepareMarkdownForRender(once), once, input)
        }
    }

    func testEmphasisThatAlreadyParsesOrCannotPairIsUnchanged() {
        for input in ["**bold** x", "2**8", "a ** b", "`**\"x\"**`", "[l](http://a/**\"b\"**)", "\\**\"x\"**"] {
            XCTAssertEqual(prepareMarkdownForRender(input), input, input)
        }
    }

    func testStrikethroughBetweenTwoNonBoundariesIsEscaped() {
        XCTAssertEqual(prepareMarkdownForRender("41797~~42810"), "41797\\~\\~42810")
        XCTAssertEqual(prepareMarkdownForRender("x~~y~~z"), "x\\~\\~y\\~\\~z")
    }

    /// R-C4: the rule is "either neighbour is a boundary keeps it", not
    /// "both sides whitespace". `see ~~old~~.` must stay a real strikethrough.
    func testStrikethroughNextToABoundaryIsKept() {
        for input in ["a ~~b~~ c", "see ~~old~~.", "`a~~b`", "~~~\na~~b\n~~~", "~~x~~"] {
            XCTAssertEqual(prepareMarkdownForRender(input), input, input)
        }
    }

    func testPlainTextPassesThroughByteIdentical() {
        let input = "Hello, world.\n\nSecond paragraph with `code` and *em*."
        XCTAssertEqual(prepareMarkdownForRender(input), input)
    }

    // MARK: - splitStreamingTableTail

    func testStreamingTableTailSplit() {
        let full = splitStreamingTableTail("| a | b |\n|---|---|\n| 1 | 2")
        XCTAssertEqual(full.prefix, "| a | b |\n|---|---|\n")
        XCTAssertEqual(full.plainSuffix, "| 1 | 2")

        let terminated = splitStreamingTableTail("x\n")
        XCTAssertEqual(terminated.prefix, "x\n")
        XCTAssertEqual(terminated.plainSuffix, "")

        let noPipes = splitStreamingTableTail("no pipes")
        XCTAssertEqual(noPipes.prefix, "no pipes")
        XCTAssertEqual(noPipes.plainSuffix, "")

        let oneLine = splitStreamingTableTail("a|b")
        XCTAssertEqual(oneLine.prefix, "")
        XCTAssertEqual(oneLine.plainSuffix, "a|b")

        let lastLineWithoutPipe = splitStreamingTableTail("| a |\nplain")
        XCTAssertEqual(lastLineWithoutPipe.prefix, "| a |\nplain")
        XCTAssertEqual(lastLineWithoutPipe.plainSuffix, "")
    }

    // MARK: - Parser (MarkdownContent)

    private func inlines(_ markdown: String) -> [InlineNode] {
        guard case .paragraph(let content)? = MarkdownContent(markdown).blocks.first else { return [] }
        return content
    }

    private func containsStrikethrough(_ nodes: [InlineNode]) -> Bool {
        nodes.contains { if case .strikethrough = $0 { return true } else { return false } }
    }

    func testSingleTildeNeverStrikesThroughButDoubleDoes() {
        XCTAssertFalse(containsStrikethrough(inlines("a ~b~ c")))
        XCTAssertEqual(inlines("a ~~b~~ c"), [.text("a "), .strikethrough(children: [.text("b")]), .text(" c")])
    }

    func testTaskListMixesCompletedAndPlainItems() {
        let blocks = MarkdownContent("- [x] done\n- todo").blocks
        XCTAssertEqual(blocks.count, 1)
        guard case .taskList(_, let items)? = blocks.first else {
            return XCTFail("expected a task list, got \(blocks)")
        }
        XCTAssertEqual(items.map(\.isCompleted), [true, false])
        XCTAssertEqual(items.map(\.children), [[.paragraph(content: [.text("done")])],
                                               [.paragraph(content: [.text("todo")])]])
    }

    func testTableAlignmentsAndRows() {
        let blocks = MarkdownContent("|l|c|r|\n|:-|:-:|-:|\n|1|2|3|").blocks
        guard case .table(let alignments, let rows)? = blocks.first else {
            return XCTFail("expected a table, got \(blocks)")
        }
        XCTAssertEqual(alignments, [.left, .center, .right])
        XCTAssertEqual(rows.count, 2, "header row comes first and counts as a row")
        XCTAssertEqual(rows[0].cells.map(\.content), [[.text("l")], [.text("c")], [.text("r")]])
        XCTAssertEqual(rows[1].cells.map(\.content), [[.text("1")], [.text("2")], [.text("3")]])

        guard case .table(let plain, _)? = MarkdownContent("|a|\n|-|\n|1|").blocks.first else {
            return XCTFail("expected a table")
        }
        XCTAssertEqual(plain, [RawTableColumnAlignment.none])
    }

    func testNumberedListStartHeadingAndCodeBlock() {
        guard case .numberedList(_, let start, let items)? = MarkdownContent("3. a\n4. b").blocks.first else {
            return XCTFail("expected a numbered list")
        }
        XCTAssertEqual(start, 3)
        XCTAssertEqual(items.count, 2)

        XCTAssertEqual(MarkdownContent("### Title").blocks, [.heading(level: 3, content: [.text("Title")])])
        XCTAssertEqual(MarkdownContent("```swift\nx\n```").blocks, [.codeBlock(fenceInfo: "swift", content: "x\n")])
        XCTAssertEqual(MarkdownContent("```\ny\n```").blocks, [.codeBlock(fenceInfo: "", content: "y\n")])
    }

    func testBlockAndInlineMappingGolden() {
        let md = "> quote\n\n- a\n- b\n\n---\n\nA *em* **st** `c` [l](http://x.y) ![i](p.png)  \nnext\nsoft"
        let blocks = MarkdownContent(md).blocks
        XCTAssertEqual(blocks, [
            .blockquote(children: [.paragraph(content: [.text("quote")])]),
            .bulletedList(isTight: true, items: [
                RawListItem(children: [.paragraph(content: [.text("a")])]),
                RawListItem(children: [.paragraph(content: [.text("b")])]),
            ]),
            .thematicBreak,
            .paragraph(content: [
                .text("A "), .emphasis(children: [.text("em")]), .text(" "),
                .strong(children: [.text("st")]), .text(" "), .code("c"), .text(" "),
                .link(destination: "http://x.y", children: [.text("l")]), .text(" "),
                .image(source: "p.png", children: [.text("i")]), .text(""), .lineBreak,
                .text("next"), .softBreak, .text("soft"),
            ]),
        ])
    }

    func testMathNodesComeOnlyFromTheMathRestoreStep() {
        let blocks = MarkdownContent("Inline $x^2$ here\n\n$$\na^2+b\n$$").blocks
        XCTAssertTrue(blocks.contains { if case .mathBlock = $0 { return true } else { return false } },
                      "display math becomes a mathBlock: \(blocks)")
        guard case .paragraph(let content)? = blocks.first else { return XCTFail("\(blocks)") }
        XCTAssertTrue(content.contains(.inlineMath("x^2")), "\(content)")
        // A display body without any TeX glyph stays text.
        XCTAssertFalse(MarkdownContent("$$\na+b\n$$").blocks.contains { if case .mathBlock = $0 { return true } else { return false } })
    }
}
