import XCTest
@testable import Senko

final class SenseBlockTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/sense/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func json(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try fixture(name).utf8)) as? [String: Any])
    }

    func testValidFixture() throws {
        let block = try XCTUnwrap(SenseBlock.parse(try fixture("valid.json"), timeZone: utc))
        XCTAssertEqual(block.time.timeIntervalSince1970 * 1000, 1_791_662_700_000)
        XCTAssertEqual(block.activity, "walking")
        XCTAssertEqual(block.motion, "moving")
        XCTAssertEqual(block.orientation, "portrait")
        XCTAssertEqual(block.headingDeg, 182)
        XCTAssertEqual(block.pressureHpa, 781.4)
        XCTAssertEqual(block.altitudeM, 2241)
        XCTAssertEqual(block.lightLux, 320)
        XCTAssertEqual(block.proximity, "near")
        XCTAssertEqual(block.readings, SenseReading.allCases)
        XCTAssertEqual(SenseCardLayout.tiles(block), [.activity, .motion, .orientation, .heading])
    }

    func testInvalidFixtures() throws {
        for name in ["partial.txt", "malformed.json", "future_version.json", "oversize.json"] {
            XCTAssertNil(SenseBlock.parse(try fixture(name), timeZone: utc), name)
        }
        XCTAssertGreaterThan(try fixture("oversize.json").utf8.count, SenseBlock.maxBytes)
    }

    func testAtLimitFixtureIsExactlyMaxBytesAndValid() throws {
        let body = try fixture("at_limit.json")
        XCTAssertEqual(body.utf8.count, SenseBlock.maxBytes)
        XCTAssertEqual(SenseBlock.parse(body, timeZone: utc)?.proximity, "near")
        XCTAssertNil(SenseBlock.parse(body + " ", timeZone: utc))
    }

    func testSharedCases() throws {
        let cases = try XCTUnwrap(try json("cases.json")["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 27)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let data = try JSONSerialization.data(withJSONObject: try XCTUnwrap(c["block"]), options: [.fragmentsAllowed])
            let block = SenseBlock.parse(String(decoding: data, as: UTF8.self), timeZone: utc)
            XCTAssertEqual(block != nil, c["valid"] as? Bool, name)
            guard let block else { continue }
            XCTAssertEqual(block.time.timeIntervalSince1970 * 1000, (c["time_ms"] as? NSNumber)?.doubleValue, name)
            let e = try XCTUnwrap(c["expect"] as? [String: Any], name)
            func num(_ k: String) -> Double? { (e[k] as? NSNumber)?.doubleValue }
            XCTAssertEqual(block.activity, e["activity"] as? String, name)
            XCTAssertEqual(block.motion, e["motion"] as? String, name)
            XCTAssertEqual(block.orientation, e["orientation"] as? String, name)
            XCTAssertEqual(block.headingDeg.map(Double.init), num("heading_deg"), name)
            XCTAssertEqual(block.pressureHpa, num("pressure_hpa"), name)
            XCTAssertEqual(block.altitudeM, num("altitude_m"), name)
            XCTAssertEqual(block.lightLux, num("light_lux"), name)
            XCTAssertEqual(block.proximity, e["proximity"] as? String, name)
        }
    }

    func testClassification() throws {
        let root = try json("classify.json")
        for case let c as [Any] in try XCTUnwrap(root["orientation"] as? [Any]) {
            let v = try XCTUnwrap(c[0] as? [NSNumber]).map(\.doubleValue)
            XCTAssertEqual(SenseBlock.orientation(x: v[0], y: v[1], z: v[2]), c[1] as? String, "\(v)")
        }
        for case let c as [Any] in try XCTUnwrap(root["motion"] as? [Any]) {
            let rms = try XCTUnwrap(c[0] as? NSNumber).doubleValue
            XCTAssertEqual(SenseBlock.motion(rms: rms), c[1] as? String, "\(rms)")
        }
        for case let c as [Any] in try XCTUnwrap(root["compass"] as? [Any]) {
            let heading = try XCTUnwrap(c[0] as? NSNumber).doubleValue
            XCTAssertEqual(SenseBlock.compassPoint(heading), c[1] as? String, "\(heading)")
        }
        XCTAssertNil(SenseBlock.orientation(x: .nan, y: 0, z: 9.8))
        XCTAssertNil(SenseBlock.motion(rms: .infinity))
    }

    func testSnapshotBuilderProducesParsableBlock() throws {
        let time = Date(timeIntervalSince1970: 1_791_641_100)
        let sample = SensorSample(time: time, up: [0, 0.02, 0.99], userAccelRMS: 0.05, heading: 359.7,
                                  pressureKPa: 101.327, altitudeM: 12.6, activity: "stationary")
        let mexico = TimeZone(identifier: "America/Mexico_City")!
        let block = SensorSnapshotBuilder.block(sample)
        XCTAssertEqual(block.orientation, "face_up")
        XCTAssertEqual(block.motion, "still")
        XCTAssertEqual(block.headingDeg, 0)
        XCTAssertEqual(block.pressureHpa, 1013.3)
        XCTAssertEqual(block.altitudeM, 13)
        XCTAssertEqual(block.activity, "stationary")

        let out = SensorSnapshotBuilder.output(sample, durationMs: 1000, includeBlock: true, timeZone: mexico)
        XCTAssertEqual(out["time"] as? String, "2026-10-10T08:05:00-06:00")
        XCTAssertNil(out["v"])
        XCTAssertEqual(out["unavailable"] as? [String], ["light_lux", "proximity"])
        XCTAssertEqual(out["heading_reference"] as? String, "magnetic")
        let md = try XCTUnwrap(out["sense_block"] as? String)
        XCTAssertTrue(md.hasPrefix("```sense\n") && md.hasSuffix("\n```"))
        let body = String(md.dropFirst("```sense\n".count).dropLast("\n```".count))
        XCTAssertEqual(SenseBlock.parse(body, timeZone: utc), block)
    }

    func testSnapshotBuilderDropsOutOfRangeValues() {
        let sample = SensorSample(time: Date(), up: nil, userAccelRMS: nil, heading: nil,
                                  pressureKPa: 5, altitudeM: 12_000, activity: "flying")
        let block = SensorSnapshotBuilder.block(sample)
        XCTAssertTrue(block.readings.isEmpty)
        let out = SensorSnapshotBuilder.output(sample, durationMs: 200, includeBlock: true)
        XCTAssertEqual(out["sense_block"] as? String, "")
        XCTAssertEqual((out["unavailable"] as? [String])?.count, 8)
    }

    func testActivityPriority() {
        XCTAssertEqual(SensorSnapshotBuilder.activityName(stationary: true, walking: false, running: false, cycling: false, automotive: true), "automotive")
        XCTAssertEqual(SensorSnapshotBuilder.activityName(stationary: false, walking: true, running: true, cycling: false, automotive: false), "running")
        XCTAssertNil(SensorSnapshotBuilder.activityName(stationary: false, walking: false, running: false, cycling: false, automotive: false))
    }

    func testFormatting() {
        let us = Locale(identifier: "en_US"), de = Locale(identifier: "de_DE")
        XCTAssertEqual(SenseFormat.altitude(2241, locale: us), "7,352 ft")
        XCTAssertEqual(SenseFormat.altitude(2241, locale: de), "2.241 m")
        XCTAssertEqual(SenseFormat.heading(182, locale: us), "182° S")
        XCTAssertEqual(SenseFormat.pressure(1013.4, locale: us), "1,013 hPa")
        XCTAssertEqual(SenseBlock.refreshPrompt, "Refresh my sensor readings.")
    }

    func testRendererRegistered() throws {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "sense") == SenseBlockRenderer.self)
        XCTAssertTrue(RichBlockRegistry.renderer(for: "SENSE") == SenseBlockRenderer.self)
        XCTAssertNil(RichBlockRegistry.attachment(language: "sense", body: try fixture("partial.txt"), context: RichBlockContext()))
    }

    @MainActor
    func testPromptLinkPrefillsNewChat() {
        let router = QuickActionRouter.shared
        _ = router.consumeWidgetDraft()
        let initial = router.newChatTrigger
        DeepLinkRouter.handle(url: URL(string: "senko://action/prompt?text=Start%20my%20work%20day%20%26%20check%20mail")!,
                              shareCoordinator: .shared)
        XCTAssertEqual(router.newChatTrigger, initial + 1)
        XCTAssertEqual(router.consumeWidgetDraft(), "Start my work day & check mail")
        DeepLinkRouter.handle(url: URL(string: "senko://action/prompt?text=%20%20")!, shareCoordinator: .shared)
        DeepLinkRouter.handle(url: URL(string: "senko://action/prompt")!, shareCoordinator: .shared)
        router.openPrompt(String(repeating: "a", count: QuickActionRouter.maxLinkPromptLength + 1))
        XCTAssertEqual(router.newChatTrigger, initial + 1)
        XCTAssertNil(router.consumeWidgetDraft())
        QuickActionWorkflow.shared.reset(reason: "prompt link test cleanup")
    }
}
