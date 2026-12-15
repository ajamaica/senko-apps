import Foundation

enum ContactKind: String, Equatable { case person, place }

struct ContactCoordinates: Equatable {
    var lat: Double
    var lon: Double
}

/// Parsed ```contact block (model-authored, untrusted). Contract and limits: src/shared/blocks/contact/README.md.
struct ContactBlock: Equatable {
    static let language = "contact"
    static let maxBytes = 4096, maxName = 80, maxSubtitle = 80, maxAddress = 200, maxHours = 120

    var kind: ContactKind
    var name: String
    var subtitle: String?
    var phone: String?
    var email: String?
    var address: String?
    var hours: String?
    var url: URL?
    var coordinates: ContactCoordinates?

    /// `tel:` + optional `+` + the phone's digits.
    var dialURL: URL? {
        phone.flatMap { p in URL(string: "tel:" + (p.hasPrefix("+") ? "+" : "") + p.filter { $0.isASCII && $0.isNumber }) }
    }

    var mailtoURL: URL? { email.flatMap { URL(string: "mailto:\($0)") } }

    /// Contract "Directions", iOS column; nil when there is neither an address nor coordinates.
    var mapsURL: URL? {
        let text: String
        switch (address, coordinates) {
        case let (a?, c?): text = "maps://?q=\(Self.percentEncode(a))&ll=\(Self.coord(c.lat)),\(Self.coord(c.lon))"
        case let (a?, nil): text = "maps://?q=\(Self.percentEncode(a))"
        case let (nil, c?): text = "maps://?ll=\(Self.coord(c.lat)),\(Self.coord(c.lon))&q=\(Self.percentEncode(name))"
        default: return nil
        }
        return URL(string: text)
    }

    static func parse(_ text: String) -> ContactBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let name = (obj["name"] as? String)?.trimmedTruncated(maxName) else { return nil }
        let lat = WeatherBlock.number(obj["lat"]).flatMap { (-90...90).contains($0) ? $0 : nil }
        let lon = WeatherBlock.number(obj["lon"]).flatMap { (-180...180).contains($0) ? $0 : nil }
        return ContactBlock(
            kind: (obj["kind"] as? String).flatMap(ContactKind.init(rawValue:)) ?? .place,
            name: name,
            subtitle: (obj["subtitle"] as? String)?.trimmedTruncated(maxSubtitle),
            phone: validPhone(obj["phone"] as? String),
            email: validEmail(obj["email"] as? String),
            address: (obj["address"] as? String)?.trimmedTruncated(maxAddress),
            hours: (obj["hours"] as? String)?.trimmedTruncated(maxHours),
            url: TrackBlock.safeURL(obj["url"] as? String),
            coordinates: lat.flatMap { la in lon.map { ContactCoordinates(lat: la, lon: $0) } })
    }

    private static let phoneChars = Set("0123456789 -.()".unicodeScalars)

    /// Contract "Phone": the trimmed phone as written, or nil.
    static func validPhone(_ s: String?) -> String? {
        guard let t = s?.trimmedTruncated(Int.max) else { return nil }
        for (i, c) in t.unicodeScalars.enumerated() where !(phoneChars.contains(c) || (c == "+" && i == 0)) { return nil }
        let digits = t.unicodeScalars.filter { ("0"..."9").contains($0) }.count
        return t.unicodeScalars.count <= 32 && (3...20).contains(digits) ? t : nil
    }

    private static let alnum = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".unicodeScalars)

    /// Contract "Email": the trimmed address, or nil.
    static func validEmail(_ s: String?) -> String? {
        guard let t = s?.trimmedTruncated(Int.max), t.unicodeScalars.count <= 254 else { return nil }
        let parts = t.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let local = parts[0].unicodeScalars, labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard (1...64).contains(local.count), local.allSatisfy({ alnum.contains($0) || "._+-".unicodeScalars.contains($0) }),
              labels.count >= 2,
              labels.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy { alnum.contains($0) || $0 == "-" } })
        else { return nil }
        return t
    }

    /// Percent-encodes UTF-8 bytes, keeping only `A-Z a-z 0-9 - . _ ~` (uppercase hex).
    static func percentEncode(_ s: String) -> String {
        var out = ""
        for b in s.utf8 {
            let scalar = Unicode.Scalar(b)
            if alnum.contains(scalar) || "-._~".unicodeScalars.contains(scalar) {
                out.unicodeScalars.append(scalar)
            } else {
                out += String(format: "%%%02X", UInt32(b))
            }
        }
        return out
    }

    /// Exactly 6 decimals with a `.` separator.
    static func coord(_ v: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), v)
    }
}
