import XCTest
@testable import Senko

final class WeatherBlockTests: XCTestCase {
    static func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/weather/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testValidFixture() throws {
        let b = try XCTUnwrap(WeatherBlock.parse(Self.fixture("valid.json")))
        XCTAssertEqual(b.location, .init(name: "Mexico City", lat: 19.43, lon: -99.13))
        let c = try XCTUnwrap(b.current)
        XCTAssertEqual(c.time, date("2026-10-01T15:00:00Z"))
        XCTAssertEqual(c.condition, .partlyCloudy)
        XCTAssertEqual(c.tempC, 18.2)
        XCTAssertEqual(c.feelsC, 17.5)
        XCTAssertEqual(c.humidity, 0.62)
        XCTAssertEqual(c.windKmh, 9.0)
        XCTAssertEqual(c.windDeg, 120)
        XCTAssertEqual(c.uv, 4)
        XCTAssertEqual(c.isDay, true)
        XCTAssertEqual(b.hourly.count, 3)
        XCTAssertEqual(b.hourly[2].condition, .rain)
        XCTAssertEqual(b.hourly[0].precipChance, 0.1)
        XCTAssertEqual(b.daily.count, 2)
        XCTAssertEqual(b.daily[0].date, "2026-10-01")
        XCTAssertEqual(b.daily[0].sunrise, date("2026-10-01T12:58:00Z"))
        XCTAssertEqual(b.daily[1].condition, .mostlyClear)
        XCTAssertNil(b.daily[1].sunrise)
        XCTAssertEqual(b.alerts, [.init(summary: "Heavy rain warning", severity: "moderate")])
    }

    func testInvalidFixturesRenderAsCode() throws {
        XCTAssertNil(WeatherBlock.parse(try Self.fixture("partial.txt")))
        XCTAssertNil(WeatherBlock.parse(try Self.fixture("malformed.json")))
        XCTAssertNil(WeatherBlock.parse(try Self.fixture("future_version.json")))
        let big = try Self.fixture("oversize.json")
        XCTAssertGreaterThan(big.utf8.count, WeatherBlock.maxBytes)
        XCTAssertNil(WeatherBlock.parse(big))
    }

    func testLenientFixtureDropsInvalidElements() throws {
        let b = try XCTUnwrap(WeatherBlock.parse(Self.fixture("lenient.json")))
        XCTAssertEqual(b.location?.name?.count, 80)
        XCTAssertTrue(b.location?.name?.hasPrefix("Llanfair") ?? false)
        XCTAssertNil(b.location?.lat)
        XCTAssertNil(b.location?.lon)
        let c = try XCTUnwrap(b.current)
        XCTAssertEqual(c.condition, .unknown)
        XCTAssertNil(c.time)
        XCTAssertNil(c.humidity)
        XCTAssertNil(c.windDeg)
        XCTAssertNil(c.isDay)
        XCTAssertEqual(b.hourly.map(\.time), [date("2026-10-01T16:00:00Z"), date("2026-10-01T18:00:00Z")])
        XCTAssertEqual(b.hourly[0].condition, .unknown)
        XCTAssertNil(b.hourly[1].precipChance)
        XCTAssertEqual(b.daily.map(\.date), ["2026-10-01"])
        XCTAssertEqual(b.alerts, [.init(summary: "Heat advisory", severity: "unknown")])
    }

