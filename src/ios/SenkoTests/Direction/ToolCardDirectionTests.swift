import SwiftUI
import XCTest
@testable import Senko

/// A shell card's command line and output read like Terminal: left to right in every language (RTL tour, 2026-11-09:
/// "$ bash" sat on the right of the Senko Computer sheet).
@MainActor
final class ToolCardDirectionTests: XCTestCase {
    /// Columns that hold the white (terminal text) pixels.
    private func inkColumns<V: View>(_ view: V, _ direction: LayoutDirection) throws -> ClosedRange<Int> {
        let renderer = ImageRenderer(content: view.frame(width: 300).background(Color.black)
            .environment(\.layoutDirection, direction))
        renderer.scale = 1
        let pixels = try DirectionPixels(XCTUnwrap(renderer.cgImage))
        var xs: [Int] = []
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where (pixels.rgb(x: x, y: y)?.1 ?? 0) > 128 { xs.append(x) }
        }
        return try XCTUnwrap(xs.min()) ... XCTUnwrap(xs.max())
    }

    func testCommandHeadingStaysOnTheLeft() throws {
        let rtl = try inkColumns(ToolCommandHeading(command: "ls -la"), .rightToLeft)
        XCTAssertLessThan(rtl.lowerBound, 30, "the command should start on the left, got \(rtl)")
        XCTAssertLessThan(rtl.upperBound, 150)
    }

    func testShellOutputStaysOnTheLeft() throws {
        let lines = VStack(alignment: .leading, spacing: 0) {
            ToolShellLines(chunks: ToolOutputText.chunks("total 8\nnotes.txt"))
        }.frame(maxWidth: .infinity, alignment: .leading)
        let rtl = try inkColumns(lines, .rightToLeft)
        XCTAssertLessThan(rtl.upperBound, 150, "output should sit on the left, got \(rtl)")
    }
}
