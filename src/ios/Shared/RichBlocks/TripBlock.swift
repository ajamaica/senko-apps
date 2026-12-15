import Foundation

enum TripKind: String, Equatable { case flight, train, bus, car, hotel, food, activity, event, note }

struct TripItem: Equatable {
    var kind: TripKind
    var time: String?
    var end: String?
    var title: String
    var detail: String?
    var address: String?
    var url: URL?

    /// Directions (contact contract, iOS column), or nil without an address.
    var mapsURL: URL? { address.flatMap { URL(string: "maps://?q=\(ContactBlock.percentEncode($0))") } }

    /// `time–end`, `time`, or nil.
    var timeRange: String? {
        if let time, let end { return "\(time)–\(end)" }
        return time
    }
}

struct TripDay: Equatable {
    /// `YYYY-MM-DD` as written (a calendar day with no zone).
    var date: String
    var label: String?
    var items: [TripItem]
}

/// Parsed ```trip block (model-authored, untrusted). Contract and limits: src/shared/blocks/trip/README.md.
struct TripBlock: Equatable {
    static let language = "trip"
    static let maxBytes = 16_384, maxDays = 14, maxItems = 15

    var title: String?
    var days: [TripDay]

    var itemCount: Int { days.reduce(0) { $0 + $1.items.count } }

    static func parse(_ text: String) -> TripBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes), let raw = obj["days"] as? [Any] else { return nil }
        // Order matters: drop invalid days (bad date, no valid item), then cap.
        let days = raw.compactMap { ($0 as? [String: Any]).flatMap(day) }.prefix(maxDays)
        guard !days.isEmpty else { return nil }
        return TripBlock(title: (obj["title"] as? String)?.trimmedTruncated(80), days: Array(days))
    }

    private static func day(_ o: [String: Any]) -> TripDay? {
        guard let date = o["date"] as? String, case .day? = TrackBlock.parseTime(date) else { return nil }
        let items = ((o["items"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(item) }.prefix(maxItems)
        guard !items.isEmpty else { return nil }
        return TripDay(date: date, label: (o["label"] as? String)?.trimmedTruncated(40), items: Array(items))
    }

    private static let hhmm = #"^([01][0-9]|2[0-3]):[0-5][0-9]\z"#

    private static func clock(_ v: Any?) -> String? {
        (v as? String).flatMap { $0.range(of: hhmm, options: .regularExpression) != nil ? $0 : nil }
    }

    private static func item(_ o: [String: Any]) -> TripItem? {
        guard let title = (o["title"] as? String)?.trimmedTruncated(80) else { return nil }
        return TripItem(kind: (o["kind"] as? String).flatMap(TripKind.init(rawValue:)).flatMap { $0 == .note ? nil : $0 } ?? .note,
                        time: clock(o["time"]), end: clock(o["end"]), title: title,
                        detail: (o["detail"] as? String)?.trimmedTruncated(120),
                        address: (o["address"] as? String)?.trimmedTruncated(200),
                        url: TrackBlock.safeURL(o["url"] as? String))
    }
}
