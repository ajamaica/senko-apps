import Foundation
import XCTest
@testable import Senko

final class BrowserBridgeOutputTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("browser-output-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testScreenshotKeepsMillisecondFilenameAndExactBytes() throws {
        let data = Data([0xff, 0xd8, 1, 2, 3, 0xff, 0xd9])
        let result = BrowserBridgeOutput.make(.init(text: "snapshot", base64Image: data.base64EncodedString()),
            folder: root, allowHostPath: false, withBase64: false, now: Date(timeIntervalSince1970: 1_793_815_200.125))
        XCTAssertEqual(result.imagePath, "/var/senko/browser/screenshot_1793815200125.jpg")
        XCTAssertEqual(result.senkoURL, "senko://browser/screenshot_1793815200125.jpg")
        XCTAssertNil(result.imageBase64)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("screenshot_1793815200125.jpg")), data)
        XCTAssertEqual(Set(result.jsonObject.keys), ["text", "success", "image_path", "senko_url"])
    }
    func testUnwritableFolderReturnsBase64WithoutExposingRuntimeHostPath() throws {
        let blocked = root.appendingPathComponent("file"); try Data([1]).write(to: blocked)
        let encoded = Data([1, 2, 3]).base64EncodedString()
        let result = BrowserBridgeOutput.make(.init(text: "snapshot", base64Image: encoded, imageFilePath: "/private/host.jpg"),
            folder: blocked, allowHostPath: false, withBase64: false)
        XCTAssertEqual(result.imageBase64, encoded)
        XCTAssertNil(result.imagePath); XCTAssertNil(result.senkoURL)
    }
    func testUndecodableImageStillHasAFallbackAndEmptyImageHasNoKeys() {
        let result = BrowserBridgeOutput.make(.init(text: "snapshot", base64Image: "invalid!"), folder: root, allowHostPath: false, withBase64: false)
        XCTAssertEqual(result.imageBase64, "invalid!")
        let empty = BrowserBridgeOutput.make(.init(text: "empty", base64Image: "", imageFilePath: "", pageURL: ""), folder: root, allowHostPath: true, withBase64: true)
        XCTAssertEqual(Set(empty.jsonObject.keys), ["text", "success"])
    }
    func testHostSnapshotIsAvailableOutsideRuntimeWithoutExtraBase64() {
        let result = BrowserBridgeOutput.make(.init(text: "snapshot", base64Image: "invalid!", imageFilePath: "/host.jpg"),
            folder: nil, allowHostPath: true, withBase64: false)
        XCTAssertEqual(result.imagePath, "/host.jpg"); XCTAssertNil(result.imageBase64)
    }
    func testUnsafeFetchNamesNeverWriteInsideOrOutsideTheFolder() throws {
        let folder = root.appendingPathComponent("browser")
        for name in ["a/b.bin", "..", ".", "", "../escape.bin", "/absolute.bin"] {
            let result = BrowserBridgeOutput.make(.init(text: "fetched", fetchedFileData: Data([7]), fetchedFileName: name),
                folder: folder, allowHostPath: false, withBase64: false)
            XCTAssertNil(result.fetchedPath); XCTAssertNil(result.fetchedSenkoURL)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }
    func testValidFetchOverwritesAndEmptyDataRemainsPresent() throws {
        let name = "1700000000_x.bin"
        let first = BrowserBridgeOutput.make(.init(text: "fetched", fetchedFileData: Data([7]), fetchedFileName: name),
            folder: root, allowHostPath: false, withBase64: false)
        XCTAssertEqual(first.fetchedPath, "/var/senko/browser/" + name)
        let second = BrowserBridgeOutput.make(.init(text: "fetched", fetchedFileData: Data(), fetchedFileName: name),
            folder: root, allowHostPath: false, withBase64: false)
        XCTAssertEqual(second.fetchedBytes, 0)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(name)), Data())
    }
}

