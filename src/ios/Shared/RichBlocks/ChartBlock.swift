import Foundation

enum ChartKind: String { case line, bar, area, point }
enum ChartXType: String { case time, category, number }
enum ChartX: Equatable { case time(Date), category(String), number(Double) }
struct ChartPoint: Equatable { var x: ChartX; var y: Double }
struct ChartSeries: Equatable { var name: String; var points: [ChartPoint] }

/// A chart to draw: parsed from a ```chart fence or built in code by other cards (weather, health).
/// Every series must have at least one point.
struct ChartSpec: Equatable {
    var title: String?
    var kind: ChartKind
    var xType: ChartXType
    var xLabel: String?
    var yLabel: String?
    var yUnit: String?
    var series: [ChartSeries]
}

/// Parser for ```chart fenced blocks. Contract: src/shared/blocks/chart/README.md.
struct ChartBlock {
    static let maxBytes = 32768
    static let maxSeries = 4, maxPoints = 500, maxTitle = 80, maxLabel = 40, maxUnit = 16, maxName = 40, maxCategory = 40

    private enum RawScalar: Decodable {
        case number(Double), string(String)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { self = .number(d) } else { self = .string(try c.decode(String.self)) }
        }
    }

    /// Exactly `[x, y]` with a numeric y (JSONDecoder rejects strings and bools as Double).
    private struct RawPoint: Decodable {
        var x: RawScalar
        var y: Double
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            guard c.count == 2 else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "point must be [x, y]") }
            x = try c.decode(RawScalar.self)
            y = try c.decode(Double.self)
        }
    }

    private struct RawAxis: Decodable {
        var type: String?, label: String?, unit: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            type = try? c.decode(String.self, forKey: .type)
            label = try? c.decode(String.self, forKey: .label)
            unit = try? c.decode(String.self, forKey: .unit)
        }
        enum Keys: String, CodingKey { case type, label, unit }
    }

    private struct RawSeries: Decodable {
        var name: String?
        var points: [Failable<RawPoint>]?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try? c.decode(String.self, forKey: .name)
            points = try? c.decode([Failable<RawPoint>].self, forKey: .points)
        }
        enum Keys: String, CodingKey { case name, points }
    }

    private struct Raw: Decodable {
        var title: String?, kind: String?
        var x: RawAxis?, y: RawAxis?
        var series: [Failable<RawSeries>]?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            title = try? c.decode(String.self, forKey: .title)
            kind = try? c.decode(String.self, forKey: .kind)
            x = try? c.decode(RawAxis.self, forKey: .x)
            y = try? c.decode(RawAxis.self, forKey: .y)
            series = try? c.decode([Failable<RawSeries>].self, forKey: .series)
        }
        enum Keys: String, CodingKey { case title, kind, x, y, series }
    }

    static func parse(_ text: String) -> ChartSpec? { parse(text, timeZone: .current) }

    /// `timeZone` applies to time values without an offset (tests pass UTC).
    static func parse(_ text: String, timeZone: TimeZone) -> ChartSpec? {
        guard text.utf8.count <= maxBytes, let data = text.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        let rawSeries = (raw.series ?? []).compactMap(\.value)
        let xType = raw.x?.type.flatMap { ChartXType(rawValue: $0.lowercased()) } ?? inferredXType(rawSeries)
        var series: [ChartSeries] = []
        var used = Set<String>()
        var total = 0
        for s in rawSeries {
            guard series.count < maxSeries, total < maxPoints else { break }
            let points = (s.points ?? []).compactMap(\.value)
                .compactMap { point($0, xType: xType, timeZone: timeZone) }
                .prefix(maxPoints - total)
            guard !points.isEmpty else { continue }
            let base = s.name?.trimmedTruncated(maxName) ?? "Series \(series.count + 1)"
            var name = base, n = 2
            while used.contains(name) { name = "\(base) \(n)"; n += 1 }
            used.insert(name)
            series.append(ChartSeries(name: name, points: Array(points)))
            total += points.count
        }
        guard !series.isEmpty else { return nil }
        return ChartSpec(title: raw.title?.trimmedTruncated(maxTitle),
                         kind: raw.kind.flatMap { ChartKind(rawValue: $0.lowercased()) } ?? .line,
                         xType: xType,
                         xLabel: raw.x?.label?.trimmedTruncated(maxLabel),
                         yLabel: raw.y?.label?.trimmedTruncated(maxLabel),
                         yUnit: raw.y?.unit?.trimmedTruncated(maxUnit),
                         series: series)
    }

    private static func inferredXType(_ series: [RawSeries]) -> ChartXType {
        for s in series {
            guard let first = (s.points ?? []).lazy.compactMap(\.value).first(where: { $0.y.isFinite }) else { continue }
            switch first.x {
            case .number: return .number
            case .string(let t): return parseTime(t) != nil ? .time : .category
            }
        }
        return .category
    }

    private static func point(_ p: RawPoint, xType: ChartXType, timeZone: TimeZone) -> ChartPoint? {
        guard p.y.isFinite else { return nil }
        switch (xType, p.x) {
        case (.number, .number(let d)):
            return d.isFinite ? ChartPoint(x: .number(d), y: p.y) : nil
        case (.category, .string(let s)):
            return s.trimmedTruncated(maxCategory).map { ChartPoint(x: .category($0), y: p.y) }
        case (.time, .string(let s)):
            return parseTime(s, timeZone: timeZone).map { ChartPoint(x: .time($0), y: p.y) }
        default:
            return nil
        }
    }

    /// `yyyy-MM-dd` or `yyyy-MM-ddTHH:mm[:ss[.f…]][Z|±HH:MM]`; no offset means `timeZone`. Nil when invalid.
    static func parseTime(_ s: String, timeZone: TimeZone = .current) -> Date? {
        LenientTime.parse(s, timeZone: timeZone)
    }
}

