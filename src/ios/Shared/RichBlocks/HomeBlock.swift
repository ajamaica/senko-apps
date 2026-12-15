import Foundation

enum HomeLockState: String, Equatable { case locked, unlocked, jammed, unknown }

struct HomeAccessory: Equatable {
    var name: String
    var room: String?
    var category: String
    var reachable: Bool
    var power: Bool?
    var brightness: Int?
    var currentTempC: Double?
    var targetTempC: Double?
    var lock: HomeLockState?
    /// Subset of HomeBlock.writableKeys, in that order.
    var writable: [String]

    func canWrite(_ characteristic: String) -> Bool { writable.contains(characteristic) }

    func hasValue(for characteristic: String) -> Bool {
        switch characteristic {
        case "power": return power != nil
        case "brightness": return brightness != nil
        case "target_temperature": return targetTempC != nil
        case "lock_target": return lock != nil
        default: return false
        }
    }
}

/// Parsed ```home block (iOS only). Contract and limits: src/shared/blocks/home/README.md.
struct HomeBlock: Equatable {
    static let language = "home"
    static let maxBytes = 16_384, maxAccessories = 24, maxScenes = 8, inlineAccessories = 6, maxName = 60
    static let categories: Set<String> = ["light", "fan", "thermostat", "lock", "door", "sensor", "switch",
                                          "outlet", "camera", "speaker", "blind", "sprinkler", "other"]
    static let writableKeys = ["power", "brightness", "target_temperature", "lock_target"]
    /// HAP target-temperature range used by the card's slider.
    static let targetRangeC: ClosedRange<Double> = 10...38

    var home: String?
    var room: String?
    var accessories: [HomeAccessory]
    var scenes: [String]

    // MARK: Parsing

    static func parse(_ text: String) -> HomeBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              obj["v"] != nil else { return nil }   // BlockJSON accepts an absent `v`; home requires it.
        let items = ((obj["accessories"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(parseAccessory) }
        let scenes = cleanScenes(((obj["scenes"] as? [Any]) ?? []).compactMap { $0 as? String })
        return assemble(home: obj["home"] as? String, room: obj["room"] as? String, accessories: items, scenes: scenes)
    }

    /// Caps, the same-name rule and the renderable check, shared by `parse` and `from`.
    private static func assemble(home: String?, room: String?, accessories: [HomeAccessory], scenes: [String]) -> HomeBlock? {
        var items = Array(accessories.prefix(maxAccessories))
        var seen = Set<String>(), duplicated = Set<String>()
        for a in items where !seen.insert(a.name.lowercased()).inserted { duplicated.insert(a.name.lowercased()) }
        for i in items.indices where duplicated.contains(items[i].name.lowercased()) { items[i].writable = [] }
        let names = Array(scenes.prefix(maxScenes))
        guard !items.isEmpty || !names.isEmpty else { return nil }
        return HomeBlock(home: home?.trimmedTruncated(maxName), room: room?.trimmedTruncated(maxName),
                         accessories: items, scenes: names)
    }

    /// Trim, cut, drop blanks and case-insensitive repeats (first wins). The cap is applied by the caller.
    /// `exactOnly` (the producer) also drops a scene whose cleaned name differs from the raw one:
    /// `trigger --name` would not match it exactly.
    private static func cleanScenes(_ raw: [String], exactOnly: Bool = false) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { r in r.trimmedTruncated(maxName).flatMap { exactOnly && $0 != r ? nil : $0 } }
            .filter { seen.insert($0.lowercased()).inserted }
    }

    private static func parseAccessory(_ o: [String: Any]) -> HomeAccessory? {
        guard let name = (o["name"] as? String)?.trimmedTruncated(maxName) else { return nil }
        var a = HomeAccessory(
            name: name, room: (o["room"] as? String)?.trimmedTruncated(maxName),
            category: (o["category"] as? String).flatMap { categories.contains($0) ? $0 : nil } ?? "other",
            reachable: BlockJSON.bool(o["reachable"]) ?? false, power: BlockJSON.bool(o["power"]),
            brightness: WeatherBlock.number(o["brightness"]).flatMap(validBrightness),
            currentTempC: WeatherBlock.number(o["current_temp_c"]).flatMap(validTemp),
            targetTempC: WeatherBlock.number(o["target_temp_c"]).flatMap(validTemp),
            lock: (o["lock"] as? String).flatMap(HomeLockState.init(rawValue:)), writable: [])
        let declared = Set(((o["writable"] as? [Any]) ?? []).compactMap { $0 as? String })
        a.writable = writableKeys.filter { declared.contains($0) && a.hasValue(for: $0) }
        return a
    }

    /// 0...100 as written (out of range → nil), rounded half away from zero.
    static func validBrightness(_ v: Double) -> Int? {
        v.isFinite && (0...100).contains(v) ? Int(v.rounded()) : nil
    }

    /// -50...100 °C as written (out of range → nil), rounded to 0.1.
    static func validTemp(_ v: Double) -> Double? {
        v.isFinite && (-50...100).contains(v) ? (v * 10).rounded() / 10 : nil
    }

    /// HAP current lock state: 0 unsecured, 1 secured, 2 jammed, 3 and anything else unknown.
    static func lockState(current v: Double) -> HomeLockState {
        if v == 0 { return .unlocked }
        if v == 1 { return .locked }
        if v == 2 { return .jammed }
        return .unknown
    }

    // MARK: Building from `apple-homekit get` dictionaries (HomeKitTool.full)

