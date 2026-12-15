import Foundation

/// Metric keys of a ```health block, in emit/display order. Contract: src/shared/blocks/health/README.md.
enum HealthMetricKey: String, CaseIterable {
    case steps
    case activeEnergy = "active_energy"
    case exerciseMinutes = "exercise_minutes"
    case sleepHours = "sleep_hours"
    case restingHeartRate = "resting_heart_rate"
    case heartRate = "heart_rate"
    case hrv
    case weight

    /// Fixed unit of every value of this metric.
    var unit: String {
        switch self {
        case .steps: return "count"
        case .activeEnergy: return "kcal"
        case .exerciseMinutes: return "min"
        case .sleepHours: return "h"
        case .restingHeartRate, .heartRate: return "bpm"
        case .hrv: return "ms"
        case .weight: return "kg"
        }
    }

    /// Axis unit for charts ("steps" reads better than "count").
    var chartUnit: String { self == .steps ? "steps" : unit }

    /// Cumulative metrics carry `total` (sum over the range); the others carry `latest`.
    var isCumulative: Bool { self == .steps || self == .activeEnergy || self == .exerciseMinutes }

    /// Decimal places kept in values.
    var decimals: Int { self == .sleepHours || self == .weight ? 1 : 0 }

    /// Accepted range of `latest` and series values (contract "Value ranges").
    var valueRange: ClosedRange<Double> {
        switch self {
        case .steps: return 0...200_000
        case .activeEnergy: return 0...20_000
        case .exerciseMinutes: return 0...1_440
        case .sleepHours: return 0...24
        case .restingHeartRate, .heartRate: return 0...300
        case .hrv: return 0...1_000
        case .weight: return 0...700
        }
    }

    /// Accepted range of `total` (cumulative keys only).
    var totalRange: ClosedRange<Double> {
        switch self {
        case .steps: return 0...6_200_000
        case .activeEnergy: return 0...620_000
        case .exerciseMinutes: return 0...44_640
        default: return valueRange
        }
    }

    /// Rounds half away from zero to `decimals`.
    func rounded(_ value: Double) -> Double {
        let factor = pow(10, Double(decimals))
        return (value * factor).rounded() / factor
    }
}

struct HealthPoint: Equatable {
    /// Local calendar day, `yyyy-MM-dd`.
    var day: String
    var value: Double
}

struct HealthMetric: Equatable {
    var key: HealthMetricKey
    var total: Double?
    var latest: Double?
    var series: [HealthPoint]

    /// What a tile shows: `total` for cumulative metrics, `latest` for the others,
    /// falling back to the series when the block left the field out.
    var headline: Double? {
        if key.isCumulative { return total ?? (series.isEmpty ? nil : series.reduce(0) { $0 + $1.value }) }
        return latest ?? series.last?.value
    }
}

struct HealthRing: Equatable {
    var value: Double
    var goal: Double
    var progress: Double { goal > 0 ? value / goal : 0 }
}

struct HealthRings: Equatable {
    var move: HealthRing?
    var exercise: HealthRing?
    var stand: HealthRing?
    var isEmpty: Bool { move == nil && exercise == nil && stand == nil }
}

/// Parsed ```health block (native, read-only). Contract: src/shared/blocks/health/README.md.
struct HealthBlock: Equatable {
    static let maxBytes = 32_768, maxPoints = 31, maxMetrics = 8, maxRangeText = 40, maxDays = 31
    static let maxRing = 1_000_000.0

    var rangeStart: String?
    var rangeEnd: String?
    var metrics: [HealthMetric]
    var rings: HealthRings?

    // MARK: Parsing

    /// nil when the body is not a renderable v1 block (the chat then shows a code block).
    static func parse(_ text: String) -> HealthBlock? {
        // `v` is required here (BlockJSON accepts it absent for agenda/checklist).
        guard let root = BlockJSON.object(text, maxBytes: maxBytes), root["v"] != nil else { return nil }
        var seen = Set<HealthMetricKey>()
        var metrics: [HealthMetric] = []
        for raw in (root["metrics"] as? [Any]) ?? [] {
            guard metrics.count < maxMetrics, let metric = metric(raw), seen.insert(metric.key).inserted else { continue }
            metrics.append(metric)
        }
        guard !metrics.isEmpty else { return nil }
        let range = root["range"] as? [String: Any]
        return HealthBlock(rangeStart: (range?["start"] as? String)?.trimmedTruncated(maxRangeText),
                           rangeEnd: (range?["end"] as? String)?.trimmedTruncated(maxRangeText),
                           metrics: metrics, rings: rings(root["rings"]))
    }

    /// A JSON number that is finite and not a boolean.
    static func number(_ any: Any?) -> Double? { WeatherBlock.number(any) }

    private static func number(_ any: Any?, in range: ClosedRange<Double>) -> Double? {
        number(any).flatMap { range.contains($0) ? $0 : nil }
    }

