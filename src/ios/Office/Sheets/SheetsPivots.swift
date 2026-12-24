import Foundation

/// R5 wave 2 (PivotTables): the PivotTables `pivot.list` gives, a PivotTable's field list
/// (`pivot.fields`), the commands the field panel sends, and how a refusal's `reason` is shown
/// (editing-commands.md "Pivot tables"; never the English message). No UIKit (unit tests).
/// Android: SheetPivots.kt.
enum SheetPivots {
    enum Area: String, CaseIterable, Hashable, Sendable {
        case rows, columns, values, filters

        var title: String {
            switch self {
            case .rows: AppLocalized("Rows")
            case .columns: AppLocalized("Columns")
            case .values: AppLocalized("Values")
            case .filters: AppLocalized("Filters")
            }
        }

        /// An area by GridCraft's name for it (`rows`, `row`, `cols`, `data`, …).
        init?(engine name: String) {
            switch name.lowercased() {
            case "rows", "row": self = .rows
            case "columns", "column", "cols": self = .columns
            case "values", "value", "data": self = .values
            case "filters", "filter": self = .filters
            default: return nil
            }
        }
    }

    /// The aggregations the panel offers. GridCraft has more; a value set to another one elsewhere
    /// shows its own name (review R5e, M5), never "Sum".
    enum Function: String, CaseIterable, Hashable, Sendable {
        case sum, count, average, min, max

        var title: String {
            switch self {
            case .sum: AppLocalized("Sum")
            case .count: AppLocalized("Count")
            case .average: AppLocalized("Average")
            case .min: AppLocalized("Min")
            case .max: AppLocalized("Max (summary function)")
            }
        }

        /// Any of GridCraft's functions, by name: the five above, the rest as GridCraft spells them.
        static func title(of id: String) -> String {
            if let known = Function(rawValue: id) { return known.title }
            switch id {
            case "product": return AppLocalized("Product")
            case "countNumbers": return AppLocalized("Count Numbers")
            case "stdDev": return AppLocalized("StdDev")
            case "stdDevP": return AppLocalized("StdDevp")
            case "var": return AppLocalized("Var")
            case "varP": return AppLocalized("Varp")
            default: return id
            }
        }
    }

    /// One value field: its source `field`, `function` and caption (`name`, "Sum of Sales").
    struct Value: Hashable, Sendable {
        var field: String
        var function: String
        var name: String
    }

    /// One PivotTable as `pivot.list` gives it: where its report is and what each area holds.
    struct Pivot: Hashable, Sendable {
        var id: Int
        var name: String
        var sheet: String
        var range: SheetRange?
        var source: String
        var rows: [String]
        var columns: [String]
        var values: [Value]
        var filters: [String]
        /// Show Details (a double tap on a value in Excel) is allowed (`pivot.options`).
        var enableShowDetails = true

        /// The fields in `area`, in order (values by their caption).
        func fields(_ area: Area) -> [String] {
            switch area {
            case .rows: rows
            case .columns: columns
            case .values: values.map(\.name)
            case .filters: filters
            }
        }

        /// Whether the report holds the cell at `row`, `col` of the sheet named `sheetName`.
        func holds(sheet sheetName: String?, row: Int, col: Int) -> Bool {
            guard let range, sheetName == sheet else { return false }
            return row >= range.row && row < range.row + range.rows && col >= range.col && col < range.col + range.cols
        }
    }

    /// A source field (`pivot.fields`): its header, whether numbers or dates, and the areas it is in.
    struct Field: Hashable, Sendable {
        var name: String
        var numeric: Bool
        var date: Bool
        var areas: Set<Area>
    }

