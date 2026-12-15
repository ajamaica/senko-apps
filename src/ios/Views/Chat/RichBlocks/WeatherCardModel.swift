import Foundation

/// Fixed card geometry and derived values. Contract: src/shared/blocks/weather/README.md.
enum WeatherCardLayout {
    /// Holds the 48 Style Refresh button.
    static let footerHeight: CGFloat = 48

    /// Fixed per block: never re-measured after layout.
    static func bodyHeight(for block: WeatherBlock) -> CGFloat { block.hourly.isEmpty ? 96 : 168 }
    static func cardHeight(for block: WeatherBlock) -> CGFloat { bodyHeight(for: block) + footerHeight }

    /// Inline strip: every third hour, at most 8 cells (24 h).
    static func inlineHours(_ block: WeatherBlock) -> [WeatherBlock.Hour] {
        Array(block.hourly.enumerated().filter { $0.offset % 3 == 0 }.map(\.element).prefix(8))
    }

    /// Daytime when `t` falls between a day's sunrise and sunset; true when no sun times are known.
    static func isDay(_ t: Date, in block: WeatherBlock) -> Bool {
        let windows = block.daily.compactMap { d -> (Date, Date)? in
            guard let rise = d.sunrise, let set = d.sunset else { return nil }
            return (rise, set)
        }
        guard !windows.isEmpty else { return true }
        return windows.contains { $0.0 <= t && t < $0.1 }
    }

    /// Lowest low … highest high across the forecast.
    static func span(_ days: [WeatherBlock.Day]) -> ClosedRange<Double>? {
        guard let lo = days.map(\.lowC).min(), let hi = days.map(\.highC).max(), lo <= hi else { return nil }
        return lo...hi
    }

    /// Start/end of a day's low–high bar as fractions of `span` (full width when the span is flat).
    static func rangeFractions(low: Double, high: Double, in span: ClosedRange<Double>) -> (start: Double, end: Double) {
        let width = span.upperBound - span.lowerBound
        guard width > 0 else { return (0, 1) }
        let s = min(max((low - span.lowerBound) / width, 0), 1)
        let e = min(max((high - span.lowerBound) / width, 0), 1)
        return (s, max(s, e))
    }
}

/// Locale-aware display. Blocks are metric; the user's locale (and its unit overrides) decides what is shown.
enum WeatherFormat {
    static func preferredTemperatureUnit(locale: Locale = .current) -> UnitTemperature {
        UnitTemperature(forLocale: locale, usage: .weather)
    }

    static func converted(_ celsius: Double, to unit: UnitTemperature) -> Double {
        Measurement(value: celsius, unit: UnitTemperature.celsius).converted(to: unit).value
    }

    static func temperature(_ celsius: Double, locale: Locale = .current) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(
            .measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0)))
                .locale(locale))
    }

    static func wind(_ kmh: Double, locale: Locale = .current) -> String {
        Measurement(value: kmh, unit: UnitSpeed.kilometersPerHour).formatted(
            .measurement(width: .abbreviated, usage: .wind, numberFormatStyle: .number.precision(.fractionLength(0)))
                .locale(locale))
    }

    static func percent(_ fraction: Double, locale: Locale = .current) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// 8-point compass for the direction the wind comes from.
    static func compass(_ degrees: Int) -> String {
        let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return points[(((degrees % 360) + 360) % 360 + 22) / 45 % 8]
    }

    /// "Today" or the abbreviated weekday; the raw string when it is not a valid day.
    static func dayLabel(_ ymd: String, now: Date = .now, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        guard let date = WeatherBlock.dayDate(ymd, timeZone: timeZone) else { return ymd }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        if cal.isDate(date, inSameDayAs: now) { return AppLocalized("Today") }
        return date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.abbreviated).locale(locale))
    }
}

/// Chart specs for the full-screen view (rendered by RichChartView, Section B).
enum WeatherCharts {
    static func temperature(_ block: WeatherBlock, unit: UnitTemperature) -> ChartSpec? {
        guard block.hourly.count >= 2 else { return nil }
        let points = block.hourly.map { ChartPoint(x: .time($0.time), y: WeatherFormat.converted($0.tempC, to: unit)) }
        let name = AppLocalized("Temperature")
        return ChartSpec(title: name, kind: .line, xType: .time, xLabel: nil, yLabel: nil, yUnit: unit.symbol,
                         series: [ChartSeries(name: name, points: points)])
    }

    static func precipitation(_ block: WeatherBlock) -> ChartSpec? {
        let points = block.hourly.compactMap { h in h.precipChance.map { ChartPoint(x: .time(h.time), y: ($0 * 100).rounded()) } }
        guard points.count >= 2 else { return nil }
        let name = AppLocalized("Chance of precipitation")
        return ChartSpec(title: name, kind: .bar, xType: .time, xLabel: nil, yLabel: nil, yUnit: "%",
                         series: [ChartSeries(name: name, points: points)])
    }
}

extension WeatherBlockCondition {
    /// SF Symbol (multicolor-capable).
    func symbolName(isDay: Bool) -> String {
        switch self {
        case .clear: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case .mostlyClear: return isDay ? "sun.min.fill" : "moon.fill"
        case .partlyCloudy: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case .heavyRain: return "cloud.heavyrain.fill"
        case .sleet: return "cloud.sleet.fill"
        case .snow: return "cloud.snow.fill"
        case .hail: return "cloud.hail.fill"
        case .thunderstorm: return "cloud.bolt.rain.fill"
        case .windy: return "wind"
        case .unknown: return "thermometer.medium"
        }
    }

    var label: String {
        switch self {
        case .clear: return AppLocalized("Clear")
        case .mostlyClear: return AppLocalized("Mostly clear")
        case .partlyCloudy: return AppLocalized("Partly cloudy")
        case .cloudy: return AppLocalized("Cloudy")
        case .fog: return AppLocalized("Fog")
        case .drizzle: return AppLocalized("Drizzle")
        case .rain: return AppLocalized("Rain")
        case .heavyRain: return AppLocalized("Heavy rain")
        case .sleet: return AppLocalized("Sleet")
        case .snow: return AppLocalized("Snow")
        case .hail: return AppLocalized("Hail")
        case .thunderstorm: return AppLocalized("Thunderstorms")
        case .windy: return AppLocalized("Windy")
        case .unknown: return AppLocalized("Weather")
        }
    }
}
