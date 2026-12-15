import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class MarkdownMathExtractorTests: XCTestCase {
    private typealias Span = MarkdownMathExtractor.MathSpan
    private func extract(_ text: String) -> [Span] { MarkdownMathExtractor.extract(from: text).1 }
    private func marker(_ id: Int) -> String { "\u{FFFC}MATH\(id)\u{FFFC}" }
    private func span(_ id: Int = 0, _ body: String = "x", display: Bool = false) -> Span {
        Span(placeholder: marker(id), latex: body, isBlock: display)
    }
    private func restore(_ nodes: [BlockNode], _ spans: [Span]) -> [BlockNode] {
        MarkdownMathExtractor.restore(blocks: nodes, spans: spans)
    }

    func testAllDelimitersAndStablePlaceholderOrder() {
        let result = MarkdownMathExtractor.extract(from: "$x$ \\(y\\) $$z^2$$ \\[a+b\\]")
        XCTAssertEqual(result.0, (0..<4).map(marker).joined(separator: " "))
        XCTAssertEqual(result.1.map(\.latex), ["x", "y", "z^2", "a+b"])
        XCTAssertEqual(result.1.map(\.isBlock), [false, false, true, true])
        XCTAssertEqual(result.1.map(\.placeholder), (0..<4).map(marker))
    }

    func testBracketClosersInsideCodeAreExcluded() {
        XCTAssertEqual(extract("\\[a `\\]` b\\]").map(\.latex), ["a `\\]` b"])
        XCTAssertEqual(extract("\\(a `\\)` b\\)").map(\.latex), ["a `\\)` b"])
        XCTAssertTrue(extract("\\[a\n```\n\\]\n```").isEmpty)
    }

    func testDollarClosersInsideCodeAreExcluded() {
        XCTAssertEqual(extract("$$a^2 `$$` b$$").map(\.latex), ["a^2 `$$` b"])
        XCTAssertTrue(extract("$$\n```\n$$\n```").isEmpty)
        XCTAssertEqual(extract("$a `$` b$").map(\.latex), ["a `$` b"])
    }

    func testBacktickRunsMustMatchWidth() {
        XCTAssertEqual(extract("``a` $x$`` $q$").map(\.latex), ["q"])
        XCTAssertEqual(extract("`` $x$ ` unmatched").map(\.latex), ["x"])
        XCTAssertEqual(extract("` unmatched $x$").map(\.latex), ["x"])
    }

    func testFenceCloserMayBeWiderAndCarryTrailingText() {
        let text = "```swift\n$x$\n```` trailing $z$\n$y$\n~~~\n$q$\n~~~~\n$r$"
        XCTAssertEqual(extract(text).map(\.latex), ["y", "r"])
        XCTAssertTrue(extract("```\n$x$").isEmpty)
        XCTAssertTrue(extract("  ```\n$x$\n```").isEmpty)
    }

    func testCarriageReturnAndCRLFContracts() {
        XCTAssertTrue(extract("```\na\r```\n$x$\n").isEmpty)
        XCTAssertTrue(extract("```\r\n$x$\r\n```").isEmpty)
        XCTAssertEqual(extract("$x\r\ny$").map(\.latex), ["x\r\ny"])
        XCTAssertTrue(extract("$x\ny$").isEmpty)
    }

    func testCurrencyAndEscapedDollarsStayLiteral() {
        XCTAssertTrue(extract("cost $5 and $10.99; \\$x").isEmpty)
        XCTAssertTrue(extract("$5$").isEmpty)
        XCTAssertTrue(extract("$ x$").isEmpty)
        XCTAssertTrue(extract("$x $").isEmpty)
        XCTAssertEqual(extract("$x$ $π$ $xy$ $x+y$").map(\.latex), ["x", "π", "xy", "x+y"])
    }

    func testEscapedNewlinesAndUnicodeRemainCharacters() {
        XCTAssertEqual(extract("$a\\\nb$").map(\.latex), ["a\\\nb"])
        XCTAssertEqual(extract("$e\u{301}$").map(\.latex), ["e\u{301}"])
        XCTAssertTrue(extract("$²$").isEmpty)
        XCTAssertEqual(extract("$∫$").map(\.latex), ["∫"])
    }

    func testTablePipesRejectColumnArtifactsButAcceptAbsoluteValues() {
        XCTAssertTrue(extract("| 月付 | $20|$ **3** |").isEmpty)
        XCTAssertTrue(extract("$a|b$").isEmpty)
        XCTAssertTrue(extract("$|x |$").isEmpty)
        XCTAssertEqual(extract("$|x|$ $\\|v\\|$").map(\.latex), ["|x|", "\\|v\\|"])
    }

    func testMultilineDisplayNeedsGlyphsAndNoInteriorBlankLines() {
        XCTAssertEqual(extract("$$\n1 + 2 = 3\n$$").map(\.latex), ["\n1 + 2 = 3\n"])
        XCTAssertFalse(extract("$$plain\nprose$$").contains(where: \.isBlock))
        XCTAssertFalse(extract("$$a^2\n\nb$$").contains(where: \.isBlock))
        XCTAssertFalse(extract("$$\n\n$$").contains(where: \.isBlock))
        XCTAssertEqual(extract("$$plain prose$$").map(\.latex), ["plain prose"])
    }

    func testQuotesAreStrippedBeforeDisplayValidation() {
        XCTAssertEqual(extract("> $$\n> E = mc^2\n> $$").map(\.latex), ["\nE = mc^2\n"])
        XCTAssertEqual(MarkdownMathExtractor.stripBlockquoteMarkers("\n   > a\n> b\n"), "\na\nb\n")
        XCTAssertEqual(MarkdownMathExtractor.stripBlockquoteMarkers("\n> a\nbare\n"), "\n> a\nbare\n")
        XCTAssertEqual(MarkdownMathExtractor.stripBlockquoteMarkers("\n    > a"), "\n    > a")
        XCTAssertEqual(MarkdownMathExtractor.stripBlockquoteMarkers("> a"), "> a")
    }

    func testFailedDisplayCandidateDoesNotSkipToLaterCloser() {
        XCTAssertEqual(extract("$$plain\nprose$$ x^2 $$").filter(\.isBlock).map(\.latex), [" x^2 "])
    }

    func testIncompleteDelimitersSurviveWithoutSpans() {
        for source in ["\\[", "\\(", "$", "$x", "$$x", "`", "``", "\\$"] {
            let result = MarkdownMathExtractor.extract(from: source)
            XCTAssertEqual(result.0, source)
            XCTAssertTrue(result.1.isEmpty)
        }
    }

    func testSingleDisplayMathPromotesThroughWhitespaceAndBreaks() {
        let nodes: [BlockNode] = [.paragraph(content: [.text(" \t\(marker(0)) "), .softBreak, .lineBreak])]
        XCTAssertEqual(restore(nodes, [span(display: true)]), [.mathBlock(content: "x")])
        XCTAssertEqual(restore([.paragraph(content: [.text("\n\(marker(0))")])], [span(display: true)]),
                       [.paragraph(content: [.text("\n"), .inlineMath("x")])])
    }

    func testPromotionUsesBodySharedWithAnyDisplaySpan() {
        XCTAssertEqual(restore([.paragraph(content: [.text(marker(0))])],
                               [span(), span(1, display: true)]), [.mathBlock(content: "x")])
    }

    func testMixedDisplayMathStaysInlineInsideParagraph() {
        XCTAssertEqual(restore([.paragraph(content: [.text("before \(marker(0)) after")])], [span(display: true)]),
                       [.paragraph(content: [.text("before "), .inlineMath("x"), .text(" after")])])
    }

    func testRestoresAllInlineContainersButLeavesCodeAndHTMLLiteral() {
        let literal: InlineNode = .text(marker(0))
        let nodes: [InlineNode] = [.emphasis(children: [literal]), .strong(children: [literal]),
            .strikethrough(children: [literal]), .link(destination: marker(0), children: [literal]),
            .image(source: marker(0), children: [literal]), .code(marker(0)), .html(marker(0))]
        let expected: [InlineNode] = [.emphasis(children: [.inlineMath("x")]), .strong(children: [.inlineMath("x")]),
            .strikethrough(children: [.inlineMath("x")]), .link(destination: marker(0), children: [.inlineMath("x")]),
            .image(source: marker(0), children: [.inlineMath("x")]), .code(marker(0)), .html(marker(0))]
        XCTAssertEqual(restore([.heading(level: 3, content: nodes)], [span()]), [.heading(level: 3, content: expected)])
    }

    func testRestoresNestedListsQuotesAndTables() {
        let input: [BlockNode] = [.paragraph(content: [.text(marker(0))])]
        let output: [BlockNode] = [.mathBlock(content: "x")]
        func wrap(_ children: [BlockNode]) -> [BlockNode] {
            [.blockquote(children: children), .bulletedList(isTight: false, items: [.init(children: children)]),
             .numberedList(isTight: true, start: 7, items: [.init(children: children)]),
             .taskList(isTight: false, items: [.init(isCompleted: true, children: children)])]
        }
        XCTAssertEqual(restore(wrap(input), [span(display: true)]), wrap(output))
        XCTAssertEqual(restore([.table(columnAlignments: [.center], rows: [.init(cells: [.init(content: [.text(marker(0))])])])],
                               [span(display: true)]),
                       [.table(columnAlignments: [.center], rows: [.init(cells: [.init(content: [.inlineMath("x")])])])])
    }

    func testOpaqueBlocksRemainUnchanged() {
        let nodes: [BlockNode] = [.codeBlock(fenceInfo: "latex", content: marker(0)), .htmlBlock(content: marker(0)),
                                 .mathBlock(content: marker(0)), .thematicBreak]
        XCTAssertEqual(restore(nodes, [span(display: true)]), nodes)
    }

    func testUnknownMarkersAndEmptyTextNodes() {
        let nodes: [BlockNode] = [.paragraph(content: [.text(""), .text(marker(99)), .text(marker(0))])]
        XCTAssertEqual(restore(nodes, [span()]), [.paragraph(content: [.text(marker(99)), .inlineMath("x")])])
        XCTAssertEqual(restore([.paragraph(content: [.text("")])], []), [.paragraph(content: [])])
    }

    func testPlaceholderWithCombiningMarkRemainsLiteral() {
        let text = marker(0) + "\u{301}"
        XCTAssertEqual(restore([.paragraph(content: [.text(text)])], [span()]), [.paragraph(content: [.text(text)])])
        XCTAssertEqual(restore([.paragraph(content: [.text("😀\(marker(0))😀")])], [span()]),
                       [.paragraph(content: [.text("😀"), .inlineMath("x"), .text("😀")])])
    }

    func testCustomPlaceholderNamesRemainLiteral() {
        let custom = Span(placeholder: "[custom.*]", latex: "z", isBlock: false)
        XCTAssertEqual(restore([.paragraph(content: [.text("a[custom.*]b[custom.zz]")])], [custom]),
                       [.paragraph(content: [.text("a"), .inlineMath("z"), .text("b[custom.zz]")])])
    }

    func testManyDistinctSpansRestoreInOrder() {
        let spans = (0..<500).map { span($0, "x^\($0)") }
        let input = spans.reversed().map(\.placeholder).joined()
        XCTAssertEqual(restore([.paragraph(content: [.text(input)])], spans),
                       [.paragraph(content: spans.reversed().map { .inlineMath($0.latex) })])
    }
}
