import Foundation

// R5 wave 2 (charts): a sheet's charts as `SS_LAYOUT` lists them, one chart's display list as
// `SS_CHART_RENDER` draws it, the cache that decides when a chart is rendered again, and the chart
// types Insert › Chart and Change Type offer (src/shared/core/include/senko_sheets.h;
// editing-commands.md "Charts"). No UIKit here (unit tests). Android: charts/SheetCharts.kt and
// SheetChartTypes.kt.

/// One chart of a sheet's `charts` list: a chart GridCraft draws (with its object `id`), or one it
/// skipped when the file was opened (`unsupported`, no id).
public struct SheetChart: Hashable, Sendable {
    /// Where a chart sits, in points: its top-left cell (0-based), the offsets into it and its size.
    public struct Anchor: Hashable, Sendable {
        public let row: Int
        public let col: Int
        public let dx: Double
        public let dy: Double
        public let width: Double
        public let height: Double
        /// The cells it covers by the sheet's stored sizes (labels and accessibility only).
        public let range: SheetRange?
    }

    /// GridCraft's object id (stable while the workbook is open); nil for a skipped chart.
    public let id: Int?
    /// `columnClustered`, `pie`, …, or `unsupported`.
    public let kind: String
    /// The title GridCraft draws (its own, or its only series' name); nil without one.
    public let title: String?
    public let autoTitle: Bool
    public let series: Int
    /// A PivotChart's PivotTable (`Sheet1!Sales`).
    public let pivot: String?
    public let anchor: Anchor
    /// A skipped chart's plot (`surface3D`, `regionMap`), GridCraft's English reason and its part.
    public let unsupportedType: String?
    public let reason: String?
    public let part: String?

    public static let unsupportedKind = "unsupported"

    public var isUnsupported: Bool { id == nil || kind == Self.unsupportedKind }

    /// A key for this chart within its sheet: the id, or a skipped chart's part.
    public var key: String { id.map { "c\($0)" } ?? "u" + (part ?? "\(anchor.row),\(anchor.col)") }

    /// One entry of the layout's `charts`; nil when it isn't one (a malformed entry is skipped, never
    /// the whole layout).
    public init?(json object: [String: Any]) {
        guard let anchor = object["anchor"] as? [String: Any], let kind = object["kind"] as? String,
              let row = Self.int(anchor["row"]), let col = Self.int(anchor["col"]),
              let width = Self.double(anchor["width"]), let height = Self.double(anchor["height"]) else { return nil }
        self.kind = kind
        id = kind == Self.unsupportedKind ? nil : Self.int(object["id"])
        if kind != Self.unsupportedKind, id == nil { return nil }
        title = (object["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        autoTitle = object["autoTitle"] as? Bool ?? false
        series = Self.int(object["series"]) ?? 0
        pivot = (object["pivot"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        self.anchor = Anchor(row: row, col: col, dx: Self.double(anchor["dx"]) ?? 0, dy: Self.double(anchor["dy"]) ?? 0,
                             width: width, height: height, range: (anchor["range"] as? String).flatMap(SheetRange.init(a1:)))
        unsupportedType = kind == Self.unsupportedKind ? (object["type"] as? String) : nil
        reason = kind == Self.unsupportedKind ? (object["reason"] as? String) : nil
        part = object["part"] as? String
    }

    /// The chart family a kind belongs to (its spoken type and its icon).
    public static func family(_ kind: String) -> String {
        for prefix in ["column", "bar", "line", "area", "scatter"] where kind.hasPrefix(prefix) { return prefix }
        return kind
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.intValue }
        return nil
    }

    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.doubleValue }
        return nil
    }
}

/// `SS_LAYOUT`'s `charts`, decoded leniently inside the typed layout (each entry on its own).
public struct SheetChartList: Decodable, Hashable, Sendable {
    public var charts: [SheetChart]

    init(_ charts: [SheetChart] = []) { self.charts = charts }

    public init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        var charts: [SheetChart] = []
        while !list.isAtEnd {
            let any = try list.decode(SheetJSONValue.self)
            if let object = any.foundation as? [String: Any], let chart = SheetChart(json: object) { charts.append(chart) }
        }
        self.charts = charts
    }
}

