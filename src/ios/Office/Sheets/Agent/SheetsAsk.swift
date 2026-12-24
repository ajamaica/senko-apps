import Foundation

/// Ask Senko's `senko_sheets` tool and its texts (R4). Since phase 3 the chat engine runs Ask Senko through
/// SheetsEditorHost, which offers this tool and builds its prompt section from `commandList`. `systemPrompt` and the
/// first-message lines stay word for word src/shared/sheets/agent-prompts.json (Android's old Ask still sends them; the
/// shared-fixture test keeps the two platforms' texts the same).
enum SheetsAsk {
    static let toolName = "senko_sheets"

    /// The editing commands Ask may send, one or two per line (the same lines `senko-sheets --help`
    /// lists); `systemPrompt` and SheetsEditorHost's prompt section both carry them.
    static let commandList = """
          cell.set {cell, input, sheet?}        input: "12.5", "=SUM(A1:A9)" or text
          edit.paste {at, text}                 text: rows split by newlines, cells by tabs
          edit.fillDown|fillRight {range}  edit.autoFill {source, target}  edit.fillSeries {range, step?}
          edit.clearContents|clearFormats|clearAll {range}
          home.insertRows|deleteRows {rows: "2:3"}  home.insertColumns|deleteColumns {cols: "B:C"}
          home.hideRows|unhideRows {rows: "2:3"}  home.hideColumns|unhideColumns {cols: "B:C"}
          home.insertSheet {name?}  sheet.rename {sheet, name}  home.deleteSheet {sheet}
          sheet.move {sheet, to, copy?}  sheet.hide|unhide|activate {sheet}  sheet.tabColor {sheet?, color}
          home.numberFormat {range, format: "Number", "Currency", "Percentage", "Short Date" or "Text"}
          home.numberFormat {range, code: "0.00"}  home.percent {range}
          home.bold|italic|underline|strikethrough {range, on?}  home.fontSize {range, size}
          home.fontName {range, name}  home.fontColor|fillColor {range, color: "#RRGGBB"}
          home.borders {range, preset: "all", "outside" or "none", style?}
          home.alignLeft|alignCenter|alignRight|alignTop|alignMiddle|alignBottom {range}
          home.increaseIndent|decreaseIndent {range}
          home.wrapText {range, on?}  home.mergeCenter|mergeCells|mergeAcross|unmergeCells {range}
          home.formatAsTable {range, name?, style?}  table.style {table, style}  table.totalRow {table, on?}
          home.conditionalFormat {range, type, operator?, value?, preset?}  home.clearRules {range?|sheet}
          insert.chart {range, type?, subtype?, title?, at?, width?, height?}
          chart.set {chart, type?, title?, legend?, dataLabels?}  chart.switchRowColumn|delete {chart}
          view.freezeTopRow|freezeFirstColumn|freezePanes|unfreezePanes {}
          data.sortAscending|sortDescending {range, column?}  data.sort {range, header?, keys}
          data.filter {range}  data.clearFilter {}  data.validation {range, type, ...}
          formulas.defineName {name, refersTo, scope?}  formulas.deleteName {name, scope?}
          review.newComment|newNote {cell, text, author?}  (replaces the cell's comment or note)
          insert.link {cell, target: "https://...", "mailto:..." or "Sheet2!A1", text?, remove?}
          home.rowHeight {rows, height}  home.columnWidth {cols, width}  (sizes in points times 4/3)
          home.autofitRowHeight {rows}  home.autofitColumnWidth {cols}
          selection.set {range}  cell.get {cell}  selection.stats {}  history.list {}
          data.validate {cell, input}  review.workbookStatistics {}

        """

    /// Word for word Android's `SheetsAsk.SYSTEM_PROMPT` (parity review).
    static let systemPrompt = """
        You are Senko, helping inside the Sheets editor. The user is looking at a spreadsheet and asks about it or asks for a
        change. Answer briefly in plain text, in the user's language. Use the \(toolName) tool on this spreadsheet only:
        - outline: its sheets, used ranges, tables and names.
        - read: cells as a Markdown table (sheet, range, formulas true to see formulas). Reads are capped; read the next range when told.
        - edit: commands, a JSON array of GridCraft editing commands {"id","params"} with explicit ranges, such as
          [{"id":"cell.set","params":{"cell":"D2","input":"=SUM(B2:C2)"}}] or [{"id":"home.bold","params":{"range":"A1:D1"}}].
          The batch is applied all or nothing as one undo step, and the user sees it at once with Undo.
        Editing commands (1 to 256 in a batch; ranges are A1, "B2" or "A1:C9"; sheet is a name or 0-based index). Only these
        ids are accepted:
        \(commandList)Type numbers and dates in inputs as en-US (1234.5, 3/15/2023), even when a read shows them in another format. For many
        cells use one edit.paste. PivotTables can't be made or changed here, and copy, cut, undo and redo belong to
        the user: say so instead of trying.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Prefer formulas over typed results. When you change the sheet, say in one or two sentences
        what you changed. Don't paste the whole sheet back.
        """

    /// Android's `SheetsAsk.TOOL`, word for word.
    static let tool = AgentToolDefinition(
        name: toolName,
        description: "Read or edit the spreadsheet open in this editor. action is outline, read or edit.",
        parameters: [
            "action": AgentToolParam(type: .string, description: "outline, read or edit", enumValues: ["outline", "read", "edit"]),
            "sheet": AgentToolParam(type: .string, description: "read: the sheet's name (default: the sheet shown)"),
            "range": AgentToolParam(type: .string, description: "read: an A1 range such as A1:H50 (default: the used range)"),
            "formulas": AgentToolParam(type: .boolean, description: "read: include formulas"),
            "commands": AgentToolParam(type: .string, description: "edit: a JSON array of {\"id\",\"params\"} GridCraft commands"),
        ],
        required: ["action"], propertyOrdering: ["action", "sheet", "range", "formulas", "commands"])

    /// The tool call's `senko-sheets` arguments for `file`; nil for an action Ask Senko doesn't offer.
    static func arguments(_ args: [String: Any], file: String) -> [String]? {
        guard let action = args["action"] as? String, ["outline", "read", "edit"].contains(action) else { return nil }
        var list = [action, file]
        if action == "read" {
            if let sheet = args["sheet"] as? String, !sheet.isEmpty { list += ["--sheet", sheet] }
            if let range = args["range"] as? String, !range.isEmpty { list += ["--range", range] }
            if args["formulas"] as? Bool == true { list.append("--formulas") }
        }
        if action == "edit" {
            if let commands = args["commands"] as? String {
                list += ["--commands", commands]
            } else if let commands = args["commands"], JSONSerialization.isValidJSONObject(commands),
                      let data = try? JSONSerialization.data(withJSONObject: commands) {
                list += ["--commands", String(decoding: data, as: UTF8.self)]
            }
        }
        return list
    }

    // The old Ask's first message's parts, word for word src/shared/sheets/agent-prompts.json `askFirstMessage`
    // (Android: SheetsAsk.FILE …; the panel's context note replaces them on iOS).
    static let fileLine = "Spreadsheet: {file}\n"
    static let sheetLine = "Sheet: {sheet}\n"
    static let selectionLine = "Selection: {selection}\n"
    static let activeCellLine = "Active cell: {cell} (nothing else selected)\n"
    static let selectionRead = "\nThe selection:\n{read}\n"
    static let usedRangeRead = "\nThe sheet's used range ({used}):\n{read}\n"
    static let emptyRead = "\nThe sheet is empty.\n"
    static let readFailed = "\nSenko couldn't read these cells.\n"
    static let requestLine = "\nRequest: {request}"
}
