import Foundation

/// One WordCraft command of a tool.
struct DocsToolStep {
    let id: String
    var params: [String: Any] = [:]
}

/// A small form a tool opens before it runs (a title, a list's entries, a date).
struct DocsToolForm: Identifiable {
    enum Kind: Equatable {
        case text
        /// Several lines.
        case lines
        /// One of these (value, title).
        case choice([DocsToolChoice])
        /// A day, as `YYYY-MM-DD`.
        case date
    }

    struct Field: Identifiable {
        let key: String
        let label: String
        var kind = Kind.text
        var value = ""
        /// A line under the field saying what to type.
        var hint: String?
        var id: String { key }
    }

    let id: String
    let title: String
    var fields: [Field]
    /// The commands for the values typed, by field key; nil when they can't be used (the form says `problem`).
    let steps: ([String: String]) -> [DocsToolStep]?
    var problem: String?
}

struct DocsToolChoice: Equatable {
    let value: String
    let title: String
}

/// A tool of the editor's Review, Layout, View and contextual tabs, and the extra ones of Home and Insert: a button,
/// a switch, a menu or a form over WordCraft commands. The ribbon and the format sheet draw the same list.
struct DocsEditorTool: Identifiable {
    enum Action {
        case run([DocsToolStep])
        case menu([DocsEditorTool])
        case form(DocsToolForm)
    }

    /// Its accessibility identifier is `office.tool.<id>`.
    let id: String
    let title: String
    let symbol: String
    /// On or off, for a switch or a menu's current entry; nil for a plain action.
    var on: Bool?
    /// It changes the document (refused while Ask Senko holds it); false for the view's own settings and moves.
    var edits = true
    var destructive = false
    var action: Action
}

/// The tools' sections.
enum DocsToolGroup: String, CaseIterable {
    case home, insert, table, review, layout, view, context
}

@MainActor
enum DocsTools {
    /// What the tools are built from: the editor's context and whether text is selected.
    struct Input: Equatable {
        var context = DocsEditorContext()
        var hasSelection = false
        var inTable = false
    }

    static func tools(_ group: DocsToolGroup, _ input: Input) -> [DocsEditorTool] {
        switch group {
        case .home: home
        case .insert: insert
        case .table: input.inTable ? table : []
        case .review: review(input.context)
        case .layout: layout(input)
        case .view: view(input.context)
        case .context: context(input.context)
        }
    }

    /// The contextual tab's title; nil when nothing contextual is at the caret.
    static func contextTitle(_ context: DocsEditorContext) -> String? {
        if context.chart != nil { return AppLocalized("Chart") }
        if context.diagram != nil { return AppLocalized("Diagram") }
        if context.control != nil { return AppLocalized("Form Field") }
        switch context.story {
        case .header, .footer: return AppLocalized("Header & Footer")
        case .textBox: return AppLocalized("WordArt")
        case .body: return nil
        }
    }

    /// A tool by id, wherever it is (a menu's entries included).
    static func tool(_ id: String, _ input: Input) -> DocsEditorTool? {
        func find(_ tools: [DocsEditorTool]) -> DocsEditorTool? {
            for tool in tools {
                if tool.id == id { return tool }
                if case .menu(let entries) = tool.action, let found = find(entries) { return found }
            }
            return nil
        }
        return DocsToolGroup.allCases.lazy.compactMap { find(tools($0, input)) }.first
    }

    // MARK: Builders

    private static func run(_ id: String, _ title: String, _ symbol: String, _ command: String, _ params: [String: Any] = [:],
                            on: Bool? = nil, edits: Bool = true, destructive: Bool = false) -> DocsEditorTool {
        DocsEditorTool(id: id, title: title, symbol: symbol, on: on, edits: edits, destructive: destructive,
                 action: .run([DocsToolStep(id: command, params: params)]))
    }

    private static func menu(_ id: String, _ title: String, _ symbol: String, edits: Bool = true, _ entries: [DocsEditorTool]) -> DocsEditorTool {
        DocsEditorTool(id: id, title: title, symbol: symbol, edits: edits, action: .menu(entries))
    }

    /// A menu whose entries run `command` with `key` set to each value.
    private static func pick(_ id: String, _ title: String, _ symbol: String, _ command: String, _ key: String,
                             _ values: [(value: Any, title: String)], current: String? = nil, edits: Bool = true) -> DocsEditorTool {
        menu(id, title, symbol, edits: edits, values.map { entry in
            run("\(id).\(entry.value)", entry.title, symbol, command, [key: entry.value],
                on: current.map { $0 == "\(entry.value)" }, edits: edits)
        })
    }

