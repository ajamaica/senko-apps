import Foundation

/// WeatherKit-free values retain unrounded measurements and both text and card vocabulary.
struct WeatherTextValue: Sendable {
    var rawValue: String
    var description: String
}
struct WeatherWindValue: Sendable {
    var speedKmh: Double
    var gustKmh: Double?
    var direction: String
    var degrees: Double
}
struct WeatherCurrentValue: Sendable {
    var date: Date
    var condition: WeatherTextValue
    var temperatureC: Double
    var apparentC: Double
    var humidity: Double
    var wind: WeatherWindValue
    var pressureHpa: Double
    var pressureTrend: String
    var uvIndex: Int
    var visibilityKm: Double
    var dewPointC: Double
    var cloudCover: Double
    var isDaylight: Bool
}
struct WeatherHourValue: Sendable {
    var date: Date
    var condition: WeatherTextValue
    var temperatureC: Double
    var apparentC: Double
    var humidity: Double
    var precipitationChance: Double
    var precipitationMm: Double
    var wind: WeatherWindValue
    var uvIndex: Int
    var cloudCover: Double
    var isDaylight: Bool
}
struct WeatherDayValue: Sendable {
    var date: Date
    var condition: WeatherTextValue
    var highC: Double
    var lowC: Double
    var precipitationChance: Double
    var precipitationMm: Double
    var wind: WeatherWindValue
    var uvIndex: Int
    var sunrise: Date?
    var sunset: Date?
}
struct WeatherMinuteValue: Sendable {
    var date: Date
    var precipitationChance: Double
    var intensityMmh: Double
}
enum WeatherMinuteForecast: Sendable {
    case unavailable
    case available(summary: String, minutes: [WeatherMinuteValue])
}
struct WeatherAlertValue: Sendable {
    var summary: String
    var severity: WeatherTextValue
    var source: String
    var region: String
}
struct WeatherBlockSource: Sendable {
    let snapshot: WeatherSnapshot
}
struct WeatherBridgeReport: Sendable {
    let latitude: Double
    let longitude: Double
    let current: WeatherCurrentValue
    let hourly: [WeatherHourValue]
    let daily: [WeatherDayValue]
    let minute: WeatherMinuteForecast
    let alerts: [WeatherAlertValue]
    let deviceTimeZone: TimeZone

    init(latitude: Double, longitude: Double, current: WeatherCurrentValue, hourly: [WeatherHourValue],
         daily: [WeatherDayValue], minute: WeatherMinuteForecast, alerts: [WeatherAlertValue], deviceTimeZone: TimeZone = .current) {
        self.latitude = latitude; self.longitude = longitude; self.current = current
        self.hourly = Array(hourly.prefix(48)); self.daily = Array(daily.prefix(10))
        self.minute = minute; self.alerts = alerts; self.deviceTimeZone = deviceTimeZone
    }

    var blockSource: WeatherBlockSource {
        WeatherBlockSource(snapshot: WeatherSnapshot(lat: latitude, lon: longitude,
            current: .init(date: current.date, condition: current.condition.rawValue, tempC: current.temperatureC,
                feelsC: current.apparentC, humidity: current.humidity, windKmh: current.wind.speedKmh,
                windDeg: current.wind.degrees, uv: current.uvIndex, isDaylight: current.isDaylight),
            hourly: hourly.map { .init(date: $0.date, condition: $0.condition.rawValue, tempC: $0.temperatureC, precipChance: $0.precipitationChance) },
            daily: daily.map { .init(date: $0.date, condition: $0.condition.rawValue, highC: $0.highC, lowC: $0.lowC,
                precipChance: $0.precipitationChance, sunrise: $0.sunrise, sunset: $0.sunset) },
            alerts: alerts.map { .init(summary: $0.summary, severity: $0.severity.rawValue) }))
    }
}
