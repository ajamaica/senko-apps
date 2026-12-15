import CoreLocation
import Foundation
import MapKit

/// `apple-maps`: place search, directions, ETAs and Look Around availability.
enum MapsTool {
    static let name = "apple-maps"

    static let help = """
        apple-maps - Search places, get directions, and estimate travel times

        USAGE:
          apple-maps <command> [options]

        COMMANDS:
          search      Search for places and points of interest
          route       Get directions between two points
          eta         Get estimated travel time (lightweight)
          lookaround  Check whether Look Around imagery exists at a point

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        SEARCH OPTIONS:
          --query <text>       Search query (required)
          --lat <degrees>      Center latitude (default: current location)
          --lon <degrees>      Center longitude (default: current location)
          --radius <m>         Search radius in meters (default 1000)
          --limit <N>          Maximum results (default 10)

        ROUTE / ETA OPTIONS:
          --from <addr|lat,lon>  Origin (required)
          --to <addr|lat,lon>    Destination (required)
          --mode <mode>          Transport: driving, walking, transit (default driving)
          --alternatives         Also return up to 2 alternative routes (route only)

        OUTPUT (route/search):
          map_block   A ```map fenced block. Paste it verbatim into your reply to show
                      an interactive map with the route/pins in chat.

        EXAMPLES:
          apple-maps search --query "coffee shops" --lat 37.7749 --lon -122.4194
          apple-maps search --query "gas station" --radius 500 --limit 5
          apple-maps route --from "San Francisco" --to "Los Angeles" --mode driving
          apple-maps route --from 37.7749,-122.4194 --to 34.0522,-118.2437
          apple-maps eta --from "New York" --to "Boston" --mode transit

        """