/// Numeric plotting model for a `ChartSpec` (contract: src/shared/blocks/chart/README.md, "Plotting").
/// Mirrors `ChartPlot.kt` on Android.
struct ChartPlot {
    struct Point: Equatable { var x: Double; var y: Double }
    struct Series: Equatable { var name: String; var points: [Point] }
    struct Value: Equatable { var seriesIndex: Int; var name: String; var y: Double }
    struct Selection: Equatable { var x: Double; var label: String; var values: [Value] }
    struct Row: Equatable { var x: Double; var label: String; var values: [Double?] }

    static let secondsPerDay = 86_400.0, maxSteps = 500.0, timeOfDayStep = 0.9

    let xType: ChartXType
    let yUnit: String?
    let categories: [String]
    let series: [Series]
    /// Distinct plotted x values, ascending.
    let xs: [Double]
    let step: Double
    let domain: ClosedRange<Double>
    let maxZoom: Double
    let axisCaption: String?

    init(spec: ChartSpec) {
        xType = spec.xType
        yUnit = spec.yUnit
        var cats: [String] = []
        var seen = Set<String>()
        if spec.xType == .category {
            for s in spec.series {
                for p in s.points { if case .category(let c) = p.x, seen.insert(c).inserted { cats.append(c) } }
            }
        }
        categories = cats
        var index: [String: Double] = [:]
        for (i, c) in cats.enumerated() { index[c] = Double(i) }
        series = spec.series.map { s in
            Series(name: s.name, points: s.points.map { p -> Point in
                switch p.x {
                case .time(let d): return Point(x: d.timeIntervalSince1970 / ChartPlot.secondsPerDay, y: p.y)
                case .category(let c): return Point(x: index[c] ?? 0, y: p.y)
                case .number(let n): return Point(x: n, y: p.y)
                }
            }.enumerated().sorted { ($0.element.x, $0.offset) < ($1.element.x, $1.offset) }.map(\.element))
        }
        let xs = Array(Set(series.flatMap { $0.points.map(\.x) })).sorted()
        self.xs = xs
        let step = ChartPlot.stepFor(xs, category: spec.xType == .category)
        self.step = step
        let lo = xs.first ?? 0, hi = xs.last ?? 0
        domain = (lo - step / 2)...(hi + step / 2)
        maxZoom = max(1, (hi - lo + step) / (step * 4))
        var caption: [String] = []
        if let l = spec.yLabel { caption.append(spec.yUnit.map { "\(l) (\($0))" } ?? l) } else if let u = spec.yUnit { caption.append(u) }
        if let x = spec.xLabel { caption.append(x) }
        axisCaption = caption.isEmpty ? nil : caption.joined(separator: " · ")
    }

    static func stepFor(_ xs: [Double], category: Bool) -> Double {
        guard !category, xs.count >= 2, let first = xs.first, let last = xs.last else { return 1 }
        guard let minDelta = zip(xs, xs.dropFirst()).map({ $1 - $0 }).filter({ $0 > 0 }).min() else { return 1 }
        return max(minDelta, (last - first) / maxSteps)
    }

    var showsTimeOfDay: Bool { xType == .time && step < Self.timeOfDayStep }

    func label(for x: Double) -> String {
        guard x.isFinite, abs(x) < 1e12 else { return "" }
        switch xType {
        case .category:
            let i = Int(x.rounded())
            return categories.indices.contains(i) ? categories[i] : ""
        case .time:
            let date = Date(timeIntervalSince1970: x * Self.secondsPerDay)
            return showsTimeOfDay
                ? date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
                : date.formatted(.dateTime.month(.abbreviated).day())
        case .number:
            return x.formatted(.number.precision(.fractionLength(0...2)))
        }
    }

    func formatY(_ y: Double) -> String {
        let v = y.formatted(.number.precision(.fractionLength(0...2)))
        return yUnit.map { "\(v) \($0)" } ?? v
    }

    func selection(near x: Double) -> Selection? {
        guard let nx = xs.min(by: { abs($0 - x) < abs($1 - x) }) else { return nil }
        let values = series.enumerated().compactMap { i, s in
            s.points.first { $0.x == nx }.map { Value(seriesIndex: i, name: s.name, y: $0.y) }
        }
        return Selection(x: nx, label: label(for: nx), values: values)
    }

    /// "<x label>\n<name>: <value>" per series (just "<value>" for a single series).
    func tooltip(near x: Double) -> String? {
        guard let sel = selection(near: x) else { return nil }
        let lines = sel.values.map { series.count > 1 ? "\($0.name): \(formatY($0.y))" : formatY($0.y) }
        return ([sel.label] + lines).joined(separator: "\n")
    }

    var rows: [Row] {
        xs.map { x in Row(x: x, label: label(for: x), values: series.map { s in s.points.first { $0.x == x }?.y }) }
    }

    /// Every k-th distinct x so at most `desiredCount` labels show.
    func axisValues(desiredCount: Int) -> [Double] {
        guard !xs.isEmpty else { return [] }
        let every = max(1, Int((Double(xs.count) / Double(max(desiredCount, 1))).rounded(.up)))
        return stride(from: 0, to: xs.count, by: every).map { xs[$0] }
    }

    /// Bars of all series at `x` share 80% of a step, side by side in series order.
    func barSpan(x: Double, seriesIndex: Int) -> ClosedRange<Double> {
        let group = step * 0.8, width = group / Double(max(series.count, 1))
        let start = x - group / 2 + Double(seriesIndex) * width
        return start...(start + width)
    }

    func visibleLength(zoom: Double) -> Double {
        (domain.upperBound - domain.lowerBound) / min(max(zoom, 1), maxZoom)
    }
}
