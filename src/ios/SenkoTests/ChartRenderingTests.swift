import XCTest
import SwiftUI
import UIKit
@testable import Senko

@MainActor
final class ChartRenderingTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/chart/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func attachments(_ markdown: String) -> [NSTextAttachment] {
        let rendered = renderMarkdownBlocks([BlockNode](markdown: markdown))
        var found: [NSTextAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { v, _, _ in
            if let a = v as? NSTextAttachment { found.append(a) }
        }
        return found
    }

    func testCardHeightsComeFromTheSpec() throws {
        XCTAssertEqual(ChartAttachment.cardHeight(for: try XCTUnwrap(ChartBlock.parse(fixture("valid.json")))), 206)
        XCTAssertEqual(ChartAttachment.cardHeight(for: try XCTUnwrap(ChartBlock.parse(fixture("multi_series.json")))), 226)
        XCTAssertEqual(ChartAttachment.cardHeight(for: try XCTUnwrap(ChartBlock.parse(fixture("number_x.json")))), 184)
    }

    func testLegendRowIsReservedOnlyForMultipleSeries() throws {
        XCTAssertEqual(ChartAttachment.chartHeight(for: try XCTUnwrap(ChartBlock.parse(fixture("valid.json")))), 160)
        XCTAssertEqual(ChartAttachment.chartHeight(for: try XCTUnwrap(ChartBlock.parse(fixture("multi_series.json")))), 180)
    }

    func testDataTableHasOneRowPerXAndBlanksForMissingPoints() throws {
        let spec = try XCTUnwrap(ChartBlock.parse(fixture("multi_series.json")))
        let cells = ChartDataTable.cells(plot: ChartPlot(spec: spec), xLabel: "Quarter")
        XCTAssertEqual(cells.count, 6)
        XCTAssertEqual(cells[0], ["Quarter"] + spec.series.map(\.name))
        XCTAssertEqual(cells.map { $0.count }, Array(repeating: 3, count: 6))
        XCTAssertEqual(cells.dropFirst().map { $0[0] }, ["Q1", "Q2", "Q3", "Q4", "Q5"])
        let q4 = try XCTUnwrap(cells.first { $0[0] == "Q4" })
        let q5 = try XCTUnwrap(cells.first { $0[0] == "Q5" })
        XCTAssertEqual(q4.filter { $0 == "–" }.count, 1)
        XCTAssertEqual(q5.filter { $0 == "–" }.count, 1)
    }

    func testChartFenceRendersCard() throws {
        let card = try XCTUnwrap(attachments("```chart\n\(try fixture("valid.json"))\n```\n").first as? ChartAttachment)
        XCTAssertEqual(card.cardHeight, 206)
        XCTAssertEqual(card.spec.series.first?.points.count, 3)
        XCTAssertTrue(attachments("```Chart\n\(try fixture("number_x.json"))\n```\n").first is ChartAttachment)
    }

    func testInvalidChartFencesFallBackToCode() throws {
        for name in ["partial.txt", "malformed.json", "oversize.json"] {
            XCTAssertTrue(attachments("```chart\n\(try fixture(name))\n```\n").first is CodeBlockAttachment, name)
        }
    }

    func testAxisLabelCountFollowsZoomAndNeverExceedsDistinctX() throws {
        let spec = try XCTUnwrap(ChartBlock.parse(fixture("limits.json")))
        let plot = ChartPlot(spec: spec)
        XCTAssertGreaterThan(plot.xs.count, 40)
        XCTAssertEqual(plot.axisLabelCount(base: 6, zoom: 1), 6)
        XCTAssertEqual(plot.axisLabelCount(base: 6, zoom: 0.2), 6)
        XCTAssertEqual(plot.axisLabelCount(base: 6, zoom: 4), 24)
        let small = ChartPlot(spec: try XCTUnwrap(ChartBlock.parse(fixture("multi_series.json"))))
        XCTAssertEqual(small.xs.count, 5)
        XCTAssertLessThanOrEqual(small.axisLabelCount(base: 6, zoom: small.maxZoom), 5)
        XCTAssertGreaterThanOrEqual(small.axisLabelCount(base: 1, zoom: 1), 2)
    }
}