    private static func form(_ id: String, _ title: String, _ symbol: String, fields: [DocsToolForm.Field], problem: String? = nil,
                             steps: @escaping ([String: String]) -> [DocsToolStep]?) -> DocsEditorTool {
        DocsEditorTool(id: id, title: title, symbol: symbol,
                 action: .form(DocsToolForm(id: id, title: title, fields: fields, steps: steps, problem: problem)))
    }

    static var colors: [(value: Any, title: String)] {
        OfficeFormatControls.colors.compactMap { color in color.hex.map { ($0 as Any, color.name) } }
    }

    static var effectStyles: [DocsToolChoice] {
        [
            .init(value: "solid", title: AppLocalized("Solid")), .init(value: "outlined", title: AppLocalized("Outlined")),
            .init(value: "hollow", title: AppLocalized("Hollow")), .init(value: "gradient", title: AppLocalized("Gradient")),
            .init(value: "shadowed", title: AppLocalized("Shadowed")), .init(value: "glowing", title: AppLocalized("Glowing")),
            .init(value: "reflected", title: AppLocalized("Reflected")), .init(value: "sunset", title: AppLocalized("Sunset")),
        ]
    }

    static var chartTypes: [(value: Any, title: String)] {
        [
            ("column", AppLocalized("Column")), ("columnStacked", AppLocalized("Stacked Column")), ("bar", AppLocalized("Bar")),
            ("barStacked", AppLocalized("Stacked Bar")), ("line", AppLocalized("Line")), ("area", AppLocalized("Area")),
            ("pie", AppLocalized("Pie")), ("doughnut", AppLocalized("Doughnut")), ("scatter", AppLocalized("Scatter")),
        ]
    }

    static var diagramLayouts: [(value: Any, title: String)] {
        [
            ("basicList", AppLocalized("List")), ("process", AppLocalized("Process")), ("cycle", AppLocalized("Cycle")),
            ("hierarchy", AppLocalized("Hierarchy")), ("pyramid", AppLocalized("Pyramid")), ("radial", AppLocalized("Radial")),
            ("matrix", AppLocalized("Matrix")), ("venn", AppLocalized("Venn")),
        ]
    }

    // MARK: Home and Insert

    private static var home: [DocsEditorTool] {
        [
            menu("effects", AppLocalized("Text Effects"), "textformat.alt",
                 [run("effects.none", AppLocalized("None"), "circle.slash", "format.textEffects", ["clear": true])]
                     + effectStyles.map { run("effects.\($0.value)", $0.title, "textformat.alt", "format.textEffects", ["style": $0.value]) }),
            pick("underlineColor", AppLocalized("Underline Color"), "underline", "format.underlineColor", "color",
                 [("auto", AppLocalized("Automatic"))] + colors),
            pick("emphasis", AppLocalized("Emphasis Mark"), "smallcircle.filled.circle", "format.emphasisMark", "mark", [
                ("none", AppLocalized("None")), ("dot", AppLocalized("Dot")), ("comma", AppLocalized("Comma")),
                ("circle", AppLocalized("Circle")), ("underDot", AppLocalized("Dot Below")),
            ]),
        ]
    }

