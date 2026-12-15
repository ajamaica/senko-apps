import Foundation

/// Shared weather condition. Contract: src/shared/blocks/weather/README.md.
/// (Not named `WeatherCondition`, which WeatherKit already declares.)
enum WeatherBlockCondition: String, CaseIterable {
    case clear
    case mostlyClear = "mostly_clear"
    case partlyCloudy = "partly_cloudy"
    case cloudy, fog, drizzle, rain
    case heavyRain = "heavy_rain"
    case sleet, snow, hail, thunderstorm, windy, unknown

    /// Missing or unrecognised wire values become `.unknown`.
    init(wire: Any?) {
        self = (wire as? String).flatMap(WeatherBlockCondition.init(rawValue:)) ?? .unknown
    }

    /// Maps WeatherKit's `WeatherCondition.rawValue` (e.g. "partlyCloudy").
    static func fromWeatherKit(_ raw: String) -> WeatherBlockCondition {
        switch raw {
        case "clear", "hot": return .clear
        case "mostlyClear": return .mostlyClear
        case "partlyCloudy": return .partlyCloudy
        case "mostlyCloudy", "cloudy": return .cloudy
        case "foggy", "haze", "smoky": return .fog
        case "drizzle": return .drizzle
        case "rain", "sunShowers": return .rain
        case "heavyRain": return .heavyRain
        case "sleet", "freezingRain", "freezingDrizzle", "wintryMix": return .sleet
        case "snow", "flurries", "heavySnow", "blizzard", "blowingSnow", "sunFlurries": return .snow
        case "hail": return .hail
        case "thunderstorms", "isolatedThunderstorms", "scatteredThunderstorms",
             "strongStorms", "tropicalStorm", "hurricane": return .thunderstorm
        case "windy", "breezy", "blowingDust": return .windy
        default: return .unknown
        }
    }
}

/// Parsed ```weather block (v1). Contract and limits: src/shared/blocks/weather/README.md.
struct WeatherBlock: Equatable {
    static let maxBytes = 16_384, maxHourly = 24, maxDaily = 10, maxAlerts = 5, maxName = 80, maxSummary = 200
    static let severities: Set<String> = ["minor", "moderate", "severe", "extreme", "unknown"]

    struct Location: Equatable { var name: String?; var lat: Double?; var lon: Double? }
    struct Current: Equatable {
        var time: Date?
        var condition: WeatherBlockCondition
        var tempC: Double
        var feelsC: Double?
        var humidity: Double?
        var windKmh: Double?
        var windDeg: Int?
        var uv: Int?
        var isDay: Bool?
    }
    struct Hour: Equatable {
        var time: Date
        var tempC: Double
        var precipChance: Double?
        var condition: WeatherBlockCondition
    }
    struct Day: Equatable {
        var date: String
        var highC: Double
        var lowC: Double
        var precipChance: Double?
        var condition: WeatherBlockCondition
        var sunrise: Date?
        var sunset: Date?
    }
    struct Alert: Equatable { var summary: String; var severity: String }

    var location: Location?
    var current: Current?
    var hourly: [Hour]
    var daily: [Day]
    var alerts: [Alert]

    /// What "↻ Refresh" sends (contract wording, not localized: it is a prompt for the model).
    var refreshPrompt: String { "Refresh the weather for \(location?.name ?? "my location")." }

    // MARK: Parsing

    static func parse(_ text: String) -> WeatherBlock? { parse(text, timeZone: .current) }

    /// `timeZone` applies to date-times without an offset (tests pass UTC).
    static func parse(_ text: String, timeZone: TimeZone) -> WeatherBlock? {
        guard text.utf8.count <= maxBytes, let data = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              number(obj["v"]) == 1 else { return nil }
        // Order matters (contract "Caps and order"): drop non-objects, validate, then cap.
        func elements<T>(_ key: String, _ parse: ([String: Any], TimeZone) -> T?, cap: Int) -> [T] {
            guard let array = obj[key] as? [Any] else { return [] }
            return Array(array.compactMap { ($0 as? [String: Any]).flatMap { parse($0, timeZone) } }.prefix(cap))
        }
        let block = WeatherBlock(
            location: (obj["location"] as? [String: Any]).flatMap { parseLocation($0, timeZone) },
            current: (obj["current"] as? [String: Any]).flatMap { parseCurrent($0, timeZone) },
            hourly: elements("hourly", parseHour, cap: maxHourly),
            daily: elements("daily", parseDay, cap: maxDaily),
            alerts: elements("alerts", parseAlert, cap: maxAlerts))
        guard block.current != nil || !block.daily.isEmpty else { return nil }
        return block
    }

    /// Trimmed, non-blank, at most `maxName` characters.
    static func cleanName(_ s: String?) -> String? { s?.trimmedTruncated(maxName) }

    /// Midnight of a `yyyy-MM-dd` day in `timeZone`; nil when not exactly a real calendar date (years 1000-9999).
    static func dayDate(_ ymd: String, timeZone: TimeZone = .current) -> Date? {
        guard ymd.utf8.count == 10 else { return nil }
        return LenientTime.parse(ymd, timeZone: timeZone)
    }

    /// A JSON number that is not a boolean and is finite.
    static func number(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        return d.isFinite ? d : nil
    }