    /// `ambiguous` (optional bool) is set by the command for names that exist more than once in any home;
    /// such accessories are read-only because `set --name` could hit the other one.
    static func from(home: String?, room: String?, accessories: [[String: Any]], scenes: [String]) -> HomeBlock? {
        let items = accessories.compactMap(buildAccessory)
        guard var block = assemble(home: home, room: room, accessories: items, scenes: cleanScenes(scenes, exactOnly: true)) else { return nil }
        // Keep the body within maxBytes: drop trailing accessories until it fits.
        while block.body().utf8.count > maxBytes, !block.accessories.isEmpty {
            block.accessories.removeLast()
            if block.accessories.isEmpty && block.scenes.isEmpty { return nil }
        }
        return block
    }

    private static func buildAccessory(_ d: [String: Any]) -> HomeAccessory? {
        guard let rawName = d["name"] as? String, let name = rawName.trimmedTruncated(maxName) else { return nil }
        let chars = (d["services"] as? [[String: Any]] ?? []).flatMap { $0["characteristics"] as? [[String: Any]] ?? [] }
        func find(_ type: String) -> [String: Any]? { chars.first { $0["type"] as? String == type } }
        func number(_ c: [String: Any]?) -> Double? { WeatherBlock.number(c?["value"]) }
        func isWritable(_ c: [String: Any]?) -> Bool { (c?["properties"] as? [String])?.contains("writable") == true }

        let powerC = find("power"), brightnessC = find("brightness")
        let currentC = find("current_temperature"), targetC = find("target_temperature")
        let lockStateC = find("lock_state"), lockTargetC = find("lock_target")
        let lock = number(lockStateC).map(lockState(current:))
            ?? number(lockTargetC).map { $0 == 1 ? HomeLockState.locked : .unlocked }

        var a = HomeAccessory(
            name: name, room: (d["room"] as? String)?.trimmedTruncated(maxName),
            category: (d["category"] as? String).flatMap { categories.contains($0) ? $0 : nil } ?? "other",
            reachable: (d["reachable"] as? NSNumber)?.boolValue ?? false,
            power: (powerC?["value"] as? NSNumber).map(\.boolValue),
            brightness: number(brightnessC).flatMap(validBrightness),
            currentTempC: number(currentC).flatMap(validTemp), targetTempC: number(targetC).flatMap(validTemp),
            lock: lock, writable: [])
        let source: [String: [String: Any]?] = ["power": powerC, "brightness": brightnessC,
                                                "target_temperature": targetC, "lock_target": lockTargetC]
        let addressable = name == rawName && BlockJSON.bool(d["ambiguous"]) != true
        a.writable = addressable ? writableKeys.filter { isWritable(source[$0] ?? nil) && a.hasValue(for: $0) } : []
        return a
    }

    // MARK: Encoding

    /// The JSON between the fences (what `parse` and `maxBytes` measure).
    func body() -> String {
        var obj: [String: Any] = ["v": 1, "accessories": accessories.map(Self.json), "scenes": scenes]
        if let home { obj["home"] = home }
        if let room { obj["room"] = room }
        return BlockJSON.serialize(obj)
    }

    func fencedMarkdown() -> String { "```home\n\(body())\n```" }

    private static func json(_ a: HomeAccessory) -> [String: Any] {
        var d: [String: Any] = ["name": a.name, "category": a.category, "reachable": a.reachable, "writable": a.writable]
        if let v = a.room { d["room"] = v }
        if let v = a.power { d["power"] = v }
        if let v = a.brightness { d["brightness"] = v }
        if let v = a.currentTempC { d["current_temp_c"] = v }
        if let v = a.targetTempC { d["target_temp_c"] = v }
        if let v = a.lock { d["lock"] = v.rawValue }
        return d
    }
}

/// `data.value` of an `apple-homekit set` result.
enum HomeResultValue: Equatable {
    case bool(Bool)
    case number(Double)
}

/// Card arguments for `apple-homekit` (allowlist: home → apple-homekit: [set, trigger]).
/// Every write carries `--exact`, so a name that is not an exact match fails instead of
/// falling back to a substring match on another device. Contract: src/shared/blocks/home/README.md.
enum HomeCommand {
    static let command = "apple-homekit"

    static func power(_ name: String, _ on: Bool) -> [String] { set(name, "power", on ? "true" : "false") }
    static func brightness(_ name: String, _ value: Int) -> [String] { set(name, "brightness", String(min(100, max(0, value)))) }
    static func targetTemperature(_ name: String, _ celsius: Double) -> [String] {
        set(name, "target_temperature", format(snappedTarget(celsius)))
    }
    static func lock(_ name: String, locked: Bool) -> [String] { set(name, "lock_target", locked ? "locked" : "unlocked") }
    static func scene(_ name: String) -> [String] { ["trigger", "--exact", "--name", name] }

    /// 0.5 steps within HomeBlock.targetRangeC (non-finite → the range minimum).
    static func snappedTarget(_ celsius: Double) -> Double {
        let range = HomeBlock.targetRangeC
        guard celsius.isFinite else { return range.lowerBound }
        return min(range.upperBound, max(range.lowerBound, (celsius * 2).rounded() / 2))
    }

    private static func set(_ name: String, _ characteristic: String, _ value: String) -> [String] {
        ["set", "--exact", "--name", name, "--characteristic", characteristic, "--value", value]
    }

    /// POSIX decimal, no trailing ".0" (21 → "21", 22.5 → "22.5").
    private static func format(_ c: Double) -> String {
        c == c.rounded() ? String(Int(c)) : String(c)
    }

    /// The written value reported by `set` (`{"ok":true,…,"data":{"value":…}}`), nil if absent.
    static func resultValue(_ output: String) -> HomeResultValue? {
        guard let data = output.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = obj["data"] as? [String: Any], let n = d["value"] as? NSNumber else { return nil }
        return CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
    }
}
