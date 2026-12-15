import Foundation
import XCTest
@testable import Senko

final class WeatherBridgeCharacterizationTests: XCTestCase {
    func testNilBlockSourceIsEmpty() {
        XCTAssertEqual(WeatherOffloadBridge.weatherBlock(from: nil, name: "X", timeZone: nil), "")
    }
    func testBlockUsesTheExistingBuilderAndDeviceRenderingZone() {
        let date = Date(timeIntervalSince1970: 1_793_808_000)
        let snapshot = WeatherSnapshot(lat: 35.68, lon: 139.69,
            current: .init(date: date, condition: "mostlyClear", tempC: 18.234, feelsC: 17.46, humidity: 0.6234,
                windKmh: 9.04, windDeg: 359.6, uv: 4, isDaylight: true),
            hourly: [.init(date: date, condition: "heavyRain", tempC: 19.04, precipChance: 0.333)],
            daily: [.init(date: date, condition: "clear", highC: 25.5, lowC: 18.2, precipChance: 0.125, sunrise: date, sunset: nil)],
            alerts: [.init(summary: "Fixture advisory", severity: "minor")])
        let zone = TimeZone(identifier: "Asia/Tokyo")!
        let result = WeatherOffloadBridge.weatherBlock(from: WeatherBlockSource(snapshot: snapshot), name: "Tokyo", timeZone: zone)
        let expected = WeatherBlockBuilder.build(snapshot, name: "Tokyo", locationTimeZone: zone).fencedMarkdown(timeZone: .current)
        XCTAssertEqual(result, expected)
        XCTAssertTrue(result.hasPrefix("```weather\n"))
    }
}

private final class WeatherLiveObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var result: (NSDictionary?, Error?)?
    private var count = 0
    func set(_ value: NSDictionary?, _ error: Error?) { lock.lock(); defer { lock.unlock() }; result = (value, error); count += 1 }
    var value: (NSDictionary?, Error?)? { lock.lock(); defer { lock.unlock() }; return result }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
}

/// Selected separately so unavailable WeatherKit authorization is not counted as a passing data oracle.
final class WeatherBridgeLiveProbeTests: XCTestCase {
    func testWeatherKitAuthorizationAndHourlyCount() async throws {
        guard ProcessInfo.processInfo.environment["SENKO_LIVE_WEATHERKIT"] == "1" else {
            throw XCTSkip("Select with TEST_RUNNER_SENKO_LIVE_WEATHERKIT=1 for a live WeatherKit request")
        }
        let done = expectation(description: "WeatherKit response"), observation = WeatherLiveObservation()
        WeatherOffloadBridge.fetchWeather(forLatitude: 51.5074, longitude: -0.1278) { value, error in
            let object: NSDictionary? = value.map { report in
                var wire = WeatherBridgeMapping.jsonObject(report)
                wire["block_source"] = report.blockSource
                return wire as NSDictionary
            }
            observation.set(object, error); done.fulfill()
        }
        await fulfillment(of: [done], timeout: 35)
        XCTAssertEqual(observation.calls, 1)
        let result = try XCTUnwrap(observation.value)
        if let error = result.1 {
            let error = error as NSError
            print("WEATHER_LIVE_PROBE unavailable domain=\(error.domain) code=\(error.code)")
            throw XCTSkip("WeatherKit authorization/data unavailable: \(error.domain) \(error.code)")
        }
        let value = try XCTUnwrap(result.0)
        XCTAssertEqual(Set(value.allKeys.compactMap { $0 as? String }), ["current", "hourly", "daily", "minute", "alerts", "block_source"])
        XCTAssertTrue(value["block_source"] is WeatherBlockSource)
        let hourly = try XCTUnwrap(value["hourly"] as? [[String: Any]])
        let daily = try XCTUnwrap(value["daily"] as? [[String: Any]])
        XCTAssertTrue((1...48).contains(hourly.count)); XCTAssertTrue((1...10).contains(daily.count))
        for key in ["current", "hourly", "daily", "minute", "alerts"] {
            XCTAssertTrue(JSONSerialization.isValidJSONObject([try XCTUnwrap(value[key])]))
        }
        let current = try XCTUnwrap(value["current"] as? [String: Any])
        let required: Set<String> = ["condition", "temperature_c", "apparent_temperature_c", "humidity", "wind_speed_kmh", "wind_direction", "pressure_hpa", "pressure_trend", "uv_index", "visibility_km", "dew_point_c", "cloud_cover", "is_daylight", "location"]
        XCTAssertTrue(required.isSubset(of: Set(current.keys)))
        XCTAssertTrue(Set(current.keys).isSubset(of: required.union(["wind_gust_kmh"])))
        XCTAssertEqual(current["location"] as? [String: Double], ["latitude": 51.5074, "longitude": -0.1278])
        XCTAssertNotNil(current["uv_index"] as? Int)
        let dates = try hourly.map { hour -> String in
            let date = try XCTUnwrap(hour["date"] as? String)
            XCTAssertNotNil(date.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"#, options: .regularExpression))
            XCTAssertNotNil((hour["hour"] as? String)?.range(of: #"^[0-9]{2}:[0-9]{2}$"#, options: .regularExpression))
            return date
        }
        for pair in zip(dates, dates.dropFirst()) { XCTAssertLessThan(pair.0, pair.1) }
        for day in daily { XCTAssertNotNil((day["date"] as? String)?.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression)) }
        let minute = try XCTUnwrap(value["minute"] as? [String: Any])
        let available = try XCTUnwrap(minute["available"] as? Bool)
        let minutes = try XCTUnwrap(minute["minutes"] as? [[String: Any]])
        if available {
            XCTAssertNotNil(minute["summary"] as? String)
            for item in minutes { XCTAssertEqual(Set(item.keys), ["date", "minute", "precip_chance", "precip_intensity_mmh"]) }
        } else {
            XCTAssertFalse((minute["reason"] as? String ?? "").isEmpty)
            XCTAssertTrue(minutes.isEmpty)
        }
        for alert in try XCTUnwrap(value["alerts"] as? [[String: Any]]) { XCTAssertEqual(Set(alert.keys), ["summary", "severity", "source", "region"]) }
        print("WEATHER_LIVE_PROBE available hourly=\(hourly.count) daily=\(daily.count)")
    }
}
