import Foundation

/// JSON construction belongs to the printing boundary, after the typed async reply arrives.
enum WeatherBridgeMapping {
    static let unavailableMinuteReason = "Minute forecasts are unavailable for this location right now. Coverage is regional, and forecasts may also be omitted when no precipitation is expected. Use hourly forecasts for precipitation chance."

    static func jsonObject(_ report: WeatherBridgeReport) -> [String: Any] {
        let clock = formatter("HH:mm", zone: report.deviceTimeZone)
        let day = formatter("yyyy-MM-dd", zone: WeatherBlockBuilder.estimatedTimeZone(longitude: report.longitude))
        let iso = ISO8601DateFormatter()
        iso.timeZone = TimeZone(secondsFromGMT: 0)
        iso.formatOptions = [.withInternetDateTime]
        let c = report.current
        var current: [String: Any] = [
            "condition": c.condition.description, "temperature_c": c.temperatureC, "apparent_temperature_c": c.apparentC,
            "humidity": c.humidity, "pressure_hpa": c.pressureHpa, "pressure_trend": c.pressureTrend,
            "uv_index": c.uvIndex, "visibility_km": c.visibilityKm, "dew_point_c": c.dewPointC,
            "cloud_cover": c.cloudCover, "is_daylight": c.isDaylight,
            "location": ["latitude": report.latitude, "longitude": report.longitude]
        ]
        addWind(c.wind, to: &current)
        let hourly = report.hourly.map { h -> [String: Any] in
            var object: [String: Any] = ["hour": clock.string(from: h.date), "date": iso.string(from: h.date),
                "condition": h.condition.description, "temp_c": h.temperatureC, "apparent_temp_c": h.apparentC,
                "humidity": h.humidity, "precip_chance": h.precipitationChance, "precip_amount_mm": h.precipitationMm,
                "uv_index": h.uvIndex, "cloud_cover": h.cloudCover, "is_daylight": h.isDaylight]
            addWind(h.wind, to: &object)
            return object
        }
        let daily = report.daily.map { d -> [String: Any] in
            var object: [String: Any] = ["date": day.string(from: d.date.addingTimeInterval(12 * 3600)),
                "condition": d.condition.description, "high_c": d.highC, "low_c": d.lowC,
                "precip_chance": d.precipitationChance, "precip_amount_mm": d.precipitationMm, "uv_index": d.uvIndex]
            addWind(d.wind, to: &object)
            object["sunrise"] = d.sunrise.map { clock.string(from: $0) }
            object["sunset"] = d.sunset.map { clock.string(from: $0) }
            return object
        }
        let minute: [String: Any]
        switch report.minute {
        case .unavailable:
            minute = ["available": false, "reason": unavailableMinuteReason, "minutes": []]
        case let .available(summary, values):
            minute = ["available": true, "summary": summary, "minutes": values.map {
                ["date": iso.string(from: $0.date), "minute": clock.string(from: $0.date),
                 "precip_chance": $0.precipitationChance, "precip_intensity_mmh": $0.intensityMmh] as [String: Any]
            }]
        }
        let alerts = report.alerts.map { ["summary": $0.summary, "severity": $0.severity.description, "source": $0.source, "region": $0.region] }
        return ["current": current, "hourly": hourly, "daily": daily, "minute": minute, "alerts": alerts]
    }

    private static func formatter(_ format: String, zone: TimeZone) -> DateFormatter {
        let value = DateFormatter()
        value.locale = Locale(identifier: "en_US_POSIX")
        value.calendar = Calendar(identifier: .gregorian)
        value.timeZone = zone
        value.dateFormat = format
        return value
    }
    private static func addWind(_ wind: WeatherWindValue, to object: inout [String: Any]) {
        object["wind_speed_kmh"] = wind.speedKmh
        object["wind_direction"] = wind.direction
        object["wind_gust_kmh"] = wind.gustKmh
    }
}
