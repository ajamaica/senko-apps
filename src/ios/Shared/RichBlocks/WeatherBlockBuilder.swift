import Foundation

/// WeatherKit-free input for the weather block. `WeatherOffloadBridge` fills it from WeatherKit;
/// tests build it by hand. Conditions/severities are WeatherKit raw values.
struct WeatherSnapshot: Equatable, Sendable {
    struct Current: Equatable, Sendable {
        var date: Date
        var condition: String
        var tempC: Double
        var feelsC: Double
        var humidity: Double
        var windKmh: Double
        var windDeg: Double
        var uv: Int
        var isDaylight: Bool
    }
    struct Hour: Equatable, Sendable { var date: Date; var condition: String; var tempC: Double; var precipChance: Double }
    struct Day: Equatable, Sendable {
        var date: Date
        var condition: String
        var highC: Double
        var lowC: Double
        var precipChance: Double
        var sunrise: Date?
        var sunset: Date?
    }
    struct Alert: Equatable, Sendable { var summary: String; var severity: String }

    var lat: Double
    var lon: Double
    var current: Current
    var hourly: [Hour]
    var daily: [Day]
    var alerts: [Alert]
}

/// Normalizes a snapshot to the shared block (contract: src/shared/blocks/weather/README.md).
/// The result always survives `WeatherBlock.parse`: values the parser would reject (non-finite or
/// out of range) are dropped here instead of being emitted.
///
/// `daily[].date` is the forecast location's calendar day, not the device's. WeatherKit has no time
/// zone in its metadata; its `DayWeather.date` is the location's local midnight. So the day key is
/// that start plus 12 h, formatted in `locationTimeZone` (the caller's: the device zone for the device
/// location, else the reverse-geocoded placemark's zone). When that is nil the zone is estimated from
/// the longitude (15° per hour); the 12 h margin keeps the date right while the estimate is off by
/// less than 12 h, which holds everywhere except a few Pacific zones next to the date line.
enum WeatherBlockBuilder {
    static func build(_ s: WeatherSnapshot, name: String?, locationTimeZone: TimeZone?) -> WeatherBlock {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = locationTimeZone ?? estimatedTimeZone(longitude: s.lon)
        day.dateFormat = "yyyy-MM-dd"
        let cutoff = s.current.date.addingTimeInterval(-3600)
        let c = s.current
        let coordinates = (-90.0...90.0).contains(s.lat) && (-180.0...180.0).contains(s.lon)
        let location = WeatherBlock.Location(name: WeatherBlock.cleanName(name),
                                             lat: coordinates ? round2(s.lat) : nil,
                                             lon: coordinates ? round2(s.lon) : nil)
        return WeatherBlock(
            location: location.name != nil || coordinates ? location : nil,
            current: temperature(c.tempC).map { temp in
                .init(time: c.date, condition: .fromWeatherKit(c.condition), tempC: temp,
                      feelsC: temperature(c.feelsC), humidity: fraction(c.humidity),
                      windKmh: c.windKmh.isFinite ? round1(min(max(0, c.windKmh), 500)) : nil,
                      windDeg: c.windDeg.isFinite ? Int(min(max(0, c.windDeg), 360).rounded()) % 360 : nil,
                      uv: min(max(c.uv, 0), 20), isDay: c.isDaylight)
            },
            hourly: Array(s.hourly.filter { $0.date > cutoff }.compactMap { h -> WeatherBlock.Hour? in
                guard let t = temperature(h.tempC) else { return nil }
                return .init(time: h.date, tempC: t, precipChance: fraction(h.precipChance),
                             condition: .fromWeatherKit(h.condition))
            }.prefix(WeatherBlock.maxHourly)),
            daily: Array(s.daily.compactMap { d -> WeatherBlock.Day? in
                guard let a = temperature(d.highC), let b = temperature(d.lowC) else { return nil }
                return .init(date: day.string(from: d.date.addingTimeInterval(12 * 3600)), highC: max(a, b), lowC: min(a, b),
                             precipChance: fraction(d.precipChance), condition: .fromWeatherKit(d.condition),
                             sunrise: d.sunrise, sunset: d.sunset)
            }.prefix(WeatherBlock.maxDaily)),
            alerts: Array(s.alerts.compactMap { a -> WeatherBlock.Alert? in
                guard let summary = a.summary.trimmedTruncated(WeatherBlock.maxSummary) else { return nil }
                return .init(summary: summary,
                             severity: WeatherBlock.severities.contains(a.severity) ? a.severity : "unknown")
            }.prefix(WeatherBlock.maxAlerts)))
    }

    /// Whole-hour offset from the longitude; the device zone when the longitude is unusable.
    static func estimatedTimeZone(longitude: Double) -> TimeZone {
        guard longitude.isFinite, (-180.0...180.0).contains(longitude) else { return .current }
        return TimeZone(secondsFromGMT: Int((longitude / 15).rounded()) * 3600) ?? .current
    }

    static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    /// Rounded temperature, nil when it is not a finite value in the contract range.
    private static func temperature(_ v: Double) -> Double? {
        v.isFinite && (-100.0...100.0).contains(round1(v)) ? round1(v) : nil
    }
    /// Rounded 0-1 fraction; nil when it is not finite.
    private static func fraction(_ v: Double) -> Double? { v.isFinite ? round2(min(max(v, 0), 1)) : nil }
}
