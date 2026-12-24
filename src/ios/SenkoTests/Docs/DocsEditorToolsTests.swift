import UIKit
import XCTest
@testable import Senko

@MainActor
private final class IdleScheduler: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// The editor's tools on WordCraft (Review, Layout, View, the contextual tab, the extra inserts and the find
/// options), at the model: each runs its commands and the editor's context follows. Android: DocsEditorToolsTest.kt.
@MainActor
final class DocsEditorToolsTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!

    override func setUp() async throws {
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func open() async throws -> (OfficeEditorModel, DocsCanvasSession) {
        let url = try store.create(title: "Doc", template: Data(contentsOf: OfficeFixtures.template("blank")))
        let model = OfficeEditorModel(url: url, store: store, scheduler: IdleScheduler())
        try DocsEditorSetup.attach(model)
        let canvas = try XCTUnwrap(model.wordcraft)
        await canvas.idle()
        XCTAssertNil(canvas.failure)
        return (model, canvas)
    }

    /// Runs the tool `id` (a menu's entry too), as its button does.
    private func run(_ id: String, _ model: OfficeEditorModel, file: StaticString = #filePath, line: UInt = #line) async throws {
        let tool = try XCTUnwrap(DocsTools.tool(id, model.toolInput), "no tool \(id)", file: file, line: line)
        model.run(tool)
        await model.wordcraft?.idle()
    }

    /// Opens the form of the tool `id` and submits it with `values` over its own.
    private func submit(_ id: String, _ values: [String: String], _ model: OfficeEditorModel, file: StaticString = #filePath,
                        line: UInt = #line) async throws -> Bool {
        let tool = try XCTUnwrap(DocsTools.tool(id, model.toolInput), "no tool \(id)", file: file, line: line)
        model.run(tool)
        let form = try XCTUnwrap(model.formRequest, "\(id) opens no form", file: file, line: line)
        model.formRequest = nil
        var all = Dictionary(uniqueKeysWithValues: form.fields.map { ($0.key, $0.value) })
        all.merge(values) { $1 }
        let taken = model.submit(form, values: all)
        await model.wordcraft?.idle()
        return taken
    }

    // MARK: The lists themselves

    func testEveryToolHasAnIconATitleAndItsOwnId() throws {
        var context = DocsEditorContext()
        context.readMode = true
        context.outline = .init()
        var seen: Set<String> = []
        func check(_ tools: [DocsEditorTool]) {
            for tool in tools {
                XCTAssertTrue(seen.insert(tool.id).inserted, "\(tool.id) twice")
                XCTAssertFalse(tool.title.isEmpty, tool.id)
                XCTAssertNotNil(UIImage(systemName: tool.symbol), "\(tool.id): no symbol \(tool.symbol)")
                if case .menu(let entries) = tool.action {
                    XCTAssertFalse(entries.isEmpty, tool.id)
                    check(entries)
                }
            }
        }
        for group in DocsToolGroup.allCases where group != .context {
            check(DocsTools.tools(group, .init(context: context, inTable: true)))
        }
        // Each contextual set on its own.
        var subjects: [DocsEditorContext] = []
        var chart = DocsEditorContext()
        chart.chart = .init()
        subjects.append(chart)
        var diagram = DocsEditorContext()
        diagram.diagram = .init()
        subjects.append(diagram)
        for type in ["checkBox", "dropDown", "date", "text"] {
            var control = DocsEditorContext()
            control.control = .init(type: type, items: ["A"])
            subjects.append(control)
        }
        for story in [DocsEditorContext.Story.header, .textBox] {
            var part = DocsEditorContext()
            part.story = story
            subjects.append(part)
        }
        for subject in subjects {
            XCTAssertNotNil(DocsTools.contextTitle(subject))
            seen = []
            let tools = DocsTools.tools(.context, .init(context: subject))
            XCTAssertFalse(tools.isEmpty)
            check(tools)
        }
        XCTAssertNil(DocsTools.contextTitle(DocsEditorContext()))
        XCTAssertTrue(DocsTools.tools(.table, .init()).isEmpty, "the table tools only in a table")
    }

    func testChartDataAndDiagramItemsGoThroughTheirText() throws {
        let chart = DocsEditorContext.Chart(categories: ["Q1", "Q2"], series: [.init(name: "North", values: [1, 2.5]), .init(name: "South", values: [nil, 4])])
        let text = DocsToolText.chartData(chart)
        XCTAssertEqual(text, "Q1, Q2\nNorth, 1, 2.5\nSouth, , 4")
        let data = try XCTUnwrap(DocsToolText.chartData(parsing: text))
        XCTAssertEqual(data["categories"] as? [String], ["Q1", "Q2"])
        let series = try XCTUnwrap(data["series"] as? [[String: Any]])
        XCTAssertEqual(series.map { $0["name"] as? String }, ["North", "South"])
        XCTAssertEqual((series[0]["values"] as? [Any])?.compactMap { $0 as? Double }, [1, 2.5])
        XCTAssertTrue((series[1]["values"] as? [Any])?.first is NSNull)
        XCTAssertNil(DocsToolText.chartData(parsing: "Q1, Q2"), "no series")
        XCTAssertNil(DocsToolText.chartData(parsing: "Q1\nNorth, x"), "no number")

        let items = try XCTUnwrap(DocsToolText.diagramItems(parsing: "- Plan\n-- Scope\n  Budget\nBuild\n\n"))
        XCTAssertEqual(items.map { $0["text"] as? String }, ["Plan", "Scope", "Budget", "Build"])
        XCTAssertEqual(items.map { $0["level"] as? Int }, [0, 1, 1, 0], "the first item is a top one; a level is at most one deeper")
        XCTAssertEqual(DocsToolText.diagramItems([.init(text: "Plan", level: 0), .init(text: "Scope", level: 1)]), "Plan\n- Scope")
        XCTAssertNil(DocsToolText.diagramItems(parsing: " \n"))
    }

    // MARK: On WordCraft

    func testAChartIsInsertedSelectedAndChanged() async throws {
        let (model, canvas) = try await open()
        try await run("chart.pie", model)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(canvas.context.chart?.type, "pie", "the new chart is selected")
        XCTAssertEqual(model.contextTitle, "Chart")
        try await run("chart.type.bar", model)
        XCTAssertEqual(canvas.context.chart?.type, "bar")
        try await run("chart.legend.none", model)
        XCTAssertNil(canvas.context.chart?.legend)
        try await run("chart.labels", model)
        XCTAssertEqual(canvas.context.chart?.dataLabels, true)
        let titled = try await submit("chart.title", ["text": "By quarter"], model)
        XCTAssertTrue(titled)
        XCTAssertEqual(canvas.context.chart?.title, "By quarter")
        let refused = try await submit("chart.data", ["data": "Only categories"], model)
        XCTAssertFalse(refused, "the form stays up")
        let taken = try await submit("chart.data", ["data": "A, B\nUnits, 3, 4"], model)
        XCTAssertTrue(taken)
        XCTAssertEqual(canvas.context.chart?.categories, ["A", "B"])
        XCTAssertEqual(canvas.context.chart?.series.first?.values, [3, 4])
        let described = try await submit("chart.alt", ["text": "Units by region"], model)
        XCTAssertTrue(described)
        XCTAssertEqual(canvas.context.objectAlt, "Units by region")
        XCTAssertNil(model.errorMessage)
    }

    func testADiagramIsInsertedAndItsItemsEdited() async throws {
        let (model, canvas) = try await open()
        // With a chart selected: the diagram goes after it, not over it.
        try await run("chart.column", model)
        try await run("diagram.process", model)
        XCTAssertEqual(canvas.context.diagram?.layout, "process")
        let kept = try await canvas.queued { engine in String(decoding: try await engine.inspect().bytes, as: UTF8.self) }
        XCTAssertTrue(kept.contains("\"chart\""), "the chart is still in the document")
        XCTAssertEqual(model.contextTitle, "Diagram")
        try await run("diagram.layout.cycle", model)
        XCTAssertEqual(canvas.context.diagram?.layout, "cycle")
        try await run("diagram.colors.colorful", model)
        XCTAssertEqual(canvas.context.diagram?.colors, "colorful")
        let taken = try await submit("diagram.items", ["items": "Plan\n- Scope\nBuild"], model)
        XCTAssertTrue(taken)
        XCTAssertEqual(canvas.context.diagram?.items, [.init(text: "Plan", level: 0), .init(text: "Scope", level: 1), .init(text: "Build", level: 0)])
        let added = try await submit("diagram.add", ["text": "Ship"], model)
        XCTAssertTrue(added)
        XCTAssertEqual(canvas.context.diagram?.items.last?.text, "Ship")
        XCTAssertNil(model.errorMessage)
    }

    func testFormFieldsAreInsertedAndFilledIn() async throws {
        let (model, canvas) = try await open()
        let none = try await submit("field.dropDown", ["title": "Size", "items": " "], model)
        XCTAssertFalse(none, "a list needs a choice")
        let inserted = try await submit("field.dropDown", ["title": "Size", "items": "Small\nLarge"], model)
        XCTAssertTrue(inserted)
        let list = try XCTUnwrap(canvas.context.control)
        XCTAssertEqual(list.type, "dropDown")
        XCTAssertEqual(list.items, ["Small", "Large"])
        XCTAssertEqual(model.contextTitle, "Form Field")
        try await run("field.choose.1", model)
        let text = try await canvas.text()
        XCTAssertEqual(text, "Large")
        let renamed = try await submit("field.properties", ["title": "Shirt", "items": "S\nM\nL"], model)
        XCTAssertTrue(renamed)
        XCTAssertEqual(canvas.context.control?.title, "Shirt")
        XCTAssertEqual(canvas.context.control?.items, ["S", "M", "L"])
        try await run("field.remove", model)
        XCTAssertNil(canvas.context.control)

        let boxed = try await submit("field.checkBox", ["title": "Agree"], model)
        XCTAssertTrue(boxed)
        XCTAssertEqual(canvas.context.control?.checked, false)
        try await run("field.checked", model)
        XCTAssertEqual(canvas.context.control?.checked, true)
        XCTAssertNil(model.errorMessage)
    }

    func testADateFieldTakesItsDay() async throws {
        let (model, canvas) = try await open()
        let inserted = try await submit("field.datePicker", ["title": "When"], model)
        XCTAssertTrue(inserted)
        XCTAssertEqual(canvas.context.control?.type, "date")
        let set = try await submit("field.date", ["date": "2026-12-24"], model)
        XCTAssertTrue(set)
        XCTAssertEqual(canvas.context.control?.date, "2026-12-24")
        XCTAssertNil(model.errorMessage)
    }

    func testAHeaderIsEditedAndClosed() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Body")
        try await run("header", model)
        XCTAssertEqual(canvas.context.story, .header)
        XCTAssertEqual(model.contextTitle, "Header & Footer")
        canvas.insert("Running head")
        try await run("hf.pageNumber", model)
        try await run("hf.close", model)
        XCTAssertEqual(canvas.context.story, .body)
        XCTAssertNil(model.contextTitle)
        let body = try await canvas.text()
        XCTAssertEqual(body, "Body", "the header's text is not the body's")
        try await run("footer", model)
        XCTAssertEqual(canvas.context.story, .footer)
        XCTAssertNil(model.errorMessage)
    }

    func testWordArtGoesInAndTakesAStyle() async throws {
        let (model, canvas) = try await open()
        let empty = try await submit("wordArt", ["text": " "], model)
        XCTAssertFalse(empty)
        let inserted = try await submit("wordArt", ["text": "Launch", "style": "sunset"], model)
        XCTAssertTrue(inserted)
        XCTAssertEqual(canvas.context.story, .textBox)
        XCTAssertEqual(model.contextTitle, "WordArt")
        try await run("art.style.outlined", model)
        try await run("art.transform.textArchUp", model)
        try await run("art.fill.C00000", model)
        try await run("art.outline.none", model)
        XCTAssertNil(model.errorMessage)
    }

    func testReadingViewAndOutlineViewResizeThePage() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Title\nText")
        await canvas.idle()
        let print = try XCTUnwrap(canvas.pages.first)
        try await run("reading", model)
        XCTAssertTrue(canvas.context.readMode)
        XCTAssertLessThan(try XCTUnwrap(canvas.pages.first).width, print.width, "a narrow reading page")
        try await run("readSize.150", model)
        XCTAssertEqual(canvas.context.readTextSize, 150)
        try await run("readColor.sepia", model)
        XCTAssertEqual(canvas.context.readPageColor, "sepia")
        try await run("readSpacing.2.0", model)
        XCTAssertEqual(canvas.context.readLineSpacing, 2)
        try await run("reading", model)
        XCTAssertFalse(canvas.context.readMode)
        XCTAssertEqual(canvas.pages.first, print)

        XCTAssertNil(DocsTools.tool("promote", model.toolInput), "the outline tools only in outline view")
        try await run("outline", model)
        XCTAssertNotNil(canvas.context.outline)
        try await run("outlineLevel.1", model)
        try await run("demote", model)
        try await run("promote", model)
        try await run("showLevel.1", model)
        XCTAssertEqual(canvas.context.outline?.showLevel, 1)
        try await run("firstLine", model)
        XCTAssertEqual(canvas.context.outline?.firstLineOnly, true)
        try await run("outline", model)
        XCTAssertNil(canvas.context.outline)
        XCTAssertEqual(canvas.pages.first, print)
        XCTAssertNil(model.errorMessage)
    }

    func testTrackedChangesAreAcceptedAndRejected() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Base.")
        try await run("track", model)
        XCTAssertTrue(canvas.context.trackChanges)
        XCTAssertEqual(DocsTools.tool("track", model.toolInput)?.on, true)
        canvas.insert(" Added.")
        try await run("rejectAll", model)
        var text = try await canvas.text()
        XCTAssertEqual(text, "Base.")
        canvas.insert(" Kept.")
        try await run("previousChange", model)
        try await run("acceptNext", model)
        try await run("track", model)
        XCTAssertFalse(canvas.context.trackChanges)
        text = try await canvas.text()
        XCTAssertEqual(text, "Base. Kept.")
    }

    func testLayoutToolsRunAndARefusalIsShown() async throws {
        let (model, canvas) = try await open()
        canvas.insert("One\n\n  Two")
        try await run("clean.removeBlank", model)
        try await run("clean.trimLeadingSpaces", model)
        let text = try await canvas.text()
        XCTAssertEqual(text, "One\nTwo")
        try await run("fontsLarger", model)
        XCTAssertEqual(canvas.halfPoints.map { $0 > 22 }, true, "every size grew")
        try await run("headingNumbers.headings", model)
        try await run("textDirection.down", model)
        try await run("textDirection.horizontal", model)
        XCTAssertNil(model.errorMessage)
        try await run("fitOnePage", model)
        XCTAssertNotNil(model.errorMessage, "WordCraft says it already fits")
        XCTAssertNil(canvas.failure, "a refused tool is not a broken document")
    }

    func testTextEffectsAndTableTools() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Sale")
        model.perform(.selectAll)
        try await run("effects.outlined", model)
        try await run("underlineColor.C00000", model)
        try await run("emphasis.dot", model)
        try await run("effects.none", model)
        model.insertTable(rows: 2, columns: 2)
        await canvas.idle()
        XCTAssertTrue(model.toolInput.inTable)
        try await run("table.selectColumn", model)
        XCTAssertFalse(canvas.isCollapsed)
        let described = try await submit("table.altText", ["title": "Totals", "text": "By month"], model)
        XCTAssertTrue(described)
        XCTAssertNil(model.errorMessage)
    }

    func testFindTakesItsOptions() async throws {
        let (model, canvas) = try await open()
        canvas.insert("Body body somebody")
        await canvas.idle()
        func count() async -> String {
            model.findNext()
            await canvas.idle()
            return model.findStatus
        }
        model.findQuery = "body"
        var status = await count()
        XCTAssertEqual(status, "1 of 3")
        model.findOptions.matchCase = true
        status = await count()
        XCTAssertEqual(status, "1 of 2")
        model.findOptions.wholeWord = true
        status = await count()
        XCTAssertEqual(status, "1 of 1")
        model.findOptions = DocsFindOptions(wildcards: true)
        model.findQuery = "b?dy"
        status = await count()
        XCTAssertEqual(status, "1 of 2", "a wildcard search matches case")
        model.findOptions = DocsFindOptions(matchCase: true)
        model.findQuery = "Body"
        model.replaceAll(with: "Text")
        await canvas.idle()
        let text = try await canvas.text()
        XCTAssertEqual(text, "Text body somebody")
    }

    func testAToolThatEditsWaitsWhileAskSenkoHoldsTheDocument() async throws {
        let (model, canvas) = try await open()
        XCTAssertTrue(model.holdForAsk(self))
        let chart = try XCTUnwrap(DocsTools.tool("chart.pie", model.toolInput))
        XCTAssertFalse(model.canRun(chart))
        model.run(chart)
        await canvas.idle()
        XCTAssertNil(canvas.context.chart)
        let reading = try XCTUnwrap(DocsTools.tool("reading", model.toolInput))
        XCTAssertTrue(model.canRun(reading), "the view's own tools still run")
        model.releaseAsk(self)
    }
}
