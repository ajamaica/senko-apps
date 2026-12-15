import UIKit
import XCTest
@testable import Senko

final class WeatherCardModelTests: XCTestCase {
    private let mx = TimeZone(identifier: "America/Mexico_City")!
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    private func valid() throws -> WeatherBlock { try XCTUnwrap(WeatherBlock.parse(WeatherBlockTests.fixture("valid.json"))) }

    func testRegisteredAndFixedHeight() throws {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "Weather") == WeatherBlockRenderer.self)
        let body = try WeatherBlockTests.fixture("valid.json")
        let card = try XCTUnwrap(RichBlockRegistry.attachment(language: "weather", body: body, context: .init()))
        XCTAssertEqual(card.cardHeight, 168 + 48)
        XCTAssertNil(RichBlockRegistry.attachment(language: "weather", body: try WeatherBlockTests.fixture("partial.txt"), context: .init()))
        let dailyOnly = try XCTUnwrap(WeatherBlock.parse(#"{"v":1,"daily":[{"date":"2026-10-01","high_c":20,"low_c":10}]}"#))
        XCTAssertEqual(WeatherCardLayout.cardHeight(for: dailyOnly), 96 + 48)
    }

    func testInlineHoursSampleEveryThirdHour() throws {
        var b = try valid()
        b.hourly = (0..<24).map { .init(time: Date(timeIntervalSince1970: Double($0) * 3600), tempC: Double($0), precipChance: nil, condition: .clear) }
        XCTAssertEqual(WeatherCardLayout.inlineHours(b).map(\.tempC), [0, 3, 6, 9, 12, 15, 18, 21])
        b.hourly = Array(b.hourly.prefix(2))
        XCTAssertEqual(WeatherCardLayout.inlineHours(b).count, 1)
    }

    func testIsDayUsesSunriseAndSunset() throws {
        let b = try valid()
        XCTAssertTrue(WeatherCardLayout.isDay(date("2026-10-01T16:00:00Z"), in: b))   // 10:00 local
        XCTAssertFalse(WeatherCardLayout.isDay(date("2026-10-02T02:00:00Z"), in: b))  // 20:00 local
        var noSun = b
        noSun.daily = noSun.daily.map { var d = $0; d.sunrise = nil; d.sunset = nil; return d }
        XCTAssertTrue(WeatherCardLayout.isDay(date("2026-10-02T02:00:00Z"), in: noSun))
    }

    func testRangeBars() throws {
        let b = try valid()
        let span = try XCTUnwrap(WeatherCardLayout.span(b.daily))
        XCTAssertEqual(span, 12.0...24.5)
        let f = WeatherCardLayout.rangeFractions(low: 12.0, high: 23.0, in: span)
        XCTAssertEqual(f.start, 0, accuracy: 0.0001)
        XCTAssertEqual(f.end, 0.88, accuracy: 0.0001)
        let flat = WeatherCardLayout.rangeFractions(low: 5, high: 5, in: 5...5)
        XCTAssertEqual(flat.start, 0); XCTAssertEqual(flat.end, 1)
        XCTAssertNil(WeatherCardLayout.span([]))
    }

    func testLocaleUnits() {
        let us = Locale(identifier: "en_US"), de = Locale(identifier: "de_DE")
        XCTAssertEqual(WeatherFormat.preferredTemperatureUnit(locale: us).symbol, UnitTemperature.fahrenheit.symbol)
        XCTAssertEqual(WeatherFormat.preferredTemperatureUnit(locale: de).symbol, UnitTemperature.celsius.symbol)
        XCTAssertTrue(WeatherFormat.temperature(18.2, locale: us).contains("65"))
        XCTAssertTrue(WeatherFormat.temperature(18.2, locale: de).contains("18"))
        XCTAssertTrue(WeatherFormat.wind(16.09, locale: us).contains("mph"))
        XCTAssertTrue(WeatherFormat.wind(16.09, locale: us).contains("10"))
        XCTAssertTrue(WeatherFormat.wind(9, locale: de).contains("km/h"))
        XCTAssertEqual(WeatherFormat.percent(0.4, locale: us), "40%")
        XCTAssertEqual(WeatherFormat.converted(19.0, to: .fahrenheit), 66.2, accuracy: 0.001)
    }

    func testCompassAndDayLabel() {
        XCTAssertEqual(WeatherFormat.compass(120), "SE")
        XCTAssertEqual(WeatherFormat.compass(350), "N")
        XCTAssertEqual(WeatherFormat.compass(23), "NE")
        let now = date("2026-10-01T18:00:00Z")
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(WeatherFormat.dayLabel("2026-10-01", now: now, timeZone: mx, locale: us), AppLocalized("Today"))
        XCTAssertEqual(WeatherFormat.dayLabel("2026-10-02", now: now, timeZone: mx, locale: us), "Fri")
        XCTAssertEqual(WeatherFormat.dayLabel("bogus", now: now, timeZone: mx, locale: us), "bogus")
    }

    func testChartSpecs() throws {
        let b = try valid()
        let t = try XCTUnwrap(WeatherCharts.temperature(b, unit: .fahrenheit))
        XCTAssertEqual(t.kind, .line)
        XCTAssertEqual(t.xType, .time)
        XCTAssertEqual(t.yUnit, UnitTemperature.fahrenheit.symbol)
        XCTAssertEqual(t.series.count, 1)
        XCTAssertEqual(t.series[0].points.count, 3)
        XCTAssertEqual(t.series[0].points[0].x, .time(date("2026-10-01T16:00:00Z")))
        XCTAssertEqual(t.series[0].points[0].y, 66.2, accuracy: 0.001)
        let p = try XCTUnwrap(WeatherCharts.precipitation(b))
        XCTAssertEqual(p.kind, .bar)
        XCTAssertEqual(p.yUnit, "%")
        XCTAssertEqual(p.series[0].points.map(\.y), [10, 20, 40])
        var one = b
        one.hourly = Array(b.hourly.prefix(1))
        XCTAssertNil(WeatherCharts.temperature(one, unit: .celsius))
        XCTAssertNil(WeatherCharts.precipitation(one))
    }

    func testEveryConditionHasSymbolsAndLabel() {
        for c in WeatherBlockCondition.allCases {
            XCTAssertNotNil(UIImage(systemName: c.symbolName(isDay: true)), c.rawValue)
            XCTAssertNotNil(UIImage(systemName: c.symbolName(isDay: false)), c.rawValue)
            XCTAssertFalse(c.label.isEmpty)
        }
    }
}
