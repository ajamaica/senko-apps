import XCTest
@testable import Senko

final class HomeBlockTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/home/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func parsed(_ name: String) throws -> HomeBlock { try XCTUnwrap(HomeBlock.parse(fixture(name)), name) }
    private func accessory(_ b: HomeBlock, _ name: String) throws -> HomeAccessory {
        try XCTUnwrap(b.accessories.first { $0.name == name }, name)
    }

    func testParsesValidBlock() throws {
        let b = try parsed("valid.json")
        XCTAssertEqual(b.home, "Home")
        XCTAssertEqual(b.room, "Living Room")
        XCTAssertEqual(b.accessories.map(\.name), ["Floor Lamp", "Thermostat", "Front Door", "Porch Light"])
        let lamp = b.accessories[0]
        XCTAssertEqual(lamp.category, "light")
        XCTAssertTrue(lamp.reachable)
        XCTAssertEqual(lamp.power, true)
        XCTAssertEqual(lamp.brightness, 70)
        XCTAssertEqual(lamp.writable, ["power", "brightness"])
        let thermostat = b.accessories[1]
        XCTAssertNil(thermostat.room)
        XCTAssertEqual(thermostat.currentTempC, 21.5)
        XCTAssertEqual(thermostat.targetTempC, 22)
        XCTAssertEqual(thermostat.writable, ["target_temperature"])
        XCTAssertEqual(b.accessories[2].lock, .locked)
        XCTAssertEqual(b.accessories[2].writable, ["lock_target"])
        XCTAssertFalse(b.accessories[3].reachable)
        XCTAssertEqual(b.accessories[3].power, false)
        XCTAssertEqual(b.accessories[3].writable, ["power"])
        XCTAssertEqual(b.scenes, ["Good Night", "Movie"])
    }

    func testInvalidBlocks() throws {
        for name in ["partial.txt", "malformed.json", "unknown_version.json"] {
            XCTAssertNil(HomeBlock.parse(try fixture(name)), name)
        }
        XCTAssertNil(HomeBlock.parse(#"{"accessories":[{"name":"A"}]}"#), "missing v")
        XCTAssertNil(HomeBlock.parse(#"{"v":1,"accessories":[],"scenes":[]}"#), "nothing renderable")
        XCTAssertNil(HomeBlock.parse(#"{"v":1,"accessories":"x","scenes":{}}"#), "wrong container types")
        XCTAssertNil(HomeBlock.parse(#"[{"v":1,"scenes":["A"]}]"#), "top-level array")
        XCTAssertNil(HomeBlock.parse(#"{"v":1,"scenes":["A"]} trailing"#), "trailing text")
    }

    func testVersionRules() {
        let body = #","scenes":["A"]}"#
        XCTAssertNotNil(HomeBlock.parse(#"{"v":1"# + body))
        XCTAssertNotNil(HomeBlock.parse(#"{"v":1.0"# + body))
        for v in [#""1""#, "true", "null", "0", "2", "1.5"] {
            XCTAssertNil(HomeBlock.parse(#"{"v":\#(v)"# + body), v)
        }
    }

    func testOversizeIsRejected() throws {
        let text = try fixture("oversize.json")
        XCTAssertGreaterThan(text.utf8.count, HomeBlock.maxBytes)
        XCTAssertNil(HomeBlock.parse(text))
    }

    func testSizeBoundary() throws {
        let prefix = #"{"v":1,"scenes":["A"],"home":""#, suffix = #""}"#
        let pad = HomeBlock.maxBytes - prefix.utf8.count - suffix.utf8.count
        // Non-blank padding so the home text is not the thing under test; exactly 16384 bytes is accepted.
        let atLimit = prefix + String(repeating: "h", count: pad) + suffix
        XCTAssertEqual(atLimit.utf8.count, 16_384)
        XCTAssertNotNil(HomeBlock.parse(atLimit))
        XCTAssertNil(HomeBlock.parse(prefix + String(repeating: "h", count: pad + 1) + suffix))
    }

    func testLenientFields() throws {
        let b = try parsed("lenient.json")
        XCTAssertNil(b.home)
        XCTAssertEqual(b.room, "Kitchen")
        XCTAssertEqual(b.accessories.map(\.name), ["Strip", "Back Door", "Heater"])
        let strip = b.accessories[0]
        XCTAssertEqual(strip.category, "other")
        XCTAssertFalse(strip.reachable)
        XCTAssertNil(strip.power)
        XCTAssertNil(strip.brightness)
        XCTAssertEqual(strip.writable, [])
        XCTAssertNil(b.accessories[1].lock)
        XCTAssertEqual(b.accessories[1].writable, [])
        XCTAssertNil(b.accessories[2].targetTempC)
        XCTAssertEqual(b.accessories[2].currentTempC, 19.0)
        XCTAssertEqual(b.accessories[2].writable, [])
        XCTAssertEqual(b.scenes, ["Morning", "A scene name that is much longer than the sixty character li"])
    }

    func testValueRangesAndRounding() throws {
        let b = try parsed("ranges.json")
        let edges = try accessory(b, "Edges")
        XCTAssertEqual(edges.brightness, 100)
        XCTAssertEqual(edges.currentTempC, -50)
        XCTAssertEqual(edges.targetTempC, 100)
        let zero = try accessory(b, "Zero")
        XCTAssertEqual(zero.brightness, 0)
        XCTAssertEqual(zero.currentTempC, 100)
        let over = try accessory(b, "Over")
        XCTAssertNil(over.brightness, "100.4 is out of range as written, not clamped or rounded down")
        XCTAssertNil(over.currentTempC)
        XCTAssertNil(over.targetTempC)
        let round = try accessory(b, "Round")
        XCTAssertEqual(round.brightness, 50)
        XCTAssertEqual(round.currentTempC, 21.3)
        XCTAssertEqual(round.targetTempC, 22.0)
        XCTAssertEqual(try accessory(b, "Half").brightness, 1)
        let types = try accessory(b, "Types")
        XCTAssertNil(types.power, "1 is not a bool")
        XCTAssertNil(types.brightness, "true is not a number")
        XCTAssertNil(types.currentTempC)
        XCTAssertNil(types.targetTempC)
        XCTAssertFalse(types.reachable)
    }

    func testWritableIsCanonicalAndNeedsValue() throws {
        let b = try parsed("writable.json")
        XCTAssertEqual(try accessory(b, "Lamp").writable, ["power", "brightness"])
        XCTAssertEqual(try accessory(b, "Thermo").writable, [])
        let lock = try accessory(b, "Lock")
        XCTAssertEqual(lock.lock, .jammed)
        XCTAssertEqual(lock.writable, ["lock_target"])
        XCTAssertEqual(try accessory(b, "Case").writable, [])
    }

    func testSameNameAccessoriesAreReadOnly() throws {
        let b = try parsed("duplicates.json")
        XCTAssertEqual(b.accessories.map(\.name), ["Lamp", "Desk", "lamp"])
        XCTAssertEqual(b.accessories.map(\.writable), [[], ["power"], []])
        XCTAssertEqual(b.accessories.map(\.room), ["Kitchen", "Office", "Hall"])
    }

    func testSameNameRuleIgnoresDroppedElements() throws {
        let b = try XCTUnwrap(HomeBlock.parse(#"{"v":1,"accessories":[{"name":"Lamp","power":true,"writable":["power"]},{"name":"lamp","room":5,"power":true,"writable":["power"]}, {"name":"  "}]}"#))
        XCTAssertEqual(b.accessories.map(\.writable), [[], []], "both valid elements share a name")
        let single = try XCTUnwrap(HomeBlock.parse(#"{"v":1,"accessories":[{"name":"Lamp","power":true,"writable":["power"]},{"name":" ","power":true}]}"#))
        XCTAssertEqual(single.accessories.map(\.writable), [["power"]])
    }

    func testTextTrimmingCuttingAndSceneDedupe() throws {
        let b = try parsed("text.json")
        XCTAssertEqual(b.accessories[0].name, "Padded")
        XCTAssertEqual(b.accessories[1].name, "012345678901234567890123456789012345678901234567890123456789")
        XCTAssertEqual(b.scenes, ["Movie", "Night"])
    }

    func testCutKeepsTrailingWhitespace() throws {
        let name = String(repeating: "a", count: 59) + " b"
        let b = try XCTUnwrap(HomeBlock.parse(#"{"v":1,"accessories":[{"name":"\#(name)"}]}"#))
        XCTAssertEqual(b.accessories[0].name, String(repeating: "a", count: 59) + " ")
    }

    func testLimits() throws {
        let acc = (0..<30).map { #"{"name":"Lamp \#($0)","category":"light","reachable":true}"# }.joined(separator: ",")
        let scenes = (0..<10).map { #""Scene \#($0)""# }.joined(separator: ",")
        let b = try XCTUnwrap(HomeBlock.parse(#"{"v":1,"accessories":[\#(acc)],"scenes":[\#(scenes)]}"#))
        XCTAssertEqual(b.accessories.count, 24)
        XCTAssertEqual(b.accessories.last?.name, "Lamp 23")
        XCTAssertEqual(b.scenes.count, 8)
    }

    func testCapsApplyAfterValidation() throws {
        let invalid = (0..<10).map { _ in #"{"category":"light"}"# }.joined(separator: ",")
        let valid = (0..<24).map { #"{"name":"Lamp \#($0)"}"# }.joined(separator: ",")
        let blankScenes = (0..<10).map { _ in #""  ""# }.joined(separator: ",")
        let b = try XCTUnwrap(HomeBlock.parse(#"{"v":1,"accessories":[\#(invalid),\#(valid)],"scenes":[\#(blankScenes),"Real"]}"#))
        XCTAssertEqual(b.accessories.count, 24)
        XCTAssertEqual(b.scenes, ["Real"])
    }

    func testBodyRoundTrips() throws {
        let b = try parsed("valid.json")
        XCTAssertEqual(HomeBlock.parse(b.body()), b)
        XCTAssertTrue(b.fencedMarkdown().hasPrefix("```home\n"))
        XCTAssertTrue(b.fencedMarkdown().hasSuffix("\n```"))
        let d = try parsed("duplicates.json")
        XCTAssertEqual(HomeBlock.parse(d.body()), d)
    }
}
