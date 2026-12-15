import XCTest
@testable import Senko

final class WeatherBlockBuilderTests: XCTestCase {
    private let tz = TimeZone(identifier: "America/Mexico_City")!  // UTC-6, no DST since 2022
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    private func snapshot(hours: Int = 30, days: Int = 12, alerts: [WeatherSnapshot.Alert] = []) -> WeatherSnapshot {
        let now = date("2026-10-01T15:20:00Z")
        return WeatherSnapshot(
            lat: 19.43261, lon: -99.13321,
            current: .init(date: now, condition: "partlyCloudy", tempC: 18.234, feelsC: 17.46, humidity: 0.6234,
                           windKmh: 9.04, windDeg: 359.6, uv: 4, isDaylight: true),
            hourly: (0..<hours).map { i in
                .init(date: date("2026-10-01T13:00:00Z").addingTimeInterval(Double(i) * 3600),
                      condition: i == 2 ? "heavyRain" : "cloudy", tempC: 19.04, precipChance: 0.333)
            },
            daily: (0..<days).map { i in
                .init(date: date("2026-10-01T06:00:00Z").addingTimeInterval(Double(i) * 86_400), condition: "sunShowers",
                      highC: 23.04, lowC: 11.96, precipChance: 0.4,
                      sunrise: date("2026-10-01T12:58:00Z"), sunset: nil)
            },
            alerts: alerts)
    }

    func testNormalizesCurrent() throws {
        let b = WeatherBlockBuilder.build(snapshot(), name: "  Mexico City  ", locationTimeZone: tz)
        XCTAssertEqual(b.location, .init(name: "Mexico City", lat: 19.43, lon: -99.13))
        let c = try XCTUnwrap(b.current)
        XCTAssertEqual(c.condition, .partlyCloudy)
        XCTAssertEqual(c.tempC, 18.2)
        XCTAssertEqual(c.feelsC, 17.5)
        XCTAssertEqual(c.humidity, 0.62)
        XCTAssertEqual(c.windKmh, 9.0)
        XCTAssertEqual(c.windDeg, 0)  // 359.6 rounds to 360 → 0
        XCTAssertEqual(c.uv, 4)
        XCTAssertEqual(c.isDay, true)
    }

    func testHourlyStartsAtCurrentHourAndIsCapped() {
        let b = WeatherBlockBuilder.build(snapshot(), name: nil, locationTimeZone: tz)
        XCTAssertEqual(b.hourly.count, 24)
        XCTAssertEqual(b.hourly.first?.time, date("2026-10-01T15:00:00Z"))
        XCTAssertEqual(b.hourly.first?.condition, .heavyRain)
        XCTAssertEqual(b.hourly.first?.tempC, 19.0)
        XCTAssertEqual(b.hourly.first?.precipChance, 0.33)
    }

    func testDailyUsesLocationDayAndIsCapped() {
        let b = WeatherBlockBuilder.build(snapshot(), name: nil, locationTimeZone: tz)
        XCTAssertEqual(b.daily.count, 10)
        XCTAssertEqual(b.daily[0].date, "2026-10-01")
        XCTAssertEqual(b.daily[1].date, "2026-10-02")
        XCTAssertEqual(b.daily[0].condition, .rain)
        XCTAssertEqual(b.daily[0].highC, 23.0)
        XCTAssertEqual(b.daily[0].lowC, 12.0)
        XCTAssertEqual(b.daily[0].sunrise, date("2026-10-01T12:58:00Z"))
    }

    /// Tokyo (+09:00) seen from a -06:00 device: WeatherKit day starts are Tokyo midnights, which fall on the
    /// previous calendar day in the device zone. The card must show Tokyo's dates.
    private func tokyoSnapshot() -> WeatherSnapshot {
        var s = snapshot(days: 3)
        s.lat = 35.68; s.lon = 139.69
        s.current.date = date("2026-10-01T15:20:00Z")  // 2026-10-02 00:20 in Tokyo, 2026-10-01 09:20 on the device
        s.daily = (0..<3).map { i in
            .init(date: date("2026-10-01T15:00:00Z").addingTimeInterval(Double(i) * 86_400), condition: "clear",
                  highC: 25, lowC: 18, precipChance: 0, sunrise: nil, sunset: nil)
        }
        return s
    }

    private func onDevice(_ zone: TimeZone, _ body: () throws -> Void) rethrows {
        let saved = NSTimeZone.default
        NSTimeZone.default = zone
        defer { NSTimeZone.default = saved }
        try body()
    }

    func testDailyDatesAreTheLocationsDaysNotTheDevices() {
        onDevice(TimeZone(secondsFromGMT: -21_600)!) {
            let b = WeatherBlockBuilder.build(tokyoSnapshot(), name: "Tokyo", locationTimeZone: TimeZone(identifier: "Asia/Tokyo"))
            XCTAssertEqual(b.daily.map(\.date), ["2026-10-02", "2026-10-03", "2026-10-04"])
        }
    }

    func testDailyDatesWithoutAZoneUseTheLongitude() {
        onDevice(TimeZone(secondsFromGMT: -21_600)!) {
            let b = WeatherBlockBuilder.build(tokyoSnapshot(), name: nil, locationTimeZone: nil)
            XCTAssertEqual(b.daily.first?.date, "2026-10-02")
        }
    }

    func testNameRules() {
        XCTAssertNil(WeatherBlockBuilder.build(snapshot(), name: "   ", locationTimeZone: tz).location?.name)
        XCTAssertNil(WeatherBlockBuilder.build(snapshot(), name: nil, locationTimeZone: tz).location?.name)
        XCTAssertEqual(WeatherBlockBuilder.build(snapshot(), name: String(repeating: "x", count: 200), locationTimeZone: tz)
            .location?.name?.count, 80)
    }

    func testAlerts() {
        let alerts = [WeatherSnapshot.Alert(summary: "  ", severity: "minor"),
                      .init(summary: "Flood watch", severity: "weird")]
            + (0..<6).map { WeatherSnapshot.Alert(summary: "A\($0)", severity: "severe") }
        let b = WeatherBlockBuilder.build(snapshot(alerts: alerts), name: nil, locationTimeZone: tz)
        XCTAssertEqual(b.alerts.count, 5)
        XCTAssertEqual(b.alerts[0], .init(summary: "Flood watch", severity: "unknown"))
        XCTAssertEqual(b.alerts[1].severity, "severe")
    }

    func testOutputRoundTripsAndFits() throws {
        let alerts = (0..<5).map { _ in WeatherSnapshot.Alert(summary: String(repeating: "w", count: 300), severity: "extreme") }
        let b = WeatherBlockBuilder.build(snapshot(alerts: alerts), name: "Mexico City", locationTimeZone: tz)
        let md = b.fencedMarkdown(timeZone: tz)
        let body = String(md.dropFirst("```weather\n".count).dropLast("\n```".count))
        XCTAssertLessThanOrEqual(body.utf8.count, WeatherBlock.maxBytes)
        XCTAssertTrue(body.contains(#""time":"2026-10-01T09:20:00-06:00""#))
        XCTAssertEqual(WeatherBlock.parse(body), b)
    }
}
