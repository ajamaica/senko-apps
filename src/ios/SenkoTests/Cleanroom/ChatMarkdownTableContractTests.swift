import UIKit
import XCTest
@testable import Senko

/// Contract for the chat table attachment and its cell views, written against
/// `docs/cleanroom/ios/chat-markdown-table.md`. Test names carry the rule ids of
/// that spec. Everything is measured with a 16 pt base font; sizes are points.
@MainActor
final class ChatMarkdownTableContractTests: XCTestCase {
    private let theme = SelectableMarkdownTheme(baseFontSize: 16)
    private var savedNarrowest: CGFloat = 380
    private var windows: [UIWindow] = []

    override func setUp() async throws {
        savedNarrowest = TableAttachment.narrowestRealWidth
        TableAttachment.narrowestRealWidth = 380
    }

    override func tearDown() async throws {
        TableAttachment.narrowestRealWidth = savedNarrowest
        for window in windows { window.isHidden = true }
        windows = []
    }

    // MARK: Fixtures

    private func cell(_ nodes: [InlineNode]) -> RawTableCell { RawTableCell(content: nodes) }

    private func row(_ texts: [String]) -> RawTableRow {
        RawTableRow(cells: texts.map { RawTableCell(content: $0.isEmpty ? [] : [.text($0)]) })
    }

    private func table(_ rows: [[String]], alignments: [RawTableColumnAlignment]? = nil,
                       fontSize: CGFloat = 16) -> TableAttachment {
        TableAttachment(alignments: alignments ?? (rows.first ?? []).map { _ in .none }, rows: rows.map(row),
                        theme: SelectableMarkdownTheme(baseFontSize: fontSize))
    }

    /// One column: a header "H" and one body cell holding `nodes`.
    private func oneCell(_ nodes: [InlineNode]) -> TableAttachment {
        TableAttachment(alignments: [.none], rows: [row(["H"]), RawTableRow(cells: [cell(nodes)])], theme: theme)
    }

    private func small() -> TableAttachment { table([["A", "B"], ["1", "2"]]) }

    private func twelveColumns(first: String = "C1") -> TableAttachment {
        table([[first] + (2...12).map { "C\($0)" }, (1...12).map(String.init)])
    }

    private let longText = Array(repeating: "word", count: 60).joined(separator: " ")
    private let boldText = "Bold text that is quite long indeed for one line"

    // MARK: View access

    @MainActor private struct Built {
        let wrapper: UIView
        let scroll: TableScrollView
        let stack: UIStackView
        var rows: [UIView] { stack.arrangedSubviews }
    }

    private func build(_ attachment: TableAttachment, width: CGFloat) throws -> Built {
        let wrapper = attachment.makeView(width: width)
        let scroll = try XCTUnwrap(TableAttachment.tableScrollView(in: wrapper))
        let stack = try XCTUnwrap(scroll.subviews.compactMap { $0 as? UIStackView }.first)
        return Built(wrapper: wrapper, scroll: scroll, stack: stack)
    }

    private func isCell(_ view: UIView) -> Bool { view is TableCellLabel || view is TableCellTextView }
    private func cells(_ row: UIView) -> [UIView] { row.subviews.filter(isCell) }
    private func lines(_ row: UIView) -> [UIView] { row.subviews.filter { !isCell($0) } }

    private func text(_ view: UIView) -> NSAttributedString {
        if let label = view as? TableCellLabel { return label.selectableAttributedText ?? NSAttributedString() }
        return (view as? UITextView)?.attributedText ?? NSAttributedString()
    }

    private func bodyText(_ attachment: TableAttachment, width: CGFloat = 300) throws -> NSAttributedString {
        let built = try build(attachment, width: width)
        return text(try XCTUnwrap(cells(built.rows[1]).first))
    }

    private func attribute<T>(_ key: NSAttributedString.Key, _ string: NSAttributedString, at index: Int = 0) -> T? {
        string.attribute(key, at: index, effectiveRange: nil) as? T
    }

