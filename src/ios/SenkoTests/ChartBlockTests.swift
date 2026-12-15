import XCTest
@testable import Senko

final class ChartBlockTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/chart/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func parse(_ name: String) throws -> ChartSpec {
        try XCTUnwrap(ChartBlock.parse(fixture(name), timeZone: utc), name)
    }

    private func ms(_ x: ChartX) -> Int? {
        if case .time(let d) = x { return Int((d.timeIntervalSince1970 * 1000).rounded()) }
        return nil
    }

    func testParsesValidBlock() throws {
        let spec = try parse("valid.json")
        XCTAssertEqual(spec.title, "Daily steps")
        XCTAssertEqual(spec.kind, .bar)
        XCTAssertEqual(spec.xType, .time)
        XCTAssertEqual(spec.xLabel, "Day")
        XCTAssertEqual(spec.yLabel, "Steps")
        XCTAssertEqual(spec.yUnit, "steps")
        XCTAssertEqual(spec.series.map(\.name), ["Steps"])
        XCTAssertEqual(spec.series[0].points.map(\.y), [8012, 10450, 7300])
        XCTAssertEqual(spec.series[0].points.compactMap { ms($0.x) }, [1_790_294_400_000, 1_790_380_800_000, 1_790_467_200_000])
    }

    func testParsesCategorySeries() throws {
        let spec = try parse("multi_series.json")
        XCTAssertEqual(spec.kind, .line)
        XCTAssertEqual(spec.xType, .category)
        XCTAssertEqual(spec.series.map(\.name), ["2025", "2026"])
        XCTAssertEqual(spec.series[1].points.last, ChartPoint(x: .category("Q5"), y: 181))
    }

    func testInfersNumberXAndDefaultName() throws {
        let spec = try parse("number_x.json")
        XCTAssertEqual(spec.kind, .point)
        XCTAssertEqual(spec.xType, .number)
        XCTAssertNil(spec.title)
        XCTAssertEqual(spec.series.map(\.name), ["Series 1"])
        XCTAssertEqual(spec.series[0].points, [ChartPoint(x: .number(1), y: 2.5), ChartPoint(x: .number(2.5), y: 3),
                                               ChartPoint(x: .number(4), y: 100)])
    }

    func testDropsPointsWithWrongXTypeOrBadValues() throws {
        let spec = try parse("wrong_x_type.json")
        let points = spec.series[0].points
        XCTAssertEqual(points.map(\.y), [1, 4, 6, 7])
        XCTAssertEqual(points.compactMap { ms($0.x) }, [1_790_294_400_000, 1_790_416_800_000, 1_790_778_600_250, 1_790_838_900_000])
    }

    func testAppliesLimits() throws {
        let spec = try parse("limits.json")
        XCTAssertEqual(spec.title?.count, 80)
        XCTAssertEqual(spec.xLabel?.count, 40)
        XCTAssertEqual(spec.yUnit?.count, 16)
        XCTAssertEqual(spec.series.count, 4)
        XCTAssertEqual(spec.series.map(\.points.count), [150, 150, 150, 50])
        XCTAssertEqual(spec.series[0].name, "Series name that is much too long 0Serie")
    }

    func testRejectsInvalidBodies() throws {
        XCTAssertNil(ChartBlock.parse(try fixture("partial.txt")))
        XCTAssertNil(ChartBlock.parse(try fixture("malformed.json")))
        let oversize = try fixture("oversize.json")
        XCTAssertGreaterThan(oversize.utf8.count, ChartBlock.maxBytes)
        XCTAssertNil(ChartBlock.parse(oversize))
    }

    func testUnknownKindDuplicateNames() throws {
        let spec = try XCTUnwrap(ChartBlock.parse(#"{"kind":"pie","series":[{"name":"A","points":[[1,1]]},{"name":"A","points":[[2,2]]},{"points":[[3,3]]}]}"#))
        XCTAssertEqual(spec.kind, .line)
        XCTAssertEqual(spec.xType, .number)
        XCTAssertEqual(spec.series.map(\.name), ["A", "A 2", "Series 3"])
        XCTAssertEqual(try XCTUnwrap(ChartBlock.parse(#"{"kind":"BAR","series":[{"points":[[1,1]]}]}"#)).kind, .bar)
    }

    func testParseTimeUsesZoneOnlyWithoutOffset() throws {
        let mx = try XCTUnwrap(TimeZone(identifier: "America/Mexico_City"))
        let date = try XCTUnwrap(ChartBlock.parseTime("2026-10-01", timeZone: mx))
        XCTAssertEqual(date.timeIntervalSince1970, 1_790_834_400) // 2026-10-01T00:00-06:00
        XCTAssertEqual(ChartBlock.parseTime("2026-10-01T00:00:00Z", timeZone: mx)?.timeIntervalSince1970, 1_790_812_800)
        XCTAssertNil(ChartBlock.parseTime("2026-13-01"))
        XCTAssertNil(ChartBlock.parseTime("2026-10-01T10:00:60Z"))
        XCTAssertNil(ChartBlock.parseTime("01/10/2026"))
    }

    func testParseTimeDstGapAndInvalidDates() throws {
        let santiago = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        func epoch(_ iso: String) -> TimeInterval { ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 }
        // Local midnight does not exist: resolves forward to the first instant of that local day (04:00Z = 01:00 -03).
        XCTAssertEqual(ChartBlock.parseTime("2026-09-06", timeZone: santiago)?.timeIntervalSince1970, epoch("2026-09-06T04:00:00Z"))
        // 02:30 does not exist on 2026-03-08 (clocks jump 02:00 -> 03:00): resolves forward to 03:30 EDT.
        XCTAssertEqual(ChartBlock.parseTime("2026-03-08T02:30", timeZone: newYork)?.timeIntervalSince1970, epoch("2026-03-08T07:30:00Z"))
        // Ordinary local times, before and after the gap.
        XCTAssertEqual(ChartBlock.parseTime("2026-03-08T01:30", timeZone: newYork)?.timeIntervalSince1970, epoch("2026-03-08T06:30:00Z"))
        XCTAssertEqual(ChartBlock.parseTime("2026-03-08T03:30", timeZone: newYork)?.timeIntervalSince1970, epoch("2026-03-08T07:30:00Z"))
        XCTAssertEqual(ChartBlock.parseTime("2026-07-01T12:00", timeZone: newYork)?.timeIntervalSince1970, epoch("2026-07-01T16:00:00Z"))
        // 01:30 happens twice on 2026-11-01: the first occurrence (EDT) wins.
        XCTAssertEqual(ChartBlock.parseTime("2026-11-01T01:30", timeZone: newYork)?.timeIntervalSince1970, epoch("2026-11-01T05:30:00Z"))
        XCTAssertNil(ChartBlock.parseTime("2026-02-30", timeZone: utc))
        XCTAssertNil(ChartBlock.parseTime("2027-02-29", timeZone: utc))
        XCTAssertNotNil(ChartBlock.parseTime("2028-02-29", timeZone: utc))
        XCTAssertNil(ChartBlock.parseTime("0999-01-01", timeZone: utc))
        XCTAssertNil(ChartBlock.parseTime("2026-10-01T24:00:00Z", timeZone: utc))
        XCTAssertNil(ChartBlock.parseTime("2026-10-01 10:00:00Z", timeZone: utc))
        XCTAssertNil(ChartBlock.parseTime("2026-10-01\n", timeZone: utc))
        let d = try XCTUnwrap(ChartBlock.parseTime("2026-10-01T00:00:00.123987Z", timeZone: utc))
        XCTAssertEqual(Int((d.timeIntervalSince1970 * 1000).rounded()), 1_790_812_800_123)
    }

    func testInfersTimeFromFirstWellFormedPoint() throws {
        let spec = try XCTUnwrap(ChartBlock.parse(#"{"series":[{"points":[["x"]]},{"points":[["2026-10-01",1,2],["2026-10-02",3]]}]}"#, timeZone: utc))
        XCTAssertEqual(spec.xType, .time)
        let cat = try XCTUnwrap(ChartBlock.parse(#"{"series":[{"points":[["Mon",1]]}]}"#))
        XCTAssertEqual(cat.xType, .category)
    }

    func testDuplicateNamesFixtureAndTruncation() throws {
        XCTAssertEqual(try parse("dup_names.json").series.map(\.name), ["A", "A 2", "A 2 2", "a"])
        let long = String(repeating: "n", count: 45)
        let spec = try XCTUnwrap(ChartBlock.parse(#"{"series":[{"name":"\#(long)","points":[[1,1]]},{"name":"\#(long)x","points":[[1,1]]}]}"#))
        let base = String(repeating: "n", count: 40)
        XCTAssertEqual(spec.series.map(\.name), [base, base + " 2"])
    }

    func testFilterThenCapOrder() throws {
        let spec = try parse("cap_order.json")
        XCTAssertEqual(spec.series.map(\.name), ["Alpha", "Beta"])
        XCTAssertEqual(spec.series.map(\.points.count), [300, 200])
        XCTAssertEqual(spec.series[1].points.last, ChartPoint(x: .number(199), y: 199))
    }

    func testEqualXKeepsDocumentOrder() throws {
        let spec = try XCTUnwrap(ChartBlock.parse(#"{"series":[{"points":[[1,10],[1,20],[0,5],[1,30]]}]}"#))
        XCTAssertEqual(ChartPlot(spec: spec).series[0].points.map(\.y), [5, 10, 20, 30])
    }

    // MARK: ChartPlot

    func testVoiceOverZoomStepsStayWithinThePinchRange() throws {
        let plot = ChartPlot(spec: try parse("valid.json"))
        XCTAssertEqual(plot.clampedZoom(0.5), 1)
        XCTAssertEqual(plot.clampedZoom(plot.maxZoom * 2), plot.maxZoom)
        XCTAssertEqual(plot.clampedZoom(1), 1)
    }
    func testPlotTimeSeries() throws {
        let plot = ChartPlot(spec: try parse("valid.json"))
        XCTAssertEqual(plot.xs, [20721, 20722, 20723])
        XCTAssertEqual(plot.step, 1)
        XCTAssertEqual(plot.domain, 20720.5...20723.5)
        XCTAssertFalse(plot.showsTimeOfDay)
        XCTAssertEqual(plot.axisCaption, "Steps (steps) · Day")
        XCTAssertEqual(plot.maxZoom, 1)
        let span = plot.barSpan(x: 20721, seriesIndex: 0)
        XCTAssertEqual(span.lowerBound, 20720.6, accuracy: 1e-9)
        XCTAssertEqual(span.upperBound, 20721.4, accuracy: 1e-9)
    }

    func testPlotIrregularTimeUsesSmallestGap() throws {
        let plot = ChartPlot(spec: try parse("wrong_x_type.json"))
        XCTAssertEqual(plot.step, 20727.302083333332 - 20726.604169560185, accuracy: 1e-9)
        XCTAssertTrue(plot.showsTimeOfDay)
    }

    func testPlotCategories() throws {
        let plot = ChartPlot(spec: try parse("multi_series.json"))
        XCTAssertEqual(plot.categories, ["Q1", "Q2", "Q3", "Q4", "Q5"])
        XCTAssertEqual(plot.xs, [0, 1, 2, 3, 4])
        XCTAssertEqual(plot.step, 1)
        XCTAssertEqual(plot.label(for: 3), "Q4")
        XCTAssertEqual(plot.label(for: 7), "")
        XCTAssertEqual(plot.label(for: .nan), "")
        XCTAssertEqual(plot.rows.count, 5)
        XCTAssertEqual(plot.rows[3], ChartPlot.Row(x: 3, label: "Q4", values: [170, nil]))
        XCTAssertEqual(plot.rows[4].values, [nil, 181])
        XCTAssertEqual(plot.selection(near: 2.6),
                       ChartPlot.Selection(x: 3, label: "Q4", values: [.init(seriesIndex: 0, name: "2025", y: 170)]))
        XCTAssertEqual(plot.tooltip(near: 0.2), "Q1\n2025: 120 USD\n2026: 140 USD")
        XCTAssertEqual(plot.axisValues(desiredCount: 4), [0, 2, 4])
        let second = plot.barSpan(x: 2, seriesIndex: 1)
        XCTAssertEqual(second.lowerBound, 2.0, accuracy: 1e-9)
        XCTAssertEqual(second.upperBound, 2.4, accuracy: 1e-9)
        XCTAssertEqual(plot.axisCaption, "Revenue (USD) · Quarter")
    }

    func testPlotNumbersAndZoom() throws {
        XCTAssertEqual(ChartPlot(spec: try parse("number_x.json")).step, 1.5)
        let plot = ChartPlot(spec: try parse("limits.json"))
        XCTAssertEqual(plot.step, 1)
        XCTAssertEqual(plot.domain, -0.5...149.5)
        XCTAssertEqual(plot.maxZoom, 37.5)
        XCTAssertEqual(plot.visibleLength(zoom: 1), 150)
        XCTAssertEqual(plot.visibleLength(zoom: 10), 15)
        XCTAssertEqual(plot.visibleLength(zoom: 100), 4)
        XCTAssertEqual(plot.tooltip(near: 3), "3\n" + plot.series.map { "\($0.name): \(plot.formatY($0.points[3].y))" }.joined(separator: "\n"))
        XCTAssertEqual(plot.formatY(3), "3 " + String(repeating: "U", count: 16))
    }
}