final class WeatherBridgeMappingTests: XCTestCase {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func report(hourCount: Int = 1, dayCount: Int = 1, longitude: Double = 139.69) -> WeatherBridgeReport {
        let wind = WeatherWindValue(speedKmh: 36.123456789, gustKmh: nil, direction: "Localized east", degrees: 90)
        let condition = WeatherTextValue(rawValue: "mostlyClear", description: "Localized condition")
        let current = WeatherCurrentValue(date: date("2026-11-04T18:00:00Z"), condition: condition,
            temperatureC: 10.123456789, apparentC: 20, humidity: 0.123456789, wind: wind,
            pressureHpa: 1013.25, pressureTrend: "Localized trend", uvIndex: 7, visibilityKm: 10,
            dewPointC: 1, cloudCover: 0.333333333, isDaylight: true)
        let hour = WeatherHourValue(date: current.date, condition: condition, temperatureC: current.temperatureC,
            apparentC: 20, humidity: current.humidity, precipitationChance: 0.25, precipitationMm: 2.54,
            wind: wind, uvIndex: 7, cloudCover: 0.333, isDaylight: true)
        let day = WeatherDayValue(date: date("2026-11-04T15:00:00Z"), condition: condition, highC: 30,
            lowC: 10, precipitationChance: 0.25, precipitationMm: 2.54, wind: wind, uvIndex: 7,
            sunrise: date("2026-11-04T12:45:00Z"), sunset: nil)
        return WeatherBridgeReport(latitude: 35.68, longitude: longitude, current: current,
            hourly: Array(repeating: hour, count: hourCount), daily: Array(repeating: day, count: dayCount),
            minute: .available(summary: "Fixture", minutes: [.init(date: current.date, precipitationChance: 0, intensityMmh: 0)]),
            alerts: (0..<7).map { .init(summary: "Alert \($0)", severity: .init(rawValue: "minor", description: "Localized severity"), source: "Fixture", region: "") },
            deviceTimeZone: TimeZone(identifier: "America/Mexico_City")!)
    }
    func testRemoteDailyDateAndDeviceTimeFieldsRemainDistinct() throws {
        let object = WeatherBridgeMapping.jsonObject(report())
        let hour = try XCTUnwrap((object["hourly"] as? [[String: Any]])?.first)
        let day = try XCTUnwrap((object["daily"] as? [[String: Any]])?.first)
        XCTAssertEqual(hour["hour"] as? String, "12:00")
        XCTAssertEqual(hour["date"] as? String, "2026-11-04T18:00:00Z")
        XCTAssertEqual(day["date"] as? String, "2026-11-05")
        XCTAssertEqual(day["sunrise"] as? String, "06:45")
        XCTAssertNil(day["sunset"]); XCTAssertNil(day["wind_gust_kmh"])
    }
    func testPlainValuesKeepPrecisionAndCardRawVocabulary() throws {
        let report = report(), object = WeatherBridgeMapping.jsonObject(report)
        let current = try XCTUnwrap(object["current"] as? [String: Any])
        XCTAssertEqual(current["temperature_c"] as? Double, 10.123456789)
        XCTAssertEqual(current["humidity"] as? Double, 0.123456789)
        XCTAssertEqual(current["condition"] as? String, "Localized condition")
        XCTAssertEqual(report.blockSource.snapshot.current.condition, "mostlyClear")
        XCTAssertEqual(report.blockSource.snapshot.alerts.first?.severity, "minor")
        XCTAssertEqual(report.blockSource.snapshot.current.windKmh, 36.123456789)
        XCTAssertNil(current["precip_amount_mm"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(object))
    }
    func testCapsAgreeBetweenJSONAndSnapshotWithoutTruncatingAlerts() throws {
        let report = report(hourCount: 60, dayCount: 12), object = WeatherBridgeMapping.jsonObject(report)
        XCTAssertEqual((object["hourly"] as? [Any])?.count, 48)
        XCTAssertEqual((object["daily"] as? [Any])?.count, 10)
        XCTAssertEqual(report.blockSource.snapshot.hourly.count, 48)
        XCTAssertEqual(report.blockSource.snapshot.daily.count, 10)
        XCTAssertEqual(report.blockSource.snapshot.alerts.count, 7)
        XCTAssertEqual((object["alerts"] as? [Any])?.count, 7)
    }
    func testZeroPrecipitationIsAnAvailableMinuteForecast() throws {
        let minute = try XCTUnwrap(WeatherBridgeMapping.jsonObject(report())["minute"] as? [String: Any])
        XCTAssertEqual(minute["available"] as? Bool, true)
        XCTAssertEqual((minute["minutes"] as? [[String: Any]])?.first?["precip_intensity_mmh"] as? Double, 0)
        XCTAssertNil(minute["reason"])
    }
    func testInvalidCoordinatesCompleteWithTheSpecifiedError() async throws {
        for (lat, lon) in [(Double.nan, 0.0), (Double.infinity, 0), (91, 0), (-91, 0), (0, Double.nan), (0, Double.infinity), (0, 181), (0, -181)] {
            let error: String? = await withCheckedContinuation { done in
                WeatherOffloadBridge.fetchWeather(forLatitude: lat, longitude: lon) { result, error in
                    XCTAssertNil(result)
                    done.resume(returning: error?.localizedDescription)
                }
            }
            XCTAssertEqual(error, "Invalid coordinates: latitude must be between -90 and 90 and longitude between -180 and 180.")
        }
    }
}