    private func rgba(_ color: UIColor?, style: UIUserInterfaceStyle = .light) -> [Int] {
        guard let color else { return [] }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 255).rounded()) }
    }

    private func assertRect(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                            accuracy: CGFloat = 0.01, _ note: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let close = abs(rect.minX - x) <= accuracy && abs(rect.minY - y) <= accuracy
            && abs(rect.width - width) <= accuracy && abs(rect.height - height) <= accuracy
        XCTAssertTrue(close, "\(note) got \(rect), expected (\(x), \(y), \(width), \(height))", file: file, line: line)
    }

    private func window(width: CGFloat = 390, style: UIUserInterfaceStyle = .light) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 800))
        window.overrideUserInterfaceStyle = style
        window.isHidden = false
        windows.append(window)
        return window
    }

    private func spin(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func bounds(_ attachment: TableAttachment, lineWidth: CGFloat, container: NSTextContainer? = nil) -> CGRect {
        attachment.attachmentBounds(for: container, proposedLineFragment: CGRect(x: 7, y: 9, width: lineWidth, height: 50),
                                    glyphPosition: CGPoint(x: 3, y: 4), characterIndex: 5)
    }

    private func tableAttachments(in text: NSAttributedString) -> [TableAttachment] {
        var found: [TableAttachment] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let table = value as? TableAttachment { found.append(table) }
        }
        return found
    }

    // MARK: S. What a table is made of

    func testS1_NewAttachmentState() {
        let attachment = small()
        XCTAssertEqual(attachment.alignments, [.none, .none])
        XCTAssertEqual(attachment.rows, [row(["A", "B"]), row(["1", "2"])])
        XCTAssertEqual(attachment.theme.baseFontSize, 16)
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1))
        XCTAssertFalse(attachment.needsViewRebuild)
        XCTAssertFalse(attachment.needsLayoutInvalidation)
        XCTAssertEqual(attachment.contentGeneration, 0)
        XCTAssertNil(attachment.preservedScrollOffset)
        XCTAssertNil(attachment.onOpenURL)
    }

    func testS2_ColumnCountComesFromAlignments() throws {
        let attachment = TableAttachment(alignments: [.none, .none],
                                         rows: [row(["A", "B", "extra"]), row(["only"])], theme: theme)
        let layout = attachment.computeLayout(for: 300)
        XCTAssertEqual(layout.columnWidths, [80, 220])
        XCTAssertEqual(attachment.plainText(), "A\tB\nonly")
        let built = try build(attachment, width: 300)
        XCTAssertEqual(cells(built.rows[0]).count, 2)
        XCTAssertEqual(cells(built.rows[1]).count, 1)
        XCTAssertEqual(lines(built.rows[1]).count, 1, "a short row gets a line only after the cells it has")
    }

    func testS3_MarkdownBecomesRowsColumnsAndAlignments() throws {
        let markdown = """
        | Name | Qty | Note |
        |:-----|:---:|-----:|
        | **Bold** |  | `code` |
        | [link](https://example.com) | 2 |
        """
        let rendered = renderMarkdownBlocks(MarkdownContent(markdown).blocks)
        let attachment = try XCTUnwrap(tableAttachments(in: rendered).first)
        XCTAssertEqual(attachment.alignments, [.left, .center, .right])
        XCTAssertEqual(attachment.rows.count, 3)
        XCTAssertEqual(attachment.rows[0], row(["Name", "Qty", "Note"]))
        XCTAssertEqual(attachment.rows[1].cells.map(\.content),
                       [[.strong(children: [.text("Bold")])], [], [.code("code")]])
        XCTAssertEqual(attachment.rows[2].cells.map(\.content),
                       [[.link(destination: "https://example.com", children: [.text("link")])], [.text("2")], []])
    }

    func testS4_StreamingKeepsOneAttachmentAndUpdatesIt() throws {
        let session = MarkdownRenderSession()
        let message = UUID()
        let head = "| A | B |\n|---|---|\n| 1 | 2 |\n"
        XCTAssertTrue(tableAttachments(in: session.render(blocks: MarkdownContent("| A | B |\n|--").blocks, messageId: message)).isEmpty,
                      "no table before the delimiter row is complete")
        let first = try XCTUnwrap(tableAttachments(in: session.render(blocks: MarkdownContent(head + "| 3").blocks, messageId: message)).first)
        XCTAssertEqual(first.rows, [row(["A", "B"]), row(["1", "2"]), row(["3", ""])])
        XCTAssertEqual(first.contentGeneration, 0)
        let second = try XCTUnwrap(tableAttachments(in: session.render(blocks: MarkdownContent(head + "| 3 | 4 |\n| 5").blocks, messageId: message)).first)
        XCTAssertTrue(first === second)
        XCTAssertEqual(second.rows, [row(["A", "B"]), row(["1", "2"]), row(["3", "4"]), row(["5", ""])])
        XCTAssertEqual(second.contentGeneration, 1)
        XCTAssertTrue(second.needsViewRebuild)
        XCTAssertEqual(second.plainText(), "A\tB\n1\t2\n3\t4\n5\t")
    }

    // MARK: L. Column widths and row heights

    func testL1_ColumnWidthIsTextWidthPlus44WithAFloorOf80() {
        let attachment = table([["Quantity ordered today", "B"], ["1", "A much longer body cell than the header"]])
        let layout = attachment.computeLayout(for: 200)
        XCTAssertEqual(layout.columnWidths, [220, 338])
        XCTAssertEqual(layout.tableWidth, 558)
        XCTAssertEqual(layout.width, 200)
    }

    func testL1_HeaderIsMeasuredSemiboldAndBodyRegular() {
        let header = table([["Quantity ordered"], ["x"]]).computeLayout(for: 40)
        let body = table([["x"], ["Quantity ordered"]]).computeLayout(for: 40)
        XCTAssertEqual(header.columnWidths, [173])
        XCTAssertEqual(body.columnWidths, [167])
    }

    func testL2_SpareWidthGoesToTheLastColumn() {
        let layout = small().computeLayout(for: 300)
        XCTAssertEqual(layout.columnWidths, [80, 220])
        XCTAssertEqual(layout.tableWidth, 300)
    }

    func testL2_WiderThanTheContainerKeepsItsOwnWidth() {
        let layout = twelveColumns().computeLayout(for: 300)
        XCTAssertEqual(layout.columnWidths, Array(repeating: 80, count: 12))
        XCTAssertEqual(layout.tableWidth, 960)
    }

    func testL3_RowHeightFloorIs36() {
        let layout = small().computeLayout(for: 300)
        XCTAssertEqual(layout.rowHeights, [36, 36])
    }

    func testL3_L5_AColumnStopsAtFiveContainerWidthsAndItsTextWraps() {
        let layout = table([["H"], [longText]]).computeLayout(for: 100)
        XCTAssertEqual(layout.columnWidths, [500])
        XCTAssertEqual(layout.tableWidth, 500)
        XCTAssertEqual(layout.rowHeights, [36, 131])
    }

    func testL3_LineBreakInACellMakesTheRowTaller() {
        let attachment = TableAttachment(alignments: [.none], rows: [
            row(["H"]), RawTableRow(cells: [cell([.text("one"), .lineBreak, .text("two"), .lineBreak, .text("three")])]),
        ], theme: theme)
        XCTAssertEqual(attachment.computeLayout(for: 300).rowHeights, [36, 74])
    }

    func testL4_TotalHeightIsRowsPlus2() {
        XCTAssertEqual(small().computeLayout(for: 300).totalHeight, 74)
        XCTAssertEqual(table([]).computeLayout(for: 300).totalHeight, 2)
    }

    func testL6_NoColumnsAndNoRows() {
        let noColumns = TableAttachment(alignments: [], rows: [row(["a"]), row(["b"])], theme: theme).computeLayout(for: 300)
        XCTAssertEqual(noColumns.columnWidths, [])
        XCTAssertEqual(noColumns.tableWidth, 300)
        XCTAssertEqual(noColumns.rowHeights, [36, 36])
        let noRows = TableAttachment(alignments: [.none, .none], rows: [], theme: theme).computeLayout(for: 300)
        XCTAssertEqual(noRows.columnWidths, [80, 220])
        XCTAssertEqual(noRows.rowHeights, [])
    }

    func testL7_RememberedLayoutsAnswerLikeAFreshMeasurement() {
        let attachment = table([["L7", "B"], ["1", "2"]])
        XCTAssertEqual(attachment.computeLayout(for: 300).columnWidths, [80, 220])
        XCTAssertEqual(attachment.computeLayout(for: 300).columnWidths, [80, 220])
        let wide = attachment.computeLayout(for: 600)
        XCTAssertEqual(wide.width, 600)
        XCTAssertEqual(wide.columnWidths, [80, 520])
        XCTAssertEqual(wide.tableWidth, 600)
        XCTAssertEqual(attachment.computeLayout(for: 300).tableWidth, 300)
        attachment.invalidateCachedLayoutForWidthChange()
        XCTAssertEqual(attachment.computeLayout(for: 450).columnWidths, [80, 370])
        XCTAssertEqual(table([["L7", "B"], ["1", "2"]]).computeLayout(for: 300).columnWidths, [80, 220])
        XCTAssertEqual(table([["L7", "B"], ["1", "2"]]).computeLayout(for: 600).tableWidth, 600)
    }

    func testL8_ATableWithTheTextOfAnEarlierOneIsDrawnWithItsSizesWhateverItsFormatting() throws {
        let plain = TableAttachment(alignments: [.none], rows: [row(["H"]), row([boldText])], theme: theme)
        XCTAssertEqual(plain.computeLayout(for: 120).rowHeights, [36, 36])
        let bold = oneCell([.strong(children: [.text(boldText)])])
        XCTAssertEqual(bold.computeLayout(for: 120).rowHeights, [36, 36], "alone it would be 55, see L10")
        XCTAssertEqual(bounds(bold, lineWidth: 121), CGRect(x: 0, y: 0, width: 120, height: 74))
        let built = try build(bold, width: 120)
        assertRect(built.rows[1].frame, 0, 36, 372, 36)
        let label = try XCTUnwrap(cells(built.rows[1]).first)
        XCTAssertEqual(label.frame.height, 38.5, accuracy: 0.75, "two lines of bold text in a one-line row")
    }

    func testL9_ALayoutForAnotherWidthThanTheOneOnScreenLeavesNoTrace() {
        let attachment = table([["L9", "B"], ["1", "2"]])
        XCTAssertEqual(attachment.computeLayout(for: 300, persist: false).tableWidth, 300)
        XCTAssertEqual(attachment.computeLayout(for: 360, persist: false).tableWidth, 360)
        XCTAssertEqual(table([["L9", "B"], ["1", "2"]]).computeLayout(for: 301).tableWidth, 301)
    }

    func testL10_ALongBoldCellWrapsBecauseWidthsAreMeasuredUnformatted() {
        let bold = oneCell([.strong(children: [.text(boldText)])])
        let layout = bold.computeLayout(for: 100)
        XCTAssertEqual(layout.columnWidths, [372])
        XCTAssertEqual(layout.rowHeights, [36, 55])
    }

    // MARK: B. The size the attachment reports

    func testB1_ReportsOnePointLessThanTheLineAndTheTableHeight() {
        let attachment = table([["B1", "B"], ["1", "2"]])
        XCTAssertEqual(bounds(attachment, lineWidth: 300.7), CGRect(x: 0, y: 0, width: 299, height: 74))
        XCTAssertEqual(attachment.computeLayout(for: 299).columnWidths, [80, 219])
    }

    func testB1_ATableWiderThanTheLineStillReportsTheLineWidth() {
        XCTAssertEqual(bounds(twelveColumns(), lineWidth: 301), CGRect(x: 0, y: 0, width: 300, height: 74))
    }

    func testB2_ALineOfOnePointOrLessReportsOneFloorRow() {
        let attachment = small()
        XCTAssertEqual(bounds(attachment, lineWidth: 1), CGRect(x: 0, y: 0, width: 1, height: 36))
        XCTAssertEqual(bounds(attachment, lineWidth: 0.5), CGRect(x: 0, y: 0, width: 0.5, height: 36))
        XCTAssertEqual(bounds(attachment, lineWidth: 0), CGRect(x: 0, y: 0, width: 0, height: 36))
        XCTAssertEqual(TableAttachment.narrowestRealWidth, 380)
        XCTAssertEqual(attachment.computeLayout(for: 360, persist: false).tableWidth, 360)
    }

    func testB3_AProbeReports32768WideAndTheHeightAtTheContainerWidth() {
        let attachment = table([["H"], [longText]])
        let container = NSTextContainer(size: CGSize(width: 101.6, height: 10_000_000))
        XCTAssertEqual(bounds(attachment, lineWidth: 10_000_000, container: container),
                       CGRect(x: 0, y: 0, width: 32_768, height: 169))
        XCTAssertEqual(attachment.computeLayout(for: 600, persist: false).tableWidth, 2450)
    }

    func testB3_AProbeWithoutAContainerWidthUsesTheLastNormalWidth() {
        let attachment = table([["H"], [longText]])
        XCTAssertEqual(bounds(attachment, lineWidth: 101), CGRect(x: 0, y: 0, width: 100, height: 169))
        XCTAssertEqual(bounds(attachment, lineWidth: 100_000), CGRect(x: 0, y: 0, width: 32_768, height: 169))
        let huge = NSTextContainer(size: CGSize(width: 100_000, height: 10))
        XCTAssertEqual(bounds(attachment, lineWidth: 100_000, container: huge), CGRect(x: 0, y: 0, width: 32_768, height: 169))
        let none = NSTextContainer(size: CGSize(width: 0, height: 10))
        XCTAssertEqual(bounds(attachment, lineWidth: 100_000, container: none), CGRect(x: 0, y: 0, width: 32_768, height: 169))
    }

    func testB3_AProbeNearTheWidthTheTableIsLaidOutForAnswersWithThatHeight() {
        let attachment = table([["H"], [longText]])
        XCTAssertEqual(bounds(attachment, lineWidth: 101), CGRect(x: 0, y: 0, width: 100, height: 169))
        let wider = NSTextContainer(size: CGSize(width: 121.5, height: 10_000_000))
        XCTAssertEqual(bounds(attachment, lineWidth: 10_000_000, container: wider),
                       CGRect(x: 0, y: 0, width: 32_768, height: 169), "120 is within a quarter of 100")
        let narrower = NSTextContainer(size: CGSize(width: 77, height: 10_000_000))
        XCTAssertEqual(bounds(attachment, lineWidth: 10_000_000, container: narrower),
                       CGRect(x: 0, y: 0, width: 32_768, height: 169), "76 is within a quarter of 100")
        let far = NSTextContainer(size: CGSize(width: 126, height: 10_000_000))
        XCTAssertEqual(bounds(attachment, lineWidth: 10_000_000, container: far),
                       CGRect(x: 0, y: 0, width: 32_768, height: 150), "125 is a quarter away: measured for 125")
    }

    func testB3_AProbeWithNothingElseUsesTheNarrowestWidthSeen() {
        let attachment = table([["H"], [longText]])
        XCTAssertEqual(bounds(attachment, lineWidth: 10_000_000), CGRect(x: 0, y: 0, width: 32_768, height: 93),
                       "380 wide: the column is 1900 and the text takes two lines")
        TableAttachment.narrowestRealWidth = 100
        XCTAssertEqual(bounds(attachment, lineWidth: 10_000_000), CGRect(x: 0, y: 0, width: 32_768, height: 169))
    }

    func testB3_JustUnderTheProbeLimitIsARealWidth() {
        let attachment = small()
        XCTAssertEqual(bounds(attachment, lineWidth: 99_999.5), CGRect(x: 0, y: 0, width: 99_998, height: 74))
    }

    func testB4_TheNarrowestWidthOnlyGoesDown() {
        XCTAssertEqual(TableAttachment.narrowestRealWidth, 380)
        _ = bounds(table([["B4", "B"], ["1", "2"]]), lineWidth: 500)
        XCTAssertEqual(TableAttachment.narrowestRealWidth, 380)
        _ = bounds(table([["B4", "B"], ["1", "2"]]), lineWidth: 250.9)
        XCTAssertEqual(TableAttachment.narrowestRealWidth, 249)
        _ = bounds(table([["B4", "B"], ["1", "2"]]), lineWidth: 300)
        XCTAssertEqual(TableAttachment.narrowestRealWidth, 249)
        _ = bounds(table([["B4", "B"], ["1", "2"]]), lineWidth: 10_000_000)
        XCTAssertEqual(TableAttachment.narrowestRealWidth, 249, "a probe does not count")
    }

    // MARK: U. Changing the content in place

    func testU1_TheSameContentChangesNothing() {
        let attachment = small()
        attachment.update(alignments: [.none, .none], rows: [row(["A", "B"]), row(["1", "2"])])
        XCTAssertFalse(attachment.needsViewRebuild)
        XCTAssertFalse(attachment.needsLayoutInvalidation)
        XCTAssertEqual(attachment.contentGeneration, 0)
    }

    func testU2_AnyChangeAsksForANewViewAndCountsUp() {
        let attachment = small()
        attachment.update(alignments: [.none, .none], rows: [row(["A", "B"]), row(["1", "3"])])
        XCTAssertEqual(attachment.rows, [row(["A", "B"]), row(["1", "3"])])
        XCTAssertTrue(attachment.needsViewRebuild)
        XCTAssertEqual(attachment.contentGeneration, 1)
        attachment.update(alignments: [.right, .none], rows: [row(["A", "B"]), row(["1", "3"])])
        XCTAssertEqual(attachment.alignments, [.right, .none])
        XCTAssertEqual(attachment.contentGeneration, 2)
    }

    func testU3_ADifferentRowOrColumnCountDropsTheLayout() {
        let attachment = table([["U3", "B"], ["1", "2"]])
        _ = attachment.computeLayout(for: 300)
        attachment.update(alignments: [.none, .none], rows: [row(["U3", "B"]), row(["1", "2"]), row(["3", "4"])])
        XCTAssertTrue(attachment.needsLayoutInvalidation)
        XCTAssertEqual(attachment.computeLayout(for: 360).tableWidth, 360)
        attachment.needsLayoutInvalidation = false
        attachment.update(alignments: [.none, .none, .none], rows: [row(["U3", "B"]), row(["1", "2"]), row(["3", "4"])])
        XCTAssertTrue(attachment.needsLayoutInvalidation)
        XCTAssertEqual(attachment.computeLayout(for: 300).columnWidths, [80, 80, 140])
        attachment.needsLayoutInvalidation = false
        attachment.update(alignments: [.none, .none, .none], rows: [])
        XCTAssertTrue(attachment.needsLayoutInvalidation, "true for a count change even with no layout measured before")
    }

    func testU4_TextThatGetsNoLongerInCharactersKeepsTheSizesMeasuredBefore() throws {
        // A header no earlier table had, so this table measures itself.
        let unique = String(UUID().uuidString.prefix(8))
        let attachment = table([["U4", unique], ["iiiiiiiiii", "2"]])
        XCTAssertEqual(attachment.computeLayout(for: 300).columnWidths, [81, 219])
        attachment.update(alignments: [.none, .none], rows: [row(["U4", unique]), row(["WWWWWWWWWW", "2"])])
        XCTAssertTrue(attachment.needsViewRebuild)
        XCTAssertEqual(attachment.contentGeneration, 1)
        let after = attachment.computeLayout(for: 300)
        XCTAssertEqual(after.columnWidths, [81, 219], "the wide text keeps the narrow column")
        XCTAssertEqual(after.rowHeights, [36, 36])
        XCTAssertEqual(bounds(attachment, lineWidth: 301), CGRect(x: 0, y: 0, width: 300, height: 74))
        let built = try build(attachment, width: 300)
        let wide = try XCTUnwrap(cells(built.rows[1]).first)
        XCTAssertEqual(text(wide).string, "WWWWWWWWWW")
        XCTAssertEqual(wide.frame.width, 49)
        XCTAssertGreaterThan(wide.frame.height, 36, "wrapped text that does not fit its row")
        assertRect(built.rows[1].frame, 0, 36, 300, 36)
    }

    func testU4_ALongerLongestCellIsMeasuredAgain() {
        let attachment = table([["U4b", "B"], ["iiiiiiiiii", "2"]])
        _ = attachment.computeLayout(for: 300)
        attachment.update(alignments: [.none, .none], rows: [row(["U4b", "B"]), row(["iiiiiiiiiii", "2"])])
        XCTAssertTrue(attachment.needsLayoutInvalidation)
        XCTAssertEqual(attachment.computeLayout(for: 360).tableWidth, 360, "measured again")
    }

    func testU5_AWidthChangeDropsTheLayoutAndSetsBothFlags() {
        let attachment = table([["U6", "B"], ["1", "2"]])
        _ = attachment.computeLayout(for: 300)
        attachment.invalidateCachedLayoutForWidthChange()
        XCTAssertTrue(attachment.needsViewRebuild)
        XCTAssertTrue(attachment.needsLayoutInvalidation)
        XCTAssertEqual(attachment.contentGeneration, 1)
        XCTAssertEqual(attachment.computeLayout(for: 360).tableWidth, 360)
        attachment.invalidateCachedLayoutForWidthChange()
        XCTAssertEqual(attachment.contentGeneration, 2)
    }

    // MARK: V. The view

    func testV1_WrapperScrollViewAndStack() throws {
        let built = try build(small(), width: 300)
        assertRect(built.wrapper.frame, 0, 0, 300, 72)
        XCTAssertEqual(built.wrapper.backgroundColor, .clear)
        XCTAssertEqual(built.wrapper.subviews.count, 1)
        XCTAssertTrue(built.wrapper.subviews.first === built.scroll)
        assertRect(built.scroll.frame, 0, 0, 300, 72)
        XCTAssertEqual(built.scroll.contentSize, CGSize(width: 300, height: 72))
        assertRect(built.stack.frame, 0, 0, 300, 72)
        XCTAssertEqual(built.stack.axis, .vertical)
        XCTAssertEqual(built.stack.spacing, 0)
        XCTAssertEqual(built.rows.count, 2)
    }

    func testV2_ScrollViewSettings() throws {
        let scroll = try build(small(), width: 300).scroll
        XCTAssertTrue(scroll.isScrollEnabled)
        XCTAssertTrue(scroll.showsHorizontalScrollIndicator)
        XCTAssertFalse(scroll.showsVerticalScrollIndicator)
        XCTAssertFalse(scroll.alwaysBounceHorizontal)
        XCTAssertFalse(scroll.alwaysBounceVertical)
        XCTAssertTrue(scroll.clipsToBounds)
        XCTAssertEqual(scroll.layer.cornerRadius, 8)
        XCTAssertEqual(scroll.layer.borderWidth, 0.5)
        XCTAssertNotNil(scroll.borderColorProvider)
        XCTAssertNotNil(scroll.onUserScroll)
        XCTAssertNil(scroll.onInteractionEnded)
        XCTAssertTrue(scroll.delegate === scroll)
    }

    func testV3_RowsAreStackedInOrderWithFixedSizes() throws {
        let built = try build(table([["H"], [longText], ["last"]]), width: 100)
        XCTAssertEqual(built.rows.count, 3)
        assertRect(built.rows[0].frame, 0, 0, 500, 36)
        assertRect(built.rows[1].frame, 0, 36, 500, 131)
        assertRect(built.rows[2].frame, 0, 167, 500, 36)
        assertRect(built.wrapper.frame, 0, 0, 100, 203)
        XCTAssertEqual(built.scroll.contentSize, CGSize(width: 500, height: 203))
        for (index, expected) in [CGFloat(36), 131, 36].enumerated() {
            let view = built.rows[index]
            XCTAssertFalse(view.translatesAutoresizingMaskIntoConstraints)
            let fixed = view.constraints.filter { $0.firstItem === view && $0.secondItem == nil && $0.relation == .equal }
            XCTAssertEqual(fixed.first { $0.firstAttribute == .height }?.constant, expected)
            XCTAssertEqual(fixed.first { $0.firstAttribute == .width }?.constant, 500)
        }
        built.wrapper.layoutIfNeeded()
        assertRect(built.rows[1].frame, 0, 36, 500, 131, accuracy: 0.01, "after layout")
        assertRect(built.rows[2].frame, 0, 167, 500, 36, accuracy: 0.01, "after layout")
    }

    func testV4_CellsSitSixteenInAndAreCentredInTheirRow() throws {
        let built = try build(small(), width: 300)
        let header = cells(built.rows[0])
        XCTAssertEqual(header.map { text($0).string }, ["A", "B"])
        assertRect(header[0].frame, 16, 8.33, 48, 19.33, accuracy: 0.5)
        assertRect(header[1].frame, 96, 8.33, 188, 19.33, accuracy: 0.5)
        XCTAssertEqual(header[0].frame.minX, 16)
        XCTAssertEqual(header[0].frame.width, 48)
        XCTAssertEqual(header[1].frame.minX, 96)
        XCTAssertEqual(header[1].frame.width, 188)
        let body = cells(built.rows[1])
        XCTAssertEqual(body.map { text($0).string }, ["1", "2"])
        XCTAssertEqual(body[0].frame.minY * 2 + body[0].frame.height, 36, accuracy: 0.01)
    }

    func testV4_AWrappedCellFillsItsRowLessThePadding() throws {
        let built = try build(table([["H"], [longText]]), width: 100)
        let wrapped = try XCTUnwrap(cells(built.rows[1]).first)
        assertRect(wrapped.frame, 16, 8, 468, 115, accuracy: 0.75)
    }

    func testV5_Lines() throws {
        let built = try build(table([["A", "B", "C"], ["1", "2", "3"]]), width: 300)
        let top = lines(built.rows[0])
        XCTAssertEqual(top.count, 3)
        assertRect(top[0].frame, 79.75, 0, 0.5, 36)
        assertRect(top[1].frame, 159.75, 0, 0.5, 36)
        assertRect(top[2].frame, 0, 35.75, 300, 0.5)
        let bottom = lines(built.rows[1])
        XCTAssertEqual(bottom.count, 2, "no line under the last row")
        for line in top + bottom {
            XCTAssertEqual(rgba(line.backgroundColor), rgba(theme.tableBorderColor))
            XCTAssertEqual(rgba(line.backgroundColor, style: .dark), rgba(theme.tableBorderColor, style: .dark))
        }
    }

    func testV6_ARowWithFewerCellsLeavesTheRestEmpty() throws {
        let attachment = TableAttachment(alignments: [.none, .none, .none],
                                         rows: [row(["A", "B", "C"]), row(["1"]), row([])], theme: theme)
        let built = try build(attachment, width: 300)
        XCTAssertEqual(built.rows[1].subviews.count, 3)
        XCTAssertEqual(cells(built.rows[1]).map { text($0).string }, ["1"])
        assertRect(lines(built.rows[1])[0].frame, 79.75, 0, 0.5, 36)
        assertRect(lines(built.rows[1])[1].frame, 0, 35.75, 300, 0.5)
        XCTAssertEqual(built.rows[2].subviews.count, 0)
        assertRect(built.rows[2].frame, 0, 72, 300, 36)
    }

    func testV7_AnEmptyCellIsStillALabel() throws {
        let built = try build(table([["A", "B"], ["", "2"]]), width: 300)
        let body = cells(built.rows[1])
        XCTAssertEqual(body.count, 2)
        XCTAssertTrue(body[0] is TableCellLabel)
        XCTAssertEqual(text(body[0]).length, 0)
        XCTAssertEqual(body[0].frame.minX, 16)
        XCTAssertEqual(body[0].frame.width, 48)
        assertRect(body[0].frame, 16, 18, 48, 0, accuracy: 0.01)
    }

    func testV8_LabelCellSettings() throws {
        let built = try build(small(), width: 300)
        let label = try XCTUnwrap(cells(built.rows[1]).first as? TableCellLabel)
        XCTAssertEqual(label.numberOfLines, 0)
        XCTAssertEqual(label.backgroundColor, .clear)
        XCTAssertEqual(label.attributedText?.string, "1")
        XCTAssertEqual(label.selectableAttributedText?.string, "1")
        XCTAssertNotNil(label.copyTableAction)
        XCTAssertNotNil(label.copyTableImageAction)
        XCTAssertTrue(label.isUserInteractionEnabled)
    }

    func testV9_HeaderIsSemiboldBodyRegularBothInTheSystemLabelColour() throws {
        let built = try build(small(), width: 300)
        let header = text(cells(built.rows[0])[0])
        let body = text(cells(built.rows[1])[0])
        XCTAssertEqual(attribute(.font, header), UIFont.systemFont(ofSize: 16, weight: .semibold))
        XCTAssertEqual(attribute(.font, body), UIFont.systemFont(ofSize: 16))
        XCTAssertEqual(attribute(.foregroundColor, header), UIColor.label)
        XCTAssertEqual(attribute(.foregroundColor, body), UIColor.label)
    }

    func testV10_AlignmentMarkersArePhysicalAndUnmarkedColumnsStartWithTheTable() throws {
        let built = try build(table([["A", "B", "C", "D"], ["1", "2", "3", "4"]],
                                    alignments: [.left, .center, .right, .none]), width: 400)
        for rowView in built.rows {
            let styles: [NSParagraphStyle] = try cells(rowView).map { try XCTUnwrap(attribute(.paragraphStyle, text($0))) }
            XCTAssertEqual(styles.map(\.alignment), [.left, .center, .right, .left])
            XCTAssertEqual(styles.map(\.baseWritingDirection), [.leftToRight, .leftToRight, .leftToRight, .leftToRight])
        }
    }

    func testV11_EveryCallBuildsANewTree() throws {
        let attachment = small()
        let first = try build(attachment, width: 300)
        let second = try build(attachment, width: 300)
        XCTAssertFalse(first.wrapper === second.wrapper)
        XCTAssertFalse(first.scroll === second.scroll)
        XCTAssertEqual(first.rows.count, 2)
        XCTAssertEqual(second.rows.count, 2)
    }

    func testV12_SubviewOrderInARowFollowsTheColumns() throws {
        let built = try build(table([["A", "B", "C"], ["1", "2", "3"]]), width: 300)
        let kinds = built.rows[0].subviews.map { isCell($0) ? text($0).string : "|" }
        XCTAssertEqual(kinds, ["A", "|", "B", "|", "C", "|"])
        XCTAssertEqual(built.rows[1].subviews.map { isCell($0) ? text($0).string : "|" }, ["1", "|", "2", "|", "3"])
    }

    func testV13_BorderFollowsLightAndDark() throws {
        let built = try build(small(), width: 300)
        let dark = window(style: .dark)
        dark.addSubview(built.wrapper)
        XCTAssertEqual(rgba(UIColor(cgColor: try XCTUnwrap(built.scroll.layer.borderColor))),
                       rgba(theme.tableBorderColor, style: .dark))
        let light = window(style: .light)
        light.addSubview(built.wrapper)
        XCTAssertEqual(rgba(UIColor(cgColor: try XCTUnwrap(built.scroll.layer.borderColor))),
                       rgba(theme.tableBorderColor, style: .light))
        XCTAssertNotEqual(rgba(theme.tableBorderColor, style: .light), rgba(theme.tableBorderColor, style: .dark))
    }

    func testV14_NoRowsGivesAnEmptyView() throws {
        let built = try build(table([]), width: 300)
        assertRect(built.wrapper.frame, 0, 0, 300, 0)
        XCTAssertEqual(built.rows.count, 0)
        XCTAssertEqual(built.scroll.contentSize, CGSize(width: 300, height: 0))
    }

    // MARK: I. Inline formatting in a cell

    func testI1_TextBreaksAndRawHTML() throws {
        let string = try bodyText(oneCell([.text("a"), .softBreak, .text("b"), .lineBreak, .html("<i>")]))
        XCTAssertEqual(string.string, "a b\n<i>")
    }

    func testI2_InlineCode() throws {
        let built = try build(oneCell([.text("x "), .code("let a")]), width: 300)
        let label = try XCTUnwrap(cells(built.rows[1]).first as? TableCellLabel)
        let full = try XCTUnwrap(label.selectableAttributedText)
        XCTAssertEqual(full.string, "x let a")
        XCTAssertEqual(attribute(.font, full, at: 2), theme.inlineCodeFont)
        XCTAssertEqual((attribute(.font, full, at: 2) as UIFont?)?.pointSize ?? 0, 13.52, accuracy: 0.001)
        XCTAssertEqual(rgba(attribute(.foregroundColor, full, at: 2)), rgba(theme.inlineCodeColor))
        XCTAssertEqual(attribute(.inlineCodeBackground, full, at: 2), true)
        XCTAssertEqual(rgba(attribute(.backgroundColor, full, at: 2)), rgba(senkoInlineCodeBackgroundColor))
        XCTAssertNil(full.attribute(.inlineCodeBackground, at: 0, effectiveRange: nil))
        XCTAssertNil(full.attribute(.backgroundColor, at: 0, effectiveRange: nil))
    }

    func testI3_EmphasisStrongAndStrikethrough() throws {
        let string = try bodyText(oneCell([
            .emphasis(children: [.text("i")]), .strong(children: [.text("b")]),
            .strikethrough(children: [.text("s")]), .text("p"),
        ]))
        XCTAssertEqual(string.string, "ibsp")
        let fonts: [UIFont] = try (0..<4).map { try XCTUnwrap(attribute(.font, string, at: $0)) }
        XCTAssertEqual(fonts.map { $0.fontDescriptor.symbolicTraits.contains(.traitItalic) }, [true, false, false, false])
        XCTAssertEqual(fonts.map { $0.fontDescriptor.symbolicTraits.contains(.traitBold) }, [false, true, false, false])
        XCTAssertEqual(fonts.map(\.pointSize), [16, 16, 16, 16])
        XCTAssertEqual(fonts[1], UIFont.systemFont(ofSize: 16, weight: .bold))
        XCTAssertEqual(attribute(.strikethroughStyle, string, at: 2), NSUnderlineStyle.single.rawValue)
        XCTAssertNil(string.attribute(.strikethroughStyle, at: 3, effectiveRange: nil))
    }

    func testI4_NestedEmphasisAndStrong() throws {
        let string = try bodyText(oneCell([
            .emphasis(children: [.strong(children: [.text("x")])]),
            .strong(children: [.emphasis(children: [.text("y")])]),
            .strikethrough(children: [.emphasis(children: [.text("z")])]),
        ]))
        let fonts: [UIFont] = try (0..<3).map { try XCTUnwrap(attribute(.font, string, at: $0)) }
        XCTAssertEqual(fonts.map { $0.fontDescriptor.symbolicTraits.contains(.traitBold) }, [true, true, false])
        XCTAssertEqual(fonts.map { $0.fontDescriptor.symbolicTraits.contains(.traitItalic) }, [true, true, true])
        XCTAssertEqual(attribute(.strikethroughStyle, string, at: 2), NSUnderlineStyle.single.rawValue)
    }

    func testI5_CodeInsideStrongKeepsThePlainCodeFont() throws {
        let string = try bodyText(oneCell([.strong(children: [.code("k")])]))
        XCTAssertEqual(attribute(.font, string), theme.inlineCodeFont)
    }

    func testI6_AnImageShowsItsAltText() throws {
        let built = try build(oneCell([.image(source: "https://example.com/a.png", children: [.text("alt")])]), width: 300)
        let view = try XCTUnwrap(cells(built.rows[1]).first)
        XCTAssertTrue(view is TableCellLabel)
        XCTAssertEqual(text(view).string, "alt")
        XCTAssertNil(text(view).attribute(.link, at: 0, effectiveRange: nil))
    }

    func testI7_InlineMathIsAMathAttachmentDrawnInline() throws {
        let string = try bodyText(oneCell([.text("a"), .inlineMath("x^2")]))
        XCTAssertEqual(string.length, 2)
        let math: MathAttachment = try XCTUnwrap(attribute(.attachment, string, at: 1))
        XCTAssertEqual(math.latex, "x^2")
        XCTAssertFalse(math.isBlock)
        XCTAssertTrue(math.inlineDrawable)
        XCTAssertEqual(math.theme.baseFontSize, 16)
        XCTAssertNotNil(math.onLoad)
        XCTAssertEqual(attribute(.font, string, at: 1), UIFont.systemFont(ofSize: 16))
    }

    func testI7_AMathLoadRefreshesTheCellOnTheNextMainTurn() throws {
        let built = try build(oneCell([.inlineMath("y")]), width: 300)
        let label = try XCTUnwrap(cells(built.rows[1]).first as? TableCellLabel)
        let math: MathAttachment = try XCTUnwrap(attribute(.attachment, text(label)))
        label.attributedText = NSAttributedString(string: "gone")
        math.onLoad?()
        math.onLoad?()
        XCTAssertEqual(label.attributedText?.string, "gone", "nothing happens before the main queue turns")
        spin()
        XCTAssertEqual(label.attributedText?.length, 1)
        XCTAssertTrue(label.attributedText?.attribute(.attachment, at: 0, effectiveRange: nil) is MathAttachment)
        XCTAssertEqual(label.frame.minY * 2 + label.frame.height, 36, accuracy: 0.01)
    }

    func testI8_ColumnWidthUsesTheSourceOfMathAndTheLabelOfALink() {
        let math = oneCell([.inlineMath("a long formula source text here")])
        let link = oneCell([.link(destination: "https://example.com/a/very/long/address", children: [.text("go")])])
        XCTAssertEqual(math.computeLayout(for: 40).columnWidths, [200])
        XCTAssertEqual(link.computeLayout(for: 40).columnWidths, [80])
    }

    // MARK: K. Links

    func testK1_ALinkCellIsATextViewWithTheLinkOnItsText() throws {
        let attachment = oneCell([.text("see "), .link(destination: "https://example.com/a", children: [.text("this")])])
        let built = try build(attachment, width: 300)
        let view = try XCTUnwrap(cells(built.rows[1]).first as? TableCellTextView)
        let string = try XCTUnwrap(view.attributedText)
        XCTAssertEqual(string.string, "see this")
        XCTAssertEqual(attribute(.link, string, at: 4), URL(string: "https://example.com/a"))
        XCTAssertNil(string.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertEqual(rgba(attribute(.foregroundColor, string, at: 4)), rgba(theme.linkColor))
        XCTAssertEqual(attribute(.underlineStyle, string, at: 4), NSUnderlineStyle.single.rawValue)
        XCTAssertFalse(view.isEditable)
        XCTAssertFalse(view.isScrollEnabled)
        XCTAssertEqual(view.backgroundColor, .clear)
        XCTAssertEqual(view.textContainerInset, .zero)
        XCTAssertEqual(view.textContainer.lineFragmentPadding, 0)
        XCTAssertEqual(rgba(view.linkTextAttributes[.foregroundColor] as? UIColor), rgba(theme.linkColor))
        XCTAssertEqual(view.linkTextAttributes[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertEqual(view.linkTextAttributes.count, 2)
        XCTAssertNil(view.copyTableAction)
        XCTAssertNil(view.copyTableImageAction)
    }

    func testK1_ALinkCellKeepsTheRowHeightAndIsMovedDown() throws {
        let built = try build(oneCell([.link(destination: "https://example.com/a", children: [.text("this")])]), width: 300)
        let view = try XCTUnwrap(cells(built.rows[1]).first as? TableCellTextView)
        assertRect(view.frame, 16, 8.33, 268, 36, accuracy: 0.5)
    }

    func testK2_ALinkInsideOtherFormattingStillMakesATextView() throws {
        for nodes: [InlineNode] in [
            [.strong(children: [.link(destination: "https://example.com", children: [.text("a")])])],
            [.emphasis(children: [.strikethrough(children: [.link(destination: "https://example.com", children: [.text("a")])])])],
            [.image(source: "s", children: [.link(destination: "https://example.com", children: [.text("a")])])],
        ] {
            let built = try build(oneCell(nodes), width: 300)
            XCTAssertTrue(cells(built.rows[1]).first is TableCellTextView, "\(nodes)")
        }
    }

    func testK3_ALinkWithNoUsableAddressLooksLikeALinkButHasNone() throws {
        let built = try build(oneCell([.link(destination: "", children: [.text("dead")])]), width: 300)
        let view = try XCTUnwrap(cells(built.rows[1]).first as? TableCellTextView)
        let string = try XCTUnwrap(view.attributedText)
        XCTAssertNil(string.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertEqual(rgba(attribute(.foregroundColor, string)), rgba(theme.linkColor))
        XCTAssertEqual(attribute(.underlineStyle, string), NSUnderlineStyle.single.rawValue)
    }

    func testK4_ABareAddressInTextBecomesALink() throws {
        let built = try build(oneCell([.text("go to https://example.com/path now")]), width: 300)
        let view = try XCTUnwrap(cells(built.rows[1]).first as? TableCellTextView)
        let string = try XCTUnwrap(view.attributedText)
        var range = NSRange()
        XCTAssertEqual(string.attribute(.link, at: 6, effectiveRange: &range) as? URL, URL(string: "https://example.com/path"))
        XCTAssertEqual(range, NSRange(location: 6, length: 24))
        XCTAssertEqual(rgba(attribute(.foregroundColor, string, at: 6)), rgba(theme.linkColor))
        XCTAssertEqual(attribute(.underlineStyle, string, at: 6), NSUnderlineStyle.single.rawValue)
        XCTAssertEqual(attribute(.foregroundColor, string, at: 0), UIColor.label)
    }

    func testK5_ABareAddressBesideAMarkdownLinkIsLeftAlone() throws {
        let built = try build(oneCell([
            .link(destination: "https://example.com/a", children: [.text("a")]), .text(" https://example.org/b"),
        ]), width: 300)
        let string = text(try XCTUnwrap(cells(built.rows[1]).first))
        XCTAssertNotNil(string.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertNil(string.attribute(.link, at: 4, effectiveRange: nil))
    }

    func testK6_TheOpenHandlerIsTakenWhenTheViewIsBuilt() throws {
        let attachment = oneCell([.link(destination: "https://example.com/a", children: [.text("this")])])
        var opened: [String] = []
        attachment.onOpenURL = { opened.append("first " + $0.absoluteString) }
        let built = try build(attachment, width: 300)
        attachment.onOpenURL = { opened.append("second " + $0.absoluteString) }
        let view = try XCTUnwrap(cells(built.rows[1]).first as? TableCellTextView)
        XCTAssertTrue(view.delegate === view)
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))
        let range = NSRange(location: 0, length: 4)
        XCTAssertFalse(view.textView(view, shouldInteractWith: url, in: range, interaction: .invokeDefaultAction))
        XCTAssertEqual(opened, ["first https://example.com/a"])
        XCTAssertTrue(view.textView(view, shouldInteractWith: url, in: range, interaction: .presentActions))
        XCTAssertTrue(view.textView(view, shouldInteractWith: url, in: range, interaction: .preview))
        XCTAssertEqual(opened.count, 1)
    }

    func testK6_WithoutAHandlerTheSystemOpensTheLink() throws {
        let built = try build(oneCell([.link(destination: "https://example.com/a", children: [.text("this")])]), width: 300)
        let view = try XCTUnwrap(cells(built.rows[1]).first as? TableCellTextView)
        XCTAssertNil(view.onOpenURL)
        let url = try XCTUnwrap(URL(string: "https://example.com/a"))
        XCTAssertTrue(view.textView(view, shouldInteractWith: url, in: NSRange(location: 0, length: 4), interaction: .invokeDefaultAction))
    }

    // MARK: D. Direction

    func testD1_ATableStartsOnTheSideOfItsFirstStrongCharacter() {
        XCTAssertTrue(TableAttachment.startsOnRight("12 مدينة abc"))
        XCTAssertFalse(TableAttachment.startsOnRight("12 abc مدينة"))
        XCTAssertFalse(TableAttachment.startsOnRight("123 !?"), "the app is left to right in tests")
    }

    func testD2_AnArabicTableRunsItsColumnsFromTheRight() throws {
        let built = try build(table([["مد", "B", "C"], ["1", "2", "3"]]), width: 300)
        let header = cells(built.rows[0])
        XCTAssertEqual(header.map { text($0).string }, ["مد", "B", "C"], "subview order stays the column order")
        XCTAssertEqual(header.map(\.frame.minX), [236, 156, 16])
        XCTAssertEqual(header.map(\.frame.width), [48, 48, 108])
        let top = lines(built.rows[0])
        assertRect(top[0].frame, 219.75, 0, 0.5, 36)
        assertRect(top[1].frame, 139.75, 0, 0.5, 36)
        assertRect(top[2].frame, 0, 35.75, 300, 0.5)
        XCTAssertEqual(cells(built.rows[1]).map(\.frame.minX), [236, 156, 16])
    }

    func testD3_UnmarkedColumnsOfAnArabicTableAlignRightAndMarkedOnesStayPhysical() throws {
        let built = try build(table([["مد", "B", "C", "D"], ["1", "2", "3", "4"]],
                                    alignments: [.none, .left, .center, .right]), width: 400)
        let styles: [NSParagraphStyle] = try cells(built.rows[1]).map { try XCTUnwrap(attribute(.paragraphStyle, text($0))) }
        XCTAssertEqual(styles.map(\.alignment), [.right, .left, .center, .right])
    }

    func testD4_EachCellReadsInItsOwnDirectionElseTheTables() throws {
        let rightTable = try build(table([["مد", "B", "12"], ["1", "2", "3"]]), width: 300)
        let rightStyles: [NSParagraphStyle] = try cells(rightTable.rows[0]).map { try XCTUnwrap(attribute(.paragraphStyle, text($0))) }
        XCTAssertEqual(rightStyles.map(\.baseWritingDirection), [.rightToLeft, .leftToRight, .rightToLeft])
        let leftTable = try build(table([["A", "مد", "12"], ["1", "2", "3"]]), width: 300)
        let leftStyles: [NSParagraphStyle] = try cells(leftTable.rows[0]).map { try XCTUnwrap(attribute(.paragraphStyle, text($0))) }
        XCTAssertEqual(leftStyles.map(\.baseWritingDirection), [.leftToRight, .rightToLeft, .leftToRight])
        XCTAssertEqual(leftStyles.map(\.alignment), [.left, .left, .left])
    }

    func testD5_AWideArabicTableOpensAtItsFirstColumn() throws {
        let attachment = twelveColumns(first: "مد")
        let built = try build(attachment, width: 300)
        XCTAssertEqual(built.scroll.contentSize.width, 960)
        XCTAssertEqual(built.scroll.contentOffset, CGPoint(x: 660, y: 0))
        XCTAssertEqual(cells(built.rows[0])[0].frame.minX, 896)
        XCTAssertNil(attachment.preservedScrollOffset, "the opening position is not stored")
        XCTAssertEqual(try build(twelveColumns(), width: 300).scroll.contentOffset, .zero)
    }

    func testD6_ATableWithNoStrongCharacterFollowsTheApp() throws {
        let before = DirectionStateSnapshot()
        defer { before.restore() }
        AppDirection.apply(.rightToLeft)
        XCTAssertTrue(TableAttachment.startsOnRight("123"))
        let built = try build(table([["1", "2"], ["3", "4"]]), width: 300)
        XCTAssertEqual(cells(built.rows[0]).map(\.frame.minX), [236, 16])
        let style: NSParagraphStyle = try XCTUnwrap(attribute(.paragraphStyle, text(cells(built.rows[0])[0])))
        XCTAssertEqual(style.alignment, .right)
        XCTAssertEqual(style.baseWritingDirection, .rightToLeft)
    }

    // MARK: O. Sideways position

    func testO1_AUserScrollIsRememberedOnTheAttachment() throws {
        let attachment = twelveColumns()
        let built = try build(attachment, width: 300)
        built.scroll.onUserScroll?(CGPoint(x: 123, y: 4))
        XCTAssertEqual(attachment.preservedScrollOffset, CGPoint(x: 123, y: 4))
    }

    func testO1_SettingTheOffsetInCodeIsNotAUserScroll() throws {
        let attachment = twelveColumns()
        let built = try build(attachment, width: 300)
        built.scroll.contentOffset = CGPoint(x: 50, y: 0)
        built.scroll.setContentOffset(CGPoint(x: 60, y: 0), animated: false)
        XCTAssertNil(attachment.preservedScrollOffset)
    }

    func testO2_ANewViewOpensAtTheRememberedPositionWithinItsRange() throws {
        let attachment = twelveColumns()
        attachment.preservedScrollOffset = CGPoint(x: 200, y: 9)
        XCTAssertEqual(try build(attachment, width: 300).scroll.contentOffset, CGPoint(x: 200, y: 0))
        XCTAssertEqual(attachment.preservedScrollOffset, CGPoint(x: 200, y: 9), "never cleared")
        attachment.preservedScrollOffset = CGPoint(x: 5000, y: 0)
        XCTAssertEqual(try build(attachment, width: 300).scroll.contentOffset, CGPoint(x: 660, y: 0))
        XCTAssertEqual(attachment.preservedScrollOffset, CGPoint(x: 5000, y: 0))
        let narrow = small()
        narrow.preservedScrollOffset = CGPoint(x: 40, y: 0)
        XCTAssertEqual(try build(narrow, width: 300).scroll.contentOffset, .zero)
    }

    func testO3_ARememberedZeroWinsOverTheArabicOpeningPosition() throws {
        let attachment = twelveColumns(first: "مد")
        attachment.preservedScrollOffset = .zero
        XCTAssertEqual(try build(attachment, width: 300).scroll.contentOffset, .zero)
        attachment.preservedScrollOffset = CGPoint(x: -5, y: 0)
        XCTAssertEqual(try build(attachment, width: 300).scroll.contentOffset, .zero)
    }

    func testO4_ThePositionIsSetAgainOnTheNextMainTurn() throws {
        let attachment = twelveColumns()
        attachment.preservedScrollOffset = CGPoint(x: 200, y: 0)
        let built = try build(attachment, width: 300)
        built.scroll.contentOffset = CGPoint(x: 10, y: 0)
        spin()
        XCTAssertEqual(built.scroll.contentOffset, CGPoint(x: 200, y: 0))
        built.scroll.contentOffset = CGPoint(x: 10, y: 0)
        spin()
        XCTAssertEqual(built.scroll.contentOffset, CGPoint(x: 10, y: 0), "only once")
    }

    func testO5_TheScrollViewIsFoundInsideTheWrapperOrAsTheViewItself() throws {
        let built = try build(small(), width: 300)
        XCTAssertTrue(TableAttachment.tableScrollView(in: built.wrapper) === built.scroll)
        XCTAssertTrue(TableAttachment.tableScrollView(in: built.scroll) === built.scroll)
        XCTAssertNil(TableAttachment.tableScrollView(in: UIView()))
        XCTAssertNil(TableAttachment.tableScrollView(in: built.stack))
    }

    // MARK: C. Copying

    func testC1_PlainTextIsTabsAndNewlinesInRowAndColumnOrder() {
        let attachment = TableAttachment(alignments: [.right, .none, .none], rows: [
            row(["A", "B", "C"]),
            RawTableRow(cells: [
                cell([.strong(children: [.text("b")]), .text("o"), .emphasis(children: [.text("ld")])]),
                cell([]),
                cell([.code("k"), .softBreak, .link(destination: "https://example.com", children: [.text("go")]),
                      .lineBreak, .inlineMath("x^2"), .html("<b>"), .image(source: "s", children: [.text("alt")])]),
            ]),
            row(["مد", "2", "3", "dropped"]),
        ], theme: theme)
        XCTAssertEqual(attachment.plainText(), "A\tB\tC\nbold\t\tk go\nx^2<b>alt\nمد\t2\t3")
    }

    func testC2_PlainTextDropsZeroWidthAndHairSpaces() {
        let attachment = table([["a\u{200B}b", "c\u{200A}d"], ["\u{200B}", "e"]])
        XCTAssertEqual(attachment.plainText(), "ab\tcd\n\te")
        XCTAssertEqual(table([]).plainText(), "")
        XCTAssertEqual(TableAttachment(alignments: [], rows: [row(["a"]), row(["b"])], theme: theme).plainText(), "\n")
    }

    func testC3_CopyTablePutsThePlainTextOfTheCurrentContentOnThePasteboard() throws {
        let attachment = table([["C3", "B"], ["1", "2"]])
        let built = try build(attachment, width: 300)
        let label = try XCTUnwrap(cells(built.rows[0]).first as? TableCellLabel)
        attachment.update(alignments: [.none, .none], rows: [row(["C3", "B"]), row(["1", "9"])])
        UIPasteboard.general.string = "before"
        label.copyTableAction?()
        XCTAssertEqual(UIPasteboard.general.string, "C3\tB\n1\t9")
    }

    func testC4_CopyTableImagePutsAPictureOfTheWholeTableOnThePasteboard() throws {
        let built = try build(twelveColumns(), width: 300)
        let label = try XCTUnwrap(cells(built.rows[0]).first as? TableCellLabel)
        UIPasteboard.general.string = "before"
        label.copyTableImageAction?()
        let image = try XCTUnwrap(UIPasteboard.general.image)
        XCTAssertEqual(image.size.width * image.scale, 960 * UIScreen.main.scale, accuracy: 1)
        XCTAssertEqual(image.size.height * image.scale, 72 * UIScreen.main.scale, accuracy: 1)
    }

    func testC5_CopyActionsDoNothingOnceTheirTableIsGone() throws {
        let label: TableCellLabel = try autoreleasepool {
            let built = try build(table([["C5", "B"], ["1", "2"]]), width: 300)
            let label = try XCTUnwrap(cells(built.rows[0]).first as? TableCellLabel)
            label.removeFromSuperview()
            return label
        }
        UIPasteboard.general.string = "before"
        label.copyTableAction?()
        label.copyTableImageAction?()
        XCTAssertEqual(UIPasteboard.general.string, "before")
    }

    // MARK: T. The cell text view

    func testT1_TextStack() {
        let view = TableCellTextView()
        XCTAssertTrue(view.layoutManager is SenkoLayoutManager)
        XCTAssertEqual(view.textContainer.lineFragmentPadding, 0)
        XCTAssertTrue(view.textContainer.widthTracksTextView)
        XCTAssertTrue(view.delegate === view)
        XCTAssertEqual(view.frame, .zero)
        let plain = TableCellTextView(frame: CGRect(x: 1, y: 2, width: 3, height: 4), textContainer: nil)
        XCTAssertTrue(plain.delegate === plain)
    }

    func testT2_WhichActionsACellOffers() {
        let view = TableCellTextView()
        view.text = "hello"
        let copyTable = #selector(TableCellTextView.copyTable)
        let copyImage = #selector(TableCellTextView.copyTableImage)
        let add = #selector(TableCellTextView.addSelectionToChatInput(_:))
        let readSelected = #selector(TableCellTextView.readSelectedAloud)
        let readAll = #selector(TableCellTextView.readAllAloud)
        XCTAssertEqual(NSStringFromSelector(copyTable), "copyTable")
        XCTAssertEqual(NSStringFromSelector(copyImage), "copyTableImage")
        XCTAssertEqual(NSStringFromSelector(add), "addSelectionToChatInput:")
        XCTAssertEqual(NSStringFromSelector(readSelected), "readSelectedAloud")
        XCTAssertEqual(NSStringFromSelector(readAll), "readAllAloud")

        XCTAssertFalse(view.canPerformAction(copyTable, withSender: nil))
        XCTAssertFalse(view.canPerformAction(copyImage, withSender: nil))
        view.copyTableImageAction = {}
        XCTAssertTrue(view.canPerformAction(copyImage, withSender: nil), "allowed although its name contains image")
        XCTAssertFalse(view.canPerformAction(copyTable, withSender: nil))
        view.copyTableAction = {}
        XCTAssertTrue(view.canPerformAction(copyTable, withSender: nil))

        XCTAssertFalse(view.canPerformAction(add, withSender: nil))
        XCTAssertFalse(view.canPerformAction(readSelected, withSender: nil))
        XCTAssertTrue(view.canPerformAction(readAll, withSender: nil))
        view.selectedRange = NSRange(location: 1, length: 3)
        XCTAssertTrue(view.canPerformAction(add, withSender: nil))
        XCTAssertTrue(view.canPerformAction(readSelected, withSender: nil))

        for name in ["paste:", "cut:", "delete:", "_addShortcut:", "_speak:", "_accessibilitySpeak:",
                     "speakAnything:", "_accessibilityPauseSpeaking:", "saveImage:", "_copyIMAGE:"] {
            XCTAssertFalse(view.canPerformAction(Selector(name), withSender: nil), name)
        }
        view.text = ""
        XCTAssertFalse(view.canPerformAction(readAll, withSender: nil))
    }

    func testT3_CopyActionsCallTheirClosures() {
        let view = TableCellTextView()
        var calls: [String] = []
        view.copyTable()
        view.copyTableImage()
        view.copyTableAction = { calls.append("text") }
        view.copyTableImageAction = { calls.append("image") }
        view.copyTable()
        view.copyTableImage()
        XCTAssertEqual(calls, ["text", "image"])
    }

    func testT4_AddToChatInputPostsTheSelectionWithItsWindowAndGivesUpFocus() {
        var seen: [(String?, UIWindow?)] = []
        let token = NotificationCenter.default.addObserver(forName: .chatInputAppendRequested, object: nil, queue: nil) { note in
            seen.append((note.userInfo?["text"] as? String, note.userInfo?["window"] as? UIWindow))
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let host = window()
        let view = TableCellTextView()
        host.addSubview(view)
        view.text = "hello"
        var resigned = 0
        view.onResignFirstResponder = { resigned += 1 }
        view.addSelectionToChatInput(nil)
        XCTAssertEqual(seen.count, 0, "nothing without a selection")
        XCTAssertEqual(resigned, 0)
        view.selectedRange = NSRange(location: 1, length: 3)
        view.addSelectionToChatInput(nil)
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.0, "ell")
        XCTAssertTrue(seen.first?.1 === host)
        XCTAssertEqual(resigned, 1)
    }

    func testT5_ReadAloudTurnsSpokenRepliesOnAndUnmutes() {
        let state = VoiceOutputState.shared
        let saved = (state.isEnabled, state.isMuted, state.isReadingAloud, state.speechPaused, state.activeController)
        defer {
            state.isEnabled = saved.0
            state.isMuted = saved.1
            state.isReadingAloud = saved.2
            state.speechPaused = saved.3
            state.activeController = saved.4
        }
        state.activeController = nil
        state.isEnabled = true
        state.isMuted = true
        state.isReadingAloud = false
        TableCellTextView.activateReadAloudState()
        XCTAssertTrue(state.isEnabled)
        XCTAssertFalse(state.isMuted)
        XCTAssertTrue(state.isReadingAloud)
        XCTAssertFalse(state.speechPaused)
        state.isEnabled = false
        state.isReadingAloud = false
        TableCellTextView.activateReadAloudState()
        XCTAssertTrue(state.isEnabled)
        XCTAssertTrue(state.isReadingAloud)
    }

    func testT6_FocusIsReportedToTheMessageList() {
        let host = window()
        host.makeKeyAndVisible()
        let list = NoAnimationCollectionView(frame: host.bounds, collectionViewLayout: UICollectionViewFlowLayout())
        host.addSubview(list)
        let holder = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        list.addSubview(holder)
        let view = TableCellTextView()
        view.frame = holder.bounds
        view.text = "hello"
        holder.addSubview(view)
        var resigned = 0
        view.onResignFirstResponder = { resigned += 1 }
        XCTAssertTrue(view.becomeFirstResponder())
        XCTAssertTrue(list.trackedTextResponder === view)
        XCTAssertFalse(list.offsetLocked)
        XCTAssertTrue(view.resignFirstResponder())
        XCTAssertNil(list.trackedTextResponder)
        XCTAssertFalse(list.offsetLocked)
        XCTAssertEqual(resigned, 1)
        let other = UIView()
        list.trackedTextResponder = other
        _ = view.resignFirstResponder()
        XCTAssertTrue(list.trackedTextResponder === other, "only its own entry is cleared")
        XCTAssertEqual(resigned, 2, "told on every resign")
    }

    func testT7_OutsideAMessageListFocusStillWorks() {
        let host = window()
        host.makeKeyAndVisible()
        let view = TableCellTextView()
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        view.text = "hello"
        host.addSubview(view)
        var resigned = 0
        view.onResignFirstResponder = { resigned += 1 }
        XCTAssertTrue(view.becomeFirstResponder())
        XCTAssertTrue(view.resignFirstResponder())
        XCTAssertEqual(resigned, 1)
    }

    // MARK: E. The cell label

    func testE1_Gestures() {
        let label = TableCellLabel()
        XCTAssertTrue(label.isUserInteractionEnabled)
        let own = (label.gestureRecognizers ?? [])
        let presses = own.compactMap { $0 as? UILongPressGestureRecognizer }.filter { $0.minimumPressDuration == 0.4 }
        XCTAssertEqual(presses.count, 1)
        let taps = own.compactMap { $0 as? UITapGestureRecognizer }.filter { $0.numberOfTapsRequired == 2 }
        XCTAssertEqual(taps.count, 1)
        let menus = label.interactions.compactMap { $0 as? UIContextMenuInteraction }
        XCTAssertEqual(menus.count, 1)
        XCTAssertTrue(menus.first?.delegate === label)
        XCTAssertTrue(label.gestureRecognizer(presses[0], shouldRecognizeSimultaneouslyWith: taps[0]))
        XCTAssertTrue(label.gestureRecognizerShouldBegin(presses[0]))
    }

    func testE1_TheLabelsOwnRecognisersHaveNoDelegate() {
        let label = TableCellLabel()
        let own = label.gestureRecognizers ?? []
        let press = own.compactMap { $0 as? UILongPressGestureRecognizer }.first { $0.minimumPressDuration == 0.4 }
        let doubleTap = own.compactMap { $0 as? UITapGestureRecognizer }.first { $0.numberOfTapsRequired == 2 }
        XCTAssertNotNil(press)
        XCTAssertNotNil(doubleTap)
        XCTAssertNil(press?.delegate, "a long press on a cell must not run together with the message's own gestures")
        XCTAssertNil(doubleTap?.delegate)
    }

    func testE2_TheLabelShowsCodeWithoutTheSquareBackground() {
        let label = TableCellLabel()
        let string = NSMutableAttributedString(string: "ab cd", attributes: [.font: UIFont.systemFont(ofSize: 16)])
        string.addAttributes([.inlineCodeBackground: true, .backgroundColor: UIColor.red], range: NSRange(location: 0, length: 2))
        string.addAttribute(.backgroundColor, value: UIColor.blue, range: NSRange(location: 3, length: 2))
        label.attributedText = string
        label.selectableAttributedText = string
        let shown = label.attributedText
        XCTAssertNil(shown?.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertEqual(shown?.attribute(.inlineCodeBackground, at: 0, effectiveRange: nil) as? Bool, true)
        XCTAssertEqual(shown?.attribute(.backgroundColor, at: 3, effectiveRange: nil) as? UIColor, .blue)
        XCTAssertEqual(label.selectableAttributedText?.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? UIColor, .red)
        label.attributedText = nil
        XCTAssertEqual(label.attributedText?.length ?? 0, 0)
    }

    func testE2_ACodeCellBuiltByTheTableIsShownStripped() throws {
        let built = try build(oneCell([.code("k")]), width: 300)
        let label = try XCTUnwrap(cells(built.rows[1]).first as? TableCellLabel)
        XCTAssertNil(label.attributedText?.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertNotNil(label.selectableAttributedText?.attribute(.backgroundColor, at: 0, effectiveRange: nil))
    }

    func testE3_DrawingACodeCellFillsARoundedPatchBehindTheCode() throws {
        let label = TableCellLabel(frame: CGRect(x: 0, y: 0, width: 120, height: 30))
        label.backgroundColor = .clear
        let string = NSMutableAttributedString(string: "MMMM", attributes: [
            .font: UIFont.systemFont(ofSize: 16), .foregroundColor: UIColor.clear, .inlineCodeBackground: true,
            .backgroundColor: UIColor.red,
        ])
        label.attributedText = string
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: label.bounds, format: format).image { context in
            label.layer.render(in: context.cgContext)
        }
        let pixel = try XCTUnwrap(image.cgImage?.dataProvider?.data as Data?)
        let rowBytes = try XCTUnwrap(image.cgImage?.bytesPerRow)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pixel[y * rowBytes + x * 4 + 3] }
        XCTAssertGreaterThan(alpha(20, 15), 200, "filled behind the text")
        XCTAssertEqual(alpha(100, 15), 0, "nothing beyond the text")
        XCTAssertEqual(alpha(20, 1), 0, "nothing above the line")
    }

    func testE4_ASecondaryClickSwapsTheLabelForASelectableTextView() throws {
        let host = window()
        host.makeKeyAndVisible()
        let built = try build(small(), width: 300)
        host.addSubview(built.wrapper)
        let label = try XCTUnwrap(cells(built.rows[1]).first as? TableCellLabel)
        let rowView = try XCTUnwrap(label.superview)
        let before = label.frame
        let menu = try XCTUnwrap(label.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
        defer { UIMenuController.shared.menuItems = nil }

        let swappedAt = Date()
        XCTAssertNil(label.contextMenuInteraction(menu, configurationForMenuAtLocation: .zero))
        XCTAssertTrue(label.isHidden)
        let swapped = try XCTUnwrap(rowView.subviews.last as? TableCellTextView)
        XCTAssertEqual(rowView.subviews.compactMap { $0 as? TableCellTextView }.count, 1)
        assertRect(swapped.frame, before.minX, before.minY - 12, before.width, before.height + 24)
        XCTAssertEqual(swapped.textContainerInset, UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 0))
        XCTAssertEqual(swapped.textContainer.lineFragmentPadding, 0)
        XCTAssertFalse(swapped.isEditable)
        XCTAssertFalse(swapped.isScrollEnabled)
        XCTAssertEqual(swapped.backgroundColor, .clear)
        XCTAssertEqual(swapped.attributedText.string, "1")
        XCTAssertNotNil(swapped.copyTableAction)
        XCTAssertNotNil(swapped.copyTableImageAction)
        XCTAssertNotNil(swapped.onResignFirstResponder)
        XCTAssertEqual(UIMenuController.shared.menuItems?.map(\.title), ["Add to Chat Input", "Copy Table", "Copy Table Image"])
        XCTAssertEqual(UIMenuController.shared.menuItems?.map { NSStringFromSelector($0.action) },
                       ["addSelectionToChatInput:", "copyTable", "copyTableImage"])
        XCTAssertEqual(swapped.selectedRange.length, 0, "selection waits for the next main turn")

        XCTAssertNil(label.contextMenuInteraction(menu, configurationForMenuAtLocation: .zero))
        XCTAssertEqual(rowView.subviews.compactMap { $0 as? TableCellTextView }.count, 1, "one at a time")

        spin(0.1)
        XCTAssertTrue(swapped.isFirstResponder)
        XCTAssertEqual(swapped.selectedRange, NSRange(location: 0, length: 1))
        if Date().timeIntervalSince(swappedAt) < 0.25 {
            XCTAssertFalse((host.gestureRecognizers ?? []).contains { $0.delegate === label }, "the window tap comes 0.3 s later")
        }
        let deadline = Date().addingTimeInterval(3)
        while !(host.gestureRecognizers ?? []).contains(where: { $0.delegate === label }), Date() < deadline { spin(0.05) }
        let outsideTap = try XCTUnwrap((host.gestureRecognizers ?? []).first { $0.delegate === label } as? UITapGestureRecognizer)
        XCTAssertFalse(outsideTap.cancelsTouchesInView)
        XCTAssertEqual(outsideTap.numberOfTapsRequired, 1)
        XCTAssertTrue(label.gestureRecognizer(outsideTap, shouldRecognizeSimultaneouslyWith: UITapGestureRecognizer()))

        _ = swapped.resignFirstResponder()
        XCTAssertNil(swapped.superview)
        XCTAssertFalse(label.isHidden)
        XCTAssertNil(UIMenuController.shared.menuItems)
        XCTAssertFalse((host.gestureRecognizers ?? []).contains { $0.delegate === label })
        XCTAssertNil(swapped.onResignFirstResponder)
    }

    func testE5_ALabelOutsideAnyViewIsNotSwapped() throws {
        let label = TableCellLabel()
        label.attributedText = NSAttributedString(string: "x")
        let menu = try XCTUnwrap(label.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
        XCTAssertNil(label.contextMenuInteraction(menu, configurationForMenuAtLocation: .zero))
        XCTAssertFalse(label.isHidden)
        XCTAssertNil(UIMenuController.shared.menuItems)
    }

    func testE6_TheSwappedViewShowsTheFullTextElseTheShownText() throws {
        let holder = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        let label = TableCellLabel(frame: CGRect(x: 10, y: 20, width: 100, height: 20))
        holder.addSubview(label)
        label.attributedText = NSAttributedString(string: "shown")
        let menu = try XCTUnwrap(label.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
        defer { UIMenuController.shared.menuItems = nil }
        _ = label.contextMenuInteraction(menu, configurationForMenuAtLocation: .zero)
        let swapped = try XCTUnwrap(holder.subviews.last as? TableCellTextView)
        XCTAssertEqual(swapped.attributedText.string, "shown")
        XCTAssertNil(swapped.copyTableAction)
        assertRect(swapped.frame, 10, 8, 100, 44)
        _ = swapped.resignFirstResponder()
        XCTAssertFalse(label.isHidden)
        label.selectableAttributedText = NSAttributedString(string: "full")
        _ = label.contextMenuInteraction(menu, configurationForMenuAtLocation: .zero)
        XCTAssertEqual((holder.subviews.last as? TableCellTextView)?.attributedText.string, "full")
    }

    func testE7_ALabelThatGoesAwayTakesItsTextViewWithIt() throws {
        let holder = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        defer { UIMenuController.shared.menuItems = nil }
        try autoreleasepool {
            let label = TableCellLabel(frame: CGRect(x: 10, y: 20, width: 100, height: 20))
            holder.addSubview(label)
            label.attributedText = NSAttributedString(string: "x")
            let menu = try XCTUnwrap(label.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
            _ = label.contextMenuInteraction(menu, configurationForMenuAtLocation: .zero)
            XCTAssertEqual(holder.subviews.compactMap { $0 as? TableCellTextView }.count, 1)
            label.removeFromSuperview()
        }
        spin(0.5)
        XCTAssertEqual(holder.subviews.compactMap { $0 as? TableCellTextView }.count, 0)
    }

    // MARK: Sc. The scroll view

    func testSc1_UserScrollIsReportedOnlyWhileAFingerOrMomentumMovesIt() {
        let scroll = TableScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        XCTAssertTrue(scroll.delegate === scroll)
        scroll.contentSize = CGSize(width: 500, height: 40)
        var reported: [CGPoint] = []
        scroll.onUserScroll = { reported.append($0) }
        scroll.contentOffset = CGPoint(x: 30, y: 0)
        scroll.scrollViewDidScroll(scroll)
        XCTAssertEqual(reported, [])
    }

    func testSc2_TheEndOfATouchFiresItsCallbackOnce() {
        let scroll = TableScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        var ended = 0
        scroll.onInteractionEnded = { ended += 1 }
        scroll.scrollViewDidEndDragging(scroll, willDecelerate: true)
        XCTAssertEqual(ended, 0)
        XCTAssertNotNil(scroll.onInteractionEnded)
        scroll.scrollViewDidEndDragging(scroll, willDecelerate: false)
        XCTAssertEqual(ended, 1)
        XCTAssertNil(scroll.onInteractionEnded)
        scroll.scrollViewDidEndDragging(scroll, willDecelerate: false)
        scroll.scrollViewDidEndDecelerating(scroll)
        XCTAssertEqual(ended, 1)
        scroll.onInteractionEnded = { ended += 1 }
        scroll.scrollViewDidEndDecelerating(scroll)
        XCTAssertEqual(ended, 2)
        XCTAssertNil(scroll.onInteractionEnded)
    }

    func testSc2_TheCallbackMaySetANewOne() {
        let scroll = TableScrollView(frame: .zero)
        var ended = 0
        scroll.onInteractionEnded = { [weak scroll] in
            ended += 1
            scroll?.onInteractionEnded = { ended += 10 }
        }
        scroll.scrollViewDidEndDecelerating(scroll)
        XCTAssertEqual(ended, 1)
        XCTAssertNotNil(scroll.onInteractionEnded, "cleared before the call, so what the call sets stays")
        scroll.scrollViewDidEndDecelerating(scroll)
        XCTAssertEqual(ended, 11)
    }

    func testSc3_TheBorderColourIsAskedForTheCurrentAppearance() {
        let scroll = TableScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        scroll.applyBorderColorForCurrentTraits()
        var asked: [UIUserInterfaceStyle] = []
        scroll.borderColorProvider = { traits in
            asked.append(traits.userInterfaceStyle)
            return traits.userInterfaceStyle == .dark ? UIColor.white.cgColor : UIColor.black.cgColor
        }
        XCTAssertEqual(asked, [], "setting the provider asks nothing")
        let dark = window(style: .dark)
        dark.addSubview(scroll)
        XCTAssertEqual(asked.last, .dark)
        XCTAssertEqual(rgba(UIColor(cgColor: scroll.layer.borderColor ?? UIColor.red.cgColor)), [255, 255, 255, 255])
        dark.overrideUserInterfaceStyle = .light
        scroll.updateTraitsIfNeeded()
        spin()
        XCTAssertEqual(asked.last, .light)
        XCTAssertEqual(rgba(UIColor(cgColor: scroll.layer.borderColor ?? UIColor.red.cgColor)), [0, 0, 0, 255])
        let count = asked.count
        scroll.applyBorderColorForCurrentTraits()
        XCTAssertEqual(asked.count, count + 1)
    }

    // MARK: H. Text size and appearance

    func testH1_ALargerBaseFontGrowsColumnsAndRows() throws {
        let attachment = table([["Name", "B"], ["1", "2"]], fontSize: 40)
        let layout = attachment.computeLayout(for: 300)
        XCTAssertEqual(layout.columnWidths, [150, 150])
        XCTAssertEqual(layout.rowHeights, [64, 64])
        XCTAssertEqual(bounds(attachment, lineWidth: 301), CGRect(x: 0, y: 0, width: 300, height: 130))
        let built = try build(attachment, width: 300)
        for rowView in built.rows {
            for view in cells(rowView) {
                XCTAssertGreaterThanOrEqual(view.frame.minY, 8)
                XCTAssertLessThanOrEqual(view.frame.maxY, 56, "the text stays inside its row")
            }
        }
        XCTAssertEqual(attribute(.font, text(cells(built.rows[0])[0])), UIFont.systemFont(ofSize: 40, weight: .semibold))
    }

    func testH2_TheContentSizeSettingIsNotReadByTheTable() {
        let first = table([["H2", "B"], ["1", "2"]]).computeLayout(for: 300, persist: false)
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        var second: TableAttachment.TableLayout?
        traits.performAsCurrent {
            second = table([["H2", "B"], ["1", "2"]]).computeLayout(for: 300, persist: false)
        }
        XCTAssertEqual(first.columnWidths, [80, 220])
        XCTAssertEqual(second?.columnWidths, [80, 220])
        XCTAssertEqual(second?.rowHeights, [36, 36])
    }

    // MARK: RF. Review focus

    private func hosted(_ markdown: String, width: CGFloat = 360) -> SelectableMarkdownTextView {
        let host = window(width: 390)
        let view = SelectableMarkdownTextView()
        view.frame = CGRect(x: 0, y: 0, width: width, height: 2000)
        host.addSubview(view)
        view.attributedText = renderMarkdownBlocks(MarkdownContent(markdown).blocks)
        view.layoutIfNeeded()
        view.updateAttachmentViews()
        return view
    }

    private func scrollViews(in view: UIView) -> [TableScrollView] {
        view.subviews.flatMap { ($0 as? TableScrollView).map { [$0] } ?? scrollViews(in: $0) }
    }

    func testRF2_AWideTableScrollsSidewaysInsideItsOwnArea() throws {
        let header = (1...12).map { "C\($0)" }.joined(separator: " | ")
        let rule = (1...12).map { _ in "---" }.joined(separator: "|")
        let body = (1...12).map(String.init).joined(separator: " | ")
        let view = hosted("Intro\n\n| \(header) |\n|\(rule)|\n| \(body) |\n\nAfter")
        let scroll = try XCTUnwrap(scrollViews(in: view).first)
        XCTAssertEqual(scrollViews(in: view).count, 1)
        XCTAssertLessThanOrEqual(scroll.frame.width, 360)
        XCTAssertGreaterThan(scroll.frame.width, 300)
        XCTAssertGreaterThan(scroll.contentSize.width, scroll.frame.width)
        XCTAssertEqual(scroll.contentSize.height, scroll.frame.height)
        XCTAssertTrue(scroll.isScrollEnabled)
        let stack = try XCTUnwrap(scroll.subviews.compactMap { $0 as? UIStackView }.first)
        XCTAssertEqual(stack.arrangedSubviews.count, 2)
        XCTAssertEqual(stack.arrangedSubviews.map { cells($0).count }, [12, 12])
        let wrapper = try XCTUnwrap(scroll.superview)
        let text = view.attributedText ?? NSAttributedString()
        let after = (text.string as NSString).range(of: "After")
        let afterRect = view.layoutManager.boundingRect(forGlyphRange: view.layoutManager.glyphRange(forCharacterRange: after, actualCharacterRange: nil),
                                                        in: view.textContainer)
        XCTAssertLessThanOrEqual(wrapper.frame.maxY, afterRect.minY + view.textContainerInset.top + 0.5,
                                 "the table ends above the text that follows")
    }

    func testRF2_StructureMatchesTheMarkdownAndCopyReadsInOrder() throws {
        let markdown = """
        Intro

        | Name | Qty | Note |
        |:-----|:---:|-----:|
        | **Bold** |  | `code` |
        | [link](https://example.com) | 2 |

        After
        """
        let view = hosted(markdown)
        let scroll = try XCTUnwrap(scrollViews(in: view).first)
        let stack = try XCTUnwrap(scroll.subviews.compactMap { $0 as? UIStackView }.first)
        XCTAssertEqual(stack.arrangedSubviews.map { cells($0).map { text($0).string } },
                       [["Name", "Qty", "Note"], ["Bold", "", "code"], ["link", "2", ""]])
        XCTAssertTrue(cells(stack.arrangedSubviews[2])[0] is TableCellTextView)
        XCTAssertTrue(cells(stack.arrangedSubviews[1])[0] is TableCellLabel)
        let alignments: [[NSTextAlignment]] = stack.arrangedSubviews.map { rowView in
            cells(rowView).map { (text($0).length > 0 ? attribute(.paragraphStyle, text($0)) as NSParagraphStyle? : nil)?.alignment ?? .natural }
        }
        XCTAssertEqual(alignments, [[.left, .center, .right], [.left, .natural, .right], [.left, .center, .natural]])

        let attachment = try XCTUnwrap(tableAttachments(in: view.attributedText ?? NSAttributedString()).first)
        XCTAssertEqual(attachment.plainText(), "Name\tQty\tNote\nBold\t\tcode\nlink\t2\t")
        UIPasteboard.general.string = "before"
        view.selectedRange = NSRange(location: 0, length: view.attributedText.length)
        view.copy(nil)
        let copied = try XCTUnwrap(UIPasteboard.general.string)
        XCTAssertTrue(copied.contains("Name\tQty\tNote\nBold\t\tcode\nlink\t2\t"), copied)
        let intro = try XCTUnwrap(copied.range(of: "Intro"))
        let tableText = try XCTUnwrap(copied.range(of: "Name\tQty"))
        let after = try XCTUnwrap(copied.range(of: "After"))
        XCTAssertTrue(intro.lowerBound < tableText.lowerBound && tableText.lowerBound < after.lowerBound)
    }

    func testRF4_AnArabicTableInAMessageKeepsItsFirstColumnOnTheRight() throws {
        let markdown = """
        | المدينة | الحرارة | Notes |
        |---|---|---|
        | لشبونة | 21 | Sunny |
        """
        let view = hosted(markdown)
        let scroll = try XCTUnwrap(scrollViews(in: view).first)
        let stack = try XCTUnwrap(scroll.subviews.compactMap { $0 as? UIStackView }.first)
        for rowView in stack.arrangedSubviews {
            let frames = cells(rowView).map(\.frame)
            XCTAssertEqual(frames.count, 3)
            XCTAssertGreaterThan(frames[0].minX, frames[1].maxX)
            XCTAssertGreaterThan(frames[1].minX, frames[2].maxX)
            XCTAssertEqual(frames[0].maxX, scroll.contentSize.width - 16, accuracy: 0.01)
            XCTAssertEqual(frames[2].minX, 16, accuracy: 0.01)
        }
        XCTAssertEqual(cells(stack.arrangedSubviews[0]).map { text($0).string }, ["المدينة", "الحرارة", "Notes"])
        let styles: [NSParagraphStyle] = try cells(stack.arrangedSubviews[1]).map { try XCTUnwrap(attribute(.paragraphStyle, text($0))) }
        XCTAssertEqual(styles.map(\.alignment), [.right, .right, .right])
        XCTAssertEqual(styles.map(\.baseWritingDirection), [.rightToLeft, .rightToLeft, .leftToRight])
    }
}
