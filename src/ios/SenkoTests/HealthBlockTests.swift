import XCTest
@testable import Senko

final class HealthBlockTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/health/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func cases(_ name: String) throws -> [Any] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try fixture(name).utf8)) as? [String: Any])
        return try XCTUnwrap(root["cases"] as? [Any])
    }

    private func doubles(_ any: Any?) -> [Double?]? {
        (any as? [Any])?.map { ($0 as? NSNumber)?.doubleValue }
    }

    func testValidFixture() throws {
        let block = try XCTUnwrap(HealthBlock.parse(try fixture("valid.json")))
        XCTAssertEqual(block.metrics.map(\.key), [.steps, .activeEnergy, .sleepHours, .restingHeartRate, .weight])
        XCTAssertEqual(block.metrics.map(\.series.count), [7, 7, 2, 2, 0])
        XCTAssertEqual(block.rangeStart, "2026-09-25T00:00:00-06:00")
        XCTAssertEqual(block.rangeEnd, "2026-10-01T23:59:59-06:00")
        let steps = block.metrics[0]
        XCTAssertEqual(steps.total, 61234)
        XCTAssertNil(steps.latest)
        XCTAssertEqual(steps.series.first, HealthPoint(day: "2026-09-25", value: 8012))
        XCTAssertEqual(steps.headline, 61234)
        XCTAssertEqual(block.metrics[2].latest, 7.5)
        XCTAssertEqual(block.metrics[4].headline, 72.4)
        XCTAssertEqual(block.rings?.move, HealthRing(value: 420, goal: 600))
        XCTAssertEqual(block.rings?.move?.progress ?? 0, 0.7, accuracy: 0.0001)
        XCTAssertEqual(block.rings?.exercise, HealthRing(value: 24, goal: 30))
        XCTAssertEqual(block.rings?.stand, HealthRing(value: 9, goal: 12))
        XCTAssertEqual(block.days, 7)
        XCTAssertEqual(block.refreshPrompt, "Refresh my health dashboard for the last 7 days.")
    }

    func testInvalidFixtures() throws {
        for name in ["partial.txt", "malformed.json", "future_version.json", "oversize.json"] {
            XCTAssertNil(HealthBlock.parse(try fixture(name)), name)
        }
        XCTAssertGreaterThan(try fixture("oversize.json").utf8.count, HealthBlock.maxBytes)
    }

    func testAtLimitFixtureIsExactlyMaxBytesAndValid() throws {
        let body = try fixture("at_limit.json")
        XCTAssertEqual(body.utf8.count, HealthBlock.maxBytes)
        XCTAssertEqual(HealthBlock.parse(body)?.metrics.first?.series.count, 1)
        XCTAssertNil(HealthBlock.parse(body + " "))
    }

    func testLimitsFixtureKeepsFirst31ValidPoints() throws {
        let block = try XCTUnwrap(HealthBlock.parse(try fixture("limits.json")))
        let series = try XCTUnwrap(block.metrics.first?.series)
        XCTAssertEqual(series.count, HealthBlock.maxPoints)
        XCTAssertEqual(series.map(\.value), (1...31).map(Double.init))
        XCTAssertEqual(block.days, 31)
    }

    func testSharedCases() throws {
        let all = try cases("cases.json")
        XCTAssertEqual(all.count, 45)
        for case let c as [String: Any] in all {
            let name = c["name"] as? String ?? "?"
            let data = try JSONSerialization.data(withJSONObject: try XCTUnwrap(c["block"]), options: [.fragmentsAllowed])
            let block = HealthBlock.parse(String(decoding: data, as: UTF8.self))
            XCTAssertEqual(block != nil, c["valid"] as? Bool, name)
            guard let block else { continue }
            XCTAssertEqual(block.metrics.map(\.key.rawValue), c["metrics"] as? [String], name)
            XCTAssertEqual(block.metrics.map(\.series.count), c["series_counts"] as? [Int], name)
            if let totals = doubles(c["totals"]) { XCTAssertEqual(block.metrics.map(\.total), totals, name) }
            if let latests = doubles(c["latests"]) { XCTAssertEqual(block.metrics.map(\.latest), latests, name) }
            if let headlines = doubles(c["headlines"]) { XCTAssertEqual(block.metrics.map(\.headline), headlines, name) }
            if let values = c["series_values"] as? [[Double]] {
                XCTAssertEqual(block.metrics.map { $0.series.map(\.value) }, values, name)
            }
            let named: [(String, HealthRing?)] = [("move", block.rings?.move), ("exercise", block.rings?.exercise), ("stand", block.rings?.stand)]
            XCTAssertEqual(named.compactMap { $0.1 == nil ? nil : $0.0 }, c["rings"] as? [String], name)
            if let expected = c["ring_values"] as? [String: [Double]] {
                for (ring, want) in expected {
                    let got = named.first { $0.0 == ring }?.1
                    XCTAssertEqual([got?.value, got?.goal], want, "\(name) \(ring)")
                }
            }
            if let expected = c["ring_progress"] as? [String: Double] {
                for (ring, want) in expected {
                    XCTAssertEqual(named.first { $0.0 == ring }?.1?.progress ?? -1, want, accuracy: 1e-9, "\(name) \(ring)")
                }
            }
            if let range = c["range"] as? [Any] {
                XCTAssertEqual([block.rangeStart, block.rangeEnd], range.map { $0 as? String }, name)
            }
            if let days = c["days"] as? Int {
                XCTAssertEqual(block.days, days, name)
                XCTAssertEqual(block.refreshPrompt, days == 1 ? "Refresh my health dashboard for the last 1 day."
                                                              : "Refresh my health dashboard for the last \(days) days.", name)
            }
        }
    }

    func testTopLevelCases() throws {
        let all = try cases("top_level.json")
        XCTAssertGreaterThan(all.count, 20)
        for case let pair as [Any] in all {
            let body = try XCTUnwrap(pair[0] as? String), renderable = try XCTUnwrap(pair[1] as? Bool)
            XCTAssertEqual(HealthBlock.parse(body) != nil, renderable, body)
        }
    }

    func testDayGrammar() throws {
        for case let pair as [Any] in try cases("day_cases.json") {
            let input = try XCTUnwrap(pair[0] as? String), valid = try XCTUnwrap(pair[1] as? Bool)
            XCTAssertEqual(HealthBlock.date(ofDay: input, timeZone: TimeZone(identifier: "UTC")!) != nil, valid, input)
        }
    }

    func testChartDaysAreFirstInstantOfLocalDay() throws {
        for case let c as [String: Any] in try cases("chart_days.json") {
            let zone = try XCTUnwrap(TimeZone(identifier: try XCTUnwrap(c["zone"] as? String)))
            let day = try XCTUnwrap(c["day"] as? String)
            let date = try XCTUnwrap(HealthBlock.date(ofDay: day, timeZone: zone), day)
            XCTAssertEqual(Int((date.timeIntervalSince1970 * 1000).rounded()), c["epoch_ms"] as? Int, "\(zone.identifier) \(day)")
        }
    }

    func testJSONRoundTrip() throws {
        let block = try XCTUnwrap(HealthBlock.parse(try fixture("valid.json")))
        XCTAssertEqual(HealthBlock.parse(block.json()), block)
        XCTAssertTrue(block.fencedMarkdown().hasPrefix("```health\n{"))
        XCTAssertTrue(block.fencedMarkdown().hasSuffix("}\n```"))
        XCTAssertTrue(block.json().contains("\"latest\":7.5"))
        XCTAssertTrue(block.json().contains("\"total\":61234"))
    }

    func testChartSpecPerMetric() throws {
        let block = try XCTUnwrap(HealthBlock.parse(try fixture("valid.json")))
        let tz = try XCTUnwrap(TimeZone(identifier: "America/Mexico_City"))
        let steps = try XCTUnwrap(block.chartSpec(for: block.metrics[0], timeZone: tz))
        XCTAssertEqual(steps.kind, .bar)
        XCTAssertEqual(steps.xType, .time)
        XCTAssertEqual(steps.yUnit, "steps")
        XCTAssertEqual(steps.series.count, 1)
        XCTAssertEqual(steps.series.first?.name, "steps")
        XCTAssertEqual(steps.series.first?.points.count, 7)
        let firstDay = Date(timeIntervalSince1970: 1_790_316_000)
        XCTAssertEqual(steps.series.first?.points.first, ChartPoint(x: .time(firstDay), y: 8012))
        let rhr = try XCTUnwrap(block.chartSpec(for: block.metrics[3], timeZone: tz))
        XCTAssertEqual(rhr.kind, .line)
        XCTAssertEqual(rhr.yUnit, "bpm")
        XCTAssertNil(block.chartSpec(for: block.metrics[4], timeZone: tz))
    }
}
