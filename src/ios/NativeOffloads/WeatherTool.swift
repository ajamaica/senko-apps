import CoreLocation

/// `apple-weather`: WeatherKit forecasts, fetched through `WeatherOffloadBridge`.
enum WeatherTool {
    static let name = "apple-weather"

    static let help = """
        apple-weather - Query weather data via WeatherKit

        USAGE:
          apple-weather [command] [options]

        COMMANDS:
          current    Current weather conditions (default when no command given)
          hourly     Hourly forecast
          minute     Minute-by-minute precipitation for the next hour
          daily      Daily forecast
          alerts     Weather alerts
          report     Combined report (current + hourly + daily + alerts)

        OPTIONS:
          --help, -h          Print this help and exit with status 0; runs nothing else
          --compact           Print the JSON on one line, not indented with sorted keys
          -q, --quiet         Print only "data" ({} if none); on failure only "error"
          --lat <latitude>    Location latitude (default: current location)
          --lng <longitude>   Location longitude
          --hours <N>         Number of hourly forecasts (default: 24)
          --minutes <N>       Number of minute entries for `minute` (default: 60)
          --days <N>          Number of daily forecasts (default: 7)
          --block             report only: add weather_block (a ```weather card)
          --label <name>      Location name shown on the card (default: reverse geocoded)

        FIELD NOTES:
          precip_chance is a PROBABILITY (0-1), not an amount. For how much rain
          is expected, use precip_amount_mm (per forecast interval), present on
          `hourly` and `daily`. wind_gust_kmh is the peak gust and is omitted
          when WeatherKit reports no gust data for that interval.
          attribution.source ("\u{F8FF} Weather") must be credited, with
          attribution.legal_url, whenever this data is shown without the card.

        MINUTE NOTES:
          Returns `available: false` with a `reason` when WeatherKit has no
          minute-by-minute data — it covers only some regions (NOT mainland
          China) and is also omitted when no precipitation is expected. That is
          distinct from an empty list, so "no coverage" is never reported as
          "no rain". Each entry has precip_chance (0-1) and
          precip_intensity_mmh (mm/hour).

        OUTPUT (report --block):
          weather_block  A ```weather fenced block. Paste it verbatim into your reply
                         to show a weather card in chat. Put the subcommand first.

        EXAMPLES:
          apple-weather                  (same as: apple-weather current)
          apple-weather hourly --hours 12 --compact -q
          apple-weather minute                 (is it about to rain?)
          apple-weather minute --minutes 15 --lat 51.5074 --lng -0.1278
          apple-weather report --lat 37.3349 --lng -122.0090
          apple-weather daily --days 10
          apple-weather report --block --label "Mexico City"
          apple-weather alerts

        """

    private static let commands: Set<String> = ["current", "hourly", "minute", "daily", "alerts", "report"]

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        // Bare `apple-weather` (or flags only) means "what's the weather now".
        let command = call.subcommand ?? "current"
        guard commands.contains(command) else {
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: current, hourly, minute, daily, alerts, report. Use --help for details.")
        }

        guard let location = location(call) else {
            return call.fail(command, .notAvailable, "Could not determine location. Use --lat/--lng or enable location services.",
                             exit: NativeTool.Exit.notAvailable)
        }

        let reply = WeatherReply()
        WeatherOffloadBridge.fetchWeather(forLatitude: location.coordinate.latitude,
                                          longitude: location.coordinate.longitude) { reply.set($0, $1) }
        _ = reply.semaphore.wait(timeout: .now() + 30)
        let (fetched, error) = reply.value
        guard error == nil, let forecast = fetched else {
            return call.fail(command, .notAvailable, error?.localizedDescription ?? "WeatherKit request failed or timed out",
                             exit: NativeTool.Exit.notAvailable)
        }

        let weather = WeatherBridgeMapping.jsonObject(forecast)

        // Below 1 falls back to the default, like --minutes.
        var maxHours = call.value("--hours").map { ($0 as NSString).integerValue } ?? 24
        if maxHours < 1 { maxHours = 24 }
        var maxDays = call.value("--days").map { ($0 as NSString).integerValue } ?? 7
        if maxDays < 1 { maxDays = 7 }
        // Trimmed only by the commands that show them.
        var hourly: [Any]? { (weather["hourly"] as? [Any]).map { trimmed($0, to: maxHours) } }
        var daily: [Any]? { (weather["daily"] as? [Any]).map { trimmed($0, to: maxDays) } }
        let alerts = weather["alerts"] as? [Any] ?? []

