import XCTest
@testable import Senko

/// `apple-homekit set` value coercion and `list --block` assembly, without HomeKit.
final class HomeKitBlockBridgeTests: XCTestCase {
    private func isBool(_ v: Any?) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }
    private func coerce(_ raw: String, _ c: String, bool: Bool = false) -> Any? {
        HomeKitBlockBridge.coerceValue(raw, characteristic: c, booleanFormat: bool)
    }
    private func int(_ v: Any?) -> Int? { isBool(v) ? nil : (v as? NSNumber)?.intValue }
    private func double(_ v: Any?) -> Double? { isBool(v) ? nil : (v as? NSNumber)?.doubleValue }

    func testOneAndZeroAreNumbersForNonBooleanCharacteristics() {
        for c in ["brightness", "target_temperature", "hue", "saturation", "custom"] {
            XCTAssertEqual(int(coerce("1", c)), 1, c)
            XCTAssertEqual(int(coerce("0", c)), 0, c)
        }
        XCTAssertEqual(int(coerce("75", "brightness")), 75)
        XCTAssertEqual(double(coerce("22.5", "target_temperature")), 22.5)
    }

    func testNumbersAreLocaleIndependent() {
        // The old NSNumberFormatter path read "22,5" as 22.5 in de_DE and "22.5" as 225 or nil there.
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual(german.decimalSeparator, ",")
        XCTAssertEqual(double(coerce("22.5", "target_temperature")), 22.5)
        XCTAssertEqual(double(coerce(" 22.5\n", "target_temperature")), 22.5)
        XCTAssertEqual(double(coerce("-3.25", "target_temperature")), -3.25)
        XCTAssertEqual(double(coerce("+5", "hue")), 5)
        XCTAssertEqual(double(coerce("1.000", "brightness")), 1)
        XCTAssertNil(coerce("22,5", "target_temperature"))
        XCTAssertNil(coerce("1.234,5", "brightness"))
    }

    func testNumericCharacteristicsRejectNonNumbers() {
        for raw in ["", "abc", "true", "false", "on", "1e3", "0x10", "inf", "nan", ".5", "5.", "--5", "1 2", "٣"] {
            for c in ["brightness", "target_temperature", "hue", "saturation"] {
                XCTAssertNil(coerce(raw, c), "\(raw) \(c)")
            }
        }
    }

    func testHugeNumbersStillParseSoRangeCheckRejectsThem() {
        XCTAssertEqual(double(coerce("99999999999999999999", "brightness")), 1e20)
    }

    func testBooleanCharacteristics() {
        for raw in ["1", "true", "on", "TRUE", " On "] {
            XCTAssertTrue(isBool(coerce(raw, "power")), raw)
            XCTAssertEqual((coerce(raw, "power") as? NSNumber)?.boolValue, true, raw)
        }
        for raw in ["0", "false", "off", "False"] {
            XCTAssertTrue(isBool(coerce(raw, "power")), raw)
            XCTAssertEqual((coerce(raw, "power") as? NSNumber)?.boolValue, false, raw)
        }
        for raw in ["maybe", "50", "", "2", "locked"] { XCTAssertNil(coerce(raw, "power"), raw) }
        XCTAssertTrue(isBool(coerce("1", "00000024-0000-1000-8000-0026BB765291", bool: true)))
        XCTAssertNil(coerce("7", "00000024-0000-1000-8000-0026BB765291", bool: true))
    }

    func testLockTarget() {
        for raw in ["locked", "LOCKED", "secured", "1"] { XCTAssertEqual(int(coerce(raw, "lock_target")), 1, raw) }
        for raw in ["unlocked", "unsecured", "0"] { XCTAssertEqual(int(coerce(raw, "lock_target")), 0, raw) }
        XCTAssertFalse(isBool(coerce("locked", "lock_target")))
        for raw in ["ajar", "", "2", "true", "open"] { XCTAssertNil(coerce(raw, "lock_target"), raw) }
    }

    func testDoorTarget() {
        for raw in ["open", "Open", "0"] { XCTAssertEqual(int(coerce(raw, "door_target")), 0, raw) }
        for raw in ["closed", "1"] { XCTAssertEqual(int(coerce(raw, "door_target")), 1, raw) }
        for raw in ["locked", "ajar", "", "2"] { XCTAssertNil(coerce(raw, "door_target"), raw) }
    }

    func testOtherCharacteristicsKeepPreviousBehaviourExceptOneAndZero() {
        XCTAssertTrue(isBool(coerce("true", "custom")))
        XCTAssertTrue(isBool(coerce("FALSE", "custom")))
        XCTAssertEqual(coerce("hello", "custom") as? String, "hello")
        XCTAssertEqual(double(coerce("2.5", "custom")), 2.5)
    }

    func testRangeErrors() {
        func err(_ v: Any, _ c: String = "brightness", min: Int? = 0, max: Int? = 100, integer: Bool = true) -> String? {
            HomeKitBlockBridge.rangeError(for: v, characteristic: c, minimum: min.map(NSNumber.init(value:)),
                                          maximum: max.map(NSNumber.init(value:)), integerFormat: integer)
        }
        XCTAssertNil(err(NSNumber(value: 0)))
        XCTAssertNil(err(NSNumber(value: 100)))
        XCTAssertEqual(err(NSNumber(value: 101)), "Value 101 is out of range for 'brightness' (0 to 100).")
        XCTAssertEqual(err(NSNumber(value: -1)), "Value -1 is out of range for 'brightness' (0 to 100).")
        XCTAssertEqual(err(NSNumber(value: 70.5)), "Value 70.5 must be a whole number for 'brightness'.")
        XCTAssertNil(err(NSNumber(value: 22.5), "target_temperature", min: 10, max: 38, integer: false))
        XCTAssertEqual(err(NSNumber(value: 38.5), "target_temperature", min: 10, max: 38, integer: false),
                       "Value 38.5 is out of range for 'target_temperature' (10 to 38).")
        XCTAssertEqual(err(NSNumber(value: 5), "x", min: 10, max: nil, integer: false), "Value 5 is out of range for 'x' (at least 10).")
        XCTAssertEqual(err(NSNumber(value: 5), "x", min: nil, max: 3, integer: false), "Value 5 is out of range for 'x' (at most 3).")
        XCTAssertNil(err(NSNumber(value: 1e9), "x", min: nil, max: nil, integer: false), "no metadata, nothing to check")
        XCTAssertNil(err(NSNumber(value: true)), "booleans are not range checked")
        XCTAssertNil(err("text"), "strings are not range checked")
    }

    func testRangeErrorForCoercedValues() {
        let v = coerce("150", "brightness")!
        XCTAssertNotNil(HomeKitBlockBridge.rangeError(for: v, characteristic: "brightness", minimum: 0, maximum: 100, integerFormat: true))
        let ok = coerce("22.5", "target_temperature")!
        XCTAssertNil(HomeKitBlockBridge.rangeError(for: ok, characteristic: "target_temperature", minimum: 10, maximum: 38, integerFormat: false))
    }

    private func characteristic(_ type: String, _ value: Any, writable: Bool) -> [String: Any] {
        ["type": type, "value": value, "properties": writable ? ["readable", "writable"] : ["readable"]]
    }
    private func accessory(_ name: String, category: String, reachable: Bool = true, ambiguous: Bool? = nil,
                           _ chars: [[String: Any]]) -> NSDictionary {
        var d: [String: Any] = ["name": name, "room": "Living Room", "category": category, "reachable": NSNumber(value: reachable),
                                "blocked": NSNumber(value: false), "model": NSNull(),
                                "services": [["name": name, "type": "service", "characteristics": chars]]]
        if let ambiguous { d["ambiguous"] = ambiguous }
        return d as NSDictionary
    }
    private func body(_ md: String) -> String { String(md.dropFirst("```home\n".count).dropLast("\n```".count)) }

    func testBuildsBlockFromFullAccessoryDictionaries() throws {
        let accessories = [
            accessory("Floor Lamp", category: "light", [
                characteristic("power", NSNumber(value: 1), writable: true),
                characteristic("brightness", 70, writable: true),
                characteristic("hue", 30, writable: true)]),
            accessory("Thermostat", category: "thermostat", [
                characteristic("current_temperature", 21.53, writable: false),
                characteristic("target_temperature", 22, writable: true),
                characteristic("humidity", 0.4, writable: false)]),
            accessory("Front Door", category: "lock", [
                characteristic("lock_state", 1, writable: false),
                characteristic("lock_target", 1, writable: true)]),
            accessory("Porch Light", category: "light", reachable: false, [
                characteristic("power", NSNull(), writable: true)]),
            accessory("Hall Motion", category: "sensor", [
                characteristic("motion", false, writable: false)]),
        ]
        let md = HomeKitBlockBridge.homeBlock(home: "Home", room: "Living Room", accessories: accessories,
                                              scenes: ["Good Night", "Movie"])
        XCTAssertTrue(md.hasPrefix("```home\n"))
        let b = try XCTUnwrap(HomeBlock.parse(body(md)))
        XCTAssertEqual(b.home, "Home")
        XCTAssertEqual(b.room, "Living Room")
        XCTAssertEqual(b.scenes, ["Good Night", "Movie"])
        let lamp = b.accessories[0]
        XCTAssertEqual(lamp.power, true)
        XCTAssertEqual(lamp.brightness, 70)
        XCTAssertEqual(lamp.writable, ["power", "brightness"])
        let thermostat = b.accessories[1]
        XCTAssertEqual(thermostat.currentTempC, 21.5)
        XCTAssertEqual(thermostat.targetTempC, 22)
        XCTAssertEqual(thermostat.writable, ["target_temperature"])
        XCTAssertEqual(b.accessories[2].lock, .locked)
        XCTAssertEqual(b.accessories[2].writable, ["lock_target"])
        XCTAssertFalse(b.accessories[3].reachable)
        XCTAssertNil(b.accessories[3].power)
        XCTAssertEqual(b.accessories[3].writable, [])
        XCTAssertEqual(b.accessories[4].category, "sensor")
        XCTAssertEqual(b.accessories[4].writable, [])
    }

    func testAmbiguousAndAlteredNamesAreReadOnly() throws {
        let power = [characteristic("power", NSNumber(value: 1), writable: true)]
        let long = String(repeating: "n", count: 70)
        let md = HomeKitBlockBridge.homeBlock(home: "Home", room: nil, accessories: [
            accessory("Marked", category: "light", ambiguous: true, power),
            accessory("Twin", category: "light", power),
            accessory("twin", category: "light", power),
            accessory(long, category: "light", power),
            accessory(" Padded ", category: "light", power),
            accessory("Fine", category: "light", ambiguous: false, power),
        ], scenes: [])
        let b = try XCTUnwrap(HomeBlock.parse(body(md)))
        XCTAssertEqual(b.accessories.map(\.writable), [[], [], [], [], [], ["power"]])
        XCTAssertEqual(b.accessories[3].name.count, 60)
        XCTAssertEqual(b.accessories[4].name, "Padded")
        XCTAssertEqual(b.accessories.map(\.room), Array(repeating: "Living Room", count: 6))
    }

    func testBuilderCapsAndEmpty() throws {
        let many = (0..<30).map { ["name": "Lamp \($0)", "category": "light", "reachable": true] as [String: Any] }
        let b = try XCTUnwrap(HomeBlock.from(home: "Home", room: nil, accessories: many,
                                             scenes: (0..<10).map { "Scene \($0)" }))
        XCTAssertEqual(b.accessories.count, 24)
        XCTAssertEqual(b.scenes.count, 8)
        XCTAssertEqual(HomeKitBlockBridge.homeBlock(home: "Home", room: nil, accessories: [], scenes: []), "")
        XCTAssertEqual(HomeKitBlockBridge.homeBlock(home: "Home", room: nil, accessories: [["name": " "] as NSDictionary], scenes: [" "]), "")
    }

    func testBuilderStaysWithinMaxBytes() throws {
        // 24 accessories with 60 seven-byte characters per name and room is ~12 KB of text alone.
        let wide = String(repeating: "\u{1F600}\u{FE0F}", count: 60)
        let many = (0..<24).map { i -> [String: Any] in
            ["name": "\(i)" + wide, "room": wide, "category": "light", "reachable": true]
        }
        let b = try XCTUnwrap(HomeBlock.from(home: wide, room: wide, accessories: many, scenes: (0..<8).map { "\($0)" + wide }))
        XCTAssertLessThanOrEqual(b.body().utf8.count, HomeBlock.maxBytes)
        XCTAssertLessThan(b.accessories.count, 24)
        XCTAssertEqual(b.accessories.first?.name.hasPrefix("0"), true)
        XCTAssertNotNil(HomeBlock.parse(b.body()))
    }

    func testBuilderOmitsScenesWhoseNameWasCleaned() throws {
        let long = String(repeating: "s", count: 70)
        let raw = [" Movie", "Night ", long] + (0..<10).map { "Scene \($0)" } + ["scene 0", "  "]
        let b = try XCTUnwrap(HomeBlock.from(home: nil, room: nil, accessories: [], scenes: raw))
        XCTAssertEqual(b.scenes, (0..<8).map { "Scene \($0)" }, "altered names dropped, then dedupe, then cap 8")
        XCTAssertNil(HomeBlock.from(home: nil, room: nil, accessories: [], scenes: [" Movie"]))
        // Parsing is unchanged: a model/other producer's padded scene is trimmed, not dropped.
        XCTAssertEqual(HomeBlock.parse(#"{"v":1,"scenes":[" Movie"]}"#)?.scenes, ["Movie"])
    }

    func testMatchIndex() {
        let names = ["Movie Night", "movie", "Lamp", "Desk Lamp"]
        func m(_ q: String, _ exact: Bool) -> Int { HomeKitBlockBridge.matchIndex(in: names, query: q, exact: exact) }
        XCTAssertEqual(m("MOVIE", true), 1, "exact beats an earlier substring hit")
        XCTAssertEqual(m("MOVIE", false), 1)
        XCTAssertEqual(m("lamp", true), 2)
        XCTAssertEqual(m("Night", false), 0, "substring fallback without --exact")
        XCTAssertEqual(m("Night", true), -1, "no substring fallback with --exact")
        XCTAssertEqual(m("Mov", true), -1)
        XCTAssertEqual(m("Mov", false), 0)
        XCTAssertEqual(m("Kitchen", false), -1)
        XCTAssertEqual(m(" Movie", true), -1, "no trimming of the query")
        XCTAssertEqual(HomeKitBlockBridge.matchIndex(in: [], query: "x", exact: false), -1)
    }

    func testLockStateMapping() {
        XCTAssertEqual(HomeBlock.lockState(current: 0), .unlocked)
        XCTAssertEqual(HomeBlock.lockState(current: 1), .locked)
        XCTAssertEqual(HomeBlock.lockState(current: 2), .jammed)
        XCTAssertEqual(HomeBlock.lockState(current: 3), .unknown)
    }

    func testLockFallsBackToTargetWhenNoState() throws {
        let md = HomeKitBlockBridge.homeBlock(home: nil, room: nil, accessories: [
            accessory("A", category: "lock", [characteristic("lock_target", 0, writable: true)]),
            accessory("B", category: "lock", [characteristic("lock_state", 2, writable: false),
                                              characteristic("lock_target", 1, writable: true)])], scenes: [])
        let b = try XCTUnwrap(HomeBlock.parse(body(md)))
        XCTAssertEqual(b.accessories.map(\.lock), [.unlocked, .jammed])
    }
}
