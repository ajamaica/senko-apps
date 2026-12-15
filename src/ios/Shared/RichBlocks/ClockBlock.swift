import Foundation

/// One row of a clock card. `zoneID` nil = the device time zone.
struct ClockPlace: Equatable {
    var zoneID: String?
    var label: String?

    /// Contract "Label shown"; nil for a local place without a label (the card shows "Here").
    var displayLabel: String? {
        label ?? zoneID.map { $0.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: "_", with: " ") ?? $0 }
    }

    func timeZone(device: TimeZone = .current) -> TimeZone {
        switch zoneID {
        case nil: return device
        case "UTC"?, "GMT"?: return TimeZone(secondsFromGMT: 0)!
        case let id?: return TimeZone(identifier: id) ?? device
        }
    }
}

/// Parsed ```clock block (model-authored, untrusted). Contract and limits: src/shared/blocks/clock/README.md.
struct ClockBlock: Equatable {
    static let language = "clock"
    static let maxBytes = 4096, maxPlaces = 6, maxTitle = 80, maxLabel = 40

    var title: String?
    var places: [ClockPlace]

    static func parse(_ text: String) -> ClockBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes), let raw = obj["places"] as? [Any] else { return nil }
        // Order matters: drop non-objects, validate, then cap.
        let places = raw.compactMap { ($0 as? [String: Any]).flatMap(place) }.prefix(maxPlaces)
        guard !places.isEmpty else { return nil }
        return ClockBlock(title: (obj["title"] as? String)?.trimmedTruncated(maxTitle), places: Array(places))
    }

    private static func place(_ o: [String: Any]) -> ClockPlace? {
        let label = (o["label"] as? String)?.trimmedTruncated(maxLabel)
        guard let tz = o["tz"] as? String else { return ClockPlace(zoneID: nil, label: label) }
        return isValidZone(tz) ? ClockPlace(zoneID: tz, label: label) : nil
    }

    private static let zoneShape = #"^[A-Za-z]+(/[A-Za-z0-9_+-]+){0,2}\z"#

    /// Contract "Time zone".
    static func isValidZone(_ tz: String) -> Bool {
        guard tz.unicodeScalars.count <= 64, tz.range(of: zoneShape, options: .regularExpression) != nil else { return false }
        return tz == "UTC" || tz == "GMT" || TimeZone.knownTimeZoneIdentifiers.contains(tz)
    }
}
