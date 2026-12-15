import Foundation

enum TrackKind: String, Equatable { case parcel, flight }

enum TrackStatus: String, Equatable, CaseIterable {
    case scheduled
    case inTransit = "in_transit"
    case outForDelivery = "out_for_delivery"
    case delivered, departed, landed, delayed, cancelled, exception, unknown
}

/// `eta`: a calendar day (`YYYY-MM-DD`) or an instant.
enum TrackTime: Equatable {
    case day(year: Int, month: Int, day: Int)
    case instant(Date)
}

struct TrackEvent: Equatable {
    var time: Date
    var text: String
    var place: String?
}

/// Parsed ```track block (model-authored, untrusted). Contract and limits: src/shared/blocks/track/README.md.
struct TrackBlock: Equatable {
    static let language = "track"
    static let maxBytes = 16_384, maxEvents = 30
    static let maxID = 64, maxCarrier = 40, maxPlace = 80, maxText = 200, maxURL = 2048

    var kind: TrackKind
    var carrier: String?
    var id: String
    var status: TrackStatus
    var eta: TrackTime?
    var from: String?
    var to: String?
    /// Newest first.
    var events: [TrackEvent]
    var sourceURL: URL?
    var checkedAt: Date

    /// What "Refresh" sends (same text on Android).
    var refreshPrompt: String {
        "Check the latest status of \([carrier, id].compactMap { $0 }.joined(separator: " ")) and show it as a track card."
    }

    /// `from → to`, or whichever side is known.
    var route: String? {
        switch (from, to) {
        case let (f?, t?): return "\(f) → \(t)"
        case let (f?, nil): return f
        case let (nil, t?): return "→ \(t)"
        default: return nil
        }
    }

    static func parse(_ text: String) -> TrackBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let id = (obj["id"] as? String)?.trimmedTruncated(maxID),
              let checkedAt = parseInstant(obj["checked_at"] as? String) else { return nil }
        // Order matters: drop non-objects, validate, sort newest first (stable), then cap.
        let events = ((obj["events"] as? [Any]) ?? [])
            .compactMap { ($0 as? [String: Any]).flatMap(event) }
            .enumerated()
            .sorted { $0.element.time != $1.element.time ? $0.element.time > $1.element.time : $0.offset < $1.offset }
            .prefix(maxEvents)
            .map(\.element)
        return TrackBlock(
            kind: (obj["kind"] as? String).flatMap(TrackKind.init(rawValue:)) ?? .parcel,
            carrier: (obj["carrier"] as? String)?.trimmedTruncated(maxCarrier), id: id,
            status: (obj["status"] as? String).flatMap(TrackStatus.init(rawValue:)) ?? .unknown,
            eta: parseTime(obj["eta"] as? String),
            from: (obj["from"] as? String)?.trimmedTruncated(maxPlace),
            to: (obj["to"] as? String)?.trimmedTruncated(maxPlace),
            events: Array(events), sourceURL: safeURL(obj["source_url"] as? String), checkedAt: checkedAt)
    }

    private static func event(_ o: [String: Any]) -> TrackEvent? {
        guard let time = parseInstant(o["time"] as? String),
              let text = (o["text"] as? String)?.trimmedTruncated(maxText) else { return nil }
        return TrackEvent(time: time, text: text, place: (o["place"] as? String)?.trimmedTruncated(maxPlace))
    }

    private static let instantShape =
        #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})\z"#
    private static let dayShape = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#

    /// `YYYY-MM-DDTHH:MM:SS[.fraction](Z|±HH:MM)`: seconds and offset required, so no local-time
    /// resolution is involved. Field validation is LenientTime's (same rules as Android).
    static func parseInstant(_ s: String?) -> Date? {
        guard let s, s.range(of: instantShape, options: .regularExpression) != nil else { return nil }
        return LenientTime.parse(s, allowDateOnly: false)
    }

    /// A real calendar day (`YYYY-MM-DD`, years 1000-9999) or an instant.
    static func parseTime(_ s: String?) -> TrackTime? {
        guard let s else { return nil }
        if s.range(of: dayShape, options: .regularExpression) != nil {
            guard LenientTime.parse(s) != nil else { return nil }
            let p = s.split(separator: "-").compactMap { Int($0) }
            return p.count == 3 ? .day(year: p[0], month: p[1], day: p[2]) : nil
        }
        return parseInstant(s).map(TrackTime.instant)
    }

    private static let urlPath = Set("-._~:/?#!$&'()*+,;=@%ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".unicodeScalars)
    private static let hostChars = Set("-ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".unicodeScalars)

    /// The http/https URL rules of the track contract ("Source URL"); nil when any fails.
    static func safeURL(_ s: String?) -> URL? {
        guard let t = s?.trimmedTruncated(Int.max), t.unicodeScalars.count <= maxURL,
              t.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) else { return nil }
        let rest: Substring
        if t.lowercased().hasPrefix("https://") { rest = t.dropFirst(8) }
        else if t.lowercased().hasPrefix("http://") { rest = t.dropFirst(7) }
        else { return nil }
        let authorityEnd = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
        let authority = rest[..<authorityEnd], tail = rest[authorityEnd...]
        guard !authority.contains("@") else { return nil }
        var host = authority
        if let colon = authority.firstIndex(of: ":") {
            host = authority[..<colon]
            let port = authority[authority.index(after: colon)...]
            guard (1...5).contains(port.count), port.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let n = Int(port), n <= 65_535 else { return nil }
        }
        guard !host.isEmpty, host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
            !label.isEmpty && label.unicodeScalars.allSatisfy(hostChars.contains)
        }) else { return nil }
        guard tail.unicodeScalars.allSatisfy(urlPath.contains), tail.filter({ $0 == "#" }).count <= 1 else { return nil }
        let hex = Set("0123456789abcdefABCDEF")
        let chars = Array(tail)
        for (i, c) in chars.enumerated() where c == "%" {
            guard i + 2 < chars.count, hex.contains(chars[i + 1]), hex.contains(chars[i + 2]) else { return nil }
        }
        return URL(string: t)
    }
}