    private static var insert: [DocsEditorTool] {
        [
            run("header", AppLocalized("Edit Header"), "rectangle.topthird.inset.filled", "insert.createHeader"),
            run("footer", AppLocalized("Edit Footer"), "rectangle.bottomthird.inset.filled", "insert.createFooter"),
            pick("pageNumber", AppLocalized("Page Number"), "number", "insert.pageNumber", "position", [
                ("top", AppLocalized("Top of Page")), ("bottom", AppLocalized("Bottom of Page")), ("current", AppLocalized("At the Caret")),
            ]),
            pick("chart", AppLocalized("Chart"), "chart.bar", "insert.chart", "type", chartTypes),
            pick("diagram", AppLocalized("Diagram"), "rectangle.3.group", "insert.smartArt", "layout", diagramLayouts),
            form("wordArt", AppLocalized("WordArt"), "textformat.size", fields: [
                .init(key: "text", label: AppLocalized("Text"), value: AppLocalized("Your Text Here")),
                .init(key: "style", label: AppLocalized("Style"), kind: .choice(effectStyles), value: "gradient"),
            ], problem: AppLocalized("Type the text first.")) { values in
                let text = values["text"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? nil : [DocsToolStep(id: "insert.wordArt", params: ["text": text, "style": values["style"] ?? "gradient"])]
            },
            menu("field", AppLocalized("Form Field"), "rectangle.and.pencil.and.ellipsis", [
                field("plainText", AppLocalized("Text Field"), "character.cursor.ibeam", "developer.plainText", list: false),
                field("checkBox", AppLocalized("Check Box"), "checkmark.square", "developer.checkBox", list: false),
                field("dropDown", AppLocalized("Drop-Down List"), "list.bullet.rectangle", "developer.dropDown", list: true),
                field("comboBox", AppLocalized("Combo Box"), "rectangle.and.text.magnifyingglass", "developer.comboBox", list: true),
                field("datePicker", AppLocalized("Date"), "calendar", "developer.datePicker", list: false),
            ]),
        ]
    }

    /// Insert › Form Field: asks for the field's name, and a list's entries.
    private static func field(_ id: String, _ title: String, _ symbol: String, _ command: String, list: Bool) -> DocsEditorTool {
        var fields = [DocsToolForm.Field(key: "title", label: AppLocalized("Name"))]
        if list {
            fields.append(.init(key: "items", label: AppLocalized("Choices"), kind: .lines, hint: AppLocalized("One choice per line.")))
        }
        return form("field.\(id)", title, symbol, fields: fields, problem: list ? AppLocalized("Add at least one choice.") : nil) { values in
            var params: [String: Any] = ["title": values["title"]?.trimmingCharacters(in: .whitespaces) ?? ""]
            if list {
                let items = DocsToolText.lines(values["items"] ?? "")
                if items.isEmpty { return nil }
                params["items"] = items
            }
            return [DocsToolStep(id: command, params: params)]
        }
    }

    private static var table: [DocsEditorTool] {
        [
            run("table.selectColumn", AppLocalized("Select Column"), "rectangle.split.3x1", "table.selectColumn", edits: false),
            form("table.altText", AppLocalized("Alt Text"), "text.below.photo", fields: [
                .init(key: "title", label: AppLocalized("Title")),
                .init(key: "text", label: AppLocalized("Description"), kind: .lines),
            ]) { [DocsToolStep(id: "table.altText", params: ["title": $0["title"] ?? "", "text": $0["text"] ?? ""])] },
        ]
    }

    // MARK: Review, Layout and View

    private static func review(_ context: DocsEditorContext) -> [DocsEditorTool] {
        [
            run("track", AppLocalized("Track Changes"), "pencil.and.outline", "review.trackChanges", ["value": !context.trackChanges],
                on: context.trackChanges),
            run("previousChange", AppLocalized("Previous Change"), "chevron.up", "review.previousChange", edits: false),
            run("nextChange", AppLocalized("Next Change"), "chevron.down", "review.nextChange", edits: false),
            run("acceptNext", AppLocalized("Accept & Next"), "checkmark", "review.acceptAndNext"),
            run("rejectNext", AppLocalized("Reject & Next"), "xmark", "review.rejectAndNext"),
            run("acceptAll", AppLocalized("Accept All"), "checkmark.circle", "review.acceptAll"),
            run("rejectAll", AppLocalized("Reject All"), "xmark.circle", "review.rejectAll", destructive: true),
        ]
    }

    private static func layout(_ input: Input) -> [DocsEditorTool] {
        let scope: [String: Any] = ["scope": input.hasSelection ? "selection" : "all"]
        func clean(_ id: String, _ title: String) -> DocsEditorTool { run("clean.\(id)", title, "eraser.line.dashed", "para.\(id)", scope) }
        return [
            run("fitOnePage", AppLocalized("Fit to One Page"), "arrow.down.right.and.arrow.up.left", "layout.fitOnePage"),
            pick("textDirection", AppLocalized("Text Direction"), "arrow.up.and.down.text.horizontal", "layout.textDirection", "value", [
                ("horizontal", AppLocalized("Horizontal")), ("down", AppLocalized("Rotate Down")), ("up", AppLocalized("Rotate Up")),
            ]),
            run("fontsLarger", AppLocalized("Larger Text"), "textformat.size.larger", "design.scaleFontSizes", ["percent": 10]),
            run("fontsSmaller", AppLocalized("Smaller Text"), "textformat.size.smaller", "design.scaleFontSizes", ["percent": -10]),
            pick("headingNumbers", AppLocalized("Heading Numbers"), "list.number", "list.multilevelPreset", "preset", [
                ("headings", "1 / 1.1 / 1.1.1"), ("article", AppLocalized("Article I / Section 1.01")),
                ("outlineHeadings", "I. / A. / 1."), ("chapter", AppLocalized("Chapter 1")),
            ]),
            menu("clean", AppLocalized("Clean Up"), "eraser.line.dashed", [
                clean("removeBlank", AppLocalized("Delete Blank Paragraphs")),
                clean("removeExtraSpaces", AppLocalized("Remove Extra Spaces")),
                clean("trimLeadingSpaces", AppLocalized("Remove Leading Spaces")),
                clean("removeLineBreaks", AppLocalized("Remove Line Breaks")),
                clean("convertBreaks", AppLocalized("Line Breaks to Paragraphs")),
                clean("separateParagraphs", AppLocalized("Separate Paragraphs")),
                clean("blankBetween", AppLocalized("Blank Line Between Paragraphs")),
                clean("spacesToIndent", AppLocalized("Spaces to Indents")),
                clean("indentToSpaces", AppLocalized("Indents to Spaces")),
            ]),
        ]
    }

    private static func view(_ context: DocsEditorContext) -> [DocsEditorTool] {
        var tools = [
            run("reading", AppLocalized("Reading View"), "book", context.readMode ? "view.printLayout" : "view.readMode",
                on: context.readMode, edits: false),
            run("outline", AppLocalized("Outline"), "list.bullet.indent", context.outline != nil ? "outline.close" : "view.outline",
                on: context.outline != nil, edits: false),
        ]
        if context.readMode {
            tools += [
                pick("readSize", AppLocalized("Text Size"), "textformat.size", "view.readTextSize", "value",
                     [75, 90, 100, 115, 130, 150].map { ($0 as Any, "\($0)%") }, current: "\(context.readTextSize)", edits: false),
                menu("readSpacing", AppLocalized("Line Spacing"), "arrow.up.and.down.text.horizontal", edits: false,
                     [run("readSpacing.document", AppLocalized("As in the Document"), "doc.text", "view.readLineSpacing", ["value": "document"],
                          on: context.readLineSpacing == nil, edits: false)]
                         + ([1.0, 1.25, 1.5, 2.0] as [Double]).map {
                             run("readSpacing.\($0)", "\($0)", "arrow.up.and.down.text.horizontal", "view.readLineSpacing", ["value": $0],
                                 on: context.readLineSpacing == $0, edits: false)
                         }),
                pick("readColor", AppLocalized("Page Color"), "circle.lefthalf.filled", "view.readPageColor", "value", [
                    ("none", AppLocalized("None")), ("sepia", AppLocalized("Sepia")), ("inverse", AppLocalized("Dark")),
                ], current: context.readPageColor, edits: false),
            ]
        }
        if let outline = context.outline {
            tools += [
                run("promote", AppLocalized("Promote"), "arrow.backward.to.line", "outline.promote"),
                run("demote", AppLocalized("Demote"), "arrow.forward.to.line", "outline.demote"),
                menu("outlineLevel", AppLocalized("Level"), "list.number",
                     (1...6).map { run("outlineLevel.\($0)", AppLocalized("Level \($0)"), "list.number", "outline.level", ["level": $0]) }
                         + [run("outlineLevel.body", AppLocalized("Body Text"), "text.alignleft", "outline.level", ["level": "body"])]),
                run("moveUp", AppLocalized("Move Up"), "arrow.up", "outline.moveUp"),
                run("moveDown", AppLocalized("Move Down"), "arrow.down", "outline.moveDown"),
                run("expand", AppLocalized("Expand Heading"), "plus.square", "outline.expand", edits: false),
                run("collapse", AppLocalized("Collapse Heading"), "minus.square", "outline.collapse", edits: false),
                menu("showLevel", AppLocalized("Show Level"), "line.3.horizontal.decrease", edits: false,
                     [run("showLevel.all", AppLocalized("All Levels"), "line.3.horizontal", "outline.showAll", on: outline.showLevel == nil, edits: false)]
                         + (1...6).map { (level: Int) in
                             run("showLevel.\(level)", AppLocalized("Level \(level)"), "line.3.horizontal.decrease", "outline.showLevel",
                                 ["level": level], on: outline.showLevel == level, edits: false)
                         }),
                run("firstLine", AppLocalized("First Line Only"), "text.line.first.and.arrowtriangle.forward", "outline.firstLineOnly",
                    ["value": !outline.firstLineOnly], on: outline.firstLineOnly, edits: false),
            ]
        }
        return tools
    }

    // MARK: The contextual tab

    private static func context(_ context: DocsEditorContext) -> [DocsEditorTool] {
        if let chart = context.chart { return chartTools(chart, alt: context.objectAlt) }
        if let diagram = context.diagram { return diagramTools(diagram, alt: context.objectAlt) }
        if let control = context.control { return controlTools(control) }
        switch context.story {
        case .header, .footer:
            return [
                run("hf.pageNumber", AppLocalized("Page Number"), "number", "insert.pageNumber", ["position": "current"]),
                DocsEditorTool(id: "hf.close", title: AppLocalized("Close Header & Footer"), symbol: "xmark.rectangle",
                         action: .run([DocsToolStep(id: "insert.closeHeader"), DocsToolStep(id: "insert.removeEmptyHeaders")])),
            ]
        case .textBox:
            return [
                pick("art.style", AppLocalized("Style"), "textformat.alt", "wordArt.style", "style", effectStyles.map { ($0.value, $0.title) }),
                pick("art.fill", AppLocalized("Text Fill"), "paintbrush", "wordArt.textFill", "fill", colors),
                menu("art.outline", AppLocalized("Letter Outline"), "pencil.tip",
                     [run("art.outline.none", AppLocalized("None"), "circle.slash", "wordArt.textOutline", ["outline": "none"])]
                         + colors.map { run("art.outline.\($0.value)", $0.title, "pencil.tip", "wordArt.textOutline", ["color": $0.value, "width": 1]) }),
                pick("art.transform", AppLocalized("Transform"), "skew", "wordArt.transform", "preset", [
                    ("none", AppLocalized("None")), ("textArchUp", AppLocalized("Arch Up")), ("textArchDown", AppLocalized("Arch Down")),
                    ("textCircle", AppLocalized("Circle")), ("textWave1", AppLocalized("Wave")), ("textSlantUp", AppLocalized("Slant Up")),
                    ("textSlantDown", AppLocalized("Slant Down")), ("textInflate", AppLocalized("Inflate")),
                    ("textDeflate", AppLocalized("Deflate")), ("textChevron", AppLocalized("Chevron")), ("textTriangle", AppLocalized("Triangle")),
                ]),
            ]
        case .body:
            return []
        }
    }

    private static func altText(_ id: String, _ alt: String) -> DocsEditorTool {
        form(id, AppLocalized("Alt Text"), "text.below.photo",
             fields: [.init(key: "text", label: AppLocalized("Description"), kind: .lines, value: alt)]) {
            [DocsToolStep(id: "object.altText", params: ["text": $0["text"] ?? ""])]
        }
    }

    private static func chartTools(_ chart: DocsEditorContext.Chart, alt: String) -> [DocsEditorTool] {
        [
            pick("chart.type", AppLocalized("Chart Type"), "chart.bar", "chart.type", "type", chartTypes, current: chart.type),
            form("chart.title", AppLocalized("Chart Title"), "textformat", fields: [.init(key: "text", label: AppLocalized("Title"), value: chart.title)]) {
                [DocsToolStep(id: "chart.title", params: ["text": $0["text"] ?? ""])]
            },
            pick("chart.legend", AppLocalized("Legend"), "list.bullet.rectangle", "chart.legend", "pos", [
                ("none", AppLocalized("None")), ("right", AppLocalized("Right")), ("left", AppLocalized("Left")),
                ("top", AppLocalized("Top")), ("bottom", AppLocalized("Bottom")),
            ], current: chart.legend ?? "none"),
            run("chart.labels", AppLocalized("Data Labels"), "tag", "chart.dataLabels", ["on": !chart.dataLabels], on: chart.dataLabels),
            form("chart.data", AppLocalized("Edit Data"), "tablecells", fields: [
                .init(key: "data", label: AppLocalized("Data"), kind: .lines, value: DocsToolText.chartData(chart),
                      hint: AppLocalized("First line: the categories, separated by commas. Then one line per series: its name, then its numbers.")),
            ], problem: AppLocalized("Each series needs a name and at least one number.")) { values in
                DocsToolText.chartData(parsing: values["data"] ?? "").map { [DocsToolStep(id: "chart.editData", params: ["data": $0])] }
            },
            altText("chart.alt", alt),
        ]
    }

    private static func diagramTools(_ diagram: DocsEditorContext.Diagram, alt: String) -> [DocsEditorTool] {
        [
            pick("diagram.layout", AppLocalized("Layout"), "rectangle.3.group", "smartArt.layout", "layout", diagramLayouts, current: diagram.layout),
            pick("diagram.colors", AppLocalized("Colors"), "paintpalette", "smartArt.colors", "variant",
                 (1...6).map { ("accent\($0)" as Any, AppLocalized("Accent \($0)")) } + [("colorful", AppLocalized("Colorful"))],
                 current: diagram.colors),
            form("diagram.items", AppLocalized("Edit Items"), "list.bullet.indent", fields: [
                .init(key: "items", label: AppLocalized("Items"), kind: .lines, value: DocsToolText.diagramItems(diagram.items),
                      hint: AppLocalized("One item per line. Start a line with - to put it under the item above.")),
            ], problem: AppLocalized("Add at least one item.")) { values in
                DocsToolText.diagramItems(parsing: values["items"] ?? "").map { [DocsToolStep(id: "smartArt.items", params: ["items": $0])] }
            },
            form("diagram.add", AppLocalized("Add Shape"), "plus.rectangle", fields: [.init(key: "text", label: AppLocalized("Text"))]) {
                [DocsToolStep(id: "smartArt.addShape", params: ["text": $0["text"] ?? ""])]
            },
            run("diagram.reset", AppLocalized("Reset"), "arrow.counterclockwise", "smartArt.reset"),
            altText("diagram.alt", alt),
        ]
    }

    static func controlTools(_ control: DocsEditorContext.Control) -> [DocsEditorTool] {
        let at: [String: Any] = control.at.map { ["at": $0.json] } ?? [:]
        var tools: [DocsEditorTool] = []
        switch control.type {
        case "checkBox":
            tools.append(run("field.checked", AppLocalized("Checked"), "checkmark.square", "developer.toggleCheckBox",
                             at.merging(["value": !control.checked]) { $1 }, on: control.checked))
        case "dropDown", "comboBox":
            tools.append(menu("field.choose", AppLocalized("Choose"), "list.bullet.rectangle", control.items.enumerated().map { index, item in
                run("field.choose.\(index)", item, "list.bullet.rectangle", "developer.chooseItem", at.merging(["index": index]) { $1 },
                    on: control.text == item)
            }))
        case "date":
            tools.append(dateForm(control))
        default:
            break
        }
        var fields = [DocsToolForm.Field(key: "title", label: AppLocalized("Name"), value: control.title)]
        if control.isList {
            fields.append(.init(key: "items", label: AppLocalized("Choices"), kind: .lines, value: control.items.joined(separator: "\n"),
                                hint: AppLocalized("One choice per line.")))
        }
        tools.append(form("field.properties", AppLocalized("Properties"), "slider.horizontal.3", fields: fields,
                          problem: control.isList ? AppLocalized("Add at least one choice.") : nil) { values in
            // The control is found by its position: `developer.properties` takes the caret's.
            var params: [String: Any] = ["title": values["title"]?.trimmingCharacters(in: .whitespaces) ?? ""]
            if control.isList {
                let items = DocsToolText.lines(values["items"] ?? "")
                if items.isEmpty { return nil }
                params["items"] = items
            }
            var steps: [DocsToolStep] = []
            if let pos = control.at { steps.append(DocsToolStep(id: "caret.set", params: ["pos": pos.json])) }
            return steps + [DocsToolStep(id: "developer.properties", params: params)]
        })
        tools.append(run("field.remove", AppLocalized("Remove Field"), "trash", "developer.removeControl", at, destructive: true))
        return tools
    }

    /// A date control's Set Date form (the contextual tool, and a tap on the control).
    static func dateForm(_ control: DocsEditorContext.Control) -> DocsEditorTool {
        let at: [String: Any] = control.at.map { ["at": $0.json] } ?? [:]
        return form("field.date", AppLocalized("Set Date"), "calendar",
                    fields: [.init(key: "date", label: control.title.isEmpty ? AppLocalized("Date") : control.title, kind: .date, value: control.date)]) {
            [DocsToolStep(id: "developer.setDate", params: at.merging(["date": $0["date"] ?? ""]) { $1 })]
        }
    }
}