    static func bool(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    /// Contract date-time: no date-only form; offset-less values are device local time.
    static func instant(_ v: Any?, timeZone: TimeZone = .current) -> Date? {
        (v as? String).flatMap { LenientTime.parse($0, timeZone: timeZone, allowDateOnly: false) }
    }

    /// A number inside `range`, as written (never clamped); nil otherwise.
    private static func number(_ v: Any?, in range: ClosedRange<Double>) -> Double? {
        number(v).flatMap { range.contains($0) ? $0 : nil }
    }

    private static let temperatureRange = -100.0...100.0

    private static func parseLocation(_ o: [String: Any], _ tz: TimeZone) -> Location? {
        var lat = number(o["lat"], in: -90...90), lon = number(o["lon"], in: -180...180)
        if lat == nil || lon == nil { lat = nil; lon = nil }
        let name = cleanName(o["name"] as? String)
        guard name != nil || lat != nil else { return nil }
        return Location(name: name, lat: lat, lon: lon)
    }

    private static func parseCurrent(_ o: [String: Any], _ tz: TimeZone) -> Current? {
        guard let temp = number(o["temp_c"], in: temperatureRange) else { return nil }
        return Current(
            time: instant(o["time"], timeZone: tz),
            condition: WeatherBlockCondition(wire: o["condition"]),
            tempC: temp,
            feelsC: number(o["feels_c"], in: temperatureRange),
            humidity: number(o["humidity"], in: 0...1),
            windKmh: number(o["wind_kmh"], in: 0...500),
            windDeg: number(o["wind_deg"], in: 0...360).map { Int($0.rounded()) % 360 },
            uv: number(o["uv"], in: 0...20).map { Int($0.rounded()) },
            isDay: bool(o["is_day"]))
    }

    private static func parseHour(_ o: [String: Any], _ tz: TimeZone) -> Hour? {
        guard let time = instant(o["time"], timeZone: tz), let temp = number(o["temp_c"], in: temperatureRange) else { return nil }
        return Hour(time: time, tempC: temp, precipChance: number(o["precip_chance"], in: 0...1),
                    condition: WeatherBlockCondition(wire: o["condition"]))
    }

    private static func parseDay(_ o: [String: Any], _ tz: TimeZone) -> Day? {
        guard let date = o["date"] as? String, dayDate(date) != nil,
              let high = number(o["high_c"], in: temperatureRange),
              let low = number(o["low_c"], in: temperatureRange), high >= low else { return nil }
        return Day(date: date, highC: high, lowC: low, precipChance: number(o["precip_chance"], in: 0...1),
                   condition: WeatherBlockCondition(wire: o["condition"]),
                   sunrise: instant(o["sunrise"], timeZone: tz), sunset: instant(o["sunset"], timeZone: tz))
    }

    private static func parseAlert(_ o: [String: Any], _ tz: TimeZone) -> Alert? {
        guard let summary = (o["summary"] as? String)?.trimmedTruncated(maxSummary) else { return nil }
        let sev = o["severity"] as? String ?? "unknown"
        return Alert(summary: summary, severity: severities.contains(sev) ? sev : "unknown")
    }

    // MARK: Serialization

    func jsonObject(timeZone: TimeZone = .current) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        iso.timeZone = timeZone
        iso.formatOptions = [.withInternetDateTime]
        var o: [String: Any] = ["v": 1]
        if let l = location {
            var d: [String: Any] = [:]
            if let n = l.name { d["name"] = n }
            if let lat = l.lat, let lon = l.lon { d["lat"] = lat; d["lon"] = lon }
            o["location"] = d
        }
        if let c = current {
            var d: [String: Any] = ["condition": c.condition.rawValue, "temp_c": c.tempC]
            if let t = c.time { d["time"] = iso.string(from: t) }
            if let v = c.feelsC { d["feels_c"] = v }
            if let v = c.humidity { d["humidity"] = v }
            if let v = c.windKmh { d["wind_kmh"] = v }
            if let v = c.windDeg { d["wind_deg"] = v }
            if let v = c.uv { d["uv"] = v }
            if let v = c.isDay { d["is_day"] = v }
            o["current"] = d
        }
        o["hourly"] = hourly.map { h -> [String: Any] in
            var d: [String: Any] = ["time": iso.string(from: h.time), "temp_c": h.tempC, "condition": h.condition.rawValue]
            if let p = h.precipChance { d["precip_chance"] = p }
            return d
        }
        o["daily"] = daily.map { day -> [String: Any] in
            var d: [String: Any] = ["date": day.date, "high_c": day.highC, "low_c": day.lowC, "condition": day.condition.rawValue]
            if let p = day.precipChance { d["precip_chance"] = p }
            if let s = day.sunrise { d["sunrise"] = iso.string(from: s) }
            if let s = day.sunset { d["sunset"] = iso.string(from: s) }
            return d
        }
        o["alerts"] = alerts.map { ["summary": $0.summary, "severity": $0.severity] }
        return o
    }

    func fencedMarkdown(timeZone: TimeZone = .current) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: jsonObject(timeZone: timeZone),
                                                options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return "```weather\n\(String(decoding: data, as: UTF8.self))\n```"
    }
}