        let data: Any
        switch command {
        case "current":
            data = weather["current"] ?? [String: Any]()
        case "hourly":
            let list = hourly ?? []
            data = ["hourly": list, "count": list.count] as [String: Any]
        case "minute":
            // Passed through as the bridge built it, including `available: false` +
            // `reason` where WeatherKit has no minute data, so "no rain" and "no
            // coverage" stay distinct. --minutes trims the list like --hours/--days.
            var maxMinutes = call.value("--minutes").map { ($0 as NSString).integerValue } ?? 60
            if maxMinutes < 1 { maxMinutes = 60 }
            var minute = weather["minute"] as? [String: Any] ?? [:]
            var minutes = minute["minutes"] as? [Any]
            if let list = minutes, list.count > maxMinutes {
                minutes = Array(list.prefix(maxMinutes))
                minute["minutes"] = minutes
            }
            minute["count"] = (minutes ?? []).count
            data = minute
        case "daily":
            let list = daily ?? []
            data = ["daily": list, "count": list.count] as [String: Any]
        case "alerts":
            data = ["alerts": alerts, "count": alerts.count] as [String: Any]
        default:
            var report: [String: Any] = [
                "current": weather["current"] ?? [String: Any](),
                "hourly": hourly ?? [],
                "daily": daily ?? [],
                "alerts": alerts,
                "location": ["latitude": location.coordinate.latitude, "longitude": location.coordinate.longitude],
            ]
            if call.has("--block") { report["weather_block"] = block(call, location, forecast) }
            data = report
        }
        // WeatherKit terms: data shown to the user carries the Apple Weather attribution.
        guard var object = data as? [String: Any] else { return call.ok(command, data) }
        object["attribution"] = attribution
        return call.ok(command, object)
    }

    /// Required WeatherKit attribution (the card shows it itself; text answers cite it).
    private static var attribution: [String: Any] { [
        "source": "\u{F8FF} Weather",
        "legal_url": "https://weatherkit.apple.com/legal-attribution.html",
    ] }

    /// `report --block`: the ```weather card.
    private static func block(_ call: NativeToolCall, _ location: CLLocation, _ weather: WeatherBridgeReport) -> String {
        let label = call.value("--label")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Daily dates are the forecast location's days: the device zone for the device
        // location, else the placemark's zone (nil → the builder estimates it from the longitude).
        let explicitCoordinates = call.value("--lat") != nil && call.value("--lng") != nil
        let place = label.isEmpty || explicitCoordinates ? placemark(location) : nil
        let name = label.isEmpty ? place.flatMap { $0.locality ?? $0.subAdministrativeArea ?? $0.administrativeArea } : label
        let zone = explicitCoordinates ? place?.timeZone : TimeZone.autoupdatingCurrent
        return WeatherOffloadBridge.weatherBlock(from: weather.blockSource, name: name, timeZone: zone)
    }

    private static func trimmed(_ list: [Any], to count: Int) -> [Any] {
        list.count > count ? Array(list.prefix(count)) : list
    }

    /// `--lat`/`--lng`, else the device's location (nil when it can't be had in 15 s).
    private static func location(_ call: NativeToolCall) -> CLLocation? {
        if let lat = call.value("--lat"), let lng = call.value("--lng") {
            return CLLocation(latitude: (lat as NSString).doubleValue, longitude: (lng as NSString).doubleValue)
        }
        let fix = WeatherLocationFix()
        DispatchQueue.main.async {
            let manager = CLLocationManager()
            // CLLocationManager doesn't retain its delegate and stops reporting
            // once released, so `fix` holds it until the answer or the timeout.
            fix.manager = manager
            manager.delegate = fix
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { manager.requestLocation() }
            case .authorizedWhenInUse, .authorizedAlways:
                manager.requestLocation()
            default:
                fix.semaphore.signal()
            }
        }
        _ = fix.semaphore.wait(timeout: .now() + 15)
        DispatchQueue.main.async {
            fix.manager?.delegate = nil
            fix.manager = nil
        }
        return fix.location
    }

    /// Reverse-geocoded placemark for the card (name, time zone); nil on failure or after 5 s.
    private static func placemark(_ location: CLLocation) -> CLPlacemark? {
        let geocoder = CLGeocoder()
        let reply = PlacemarkReply()
        geocoder.reverseGeocodeLocation(location) { placemarks, _ in reply.set(placemarks?.first) }
        guard reply.semaphore.wait(timeout: .now() + 5) == .success else {
            geocoder.cancelGeocode()
            return nil
        }
        return reply.value
    }
}

private final class WeatherLocationFix: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var fix: CLLocation?
    /// Only touched on the main thread.
    var manager: CLLocationManager?

    var location: CLLocation? { lock.lock(); defer { lock.unlock() }; return fix }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        lock.lock(); fix = locations.last; lock.unlock()
        semaphore.signal()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        semaphore.signal()
    }
}

private final class WeatherReply: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: WeatherBridgeReport?
    private var error: Error?

    var value: (WeatherBridgeReport?, Error?) { lock.lock(); defer { lock.unlock() }; return (result, error) }

    func set(_ result: WeatherBridgeReport?, _ error: Error?) {
        lock.lock(); self.result = result; self.error = error; lock.unlock()
        semaphore.signal()
    }
}

private final class PlacemarkReply: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var placemark: CLPlacemark?

    var value: CLPlacemark? { lock.lock(); defer { lock.unlock() }; return placemark }

    func set(_ placemark: CLPlacemark?) {
        lock.lock(); self.placemark = placemark; lock.unlock()
        semaphore.signal()
    }
}
