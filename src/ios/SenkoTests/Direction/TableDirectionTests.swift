import UIKit
import XCTest
@testable import Senko

/// Chat tables are the model's content: their columns run in the table's own reading order, whatever the app's
/// direction (RTL tour, 2026-11-09: an Arabic table rendered its first column on the left).
@MainActor
final class TableDirectionTests: XCTestCase {
    private func table(_ header: [String], _ body: [String], alignments: [RawTableColumnAlignment]? = nil) -> TableAttachment {
        let row = { (cells: [String]) in RawTableRow(cells: cells.map { RawTableCell(content: [.text($0)]) }) }
        return TableAttachment(alignments: alignments ?? header.map { _ in .none }, rows: [row(header), row(body)],
                               theme: SelectableMarkdownTheme())
    }

    /// Text views and labels of the first row, by their x.
    private func firstRowCells(_ view: UIView) throws -> [(text: String, frame: CGRect, alignment: NSTextAlignment)] {
        let scroll = try XCTUnwrap(view.subviews.first as? UIScrollView)
        let stack = try XCTUnwrap(scroll.subviews.compactMap { $0 as? UIStackView }.first)
        let row = try XCTUnwrap(stack.arrangedSubviews.first)
        return row.subviews.compactMap { cell -> (String, CGRect, NSTextAlignment)? in
            guard let label = cell as? UILabel, let text = label.attributedText, text.length > 0 else { return nil }
            let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            return (text.string, label.frame, style?.alignment ?? .natural)
        }
    }

    func testArabicTableStartsOnTheRight() throws {
        let cells = try firstRowCells(table(["المدينة", "الحرارة", "Notes"], ["لشبونة", "21°", "Sunny"]).makeView(width: 300))
        let byX = cells.sorted { $0.frame.minX < $1.frame.minX }.map(\.text)
        XCTAssertEqual(byX, ["Notes", "الحرارة", "المدينة"], "first column should be rightmost")
        for cell in cells { XCTAssertEqual(cell.alignment, .right, "\(cell.text) should sit at the table's start") }
    }

    func testEnglishTableStartsOnTheLeft() throws {
        let cells = try firstRowCells(table(["City", "Temp", "ملاحظات"], ["Lisbon", "21°", "مشمس"]).makeView(width: 300))
        XCTAssertEqual(cells.sorted { $0.frame.minX < $1.frame.minX }.map(\.text), ["City", "Temp", "ملاحظات"])
        for cell in cells { XCTAssertEqual(cell.alignment, .left, "\(cell.text) should sit at the table's start") }
    }

    func testExplicitAlignmentsStayPhysical() throws {
        let cells = try firstRowCells(table(["المدينة", "الحرارة", "Notes"], ["a", "b", "c"],
                                            alignments: [.left, .center, .right]).makeView(width: 300))
        let byText = Dictionary(uniqueKeysWithValues: cells.map { ($0.text, $0.alignment) })
        XCTAssertEqual(byText["المدينة"], .left)
        XCTAssertEqual(byText["الحرارة"], .center)
        XCTAssertEqual(byText["Notes"], .right)
    }
}