/// Any JSON value, decoded with Codable and handed back as Foundation objects.
struct SheetJSONValue: Decodable {
    let foundation: Any

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            foundation = NSNull()
        } else if let bool = try? container.decode(Bool.self) {
            foundation = bool
        } else if let number = try? container.decode(Double.self) {
            foundation = NSNumber(value: number)
        } else if let text = try? container.decode(String.self) {
            foundation = text
        } else if let array = try? container.decode([SheetJSONValue].self) {
            foundation = array.map(\.foundation)
        } else {
            foundation = try container.decode([String: SheetJSONValue].self).mapValues(\.foundation)
        }
    }
}

/// One chart drawn: what `SS_CHART_RENDER` answers. Items are in points from the chart's top-left, y down.
struct SheetChartDisplay: Sendable, Equatable {
    /// `#RRGGBB` (opaque) or `#RRGGBBAA`, as components 0…1.
    struct Color: Sendable, Equatable {
        var red: Double
        var green: Double
        var blue: Double
        var alpha: Double

        init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
        }

        init?(hex: String) {
            var text = Substring(hex)
            if text.hasPrefix("#") { text = text.dropFirst() }
            guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
            let rgba = text.count == 6 ? value << 8 | 0xFF : value
            red = Double(rgba >> 24 & 0xFF) / 255
            green = Double(rgba >> 16 & 0xFF) / 255
            blue = Double(rgba >> 8 & 0xFF) / 255
            alpha = Double(rgba & 0xFF) / 255
        }
    }

    struct Stroke: Sendable, Equatable {
        var color: Color
        var width: Double
    }

    /// Where a text run sits in its box [left, left + width].
    enum TextAnchor: String, Sendable, Equatable { case start, middle, end }

    /// A path step: move, line, arc (radians, 0 at 12 o'clock, clockwise) or close.
    enum Step: Sendable, Equatable {
        case move(Double, Double)
        case line(Double, Double)
        case arc(cx: Double, cy: Double, r: Double, a0: Double, a1: Double)
        case close
    }

    struct Text: Sendable, Equatable {
        var role: String
        var x: Double
        var y: Double
        var text: String
        var size: Double
        var bold: Bool
        var color: Color
        var rotation: Double
        var left: Double
        var width: Double
        var baseline: Double
        var anchor: TextAnchor
    }

    enum Item: Sendable, Equatable {
        case clip(x: Double, y: Double, w: Double, h: Double)
        case rect(x: Double, y: Double, w: Double, h: Double, fill: Color?, stroke: Stroke?, radius: Double)
        case line(points: [(Double, Double)], color: Color, width: Double, dash: Bool)
        case path(steps: [Step], fill: Color?, stroke: Stroke?)
        case text(Text)

        static func == (a: Item, b: Item) -> Bool {
            switch (a, b) {
            case let (.clip(x1, y1, w1, h1), .clip(x2, y2, w2, h2)): return (x1, y1, w1, h1) == (x2, y2, w2, h2)
            case let (.rect(x1, y1, w1, h1, f1, s1, r1), .rect(x2, y2, w2, h2, f2, s2, r2)):
                return (x1, y1, w1, h1, r1) == (x2, y2, w2, h2, r2) && f1 == f2 && s1 == s2
            case let (.line(p1, c1, w1, d1), .line(p2, c2, w2, d2)):
                return p1.count == p2.count && zip(p1, p2).allSatisfy { $0 == $1 } && c1 == c2 && w1 == w2 && d1 == d2
            case let (.path(s1, f1, k1), .path(s2, f2, k2)): return s1 == s2 && f1 == f2 && k1 == k2
            case let (.text(t1), .text(t2)): return t1 == t2
            default: return false
            }
        }
    }

    var chart: Int
    var kind: String
    var width: Double
    var height: Double
    var items: [Item]
    /// Something was cut to the render bounds: the host shows "Data shortened".
    var truncated: Bool
    var capped: [String]

    /// Parses an `SS_CHART_RENDER` answer. An unknown item type is skipped (a newer engine may add some).
    static func parse(_ data: Data) throws -> SheetChartDisplay {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ParseError() }
        return try parse(object)
    }

    struct ParseError: Error {}

    static func parse(_ object: [String: Any]) throws -> SheetChartDisplay {
        guard let chart = SheetChart.int(object["chart"]), let width = SheetChart.double(object["width"]),
              let height = SheetChart.double(object["height"]), let list = object["items"] as? [Any] else { throw ParseError() }
        var items: [Item] = []
        items.reserveCapacity(list.count)
        for entry in list {
            if let entry = entry as? [String: Any], let item = item(entry) { items.append(item) }
        }
        return SheetChartDisplay(chart: chart, kind: object["kind"] as? String ?? "", width: width, height: height, items: items,
                                 truncated: object["truncated"] as? Bool ?? false, capped: object["capped"] as? [String] ?? [])
    }

    private static func number(_ object: [String: Any], _ key: String) -> Double? { SheetChart.double(object[key]) }

    private static func color(_ value: Any?) -> Color? { (value as? String).flatMap(Color.init(hex:)) }

    private static func stroke(_ value: Any?) -> Stroke? {
        guard let object = value as? [String: Any], let color = color(object["color"]), let width = number(object, "width") else { return nil }
        return Stroke(color: color, width: width)
    }

    private static func item(_ o: [String: Any]) -> Item? {
        switch o["type"] as? String {
        case "clip":
            guard let x = number(o, "x"), let y = number(o, "y"), let w = number(o, "w"), let h = number(o, "h") else { return nil }
            return .clip(x: x, y: y, w: w, h: h)
        case "rect":
            guard let x = number(o, "x"), let y = number(o, "y"), let w = number(o, "w"), let h = number(o, "h") else { return nil }
            return .rect(x: x, y: y, w: w, h: h, fill: color(o["fill"]), stroke: stroke(o["stroke"]), radius: number(o, "radius") ?? 0)
        case "line":
            guard let raw = o["points"] as? [[Any]], let color = color(o["color"]), let width = number(o, "width") else { return nil }
            let points = raw.compactMap { xy -> (Double, Double)? in
                guard xy.count >= 2, let x = SheetChart.double(xy[0]), let y = SheetChart.double(xy[1]) else { return nil }
                return (x, y)
            }
            return .line(points: points, color: color, width: width, dash: o["dash"] as? Bool ?? false)
        case "path":
            guard let raw = o["d"] as? [[Any]] else { return nil }
            var steps: [Step] = []
            for step in raw {
                guard let op = step.first as? String else { return nil }
                let n = step.dropFirst().compactMap(SheetChart.double)
                switch op {
                case "M" where n.count >= 2: steps.append(.move(n[0], n[1]))
                case "L" where n.count >= 2: steps.append(.line(n[0], n[1]))
                case "A" where n.count >= 5: steps.append(.arc(cx: n[0], cy: n[1], r: n[2], a0: n[3], a1: n[4]))
                case "Z": steps.append(.close)
                default: return nil
                }
            }
            return .path(steps: steps, fill: color(o["fill"]), stroke: stroke(o["stroke"]))
        case "text":
            guard let font = o["font"] as? [String: Any], let text = o["text"] as? String, let x = number(o, "x"), let y = number(o, "y"),
                  let size = number(font, "size"), let color = color(font["color"]) else { return nil }
            // textAnchor (start, middle, end); an older list with only `align` (left, center, right) maps the same way.
            let anchor: TextAnchor = switch (o["textAnchor"] as? String) ?? (o["align"] as? String) {
            case "middle", "center": .middle
            case "end", "right": .end
            default: .start
            }
            let width = number(o, "width") ?? 0
            return .text(Text(role: o["role"] as? String ?? "chart", x: x, y: y, text: text, size: size,
                              bold: (SheetChart.int(font["weight"]) ?? 400) >= 600, color: color, rotation: number(o, "rotation") ?? 0,
                              left: number(o, "left") ?? x, width: width, baseline: number(o, "baseline") ?? y, anchor: anchor))
        default:
            return nil
        }
    }
}

