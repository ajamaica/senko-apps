import Foundation

/// What the editor's contextual tools need to know about the caret and the view: the `editor` object of WordCraft's
/// inspection (`WD_INSPECT`). Read on every refresh.
struct DocsEditorContext: Equatable {
    enum Story: String { case body, header, footer, textBox }

    /// A content control the caret is in or beside.
    struct Control: Equatable {
        /// "text", "richText", "checkBox", "dropDown", "comboBox" or "date".
        var type = ""
        var title = ""
        var checked = false
        /// What a list control offers, as shown.
        var items: [String] = []
        var text = ""
        /// A date control's date, `YYYY-MM-DD`; empty when none is set.
        var date = ""
        /// A position inside the control, for the commands that fill it in.
        var at: DocsPos?

        var isList: Bool { type == "dropDown" || type == "comboBox" }
    }

    struct Series: Equatable {
        var name: String
        var values: [Double?]
    }

    struct Chart: Equatable {
        var type = "column"
        var title = ""
        /// "right", "left", "top", "bottom"; nil for none.
        var legend: String?
        var dataLabels = false
        var categories: [String] = []
        var series: [Series] = []
    }

    struct DiagramItem: Equatable {
        var text: String
        var level: Int
    }

    struct Diagram: Equatable {
        var layout = "basicList"
        var colors = "accent1"
        var items: [DiagramItem] = []
    }

    /// Outline view's own state.
    struct Outline: Equatable {
        /// The deepest level shown; nil shows all.
        var showLevel: Int?
        var firstLineOnly = false
    }

    var story = Story.body
    var readMode = false
    /// Non-nil while outline view shows.
    var outline: Outline?
    /// Reading view's text size in percent, its line spacing (nil: the document's) and page colour ("none", "sepia", "inverse").
    var readTextSize = 100
    var readLineSpacing: Double?
    var readPageColor = "none"
    var trackChanges = false
    var control: Control?
    var chart: Chart?
    var diagram: Diagram?
    /// The selected chart's or diagram's alt text.
    var objectAlt = ""

    init() {}

    init(json: [String: Any]?) {
        guard let json else { return }
        story = (json["story"] as? String).flatMap(Story.init(rawValue:)) ?? .body
        trackChanges = json["trackChanges"] as? Bool ?? false
        if let view = json["view"] as? [String: Any] {
            readMode = view["readMode"] as? Bool ?? false
            if view["mode"] as? String == "outline" {
                let state = view["outline"] as? [String: Any]
                outline = Outline(showLevel: (state?["showLevel"] as? NSNumber).flatMap { $0.intValue > 0 ? $0.intValue : nil }, firstLineOnly: state?["firstLineOnly"] as? Bool ?? false)
            }
            if let read = view["read"] as? [String: Any] {
                readTextSize = (read["textSize"] as? NSNumber)?.intValue ?? 100
                readLineSpacing = (read["lineSpacing"] as? NSNumber)?.doubleValue
                readPageColor = read["pageColor"] as? String ?? "none"
            }
        }
        if let found = json["control"] as? [String: Any] {
            var control = Control()
            control.type = found["type"] as? String ?? ""
            control.title = found["title"] as? String ?? ""
            control.checked = found["checked"] as? Bool ?? false
            control.items = (found["items"] as? [[String: Any]] ?? []).compactMap { $0["display"] as? String }
            control.text = found["showingPlaceholder"] as? Bool == true ? "" : found["text"] as? String ?? ""
            control.date = String((found["date"] as? String ?? "").prefix(10))
            control.at = DocsPos(json: found["at"])
            self.control = control
        }
        if let object = json["object"] as? [String: Any] {
            objectAlt = object["alt"] as? String ?? ""
            if let found = object["chart"] as? [String: Any] {
                var chart = Chart()
                chart.type = found["type"] as? String ?? "column"
                chart.title = found["title"] as? String ?? ""
                chart.legend = found["legend"] as? String
                chart.dataLabels = found["dataLabels"] as? Bool ?? false
                chart.categories = found["categories"] as? [String] ?? []
                chart.series = (found["series"] as? [[String: Any]] ?? []).map { series in
                    Series(name: series["name"] as? String ?? "", values: (series["values"] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue })
                }
                self.chart = chart
            }
            if let found = object["smartArt"] as? [String: Any] {
                var diagram = Diagram()
                diagram.layout = found["layout"] as? String ?? "basicList"
                diagram.colors = found["colors"] as? String ?? "accent1"
                diagram.items = (found["items"] as? [[String: Any]] ?? []).map {
                    DiagramItem(text: $0["text"] as? String ?? "", level: ($0["level"] as? NSNumber)?.intValue ?? 0)
                }
                self.diagram = diagram
            }
        }
    }
}

/// The text the tool forms show and take for a chart's data and a diagram's items.
enum DocsToolText {
    /// A chart's data as lines: the categories, comma separated, then one line per series ("name, 1, 2, 3").
    static func chartData(_ chart: DocsEditorContext.Chart) -> String {
        let lines = [chart.categories.joined(separator: ", ")] + chart.series.map { series in
            ([series.name] + series.values.map { $0.map(number) ?? "" }).joined(separator: ", ")
        }
        return lines.joined(separator: "\n")
    }

    /// `chart.editData`'s `data` from the form's lines; nil when there is no category or no series with a number.
    static func chartData(parsing text: String) -> [String: Any]? {
        let lines = text.split(whereSeparator: \.isNewline).map { cells(String($0)) }.filter { !$0.allSatisfy(\.isEmpty) }
        guard let categories = lines.first?.filter({ !$0.isEmpty }), !categories.isEmpty, lines.count > 1 else { return nil }
        var series: [[String: Any]] = []
        for line in lines.dropFirst() {
            let values: [Any] = (0..<categories.count).map { index in
                index + 1 < line.count ? decimal(line[index + 1]).map { $0 as Any } ?? NSNull() : NSNull()
            }
            guard values.contains(where: { !($0 is NSNull) }) else { return nil }
            series.append(["name": line[0], "values": values])
        }
        return ["categories": categories, "series": series]
    }

    /// A diagram's items, one per line; each "-" (or two spaces) in front is one level down.
    static func diagramItems(_ items: [DocsEditorContext.DiagramItem]) -> String {
        items.map { String(repeating: "-", count: max(0, $0.level)) + ($0.level > 0 ? " " : "") + $0.text }.joined(separator: "\n")
    }

    /// `smartArt.items`' `items` from the form's lines; nil when there is none.
    static func diagramItems(parsing text: String) -> [[String: Any]]? {
        var items: [[String: Any]] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = Substring(raw)
            var level = 0
            while true {
                if line.hasPrefix("-") {
                    line = line.dropFirst()
                } else if line.hasPrefix("  ") {
                    line = line.dropFirst(2)
                } else if line.hasPrefix("\t") {
                    line = line.dropFirst()
                } else {
                    break
                }
                level += 1
            }
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            // The first item is always a top one, and an item is at most one level under the one before it.
            let deepest = items.isEmpty ? 0 : ((items.last?["level"] as? Int) ?? 0) + 1
            items.append(["text": text, "level": min(level, deepest, 7)])
        }
        return items.isEmpty ? nil : items
    }

    /// A list control's entries, one per line.
    static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func cells(_ line: String) -> [String] {
        line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }

    private static func decimal(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: " ", with: ""))
    }
}
