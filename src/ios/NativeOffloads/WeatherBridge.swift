import CoreLocation
import Foundation
import WeatherKit

enum WeatherOffloadBridge {
    struct InvalidCoordinates: LocalizedError, Sendable {
        var errorDescription: String? {
            "Invalid coordinates: latitude must be between -90 and 90 and longitude between -180 and 180."
        }
    }

    static func fetchWeather(forLatitude latitude: Double, longitude: Double,
                             completion: @escaping @Sendable (WeatherBridgeReport?, Error?) -> Void) {
        // Detach even when called from main: this entry must never depend on its blocked caller.
        Task.detached {
            guard latitude.isFinite, longitude.isFinite,
                  (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                completion(nil, InvalidCoordinates())
                return
            }
            do {
                let now = Date()
                // The UTC hour, which the forecast's hours follow: the device's own
                // hour starts half an hour late in zones such as India's.
                let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
                let (current, minute, hourly, daily, alerts) = try await WeatherService.shared.weather(
                    for: CLLocation(latitude: latitude, longitude: longitude), including: .current, .minute,
                    .hourly(startDate: start, endDate: start.addingTimeInterval(48 * 3600)), .daily, .alerts)
                let c = WeatherCurrentValue(date: current.date, condition: condition(current.condition),
                    temperatureC: current.temperature.converted(to: .celsius).value,
                    apparentC: current.apparentTemperature.converted(to: .celsius).value,
                    humidity: current.humidity, wind: wind(current.wind),
                    pressureHpa: current.pressure.converted(to: .hectopascals).value,
                    pressureTrend: current.pressureTrend.description, uvIndex: current.uvIndex.value,
                    visibilityKm: current.visibility.converted(to: .kilometers).value,
                    dewPointC: current.dewPoint.converted(to: .celsius).value,
                    cloudCover: current.cloudCover, isDaylight: current.isDaylight)
                let hours = hourly.prefix(48).map { h in
                    WeatherHourValue(date: h.date, condition: condition(h.condition),
                        temperatureC: h.temperature.converted(to: .celsius).value,
                        apparentC: h.apparentTemperature.converted(to: .celsius).value,
                        humidity: h.humidity, precipitationChance: h.precipitationChance,
                        precipitationMm: h.precipitationAmount.converted(to: .millimeters).value,
                        wind: wind(h.wind), uvIndex: h.uvIndex.value, cloudCover: h.cloudCover, isDaylight: h.isDaylight)
                }
                let days = daily.prefix(10).map { d in
                    WeatherDayValue(date: d.date, condition: condition(d.condition),
                        highC: d.highTemperature.converted(to: .celsius).value,
                        lowC: d.lowTemperature.converted(to: .celsius).value,
                        precipitationChance: d.precipitationChance,
                        precipitationMm: d.precipitationAmount.converted(to: .millimeters).value,
                        wind: wind(d.wind), uvIndex: d.uvIndex.value, sunrise: d.sun.sunrise, sunset: d.sun.sunset)
                }
                let minutes: WeatherMinuteForecast
                if let minute {
                    minutes = .available(summary: minute.summary, minutes: minute.map {
                        WeatherMinuteValue(date: $0.date, precipitationChance: $0.precipitationChance,
                            intensityMmh: $0.precipitationIntensity.converted(to: .metersPerSecond).value * 3_600_000)
                    })
                } else { minutes = .unavailable }
                let warnings = (alerts ?? []).map { a in
                    WeatherAlertValue(summary: a.summary,
                        severity: .init(rawValue: a.severity.rawValue, description: a.severity.description),
                        source: a.source, region: a.region ?? "")
                }
                completion(WeatherBridgeReport(latitude: latitude, longitude: longitude, current: c,
                    hourly: hours, daily: days, minute: minutes, alerts: warnings), nil)
            } catch { completion(nil, error) }
        }
    }

    static func weatherBlock(from source: WeatherBlockSource?, name: String?, timeZone: TimeZone?) -> String {
        guard let source else { return "" }
        return WeatherBlockBuilder.build(source.snapshot, name: name, locationTimeZone: timeZone).fencedMarkdown(timeZone: .current)
    }

    private static func condition(_ condition: WeatherCondition) -> WeatherTextValue {
        .init(rawValue: condition.rawValue, description: condition.description)
    }
    private static func wind(_ wind: Wind) -> WeatherWindValue {
        .init(speedKmh: wind.speed.converted(to: .kilometersPerHour).value,
              gustKmh: wind.gust?.converted(to: .kilometersPerHour).value,
              direction: wind.compassDirection.description, degrees: wind.direction.converted(to: .degrees).value)
    }
}