    private static let logger = AppLogger(category: "MapsTool")

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        switch command {
        case "search": return search(call)
        case "route": return route(call)
        case "eta": return eta(call)
        case "lookaround": return lookAround(call)
        default:
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: search, route, eta, lookaround. Use --help for details.")
        }
    }

    // MARK: - Locations

    /// "lat,lon" with both parts plain numbers in range.
    private static func parseLatLon(_ text: String) -> CLLocationCoordinate2D? {
        let parts = text.components(separatedBy: ",")
        guard parts.count == 2 else { return nil }
        let lat = Scanner(string: parts[0].trimmingCharacters(in: .whitespaces))
        let lon = Scanner(string: parts[1].trimmingCharacters(in: .whitespaces))
        guard let latitude = lat.scanDouble(), lat.isAtEnd,
              let longitude = lon.scanDouble(), lon.isAtEnd,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// A "lat,lon" pair, or else the first geocoding match for the address.
    private static func resolve(_ text: String) -> CLLocationCoordinate2D? {
        if let coordinate = parseLatLon(text) { return coordinate }
        var result: CLLocationCoordinate2D?
        let done = DispatchSemaphore(value: 0)
        CLGeocoder().geocodeAddressString(text) { placemarks, _ in
            if let place = placemarks?.first { result = place.location?.coordinate ?? CLLocationCoordinate2D() }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)
        guard let result, CLLocationCoordinate2DIsValid(result) else { return nil }
        return result
    }

    private static func transportType(_ mode: String) -> MKDirectionsTransportType {
        switch mode {
        case "walking": .walking
        case "transit": .transit
        default: .automobile
        }
    }

    /// Mainland China, where MapKit returns GCJ-02 rather than WGS-84 coordinates.
    private static func isInChina(_ coordinate: CLLocationCoordinate2D) -> Bool {
        !(coordinate.longitude < 72.004 || coordinate.longitude > 137.8347
          || coordinate.latitude < 0.8293 || coordinate.latitude > 55.8271)
    }

    /// The device's location, or nil when there is no fix within `timeout`.
    private static func currentCoordinate(timeout: TimeInterval) -> CLLocationCoordinate2D? {
        let done = DispatchSemaphore(value: 0)
        let box = CoordinateBox()
        let task = Task.detached {
            do {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if let location = update.location { box.set(location.coordinate); break }
                    if update.authorizationDenied || update.authorizationDeniedGlobally || update.insufficientlyInUse { break }
                }
            } catch {}
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            task.cancel()  // ends the live update stream instead of leaking it
            return nil
        }
        return box.get()
    }

    private final class CoordinateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: CLLocationCoordinate2D?
        func set(_ coordinate: CLLocationCoordinate2D) { lock.lock(); value = coordinate; lock.unlock() }
        func get() -> CLLocationCoordinate2D? { lock.lock(); defer { lock.unlock() }; return value }
    }

    // MARK: - Commands

    // MapKit objects (MKMapItem, MKLocalSearch, MKDirections…) are created and
    // released on the main thread: -[MKMapItem dealloc] crashes in
    // NSNotificationCenter otherwise.

    private static func search(_ call: NativeToolCall) -> Int32 {
        guard let query = call.value("--query") else {
            _ = call.help(help)
            return call.usage("search", "Required: --query")
        }
        let latText = call.value("--lat") ?? call.value("--latitude")
        let lonText = call.value("--lon") ?? call.value("--longitude")
        let radius = call.value("--radius").map { ($0 as NSString).doubleValue } ?? 1000
        var limit = call.value("--limit").map { ($0 as NSString).integerValue } ?? 10
        if limit <= 0 { limit = 10 }

        let center: CLLocationCoordinate2D
        if let latText, let lonText {
            center = CLLocationCoordinate2D(latitude: (latText as NSString).doubleValue, longitude: (lonText as NSString).doubleValue)
        } else {
            guard let here = currentCoordinate(timeout: 10) else {
                return call.usage("search", "No --lat/--lon given and current location is unavailable (permission denied or no fix). "
                    + "Ask the user for a place name or pass --lat/--lon.")
            }
            center = here
        }

        var result: [String: Any]?
        var errorMessage: String?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
            MKLocalSearch(request: request).start { response, error in
                guard error == nil, let response else {
                    errorMessage = error?.localizedDescription ?? "Search returned no results"
                    done.signal()
                    return
                }
                let centerLocation = CLLocation(latitude: center.latitude, longitude: center.longitude)
                let results = response.mapItems.prefix(limit).map { item -> [String: Any] in
                    let placemark = item.placemark
                    let address = [placemark.subThoroughfare, placemark.thoroughfare, placemark.locality,
                                   placemark.administrativeArea, placemark.postalCode, placemark.country]
                        .compactMap { $0 }.joined(separator: ", ")
                    let coordinate = placemark.coordinate
                    var entry: [String: Any] = [
                        "name": item.name ?? "",
                        "address": address,
                        "lat": coordinate.latitude,
                        "lon": coordinate.longitude,
                        "phone": item.phoneNumber ?? NSNull(),
                        "url": item.url?.absoluteString ?? NSNull(),
                        "category": item.pointOfInterestCategory?.rawValue ?? NSNull(),
                    ]
                    if isInChina(center) { entry["coordinate_system"] = "GCJ-02" }
                    let distance = centerLocation.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
                    entry["distance_m"] = Int(distance.rounded())
                    return entry
                }
                result = [
                    "results": Array(results),
                    "count": results.count,
                    "query": query,
                    "map_block": mapBlock(pins: Array(results)),
                ]
                done.signal()
            }
        }
        _ = done.wait(timeout: .now() + 20)

        guard errorMessage == nil, let result else {
            return call.fail("search", .internalError, errorMessage ?? "Search timed out")
        }
        return call.ok("search", result)
    }

    private static func endpoints(_ call: NativeToolCall, _ action: String) -> (from: String, to: String)? {
        guard let from = call.value("--from"), let to = call.value("--to") else {
            _ = call.help(help)
            call.usage(action, "Required: --from, --to")
            return nil
        }
        return (from, to)
    }

    private static func resolveEndpoints(_ call: NativeToolCall, _ action: String, from: String, to: String)
        -> (from: CLLocationCoordinate2D, to: CLLocationCoordinate2D)? {
        guard let source = resolve(from) else {
            _ = call.help(help)
            call.usage(action, "Could not resolve --from location")
            return nil
        }
        guard let destination = resolve(to) else {
            _ = call.help(help)
            call.usage(action, "Could not resolve --to location")
            return nil
        }
        return (source, destination)
    }

    private static func directionsRequest(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, mode: String) -> MKDirections.Request {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
        request.transportType = transportType(mode)
        return request
    }

    private static func kilometers(_ meters: CLLocationDistance) -> Double { (meters / 10).rounded() / 100 }
    private static func minutes(_ seconds: TimeInterval) -> Double { (seconds / 6).rounded() / 10 }

    private static func route(_ call: NativeToolCall) -> Int32 {
        guard case let (fromText, toText)? = endpoints(call, "route") else { return NativeTool.Exit.invalidArgs }
        let mode = call.value("--mode") ?? "driving"
        let wantAlternatives = call.has("--alternatives")
        guard ["driving", "walking", "transit"].contains(mode) else {
            return call.usage("route", "Unsupported --mode '\(mode)'. Use driving, walking or transit.")
        }
        guard case let (from, to)? = resolveEndpoints(call, "route", from: fromText, to: toText) else {
            return NativeTool.Exit.invalidArgs
        }

        var result: [String: Any]?
        var errorMessage: String?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            let request = directionsRequest(from: from, to: to, mode: mode)
            request.requestsAlternateRoutes = wantAlternatives
            MKDirections(request: request).calculate { response, error in
                guard error == nil, let response, let route = response.routes.first else {
                    errorMessage = error?.localizedDescription ?? "No route found"
                    done.signal()
                    return
                }
                let steps = route.steps.filter { !$0.instructions.isEmpty }.map { step -> [String: Any] in
                    ["instruction": step.instructions, "distance_m": Int(step.distance.rounded())]
                }
                let alternatives = response.routes.dropFirst().prefix(2).map { alternative -> [String: Any] in
                    ["distance_km": kilometers(alternative.distance), "duration_minutes": minutes(alternative.expectedTravelTime)]
                }
                let persisted = persistRoutes(response.routes, mode: mode, fromTitle: fromText, toTitle: toText)
                result = [
                    "distance_km": kilometers(route.distance),
                    "duration_minutes": minutes(route.expectedTravelTime),
                    "steps": steps,
                    "alternatives": Array(alternatives),
                    "route_refs": persisted.refs,
                    "map_block": persisted.block,
                ]
                done.signal()
            }
        }
        _ = done.wait(timeout: .now() + 35)

        guard errorMessage == nil, let result else {
            return call.fail("route", .internalError, errorMessage ?? "Route calculation timed out")
        }
        return call.ok("route", result)
    }

    private static func eta(_ call: NativeToolCall) -> Int32 {
        guard case let (fromText, toText)? = endpoints(call, "eta") else { return NativeTool.Exit.invalidArgs }
        let mode = call.value("--mode") ?? "driving"
        guard case let (from, to)? = resolveEndpoints(call, "eta", from: fromText, to: toText) else {
            return NativeTool.Exit.invalidArgs
        }

        var result: [String: Any]?
        var errorMessage: String?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            MKDirections(request: directionsRequest(from: from, to: to, mode: mode)).calculateETA { response, error in
                guard error == nil, let response else {
                    errorMessage = error?.localizedDescription ?? "Could not calculate ETA"
                    done.signal()
                    return
                }
                result = [
                    "distance_km": kilometers(response.distance),
                    "duration_minutes": minutes(response.expectedTravelTime),
                    "expected_arrival": NativeTool.format(response.expectedArrivalDate),
                ]
                done.signal()
            }
        }
        _ = done.wait(timeout: .now() + 20)

        guard errorMessage == nil, let result else {
            return call.fail("eta", .internalError, errorMessage ?? "ETA calculation timed out")
        }
        return call.ok("eta", result)
    }

    private static func lookAround(_ call: NativeToolCall) -> Int32 {
        guard let latText = call.value("--lat"), let lonText = call.value("--lon") else {
            _ = call.help(help)
            return call.usage("lookaround", "Required: --lat, --lon")
        }
        let coordinate = CLLocationCoordinate2D(latitude: (latText as NSString).doubleValue, longitude: (lonText as NSString).doubleValue)
        var found: Bool?
        let done = DispatchSemaphore(value: 0)
        Task.detached { @MainActor in
            let scene = try? await MKLookAroundSceneRequest(coordinate: coordinate).scene
            found = scene != nil
            done.signal()
        }
        guard done.wait(timeout: .now() + 15) == .success, let available = found else {
            return call.fail("lookaround", .internalError, "Look Around lookup timed out")
        }
        return call.ok("lookaround", ["available": available])
    }

    // MARK: - Map blocks

    /// Saves each route's geometry to the mounted chat's route store and builds
    /// the ```map block that shows them. Empty when no chat is mounted.
    private static func persistRoutes(_ routes: [MKRoute], mode: String, fromTitle: String, toTitle: String)
        -> (refs: [String], block: String) {
        guard let sid = ExecutionCoordinator.mountedSessionIdSnapshot else {
            logger.warning("apple-maps route: no mounted session; skipping map block")
            return ([], "")
        }
        var refs: [String] = []
        var pins: [MapPin] = []
        for route in routes.prefix(MapBlock.maxRoutes) {
            let count = route.polyline.pointCount
            var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
            route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
            guard let first = coords.first, let last = coords.last else { continue }
            let from = MapPin(lat: first.latitude, lon: first.longitude, title: String(fromTitle.prefix(MapBlock.maxTitle)), subtitle: nil, symbol: "circle")
            let to = MapPin(lat: last.latitude, lon: last.longitude, title: String(toTitle.prefix(MapBlock.maxTitle)), subtitle: nil, symbol: "flag")
            if pins.isEmpty { pins = [from, to] }
            let file = RouteFile(
                v: 1, id: MapRouteStore.newRouteID(), mode: mode,
                distanceM: Int(route.distance.rounded()), durationS: Int(route.expectedTravelTime.rounded()),
                polyline: Polyline6.encode(coords), from: from, to: to,
                steps: route.steps.filter { !$0.instructions.isEmpty }
                    .map { RouteStep(instruction: $0.instructions, distanceM: Int($0.distance.rounded())) })
            do { refs.append(try MapRouteStore.write(file, sessionId: sid)) }
            catch { logger.warning("apple-maps route: persist failed \(error.localizedDescription)") }
        }
        let block = refs.isEmpty ? "" : MapBlock(routes: refs, pins: pins, camera: nil, style: "standard").fencedMarkdown()
        return (refs, block)
    }

    private static func mapBlock(pins: [[String: Any]]) -> String {
        let mapped = pins.compactMap { pin -> MapPin? in
            guard let lat = pin["lat"] as? Double, let lon = pin["lon"] as? Double else { return nil }
            return MapPin(lat: lat, lon: lon, title: (pin["name"] as? String) ?? "",
                          subtitle: pin["address"] as? String, symbol: nil)
        }
        return MapBlock.fitting(mapped)?.fencedMarkdown() ?? ""
    }
}
