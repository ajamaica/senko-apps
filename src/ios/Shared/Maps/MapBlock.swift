import Foundation

struct MapPin: Codable, Equatable {
    var lat: Double
    var lon: Double
    var title: String
    var subtitle: String?
    var symbol: String?
}

struct MapCamera: Codable, Equatable {
    var lat: Double
    var lon: Double
    var spanM: Double
    enum CodingKeys: String, CodingKey { case lat, lon, spanM = "span_m" }
    /// Span used when a block's camera omits `span_m` (same default as Android).
    static let defaultSpanM = 2000.0
}

extension MapCamera {
    /// In an extension so the memberwise initializer stays available.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lat = try c.decode(Double.self, forKey: .lat)
        lon = try c.decode(Double.self, forKey: .lon)
        spanM = try c.decodeIfPresent(Double.self, forKey: .spanM) ?? MapCamera.defaultSpanM
    }
}

struct RouteStep: Codable, Equatable {
    var instruction: String
    var distanceM: Int
    enum CodingKeys: String, CodingKey { case instruction, distanceM = "distance_m" }
}

struct RouteFile: Codable, Equatable {
    var v: Int
    var id: String
    var mode: String
    var distanceM: Int
    var durationS: Int
    var polyline: String
    var from: MapPin
    var to: MapPin
    var steps: [RouteStep]
    enum CodingKeys: String, CodingKey {
        case v, id, mode, polyline, from, to, steps
        case distanceM = "distance_m", durationS = "duration_s"
    }
}

/// Parsed ```map fenced block. Contract and limits: src/shared/maps/README.md.
struct MapBlock: Equatable {
    static let maxBytes = 16_384, maxRoutes = 3, maxPins = 50, maxTitle = 80

    var routes: [String]
    var pins: [MapPin]
    var camera: MapCamera?
    var style: String

    private struct Raw: Decodable {
        var routes: [Failable<String>]?
        var pins: [Failable<RawPin>]?
        var camera: Failable<MapCamera>?
        var style: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            routes = try? c.decode([Failable<String>].self, forKey: .routes)
            pins = try? c.decode([Failable<RawPin>].self, forKey: .pins)
            camera = try? c.decode(Failable<MapCamera>.self, forKey: .camera)
            style = try? c.decode(String.self, forKey: .style)
        }
        enum Keys: String, CodingKey { case routes, pins, camera, style }
    }
    private struct RawPin: Decodable {
        var lat: Double?; var lon: Double?; var title: String?; var subtitle: String?; var symbol: String?
    }

    static func parse(_ text: String) -> MapBlock? {
        guard text.utf8.count <= maxBytes, let data = text.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        let routes = (raw.routes ?? []).compactMap(\.value).filter(MapRouteStore.isValidRef).prefix(maxRoutes)
        let pins = (raw.pins ?? []).compactMap { rp -> MapPin? in
            guard let p = rp.value else { return nil }
            guard let lat = p.lat, let lon = p.lon, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
            return MapPin(lat: lat, lon: lon, title: String((p.title ?? "").prefix(maxTitle)),
                          subtitle: p.subtitle.map { String($0.prefix(maxTitle)) }, symbol: p.symbol)
        }.prefix(maxPins)
        guard !routes.isEmpty || !pins.isEmpty else { return nil }
        let style = ["standard", "satellite", "hybrid"].contains(raw.style ?? "") ? raw.style! : "standard"
        return MapBlock(routes: Array(routes), pins: Array(pins), camera: raw.camera?.value.flatMap(validCamera), style: style)
    }

    private static func validCamera(_ c: MapCamera) -> MapCamera? {
        guard (-90...90).contains(c.lat), (-180...180).contains(c.lon),
              c.spanM.isFinite, (10...20_000_000).contains(c.spanM) else { return nil }
        return c
    }

    func fencedMarkdown() -> String {
        var obj: [String: Any] = ["style": style]
        if !routes.isEmpty { obj["routes"] = routes }
        if !pins.isEmpty {
            obj["pins"] = pins.map { p -> [String: Any] in
                var d: [String: Any] = ["lat": p.lat, "lon": p.lon, "title": p.title]
                if let s = p.subtitle { d["subtitle"] = s }
                if let s = p.symbol { d["symbol"] = s }
                return d
            }
        }
        if let c = camera { obj["camera"] = ["lat": c.lat, "lon": c.lon, "span_m": c.spanM] }
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return "```map\n\(String(decoding: data, as: UTF8.self))\n```"
    }

    /// UTF-8 byte count of the JSON body between the fences (what `parse` measures).
    var bodyByteCount: Int {
        let md = fencedMarkdown()
        return max(0, md.utf8.count - "```map\n".utf8.count - "\n```".utf8.count)
    }

    /// Builds a pins-only block that fits `maxBytes`: caps pins/titles, maps empty subtitles to nil,
    /// then drops subtitles, then drops trailing pins until it fits. Nil if no pins remain.
    static func fitting(_ pins: [MapPin]) -> MapBlock? {
        var list = pins.prefix(maxPins).map { p -> MapPin in
            var q = p
            q.title = String(p.title.prefix(maxTitle))
            q.subtitle = p.subtitle.flatMap { $0.isEmpty ? nil : String($0.prefix(maxTitle)) }
            return q
        }
        func make() -> MapBlock { MapBlock(routes: [], pins: list, camera: nil, style: "standard") }
        if make().bodyByteCount > maxBytes {
            list = list.map { var q = $0; q.subtitle = nil; return q }
        }
        while !list.isEmpty && make().bodyByteCount > maxBytes { list.removeLast() }
        return list.isEmpty ? nil : make()
    }
}