    private static func metric(_ raw: Any) -> HealthMetric? {
        guard let object = raw as? [String: Any],
              let key = (object["key"] as? String).flatMap(HealthMetricKey.init(rawValue:)) else { return nil }
        let series = ((object["series"] as? [Any]) ?? []).compactMap { point($0, key: key) }.prefix(maxPoints)
        let total = key.isCumulative ? number(object["total"], in: key.totalRange).map(key.rounded) : nil
        let latest = key.isCumulative ? nil : number(object["latest"], in: key.valueRange).map(key.rounded)
        let metric = HealthMetric(key: key, total: total, latest: latest, series: Array(series))
        return total == nil && latest == nil && series.isEmpty ? nil : metric
    }

    private static func point(_ raw: Any, key: HealthMetricKey) -> HealthPoint? {
        guard let pair = raw as? [Any], pair.count == 2, let day = pair[0] as? String,
              date(ofDay: day, timeZone: utc) != nil, let value = number(pair[1], in: key.valueRange) else { return nil }
        return HealthPoint(day: day, value: key.rounded(value))
    }

    private static func rings(_ raw: Any?) -> HealthRings? {
        guard let object = raw as? [String: Any] else { return nil }
        func ring(_ name: String) -> HealthRing? {
            guard let pair = object[name] as? [Any], pair.count == 2,
                  let value = number(pair[0], in: 0...maxRing), let goal = number(pair[1], in: 0...maxRing) else { return nil }
            return HealthRing(value: value.rounded(), goal: goal.rounded())
        }
        let rings = HealthRings(move: ring("move"), exercise: ring("exercise"), stand: ring("stand"))
        return rings.isEmpty ? nil : rings
    }

    private static var utc: TimeZone { TimeZone(identifier: "UTC")! }

    /// First instant of a strict `yyyy-MM-dd` day in `timeZone` (contract "Day"); nil for anything else.
    static func date(ofDay day: String, timeZone: TimeZone = .current) -> Date? {
        WeatherBlock.dayDate(day, timeZone: timeZone)
    }

    // MARK: Derived values

    /// Days the block covers (contract "Derived values"): from `range` when both ends start with a valid day
    /// and end >= start, else the longest series, else 7. Clamped to 1...31.
    var days: Int {
        func day(_ text: String?) -> Date? {
            text.flatMap { Self.date(ofDay: String(decoding: $0.utf8.prefix(10), as: UTF8.self), timeZone: Self.utc) }
        }
        if let s = day(rangeStart), let e = day(rangeEnd), e >= s {
            let n = Int((e.timeIntervalSince(s) / 86_400).rounded()) + 1
            return min(max(n, 1), Self.maxDays)
        }
        let longest = metrics.map(\.series.count).max() ?? 0
        return longest > 0 ? min(longest, Self.maxDays) : 7
    }

    /// Prompt sent by "↻ Refresh" (contract wording, not localized: it is a prompt for the model).
    var refreshPrompt: String {
        days == 1 ? "Refresh my health dashboard for the last 1 day."
                  : "Refresh my health dashboard for the last \(days) days."
    }

    /// One chart per metric: bars for cumulative metrics, a line for the others. nil without points.
    func chartSpec(for metric: HealthMetric, timeZone: TimeZone = .current) -> ChartSpec? {
        let points = metric.series.compactMap { p in
            Self.date(ofDay: p.day, timeZone: timeZone).map { ChartPoint(x: .time($0), y: p.value) }
        }
        guard !points.isEmpty else { return nil }
        return ChartSpec(title: nil, kind: metric.key.isCumulative ? .bar : .line, xType: .time,
                         xLabel: nil, yLabel: nil, yUnit: metric.key.chartUnit,
                         series: [ChartSeries(name: metric.key.rawValue, points: points)])
    }

    // MARK: Serialization (used by apple-healthkit dashboard)

    func jsonObject() -> [String: Any] {
        var root: [String: Any] = ["v": 1]
        var range: [String: Any] = [:]
        if let rangeStart { range["start"] = rangeStart }
        if let rangeEnd { range["end"] = rangeEnd }
        if !range.isEmpty { root["range"] = range }
        root["metrics"] = metrics.map { metric -> [String: Any] in
            let decimals = metric.key.decimals
            var o: [String: Any] = [
                "key": metric.key.rawValue,
                "series": metric.series.map { [$0.day, Self.jsonNumber($0.value, decimals: decimals)] as [Any] },
            ]
            if let total = metric.total { o["total"] = Self.jsonNumber(total, decimals: decimals) }
            if let latest = metric.latest { o["latest"] = Self.jsonNumber(latest, decimals: decimals) }
            return o
        }
        if let rings {
            var o: [String: Any] = [:]
            let all: [(String, HealthRing?)] = [("move", rings.move), ("exercise", rings.exercise), ("stand", rings.stand)]
            for (name, ring) in all {
                if let ring { o[name] = [Self.jsonNumber(ring.value, decimals: 0), Self.jsonNumber(ring.goal, decimals: 0)] }
            }
            root["rings"] = o
        }
        return root
    }

    func json() -> String { BlockJSON.serialize(jsonObject()) }

    func fencedMarkdown() -> String { "```health\n\(json())\n```" }

    /// Whole numbers stay integers; one-decimal values are written exactly (no 7.2999…).
    static func jsonNumber(_ value: Double, decimals: Int) -> Any {
        guard abs(value) < 1e15 else { return value }
        if decimals == 0 { return Int(value.rounded()) }
        return NSDecimalNumber(string: String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value))
    }
}
