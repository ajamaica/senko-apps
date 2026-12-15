import XCTest
@testable import Senko

final class HealthDashboardBuilderTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return c
    }()

    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    private func input(days: Int = 7) -> HealthDashboardInput {
        HealthDashboardInput(days: days, now: at("2026-10-01T15:00:00-06:00"))
    }

    func testRangeIsWholeLocalDaysAndCumulativeMetricGetsTotal() throws {
        var i = input()
        i.daily[.steps] = [HealthBucket(day: at("2026-09-26T00:00:00-06:00"), value: 10450),
                           HealthBucket(day: at("2026-09-25T00:00:00-06:00"), value: 8012),
                           HealthBucket(day: at("2026-09-24T00:00:00-06:00"), value: 99)]
        let result = HealthDashboardBuilder.build(i, calendar: cal)
        XCTAssertEqual(result.days, 7)
        XCTAssertEqual(result.rangeStart, "2026-09-25T00:00:00-06:00")
        XCTAssertEqual(result.rangeEnd, "2026-10-01T23:59:59-06:00")
        let steps = try XCTUnwrap(result.block?.metrics.first)
        XCTAssertEqual(steps.key, .steps)
        XCTAssertEqual(steps.total, 18462)
        XCTAssertNil(steps.latest)
        XCTAssertEqual(steps.series, [HealthPoint(day: "2026-09-25", value: 8012), HealthPoint(day: "2026-09-26", value: 10450)])
        XCTAssertEqual(result.block?.rangeStart, "2026-09-25T00:00:00-06:00")
    }

    func testDiscreteMetricsUseLatestSampleElseLastBucket() throws {
        var i = input()
        i.daily[.restingHeartRate] = [HealthBucket(day: at("2026-09-30T00:00:00-06:00"), value: 59.4),
                                      HealthBucket(day: at("2026-10-01T00:00:00-06:00"), value: 58.2)]
        i.latest[.restingHeartRate] = 57.6
        i.daily[.hrv] = [HealthBucket(day: at("2026-09-30T00:00:00-06:00"), value: 41.6)]
        let block = try XCTUnwrap(HealthDashboardBuilder.build(i, calendar: cal).block)
        XCTAssertEqual(block.metrics.map(\.key), [.restingHeartRate, .hrv])
        XCTAssertEqual(block.metrics[0].latest, 58)
        XCTAssertNil(block.metrics[0].total)
        XCTAssertEqual(block.metrics[0].series.map(\.value), [59, 58])
        XCTAssertEqual(block.metrics[1].latest, 42)
    }

    func testSleepMergesOverlappingSourcesAndSplitsAtSixPM() throws {
        var i = input()
        i.asleep = [
            DateInterval(start: at("2026-09-29T23:00:00-06:00"), end: at("2026-09-30T03:00:00-06:00")),
            DateInterval(start: at("2026-09-30T01:00:00-06:00"), end: at("2026-09-30T06:30:00-06:00")), // watch, overlaps
            DateInterval(start: at("2026-09-30T14:00:00-06:00"), end: at("2026-09-30T15:00:00-06:00")), // nap
            DateInterval(start: at("2026-09-30T22:30:00-06:00"), end: at("2026-10-01T06:00:00-06:00")),
        ]
        let sleep = try XCTUnwrap(HealthDashboardBuilder.build(i, calendar: cal).block?.metrics.first)
        XCTAssertEqual(sleep.key, .sleepHours)
        XCTAssertEqual(sleep.series, [HealthPoint(day: "2026-09-30", value: 8.5), HealthPoint(day: "2026-10-01", value: 7.5)])
        XCTAssertEqual(sleep.latest, 7.5)
    }

    func testMissingAndFailedMetricsAreOmitted() {
        var i = input()
        i.daily[.steps] = [HealthBucket(day: at("2026-10-01T00:00:00-06:00"), value: 500)]
        i.failed = [.heartRate]
        let result = HealthDashboardBuilder.build(i, calendar: cal)
        XCTAssertEqual(result.block?.metrics.map(\.key), [.steps])
        let omitted = result.omitted.map { "\($0.key.rawValue):\($0.reason)" }
        XCTAssertEqual(omitted.count, 7)
        XCTAssertTrue(omitted.contains("heart_rate:read_failed"))
        XCTAssertTrue(omitted.contains("active_energy:no_data"))
        XCTAssertTrue(omitted.contains("sleep_hours:no_data"))
    }

    func testNoMetricsMeansNoBlockEvenWithRings() {
        var i = input()
        i.rings = HealthRings(move: HealthRing(value: 100, goal: 600), exercise: nil, stand: nil)
        let result = HealthDashboardBuilder.build(i, calendar: cal)
        XCTAssertNil(result.block)
        XCTAssertEqual(result.output(includeBlock: true)["health_block"] as? String, "")
        XCTAssertNil(result.output(includeBlock: false)["health_block"])
    }

    func testRingsWithoutGoalAreDropped() {
        var i = input()
        i.daily[.steps] = [HealthBucket(day: at("2026-10-01T00:00:00-06:00"), value: 500)]
        i.rings = HealthRings(move: HealthRing(value: 420.4, goal: 600), exercise: nil, stand: HealthRing(value: 9, goal: 0))
        XCTAssertEqual(HealthDashboardBuilder.build(i, calendar: cal).block?.rings,
                       HealthRings(move: HealthRing(value: 420, goal: 600), exercise: nil, stand: nil))
    }

    func testDaysAreClampedTo31() {
        let result = HealthDashboardBuilder.build(input(days: 40), calendar: cal)
        XCTAssertEqual(result.days, 31)
        XCTAssertEqual(result.rangeStart, "2026-09-01T00:00:00-06:00")
    }

    func testBridgeAdaptsObjCDictionary() throws {
        let stepsRows: [[String: Any]] = [["date": at("2026-10-01T00:00:00-06:00"), "value": NSNumber(value: 500)]]
        let daily: [String: Any] = ["steps": stepsRows, "bogus": stepsRows]
        let asleep: [[String: Any]] = [["start": at("2026-09-30T23:00:00-06:00"), "end": at("2026-10-01T06:00:00-06:00")]]
        let latest: [String: Any] = ["heart_rate": NSNumber(value: 71.6)]
        let rings: [String: Any] = ["move": [NSNumber(value: 420), NSNumber(value: 600)]]
        let raw: [String: Any] = ["days": NSNumber(value: 7), "now": at("2026-10-01T15:00:00-06:00"), "daily": daily,
                                  "latest": latest, "asleep": asleep, "rings": rings, "failed": ["hrv"]]
        let out = HealthKitOffloadBridge.dashboard(raw as NSDictionary, includeBlock: true, calendar: cal)
        XCTAssertEqual(out["days"] as? Int, 7)
        let fenced = try XCTUnwrap(out["health_block"] as? String)
        XCTAssertTrue(fenced.hasPrefix("```health\n"))
        let body = String(fenced.dropFirst("```health\n".count).dropLast("\n```".count))
        let block = try XCTUnwrap(HealthBlock.parse(body))
        XCTAssertEqual(block.metrics.map(\.key), [.steps, .sleepHours, .heartRate])
        XCTAssertEqual(block.metrics[1].latest, 7)
        XCTAssertEqual(block.metrics[2].latest, 72)
        XCTAssertEqual(block.rings?.move, HealthRing(value: 420, goal: 600))
        let omitted = try XCTUnwrap(out["omitted"] as? [[String: String]])
        XCTAssertTrue(omitted.contains(["key": "hrv", "reason": "read_failed"]))
        XCTAssertEqual((out["metrics"] as? [Any])?.count, 3)
    }

    func testOutOfRangeValuesAreDroppedNeverClamped() throws {
        var i = input()
        i.daily[.steps] = [HealthBucket(day: at("2026-09-30T00:00:00-06:00"), value: 250_000),
                           HealthBucket(day: at("2026-10-01T00:00:00-06:00"), value: 500)]
        i.daily[.restingHeartRate] = [HealthBucket(day: at("2026-09-30T00:00:00-06:00"), value: 58)]
        i.latest[.restingHeartRate] = 999
        i.daily[.weight] = [HealthBucket(day: at("2026-10-01T00:00:00-06:00"), value: -3)]
        i.rings = HealthRings(move: HealthRing(value: 2_000_000, goal: 600), exercise: HealthRing(value: 10, goal: 30), stand: nil)
        let block = try XCTUnwrap(HealthDashboardBuilder.build(i, calendar: cal).block)
        XCTAssertEqual(block.metrics.map(\.key), [.steps, .restingHeartRate])
        XCTAssertEqual(block.metrics[0].series, [HealthPoint(day: "2026-10-01", value: 500)])
        XCTAssertEqual(block.metrics[0].total, 500)
        XCTAssertEqual(block.metrics[1].latest, 58)
        XCTAssertEqual(block.rings, HealthRings(move: nil, exercise: HealthRing(value: 10, goal: 30), stand: nil))
    }

    func testEmittedBlockRoundTripsThroughParser() throws {
        var i = input()
        i.daily[.steps] = [HealthBucket(day: at("2026-09-30T00:00:00-06:00"), value: 8012.4),
                           HealthBucket(day: at("2026-10-01T00:00:00-06:00"), value: 10450)]
        i.daily[.weight] = [HealthBucket(day: at("2026-10-01T00:00:00-06:00"), value: 72.36)]
        i.asleep = [DateInterval(start: at("2026-09-30T23:00:00-06:00"), end: at("2026-10-01T06:59:00-06:00"))]
        i.rings = HealthRings(move: HealthRing(value: 420.4, goal: 600), exercise: nil, stand: HealthRing(value: 9, goal: 12))
        let block = try XCTUnwrap(HealthDashboardBuilder.build(i, calendar: cal).block)
        XCTAssertEqual(HealthBlock.parse(block.json()), block)
    }
}
