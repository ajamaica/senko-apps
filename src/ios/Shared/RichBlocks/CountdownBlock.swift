import Foundation

enum CountdownKind: String, Equatable { case event, timer }

/// Parsed ```countdown block (model-authored, untrusted). Contract and limits: src/shared/blocks/countdown/README.md.
struct CountdownBlock: Equatable {
    static let language = "countdown"
    static let maxBytes = 4096, maxTitle = 80, maxNote = 120

    var title: String
    var target: Date
    /// `target` was written as `YYYY-MM-DD` (local midnight): the card shows a date without a time.
    var targetIsDay: Bool
    var kind: CountdownKind
    var note: String?

    static func parse(_ text: String, timeZone: TimeZone = .current) -> CountdownBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let title = (obj["title"] as? String)?.trimmedTruncated(maxTitle),
              let raw = obj["target"] as? String else { return nil }
        let target: Date, isDay: Bool
        switch TrackBlock.parseTime(raw) {
        case .day?:
            // Local midnight with LenientTime's proleptic calendar and DST-gap rule (same as Android).
            guard let midnight = CalendarBlockDates.parse(raw, timeZone: timeZone) else { return nil }
            target = midnight
            isDay = true
        case .instant(let date)?:
            target = date
            isDay = false
        case nil:
            return nil
        }
        return CountdownBlock(title: title, target: target, targetIsDay: isDay,
                              kind: (obj["kind"] as? String).flatMap(CountdownKind.init(rawValue:)) ?? .event,
                              note: (obj["note"] as? String)?.trimmedTruncated(maxNote))
    }
}