/// Which charts need `SS_CHART_RENDER` again: a chart is drawn from its last display list until the
/// workbook changes (`revision`: an edit can change its data or anchor, so every revision renders
/// again), its size changes, the zoom moves into another step (the scale the engine thinned strokes
/// for), or the appearance changes. Keyed by sheet and chart id. Main actor only.
struct SheetChartCache {
    /// What a display list was rendered for.
    struct Key: Hashable, Sendable {
        var sheet: Int
        var chart: Int
        var revision: UInt64
        var width: Double
        var height: Double
        var scale: Double
        var dark: Bool
    }

    private(set) var entries: [Int: [Int: (key: Key, display: SheetChartDisplay)]] = [:]

    /// The steps the cache renders at: a chart renders again when the scale crosses into another
    /// quarter (device pixels per point), between 1 and 16.
    static func scaleStep(_ scale: Double) -> Double { min(16, max(1, (scale * 4).rounded() / 4)) }

    func needs(_ key: Key) -> Bool { entries[key.sheet]?[key.chart]?.key != key }

    /// The last display list of the chart, whatever it was rendered for (drawn until a fresh one comes).
    func display(sheet: Int, chart: Int) -> SheetChartDisplay? { entries[sheet]?[chart]?.display }

    mutating func put(_ key: Key, _ display: SheetChartDisplay) {
        entries[key.sheet, default: [:]][key.chart] = (key, display)
    }