    func testDailyOnlyBlockIsValidAndCurrentOnlyBlockIsValid() {
        XCTAssertNotNil(WeatherBlock.parse(#"{"v":1,"daily":[{"date":"2026-10-01","high_c":20,"low_c":10}]}"#))
        XCTAssertNotNil(WeatherBlock.parse(#"{"v":1,"current":{"temp_c":20}}"#))
        XCTAssertNil(WeatherBlock.parse(#"{"v":1,"hourly":[{"time":"2026-10-01T10:00:00Z","temp_c":20}]}"#))
        XCTAssertNil(WeatherBlock.parse(#"{"current":{"temp_c":20}}"#))
        XCTAssertNil(WeatherBlock.parse(#"{"v":1,"current":{"temp_c":"20"}}"#))
    }

    func testCapsListLengths() throws {
        let hours = (0..<30).map { #"{"time":"2026-10-01T\#(String(format: "%02d", $0 % 24)):00:00Z","temp_c":20}"# }
        let days = (0..<12).map { #"{"date":"2026-10-\#(String(format: "%02d", $0 + 1))","high_c":20,"low_c":10}"# }
        let alerts = (0..<7).map { #"{"summary":"A\#($0)","severity":"minor"}"# }
        let text = #"{"v":1,"current":{"temp_c":1},"hourly":[\#(hours.joined(separator: ","))],"daily":[\#(days.joined(separator: ","))],"alerts":[\#(alerts.joined(separator: ","))]}"#
        let b = try XCTUnwrap(WeatherBlock.parse(text))
        XCTAssertEqual(b.hourly.count, 24)
        XCTAssertEqual(b.daily.count, 10)
        XCTAssertEqual(b.alerts.count, 5)
    }

    func testWeatherKitConditionTable() throws {
        struct Table: Decodable { var cases: [[String]] }
        let t = try JSONDecoder().decode(Table.self, from: Data(Self.fixture("conditions_weatherkit.json").utf8))
        XCTAssertEqual(t.cases.count, 36)
        for c in t.cases {
            XCTAssertEqual(WeatherBlockCondition.fromWeatherKit(c[0]).rawValue, c[1], c[0])
        }
    }

    func testWireConditionEnumMatchesContract() {
        XCTAssertEqual(WeatherBlockCondition.allCases.map(\.rawValue),
                       ["clear", "mostly_clear", "partly_cloudy", "cloudy", "fog", "drizzle", "rain",
                        "heavy_rain", "sleet", "snow", "hail", "thunderstorm", "windy", "unknown"])
    }

    func testRefreshPrompt() throws {
        XCTAssertEqual(try XCTUnwrap(WeatherBlock.parse(Self.fixture("valid.json"))).refreshPrompt,
                       "Refresh the weather for Mexico City.")
        XCTAssertEqual(try XCTUnwrap(WeatherBlock.parse(#"{"v":1,"current":{"temp_c":20}}"#)).refreshPrompt,
                       "Refresh the weather for my location.")
    }

    func testRoundTripThroughFencedMarkdown() throws {
        let b = try XCTUnwrap(WeatherBlock.parse(Self.fixture("valid.json")))
        let tz = try XCTUnwrap(TimeZone(identifier: "America/Mexico_City"))
        let md = b.fencedMarkdown(timeZone: tz)
        XCTAssertTrue(md.hasPrefix("```weather\n"))
        XCTAssertTrue(md.hasSuffix("\n```"))
        let body = String(md.dropFirst("```weather\n".count).dropLast("\n```".count))
        XCTAssertTrue(body.contains(#""time":"2026-10-01T09:00:00-06:00""#))
        XCTAssertEqual(WeatherBlock.parse(body), b)
    }

    // MARK: Task 9 contract fixtures (local date-times parsed in UTC)

    private let utc = TimeZone(identifier: "UTC")!
    private func parseUTC(_ text: String) -> WeatherBlock? { WeatherBlock.parse(text, timeZone: utc) }

    func testAtLimitFixtureIsAcceptedAndMatchesValid() throws {
        let text = try Self.fixture("at_limit.json")
        XCTAssertEqual(text.utf8.count, WeatherBlock.maxBytes)
        XCTAssertEqual(try XCTUnwrap(parseUTC(text)), try XCTUnwrap(parseUTC(Self.fixture("valid.json"))))
        XCTAssertNil(parseUTC(text + " "))
    }

    func testRangesInKeepsEveryBoundary() throws {
        let b = try XCTUnwrap(parseUTC(Self.fixture("ranges_in.json")))
        XCTAssertEqual(b.location, .init(name: nil, lat: -90, lon: 180))
        let c = try XCTUnwrap(b.current)
        XCTAssertEqual(c.time, date("2026-09-30T15:00:00Z"))
        XCTAssertEqual([c.tempC, c.feelsC, c.humidity, c.windKmh], [-100, 100, 1, 500])
        XCTAssertEqual(c.condition, .unknown)
        XCTAssertEqual(c.windDeg, 0)
        XCTAssertEqual(c.uv, 20)
        XCTAssertEqual(c.isDay, false)
        XCTAssertEqual(b.hourly.count, 2)
        XCTAssertEqual([b.hourly[0].tempC, b.hourly[1].tempC], [100, -100])
        XCTAssertEqual([b.hourly[0].precipChance, b.hourly[1].precipChance], [0, 1])
        XCTAssertEqual(b.hourly[1].time, date("2026-10-01T11:00:00Z"))
        XCTAssertEqual(b.daily.map(\.date), ["1000-01-01", "9999-12-31"])
        XCTAssertEqual(b.daily[0].condition, .unknown)
        XCTAssertEqual(try XCTUnwrap(b.daily[0].sunrise).timeIntervalSince1970,
                       date("2026-10-02T00:58:00Z").timeIntervalSince1970 + 0.5, accuracy: 0.001)
        XCTAssertEqual(b.daily[0].sunset, date("2026-10-01T18:55:00Z"))
        XCTAssertEqual([b.daily[1].highC, b.daily[1].lowC], [100, -100])
        XCTAssertEqual(b.alerts.map(\.summary), ["A", "B", "C"])
        XCTAssertEqual(b.alerts.map(\.severity), ["extreme", "unknown", "unknown"])
    }

    func testRangesOutDropsOrAbsentsEverything() throws {
        let b = try XCTUnwrap(parseUTC(Self.fixture("ranges_out.json")))
        XCTAssertNil(b.location)
        let c = try XCTUnwrap(b.current)
        XCTAssertEqual(c.tempC, 18)
        XCTAssertEqual(c.condition, .clear)
        XCTAssertNil(c.time); XCTAssertNil(c.feelsC); XCTAssertNil(c.humidity); XCTAssertNil(c.windKmh)
        XCTAssertNil(c.windDeg); XCTAssertNil(c.uv); XCTAssertNil(c.isDay)
        XCTAssertEqual(b.hourly.map(\.time), [date("2026-10-01T11:00:00Z")])
        XCTAssertEqual(b.hourly[0].tempC, 1)
        XCTAssertNil(b.hourly[0].precipChance)
        XCTAssertEqual(b.hourly[0].condition, .unknown)
        XCTAssertEqual(b.daily.map(\.date), ["2026-02-28"])
        XCTAssertNil(b.daily[0].precipChance)
        XCTAssertNil(b.daily[0].sunrise)
        XCTAssertTrue(b.alerts.isEmpty)
    }

    func testLimitsApplyCapsAfterValidation() throws {
        let b = try XCTUnwrap(parseUTC(Self.fixture("limits.json")))
        XCTAssertEqual(b.current?.tempC, 20)
        XCTAssertEqual(b.hourly.map(\.tempC), [1, 2, 3, 4] + (6...25).map(Double.init))
        XCTAssertEqual(b.daily.count, 10)
        XCTAssertEqual(b.daily.last?.lowC, 11)
        XCTAssertFalse(b.daily.contains { $0.date == "2026-10-4" })
        XCTAssertEqual(b.alerts.map(\.summary), (1...5).map { "Alert \($0)" })
        XCTAssertEqual(b.alerts.map(\.severity), ["moderate", "severe", "extreme", "unknown", "minor"])
    }

    func testTextFixtureTrimsThenCuts() throws {
        let b = try XCTUnwrap(parseUTC(Self.fixture("text.json")))
        XCTAssertEqual(b.location?.name, String(repeating: "a", count: 79) + " ")
        XCTAssertEqual(b.alerts.count, 3)
        XCTAssertEqual(b.alerts[0].summary, String(repeating: "a", count: 199) + "\u{1F600}")
        XCTAssertEqual(b.alerts[1].summary, String(repeating: "b", count: 199) + " ")
        XCTAssertEqual(b.alerts[1].severity, "severe")
        XCTAssertEqual(b.alerts[2], .init(summary: "Short", severity: "extreme"))
    }

    func testTimeCases() throws {
        struct Cases: Decodable { var datetime: [[JSONValue]]; var date: [[JSONValue]] }
        let t = try JSONDecoder().decode(Cases.self, from: Data(Self.fixture("time_cases.json").utf8))
        XCTAssertGreaterThan(t.datetime.count, 40)
        for c in t.datetime {
            guard case .string(let input) = c[0] else { return XCTFail("bad case") }
            let got = WeatherBlock.instant(input, timeZone: utc).map { Int64(($0.timeIntervalSince1970 * 1000).rounded(.down)) }
            if case .number(let ms) = c[1] { XCTAssertEqual(got, Int64(ms), input) } else { XCTAssertNil(got, input) }
        }
        for c in t.date {
            guard case .string(let input) = c[0], case .bool(let valid) = c[1] else { return XCTFail("bad case") }
            XCTAssertEqual(WeatherBlock.dayDate(input, timeZone: utc) != nil, valid, input)
        }
    }

    func testTopLevelCases() throws {
        struct Cases: Decodable { var cases: [[JSONValue]] }
        let t = try JSONDecoder().decode(Cases.self, from: Data(Self.fixture("top_level.json").utf8))
        for c in t.cases {
            guard case .string(let body) = c[0], case .bool(let renderable) = c[1] else { return XCTFail("bad case") }
            XCTAssertEqual(parseUTC(body) != nil, renderable, body)
        }
    }

    private enum JSONValue: Decodable {
        case string(String), number(Double), bool(Bool), null
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let b = try? c.decode(Bool.self) { self = .bool(b) }
            else if let d = try? c.decode(Double.self) { self = .number(d) }
            else { self = .string(try c.decode(String.self)) }
        }
    }
}
