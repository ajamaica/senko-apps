import CoreLocation

/// `apple-location`: device location and geocoding.
enum LocationTool {
    static let name = "apple-location"

    static let help = """
        apple-location - Get device location and geocoding

        USAGE:
          apple-location [command] [options]

        COMMANDS:
          current    Get current device location (default when no command given)
          geocode    Reverse geocode coordinates to address
          forward    Forward geocode address to coordinates

        OPTIONS:
          --help, -h          Print this help and exit with status 0; runs nothing else
          --compact           Print the JSON on one line, not indented with sorted keys
          -q, --quiet         Print only "data" ({} if none); on failure only "error"
          --accuracy <level>  Accuracy: best, near, km (default: best)
          --lat <latitude>    Latitude for geocode
          --lng <longitude>   Longitude for geocode
          --address <addr>    Address string for forward geocode

        EXAMPLES:
          apple-location                  (same as: apple-location current)
          apple-location current --accuracy near --compact -q
          apple-location geocode --lat 31.2304 --lng 121.4737
          apple-location forward --address "1 Apple Park Way, Cupertino"

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        if let refused = call.refuseInBackgroundCheck() { return refused }
        // Bare `apple-location` (or flags only) means "where am I".
        switch call.subcommand ?? "current" {
        case "current": return current(call)
        case "geocode": return geocode(call)
        case "forward": return forward(call)
        case let other:
            _ = call.help(help)
            return call.usage(other, "Unknown command '\(other)'. Valid commands: current, forward, geocode. Use --help for details.")
        }
    }

    private static func current(_ call: NativeToolCall) -> Int32 {
        let accuracy = call.value("--accuracy")
        let fix = LocationFix()
        // CLLocationManager needs a run loop, so it lives on main; this thread waits.
        DispatchQueue.main.async {
            let manager = CLLocationManager()
            fix.manager = manager
            manager.delegate = fix
            manager.desiredAccuracy = switch accuracy {
            case "km": kCLLocationAccuracyKilometer
            case "near": kCLLocationAccuracyNearestTenMeters
            default: kCLLocationAccuracyBest
            }
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
                // Give the permission prompt a moment, then ask for the fix.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { manager.requestLocation() }
            case .authorizedWhenInUse, .authorizedAlways:
                manager.requestLocation()
            default:
                fix.finish(error: LocationFix.denied)
            }
        }
        _ = fix.semaphore.wait(timeout: .now() + 15)

        let (location, error) = fix.result
        guard let location, error == nil else {
            if LocationFix.isDenied(error) {
                return call.fail("current", .authorizationDenied, LocationFix.denied.localizedDescription,
                                 exit: NativeTool.Exit.authDenied)
            }
            return call.fail("current", .notAvailable, error?.localizedDescription ?? "Location request timed out",
                             exit: NativeTool.Exit.notAvailable)
        }

        let coordinate = location.coordinate
        var data: [String: Any] = [
            "latitude": coordinate.latitude,
            "longitude": coordinate.longitude,
            "altitude_m": location.altitude,
            "accuracy_m": location.horizontalAccuracy,
            "speed_mps": location.speed >= 0 ? location.speed : 0,
            "course_deg": location.course,
            "timestamp": NativeTool.format(location.timestamp),
            "coordinate_system": "WGS-84",
        ]
        if let floor = location.floor { data["floor"] = floor.level }
        if !GCJ02.isOutOfChina(coordinate) {
            let gcj = GCJ02.fromWGS84(coordinate)
            data["gcj02_latitude"] = gcj.latitude
            data["gcj02_longitude"] = gcj.longitude
            data["gcj02_note"] = "Use gcj02_* coordinates with Chinese map services (Amap, Baidu, Apple Maps China)"
        }
        if let placemark = reverseGeocode(location, seconds: 5).placemarks?.first {
            data["address"] = address(placemark)
        }
        return call.ok("current", data)
    }

    private static func geocode(_ call: NativeToolCall) -> Int32 {
        guard let lat = call.value("--lat"), let lng = call.value("--lng") else {
            _ = call.help(help)
            return call.usage("geocode", "Required: --lat <latitude> --lng <longitude>")
        }
        let latitude = (lat as NSString).doubleValue
        let longitude = (lng as NSString).doubleValue
        let (placemarks, error) = reverseGeocode(CLLocation(latitude: latitude, longitude: longitude), seconds: 10)
        guard error == nil, let placemarks, !placemarks.isEmpty else {
            return call.fail("geocode", .noData, error?.localizedDescription ?? "No results found")
        }
        let addresses = placemarks.map(address)
        return call.ok("geocode", ["latitude": latitude, "longitude": longitude, "addresses": addresses, "count": addresses.count])
    }

    private static func forward(_ call: NativeToolCall) -> Int32 {
        guard let query = call.value("--address") else {
            _ = call.help(help)
            return call.usage("forward", "Required: --address <address>")
        }
        let reply = GeocodeReply()
        CLGeocoder().geocodeAddressString(query) { reply.set($0, $1) }
        _ = reply.semaphore.wait(timeout: .now() + 10)
        let (placemarks, error) = reply.value
        guard error == nil, let placemarks, !placemarks.isEmpty else {
            return call.fail("forward", .noData, error?.localizedDescription ?? "No results found")
        }
        let locations = placemarks.map { placemark -> [String: Any] in
            var entry = address(placemark)
            entry["latitude"] = placemark.location?.coordinate.latitude ?? 0
            entry["longitude"] = placemark.location?.coordinate.longitude ?? 0
            return entry
        }
        return call.ok("forward", ["query": query, "locations": locations, "count": locations.count])
    }

    private static func reverseGeocode(_ location: CLLocation, seconds: TimeInterval) -> (placemarks: [CLPlacemark]?, error: Error?) {
        let reply = GeocodeReply()
        CLGeocoder().reverseGeocodeLocation(location) { reply.set($0, $1) }
        _ = reply.semaphore.wait(timeout: .now() + seconds)
        return reply.value
    }

    private static func address(_ placemark: CLPlacemark) -> [String: Any] {
        var address: [String: Any] = [:]
        address["name"] = placemark.name
        address["locality"] = placemark.locality
        address["sub_locality"] = placemark.subLocality
        address["administrative_area"] = placemark.administrativeArea
        address["country"] = placemark.country
        address["country_code"] = placemark.isoCountryCode
        address["postal_code"] = placemark.postalCode
        address["street"] = placemark.thoroughfare
        address["street_number"] = placemark.subThoroughfare
        return address
    }
}

/// One location request: the manager (created on main) and what it reported.
private final class LocationFix: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    static let denied = NSError(domain: "NativeOffload", code: 3, userInfo: [NSLocalizedDescriptionKey:
        "Location access denied. To grant access, open Settings > Privacy & Security > Location Services and enable Senko."])

    /// Our own denial (`denied`) or Core Location's `CLError.denied`.
    static func isDenied(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        return (error.domain == denied.domain && error.code == denied.code)
            || (error.domain == kCLErrorDomain && error.code == CLError.Code.denied.rawValue)
    }

    let semaphore = DispatchSemaphore(value: 0)
    var manager: CLLocationManager?
    private let lock = NSLock()
    private var location: CLLocation?
    private var error: Error?

    var result: (CLLocation?, Error?) { lock.lock(); defer { lock.unlock() }; return (location, error) }

    func finish(error: Error) {
        lock.lock(); self.error = error; lock.unlock()
        semaphore.signal()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        lock.lock(); location = locations.last; lock.unlock()
        semaphore.signal()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(error: error)
    }
}

/// A geocoder's reply, handed from its completion to the waiting handler thread.
private final class GeocodeReply: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var placemarks: [CLPlacemark]?
    private var error: Error?

    var value: ([CLPlacemark]?, Error?) { lock.lock(); defer { lock.unlock() }; return (placemarks, error) }

    func set(_ placemarks: [CLPlacemark]?, _ error: Error?) {
        lock.lock(); self.placemarks = placemarks; self.error = error; lock.unlock()
        semaphore.signal()
    }
}

/// WGS-84 → GCJ-02, the datum every map service in mainland China uses.
/// CLLocationManager reports WGS-84. Same math as CoordinateUtils.h.
private enum GCJ02 {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    static func isOutOfChina(_ c: CLLocationCoordinate2D) -> Bool {
        c.longitude < 72.004 || c.longitude > 137.8347 || c.latitude < 0.8293 || c.latitude > 55.8271
    }

    static func fromWGS84(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        if isOutOfChina(c) { return c }
        var dLat = transformLat(c.longitude - 105.0, c.latitude - 35.0)
        var dLon = transformLon(c.longitude - 105.0, c.latitude - 35.0)
        let radLat = c.latitude / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * .pi)
        return CLLocationCoordinate2D(latitude: c.latitude + dLat, longitude: c.longitude + dLon)
    }

    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}