    /// Drops the charts no longer in `sheet`'s list (deleted, or moved to another sheet).
    mutating func keep(sheet: Int, ids: Set<Int>) {
        entries[sheet] = entries[sheet]?.filter { ids.contains($0.key) }
    }

    var count: Int { entries.values.reduce(0) { $0 + $1.count } }

    /// `SS_CHART_RENDER`'s request: the chart at its anchor's unzoomed size (points, 1…4096), at
    /// `scale` device pixels per point (device scale × zoom, 1…16), light or dark.
    static func request(sheet: Int, chart: SheetChart, scale: Double, dark: Bool) -> Data {
        let object: [String: Any] = [
            "sheet": sheet, "chart": chart.id ?? 0,
            "width": min(4096, max(1, chart.anchor.width)), "height": min(4096, max(1, chart.anchor.height)),
            "scale": min(16, max(1, scale)), "appearance": dark ? "dark" : "light",
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }
}

/// The chart types Insert › Chart and Change Type offer, as `insert.chart`'s `type` and `subtype`:
/// the engine's recommendations first (`insert.chartRecommendations`), then the main types they
/// didn't name.
enum SheetChartTypes {
    struct Choice: Hashable, Identifiable, Sendable {
        var type: String
        var subtype: String?
        /// The engine's label, or nil for the app's own name.
        var label: String?
        /// The same chart whatever the label.
        var id: String { type + "/" + (subtype ?? "") }
        /// The same chart type whatever the engine calls it: `column` is `column/clustered`.
        var key: String { type + "/" + (subtype == "clustered" ? "" : subtype ?? "") }
    }

    /// The main types, when the engine recommends none (and after the ones it does).
    static let main: [Choice] = [
        Choice(type: "column", subtype: "clustered"), Choice(type: "bar", subtype: "clustered"), Choice(type: "line"),
        Choice(type: "line", subtype: "markers"), Choice(type: "pie"), Choice(type: "doughnut"), Choice(type: "area"),
        Choice(type: "scatter"), Choice(type: "radar"),
    ]

    /// `insert.chartRecommendations`' result: `[{type, subtype, label}]`, best first.
    static func recommendations(_ result: Any?) -> [Choice] {
        ((result as? [Any]) ?? []).compactMap { entry in
            guard let object = entry as? [String: Any], let type = object["type"] as? String, !type.isEmpty else { return nil }
            let subtype = (object["subtype"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let label = (object["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return Choice(type: type, subtype: subtype, label: label)
        }
    }

    /// The recommendations, then the main types not among them.
    static func merge(_ recommended: [Choice]) -> [Choice] {
        var seen = Set<String>()
        return (recommended + main).filter { seen.insert($0.key).inserted }
    }

    /// A list kind (`columnStacked`) as `insert.chart`'s type and subtype, for ticking the current one.
    static func choice(forKind kind: String) -> Choice {
        let subtypes = ["Clustered": "clustered", "Stacked100": "stacked100", "Stacked": "stacked", "Markers": "markers", "Lines": "lines"]
        for (suffix, subtype) in subtypes where kind.hasSuffix(suffix) {
            return Choice(type: String(kind.dropLast(suffix.count)), subtype: subtype)
        }
        return Choice(type: kind, subtype: nil)
    }
}
