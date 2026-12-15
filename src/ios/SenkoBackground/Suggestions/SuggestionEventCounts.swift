import Foundation

/// Buckets calendar events into local days for the brief.
enum SuggestionEventCounts {
    /// Events on each of the `days` days after the day of `now`, keyed by start of day. An event counts on every
    /// day it overlaps, as a per-day calendar query would find it; one that starts and ends at the same instant
    /// counts on the day it starts.
    static func perDay(_ events: [(start: Date, end: Date)], now: Date, days: Int, calendar: Calendar) -> [Date: Int] {
        let today = calendar.startOfDay(for: now)
        var counts: [Date: Int] = [:]
        for offset in 1...max(days, 1) {
            guard let dayStart = calendar.date(byAdding: .day, value: offset, to: today),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            counts[dayStart] = events.filter { event in
                event.start < dayEnd && (event.end > dayStart || (event.end <= event.start && event.start >= dayStart))
            }.count
        }
        return counts
    }
}
