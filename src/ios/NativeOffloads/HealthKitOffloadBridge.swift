//
//  HealthKitOffloadBridge.swift
//  SenkoApp
//
//  `apple-healthkit dashboard` (HealthTool+Dashboard.swift): normalizes the raw
//  HealthKit reads into the ```health block (contract:
//  src/shared/blocks/health/README.md).
//

import Foundation

/// One daily statistics bucket read from HealthKit; `value` is already in the metric's unit.
struct HealthBucket: Equatable {
    var day: Date
    var value: Double
}

/// Everything `apple-healthkit dashboard` read, before normalization.
struct HealthDashboardInput {
    var days: Int
    /// Any instant on the last day of the range (normally now).
    var now: Date
    var daily: [HealthMetricKey: [HealthBucket]] = [:]
    /// Most recent sample per discrete metric.
    var latest: [HealthMetricKey: Double] = [:]
    /// Asleep samples (any stage, any source).
    var asleep: [DateInterval] = []
    var rings: HealthRings?
    /// Metrics whose read failed (locked store, timeout).
    var failed: Set<HealthMetricKey> = []
}

struct HealthDashboardResult {
    var days: Int
    var rangeStart: String
    var rangeEnd: String
    var block: HealthBlock?
    var omitted: [(key: HealthMetricKey, reason: String)]

    /// The command's `data` object.
    func output(includeBlock: Bool) -> [String: Any] {
        let json = block?.jsonObject() ?? [:]
        var out: [String: Any] = [
            "days": days,
            "range": ["start": rangeStart, "end": rangeEnd],
            "metrics": json["metrics"] ?? [Any](),
            "omitted": omitted.map { ["key": $0.key.rawValue, "reason": $0.reason] },
        ]
        if let rings = json["rings"] { out["rings"] = rings }
        if includeBlock { out["health_block"] = block?.fencedMarkdown() ?? "" }
        return out
    }
}

enum HealthDashboardBuilder {
    static let defaultDays = 7, maxDays = 31

    static func build(_ input: HealthDashboardInput, calendar: Calendar) -> HealthDashboardResult {
        let days = min(max(input.days, 1), maxDays)
        let today = calendar.startOfDay(for: input.now)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let iso = ISO8601DateFormatter()
        iso.timeZone = calendar.timeZone
        iso.formatOptions = [.withInternetDateTime]
        let dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.calendar = calendar
        dayFormat.timeZone = calendar.timeZone
        dayFormat.dateFormat = "yyyy-MM-dd"

        var metrics: [HealthMetric] = []
        var omitted: [(key: HealthMetricKey, reason: String)] = []
        for key in HealthMetricKey.allCases {
            if input.failed.contains(key) { omitted.append((key, "read_failed")); continue }
            let buckets = (key == .sleepHours
                ? sleepBuckets(input.asleep, start: start, days: days, calendar: calendar)
                : (input.daily[key] ?? []).filter { $0.day >= start && $0.day < end && key.valueRange.contains($0.value) })
                .sorted { $0.day < $1.day }
                .prefix(HealthBlock.maxPoints)
            let series = buckets.map { HealthPoint(day: dayFormat.string(from: $0.day), value: key.rounded($0.value)) }
            if key.isCumulative {
                guard !series.isEmpty else { omitted.append((key, "no_data")); continue }
                // Out-of-range points were dropped above (never clamped); 31 in-range days always fit the total range.
                let total = buckets.reduce(0) { $0 + $1.value }
                guard key.totalRange.contains(total) else { omitted.append((key, "no_data")); continue }
                metrics.append(HealthMetric(key: key, total: key.rounded(total), latest: nil, series: series))
            } else {
                // An out-of-range latest sample is unusable (never clamped); fall back to the last bucket.
                let sample = input.latest[key].flatMap { key.valueRange.contains($0) ? $0 : nil }
                guard let latest = sample ?? series.last?.value else { omitted.append((key, "no_data")); continue }
                metrics.append(HealthMetric(key: key, total: nil, latest: key.rounded(latest), series: series))
            }
        }

        let rings = input.rings.flatMap { r -> HealthRings? in
            func keep(_ ring: HealthRing?) -> HealthRing? {
                guard let ring, ring.goal > 0, ring.goal <= HealthBlock.maxRing, (0...HealthBlock.maxRing).contains(ring.value) else { return nil }
                return HealthRing(value: ring.value.rounded(), goal: ring.goal.rounded())
            }
            let kept = HealthRings(move: keep(r.move), exercise: keep(r.exercise), stand: keep(r.stand))
            return kept.isEmpty ? nil : kept
        }
        let rangeStart = iso.string(from: start)
        let rangeEnd = iso.string(from: end.addingTimeInterval(-1))
        let block = metrics.isEmpty ? nil
            : HealthBlock(rangeStart: rangeStart, rangeEnd: rangeEnd, metrics: metrics, rings: rings)
        return HealthDashboardResult(days: days, rangeStart: rangeStart, rangeEnd: rangeEnd, block: block, omitted: omitted)
    }