    /// `pivot.list`'s result; a malformed entry is left out.
    static func list(_ result: Any?) -> [Pivot] {
        ((result as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(pivot) }
    }

    static func pivot(_ o: [String: Any]) -> Pivot? {
        guard let name = o["name"] as? String else { return nil }
        func names(_ key: String) -> [String] {
            ((o[key] as? [Any]) ?? []).compactMap { entry in
                if let object = entry as? [String: Any] { return object["field"] as? String }
                return entry as? String
            }
        }
        let values: [Value] = ((o["values"] as? [Any]) ?? []).compactMap { entry in
            guard let v = entry as? [String: Any], let field = v["field"] as? String else { return nil }
            let caption = (v["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? field
            return Value(field: field, function: v["func"] as? String ?? "sum", name: caption)
        }
        let range = (o["range"] as? String).flatMap { text -> SheetRange? in
            let local = text.split(separator: "!").last.map(String.init) ?? text
            return SheetRange(a1: local.replacingOccurrences(of: "$", with: ""))
        }
        return Pivot(id: SheetChart.int(o["id"]) ?? 0, name: name, sheet: o["sheet"] as? String ?? "", range: range,
                     source: o["source"] as? String ?? "", rows: names("rows"), columns: names("columns"), values: values,
                     filters: names("filters"), enableShowDetails: o["enableShowDetails"] as? Bool ?? true)
    }

    /// `pivot.fields`' result: the source fields, in the source's order.
    static func fields(_ result: Any?) -> [Field] {
        (((result as? [String: Any])?["fields"] as? [Any]) ?? []).compactMap { entry in
            guard let f = entry as? [String: Any], let name = f["name"] as? String else { return nil }
            let areas = Set(((f["areas"] as? [String]) ?? []).compactMap(Area.init(engine:)))
            return Field(name: name, numeric: f["numeric"] as? Bool ?? false, date: f["date"] as? Bool ?? false, areas: areas)
        }
    }

    // MARK: The panel's commands: one undo step each, `pivot` named every time.

    /// Insert › PivotTable: the source onto a new sheet.
    static func create(source: String) -> [String: Any] { ["source": source, "destination": "new"] }

    /// A field ticked in the field list goes where Excel puts it: numbers to Values, anything else to Rows.
    static func defaultArea(for field: Field) -> Area { field.numeric && !field.date ? .values : .rows }

    static func add(_ pivot: String, field: String, to area: Area) -> [String: Any] {
        ["pivot": pivot, "field": field, "area": area.rawValue]
    }

    /// Without an area: out of every area it is in, in one command (one undo step; review R5e, M3).
    static func remove(_ pivot: String, field: String, from area: Area? = nil) -> [String: Any] {
        var params: [String: Any] = ["pivot": pivot, "field": field]
        if let area { params["area"] = area.rawValue }
        return params
    }

    /// Moves a field (a value by its caption, never its source field, which two values can share;
    /// review R5e, M6) to `to` at `position`.
    static func move(_ pivot: String, field: String, from: Area, to: Area, position: Int? = nil) -> [String: Any] {
        var params: [String: Any] = ["pivot": pivot, "field": field, "from": from.rawValue, "to": to.rawValue]
        if let position { params["position"] = position }
        return params
    }

    /// A value's aggregation, by its caption.
    static func aggregate(_ pivot: String, caption: String, function: Function) -> [String: Any] {
        ["pivot": pivot, "field": caption, "func": function.rawValue]
    }

    static func named(_ pivot: String) -> [String: Any] { ["pivot": pivot] }

    /// Show Details: the source records behind a value cell, on a new sheet.
    static func showDetails(cell: SheetCell) -> [String: Any] { ["cell": cell.a1] }

    /// Whether Show Details is allowed on this PivotTable.
    static func options(_ pivot: String, enableShowDetails: Bool) -> [String: Any] {
        ["pivot": pivot, "enableShowDetails": enableShowDetails]
    }

    static func changeSource(_ pivot: String, source: String) -> [String: Any] { ["pivot": pivot, "source": source] }

    /// The same command, now allowed to replace the cells under the report (after the user agreed).
    static func replacing(_ params: [String: Any]) -> [String: Any] {
        var params = params
        params["replace"] = true
        return params
    }

    /// What a refusal's `reason` means to the screen (editing-commands.md "Refusals").
    enum Refusal: Equatable {
        /// Ask "Replace the data?", then send the same command with `replace: true`.
        case replace
        /// No room for the report: another PivotTable, a table, its source, or the sheet's edge.
        case noRoom
        case noSource
        case tooLarge
        /// The PivotTable isn't there any more: read `pivot.list` again.
        case gone
        /// A field isn't in the source (or the area): read `pivot.fields` again.
        case badField
        case tooManyFields
        case nameTaken
        case protected
        /// Anything else: GridCraft's message.
        case other
    }

    static func refusal(_ reason: String?) -> Refusal {
        switch reason {
        case "would_overwrite": .replace
        case "overlaps_pivot", "overlaps_table", "overlaps_source", "no_room": .noRoom
        case "no_source": .noSource
        case "source_too_large": .tooLarge
        case "no_pivot": .gone
        case "bad_field", "bad_area": .badField
        case "too_many_fields": .tooManyFields
        case "name_taken": .nameTaken
        case "protected": .protected
        default: .other
        }
    }

    /// The message for a refusal; `message` is the engine's, shown only for `other`.
    static func message(_ refusal: Refusal, engine message: String) -> String {
        switch refusal {
        case .replace: AppLocalized("The PivotTable would cover cells that hold data. Replace them?")
        case .noRoom: AppLocalized("There's no room for the report there: it would cover another PivotTable, a table or its own data, or run off the sheet.")
        case .noSource: AppLocalized("Select a range with a header row to build a PivotTable from.")
        case .tooLarge: AppLocalized("The source is too large for a PivotTable.")
        case .gone: AppLocalized("The PivotTable isn't there any more.")
        case .badField: AppLocalized("That field isn't in the source any more. The field list has been read again.")
        case .tooManyFields: AppLocalized("A PivotTable takes at most 32 row and column fields and 256 value fields.")
        case .nameTaken: AppLocalized("That name is already used. Choose another one.")
        case .protected: AppLocalized("The sheet is protected.")
        case .other: message.isEmpty ? AppLocalized("Senko couldn't change the PivotTable.") : message
        }
    }
}

/// The field panel's rows for one PivotTable (pure, so the tests read it): every source field with
/// whether it is used, and each area's entries in order with what can be done to them.
struct SheetPivotPanel: Equatable {
    struct Entry: Equatable, Identifiable {
        /// The name a command takes: a value's caption, else the field.
        var name: String
        /// For a value, its source field and function.
        var field: String
        var function: String?
        var area: SheetPivots.Area
        var index: Int
        var canMoveUp: Bool
        var canMoveDown: Bool
        var id: String { area.rawValue + "/" + name }
    }

    var pivot: SheetPivots.Pivot
    var fields: [SheetPivots.Field]

    /// Whether a source field is in any area (ticked in the list).
    func isUsed(_ field: SheetPivots.Field) -> Bool {
        !field.areas.isEmpty || SheetPivots.Area.allCases.contains { area in
            area == .values ? pivot.values.contains { $0.field == field.name } : pivot.fields(area).contains(field.name)
        }
    }

    func entries(_ area: SheetPivots.Area) -> [Entry] {
        let count: Int
        switch area {
        case .values:
            count = pivot.values.count
            return pivot.values.enumerated().map { index, value in
                Entry(name: value.name, field: value.field, function: value.function, area: area, index: index,
                      canMoveUp: index > 0, canMoveDown: index < count - 1)
            }
        default:
            let names = pivot.fields(area)
            count = names.count
            return names.enumerated().map { index, name in
                Entry(name: name, field: name, function: nil, area: area, index: index, canMoveUp: index > 0, canMoveDown: index < count - 1)
            }
        }
    }

    /// The areas an entry can move to (every other one; a value field stays a value).
    func destinations(for entry: Entry) -> [SheetPivots.Area] {
        entry.area == .values ? [] : SheetPivots.Area.allCases.filter { $0 != entry.area && $0 != .values }
    }

    /// The command that ticks or unticks a source field in the list: add it to its default area,
    /// or take it out of every area at once.
    func toggle(_ field: SheetPivots.Field) -> (id: String, params: [String: Any]) {
        if isUsed(field) { return ("pivot.removeField", SheetPivots.remove(pivot.name, field: field.name)) }
        return ("pivot.addField", SheetPivots.add(pivot.name, field: field.name, to: SheetPivots.defaultArea(for: field)))
    }

    /// Moving an entry up (-1) or down (1) within its area.
    func move(_ entry: Entry, by step: Int) -> (id: String, params: [String: Any])? {
        let target = entry.index + step
        guard target >= 0, target < entries(entry.area).count else { return nil }
        return ("pivot.moveField", SheetPivots.move(pivot.name, field: entry.name, from: entry.area, to: entry.area, position: target))
    }
}
