import CoreLocation

/// Encoded polyline at precision 6 (Valhalla / OSRM polyline6). Contract: src/shared/maps/README.md.
enum Polyline6 {
    private static let factor = 1e6

    static func encode(_ coords: [CLLocationCoordinate2D]) -> String {
        var out = [UInt8]()
        out.reserveCapacity(coords.count * 8)
        var prevLat = 0, prevLon = 0
        for c in coords {
            let lat = Int((c.latitude * factor).rounded()), lon = Int((c.longitude * factor).rounded())
            append(lat - prevLat, to: &out)
            append(lon - prevLon, to: &out)
            prevLat = lat; prevLon = lon
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func append(_ delta: Int, to out: inout [UInt8]) {
        var v = delta < 0 ? ~(delta << 1) : (delta << 1)
        while v >= 0x20 {
            out.append(UInt8((0x20 | (v & 0x1f)) + 63))
            v >>= 5
        }
        out.append(UInt8(v + 63))
    }

    /// Longest varint accepted (11 x 5 = 55 bits); longer input is hostile/corrupt and ends decoding.
    private static let maxVarintBytes = 11

    /// Decodes `string`, stopping at truncated or over-long varints and dropping points outside
    /// lat [-90, 90] / lon [-180, 180]. Accumulation wraps (`&+=`) instead of trapping on hostile input.
    static func decode(_ string: String) -> [CLLocationCoordinate2D] {
        let bytes = Array(string.utf8)
        var coords = [CLLocationCoordinate2D]()
        var i = 0, lat = 0, lon = 0
        func next() -> Int? {
            var result = 0, shift = 0
            while i < bytes.count, shift < maxVarintBytes * 5 {
                let b = Int(bytes[i]) - 63
                i += 1
                result |= (b & 0x1f) << shift
                shift += 5
                if b < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : (result >> 1) }
            }
            return nil
        }
        while i < bytes.count {
            guard let dLat = next(), let dLon = next() else { break }
            lat &+= dLat; lon &+= dLon
            let c = CLLocationCoordinate2D(latitude: Double(lat) / factor, longitude: Double(lon) / factor)
            if (-90...90).contains(c.latitude), (-180...180).contains(c.longitude) { coords.append(c) }
        }
        return coords
    }
}