    /// Asleep hours per day. The sleep of day D is asleep time between 18:00 on D-1 and 18:00 on D
    /// (local). Overlapping samples (iPhone + Watch) are merged first so time is never counted twice.
    static func sleepBuckets(_ asleep: [DateInterval], start: Date, days: Int, calendar: Calendar) -> [HealthBucket] {
        var merged: [DateInterval] = []
        for interval in asleep.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        var out: [HealthBucket] = []
        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let windowEnd = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day),
                  let windowStart = calendar.date(byAdding: .day, value: -1, to: windowEnd) else { continue }
            let seconds = merged.reduce(0.0) { sum, i in
                sum + max(0, min(i.end, windowEnd).timeIntervalSince(max(i.start, windowStart)))
            }
            if seconds > 0 { out.append(HealthBucket(day: day, value: seconds / 3600)) }
        }
        return out
    }
}

/// Dictionary form of the dashboard input, as the Objective-C tool passed it.
/// Only the tests use it now; the tool builds `HealthDashboardInput` directly.
enum HealthKitOffloadBridge {
    static func dashboard(_ raw: NSDictionary, includeBlock: Bool, calendar: Calendar) -> NSDictionary {
        HealthDashboardBuilder.build(input(from: raw), calendar: calendar).output(includeBlock: includeBlock) as NSDictionary
    }

    static func input(from raw: NSDictionary) -> HealthDashboardInput {
        var input = HealthDashboardInput(days: (raw["days"] as? NSNumber)?.intValue ?? HealthDashboardBuilder.defaultDays,
                                         now: raw["now"] as? Date ?? Date())
        for (name, value) in (raw["daily"] as? [String: Any]) ?? [:] {
            guard let key = HealthMetricKey(rawValue: name), let rows = value as? [[String: Any]] else { continue }
            input.daily[key] = rows.compactMap { row in
                guard let day = row["date"] as? Date, let n = row["value"] as? NSNumber else { return nil }
                return HealthBucket(day: day, value: n.doubleValue)
            }
        }
        for (name, value) in (raw["latest"] as? [String: Any]) ?? [:] {
            if let key = HealthMetricKey(rawValue: name), let n = value as? NSNumber { input.latest[key] = n.doubleValue }
        }
        input.asleep = ((raw["asleep"] as? [[String: Any]]) ?? []).compactMap { row in
            guard let start = row["start"] as? Date, let end = row["end"] as? Date, end > start else { return nil }
            return DateInterval(start: start, end: end)
        }
        if let rings = raw["rings"] as? [String: Any] {
            func ring(_ name: String) -> HealthRing? {
                guard let pair = rings[name] as? [NSNumber], pair.count == 2 else { return nil }
                return HealthRing(value: pair[0].doubleValue, goal: pair[1].doubleValue)
            }
            input.rings = HealthRings(move: ring("move"), exercise: ring("exercise"), stand: ring("stand"))
        }
        input.failed = Set(((raw["failed"] as? [String]) ?? []).compactMap(HealthMetricKey.init(rawValue:)))
        return input
    }
}
