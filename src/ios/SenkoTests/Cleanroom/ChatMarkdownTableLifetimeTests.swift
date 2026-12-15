import UIKit
import XCTest
@testable import Senko

/// A table view that is thrown away takes its cell text and formulas with it. The host builds a new view for
/// every streamed chunk, so anything a built view leaves behind adds up.
@MainActor
final class ChatMarkdownTableLifetimeTests: XCTestCase {
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func mathAttachment(in view: UIView) -> MathAttachment? {
        if let label = view as? TableCellLabel, let text = label.selectableAttributedText, text.length > 0,
           let math = text.attribute(.attachment, at: 0, effectiveRange: nil) as? MathAttachment {
            return math
        }
        if let textView = view as? UITextView, let text = textView.attributedText, text.length > 0,
           let math = text.attribute(.attachment, at: 0, effectiveRange: nil) as? MathAttachment {
            return math
        }
        for child in view.subviews {
            if let math = mathAttachment(in: child) { return math }
        }
        return nil
    }

    private func assertFormulaIsReleased(body: [InlineNode], file: StaticString = #filePath, line: UInt = #line) {
        weak var formula: MathAttachment?
        weak var builtView: UIView?
        autoreleasepool {
            let table = TableAttachment(alignments: [.none], rows: [
                RawTableRow(cells: [RawTableCell(content: [.text("H")])]),
                RawTableRow(cells: [RawTableCell(content: body)]),
            ], theme: SelectableMarkdownTheme(baseFontSize: 16))
            let view = table.makeView(width: 300)
            builtView = view
            formula = mathAttachment(in: view)
            XCTAssertNotNil(formula, "the fixture has a formula", file: file, line: line)
            XCTAssertNotNil(formula?.onLoad, file: file, line: line)
        }
        // The render queue holds a formula until it has drawn it.
        let deadline = Date().addingTimeInterval(5)
        while formula != nil, Date() < deadline { autoreleasepool { spin(0.05) } }
        XCTAssertNil(builtView, file: file, line: line)
        XCTAssertNil(formula, "the formula outlived its table view", file: file, line: line)
    }

    // Only the text-view cell is checked. A label cell shares the same formula callback, but UIKit keeps its
    // own copy of a label's recent text for a while (seen after many labels were laid out), and that copy holds
    // the formula, so a weak reference there says nothing about our code.
    func testADiscardedLinkCellReleasesItsFormula() {
        assertFormulaIsReleased(body: [.inlineMath("y^3 - 2"), .text(" "),
                                       .link(destination: "https://example.com", children: [.text("more")])])
    }
}
