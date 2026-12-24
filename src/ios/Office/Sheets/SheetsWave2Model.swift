import Foundation
import UIKit

// R5 wave 2 on the Sheets model: charts (drawing, selecting, Insert › Chart and the chart menu),
// PivotTables (Insert › PivotTable and the field panel), `.xls` (the note and the save as `.xlsx`)
// and Export as PDF's and Print's options. Every change goes through U-3 (`requestChange`) and the
// edit lane as one undo step. Android: SheetsModel.kt and SheetsWave2Ui.kt.

/// Insert › Chart (on a range) or Change Type (of a chart): the type picker's choices.
struct SheetsChartTypeRequest: Identifiable, Equatable {
    enum Target: Equatable {
        case insert(range: String, sheet: Int)
        case change(chart: Int)
    }
    let id = UUID()
    var target: Target
    var choices: [SheetChartTypes.Choice]
    /// Change Type: the chart's kind now (ticked).
    var current: SheetChartTypes.Choice?
}

/// The chart whose title is being edited.
struct SheetsChartTitleRequest: Identifiable, Equatable {
    let id = UUID()
    var chart: Int
    var title: String
}

/// A PivotTable command that would cover cells holding data: "Replace the data?" waits for the answer.
struct SheetsPivotReplace: Identifiable {
    let id = UUID()
    var command: String
    var params: [String: Any]
    var sheetOps: Bool
    var then: (@MainActor ([String: Any]?) -> Void)?
}

/// Change Source: the field starts with the PivotTable's source.
struct SheetsPivotSourceRequest: Identifiable, Equatable {
    let id = UUID()
    var pivot: String
    var source: String
}

/// Export as PDF or Print: the options sheet.
struct SheetsPdfRequest: Identifiable, Equatable {
    enum Action: Equatable { case export, print }
    let id = UUID()
    var action: Action
    var options: SheetPdfOptions
    /// Selection is offered (more than one cell is selected).
    var offersSelection: Bool
}

/// `.xls` and `.xlt` (R5 wave 2): opened through the engine, never written; the first save creates an `.xlsx`.
enum SheetsXls {
    /// warnings.md: an `.xls` saved as `.xlsx` (effect `changed`).
    static let savedAsXlsx = "xls_saved_as_xlsx"

    static func isXls(_ url: URL) -> Bool { SheetsCommand.isXls(url) }

    /// The `.xlsx` an `.xls` saves as: its own stem beside it, made unique by the Documents rules.
    static func target(for url: URL) -> URL {
        let stem = url.deletingPathExtension().lastPathComponent
        return DocumentStore(root: url.deletingLastPathComponent()).uniqueURL(for: stem.isEmpty ? "Spreadsheet" : stem, extension: "xlsx")
    }

    /// "Saving creates ‹name›.xlsx. The original .xls stays as it is."
    static func note(for url: URL) -> String {
        String(format: AppLocalized("Saving creates %@. The original %@ stays as it is."), target(for: url).lastPathComponent,
               "." + url.pathExtension.lowercased())
    }
}

/// Charts' display lists (by revision, size, zoom step and appearance), their pictures (made off the
/// main thread, one per chart and scale, kept within a memory budget), and the renders in flight.
@MainActor
final class SheetChartRenderer {
    struct Picture {
        /// What it was made from: a display list's key, or a placeholder's tag.
        var source: String
        var pixelScale: Double
        var image: CGImage
        var bytes: Int
    }

    var cache = SheetChartCache()
    private(set) var pictures: [String: Picture] = [:]
    private var rendering: Set<SheetChartCache.Key> = []
    private var drawing: Set<String> = []
    /// Keys whose render failed (a bad chart): not asked again for the same key.
    private var failed: Set<SheetChartCache.Key> = []
    /// Test hooks: `SS_CHART_RENDER` calls and pictures made.
    private(set) var renders = 0
    private(set) var picturesMade = 0
    /// The pictures' memory budget; the charts nobody shows go first.
    static let budget = 96 << 20
    /// A picture's most pixels (a big chart zoomed in is drawn a little softer, never huge).
    static let maxPixels = 4_000_000.0

    func picture(_ chart: SheetChart) -> CGImage? { pictures[chart.key]?.image }

    /// The pixels per point a chart's picture is made at: the device scale × zoom, within `maxPixels`.
    static func pixelScale(_ chart: SheetChart, deviceScale: Double, zoom: Double) -> Double {
        let area = max(1, chart.anchor.width * chart.anchor.height)
        return max(0.5, min(deviceScale * zoom, (maxPixels / area).squareRoot()))
    }

    /// Makes sure `chart` is drawn for this state: renders its display list again when the key moved
    /// (`SS_CHART_RENDER`), and makes its picture again when the list or the scale moved. The old
    /// picture shows meanwhile. `changed` runs on the main actor once a new picture is in.
    func ensure(_ chart: SheetChart, sheet: Int, revision: UInt64, deviceScale: Double, zoom: Double, dark: Bool, engine: SheetsEngine,
                untitled: String, unsupportedMessage: String, shortened: String, changed: @escaping @MainActor () -> Void) {
        let pixelScale = Self.pixelScale(chart, deviceScale: deviceScale, zoom: zoom)
        guard let id = chart.id, !chart.isUnsupported else {
            let tag = "u|\(dark)|\(chart.key)"
            guard pictures[chart.key].map({ $0.source != tag || $0.pixelScale != pixelScale }) ?? true, drawing.insert(chart.key).inserted else { return }
            let title = untitled, size = (chart.anchor.width, chart.anchor.height)
            Task { @MainActor [weak self] in
                let made = await Task.detached(priority: .userInitiated) {
                    ImageBox(SheetChartPainter.placeholderImage(title: title, message: unsupportedMessage, width: size.0, height: size.1,
                                                                scale: pixelScale, dark: dark))
                }.value
                guard let self else { return }
                self.drawing.remove(chart.key)
                if let image = made.image { self.store(chart.key, Picture(source: tag, pixelScale: pixelScale, image: image, bytes: image.bytesPerRow * image.height)) }
                changed()
            }
            return
        }
        let key = SheetChartCache.Key(sheet: sheet, chart: id, revision: revision, width: chart.anchor.width, height: chart.anchor.height,
                                      scale: SheetChartCache.scaleStep(min(16, deviceScale * zoom)), dark: dark)
        let source = "\(key)"
        if cache.needs(key) {
            guard !failed.contains(key), rendering.insert(key).inserted else { return }
            renders += 1
            let request = SheetChartCache.request(sheet: sheet, chart: chart, scale: key.scale, dark: dark)
            Task { @MainActor [weak self] in
                do {
                    let output = try await engine.chartRender(request)
                    let made = try await Task.detached(priority: .userInitiated) { () throws -> (SheetChartDisplay, ImageBox) in
                        let display = try SheetChartDisplay.parse(output.bytes)
                        return (display, ImageBox(SheetChartPainter.image(display, scale: pixelScale, shortened: display.truncated ? shortened : nil)))
                    }.value
                    guard let self else { return }
                    self.rendering.remove(key)
                    self.cache.put(key, made.0)
                    self.picturesMade += 1
                    if let image = made.1.image {
                        self.store(chart.key, Picture(source: source, pixelScale: pixelScale, image: image, bytes: image.bytesPerRow * image.height))
                    }
                    changed()
                } catch {
                    self?.rendering.remove(key)
                    self?.failed.insert(key)
                }
            }
            return
        }
        // The display list is current: its picture at this scale.
        guard let display = cache.display(sheet: sheet, chart: id),
              pictures[chart.key].map({ $0.source != source || $0.pixelScale != pixelScale }) ?? true,
              drawing.insert(chart.key).inserted else { return }
        Task { @MainActor [weak self] in
            let made = await Task.detached(priority: .userInitiated) {
                ImageBox(SheetChartPainter.image(display, scale: pixelScale, shortened: display.truncated ? shortened : nil))
            }.value
            guard let self else { return }
            self.drawing.remove(chart.key)
            self.picturesMade += 1
            if let image = made.image {
                self.store(chart.key, Picture(source: source, pixelScale: pixelScale, image: image, bytes: image.bytesPerRow * image.height))
            }
            changed()
        }
    }

    private func store(_ key: String, _ picture: Picture) {
        pictures[key] = picture
    }

    /// Drops pictures of charts no pane shows, while over the budget, and every one of `keys` gone.
    func trim(shown: Set<String>, existing: Set<String>) {
        pictures = pictures.filter { existing.contains($0.key) }
        var total = pictures.values.reduce(0) { $0 + $1.bytes }
        guard total > Self.budget else { return }
        for (key, picture) in pictures where !shown.contains(key) {
            pictures[key] = nil
            total -= picture.bytes
            if total <= Self.budget { return }
        }
    }

    /// Whether every shown chart has a current picture (tests wait on it).
    func isDrawn(_ charts: [SheetChart]) -> Bool { rendering.isEmpty && drawing.isEmpty && charts.allSatisfy { pictures[$0.key] != nil } }
}

/// A CGImage handed across threads (made once, then only read).
struct ImageBox: @unchecked Sendable {
    let image: CGImage?
    init(_ image: CGImage?) { self.image = image }
}

extension SheetsDocumentModel {
    // MARK: .xls

    /// The `.xls` (or `.xlt`) this screen opened, until its first save made the `.xlsx`.
    var xlsSource: URL? { SheetsXls.isXls(url) ? url : nil }

    /// Where the first save of an `.xls` goes; nil for any other file.
    var xlsxTarget: URL? { xlsSource.map(SheetsXls.target(for:)) }

    /// The `.xls` note, until the first save: "Saving creates ‹name›.xlsx. The original .xls stays as it is."
    var xlsNote: String? { xlsSource.map(SheetsXls.note(for:)) }

    // MARK: Charts: drawing

    /// The grid asks for the charts' pictures and reports taps, drags and VoiceOver's actions here.
    func connectCharts() {
        grid.chartImage = { [weak self] chart in self?.chartRenderer.picture(chart) }
        grid.onChartsShown = { [weak self] _ in self?.drawCharts() }
        grid.onAppearanceChange = { [weak self] in self?.drawCharts() }
        grid.onChartSelect = { [weak self] chart in self?.selectChart(chart?.key) }
        grid.chartMenu = { [weak self] chart in self?.chartMenu(chart) }
        grid.chartLabel = { [weak self] chart in self?.chartLabel(chart) ?? "" }
        grid.chartActions = { [weak self] chart in self?.chartAccessibilityActions(chart) ?? [] }
        grid.onChartMove = { [weak self] chart, cell in self?.moveChart(chart, to: cell) }
    }

    /// The layout was read again (an edit, an undo, an agent's edit, a sheet switch): the charts are
    /// drawn for this revision, so a change to their data alone draws them again (review R5e, I1).
    func layoutRead() {
        chartsRevision = revision
        toolsLayoutRead()
        let ids = Set(charts.compactMap(\.id))
        chartRenderer.cache.keep(sheet: sheet, ids: ids)
        if let key = selectedChart, !charts.contains(where: { $0.key == key }) { selectChart(nil) }
        grid.setCharts(charts)
        drawCharts()
    }

    /// Draws every chart some pane shows (only those: charts are culled per pane), each from its
    /// cached display list and picture unless something it depends on changed.
    func drawCharts() {
        guard !closed else { return }
        let traits = grid.traitCollection
        let deviceScale = traits.displayScale > 0 ? traits.displayScale : 3
        let dark = traits.userInterfaceStyle == .dark
        let shown = grid.shownCharts
        chartRenderer.trim(shown: Set(shown.map(\.key)), existing: Set(charts.map(\.key)))
        for chart in shown {
            chartRenderer.ensure(chart, sheet: sheet, revision: chartsRevision, deviceScale: deviceScale, zoom: grid.zoom, dark: dark,
                                 engine: engine, untitled: Self.unsupportedTitle(chart), unsupportedMessage: AppLocalized("Senko can't draw this chart yet."),
                                 shortened: AppLocalized("Data shortened")) { [weak self] in
                self?.grid.chartImagesChanged()
            }
        }
    }

    // MARK: Charts: words

    /// A chart family's name, for VoiceOver ("column chart") and the type picker.
    /// The chart types `chartTypeName` names.
    static let knownTypes: Set<String> = ["column", "bar", "line", "area", "scatter", "pie", "doughnut", "bubble", "radar", "histogram",
                                          "waterfall", "funnel", "treemap", "sunburst", "boxWhisker", "stock", "combo"]

    static func chartTypeName(_ kind: String) -> String {
        switch SheetChart.family(kind) {
        case "column": AppLocalized("Column")
        case "bar": AppLocalized("Bar")
        case "line": kind == "lineMarkers" ? AppLocalized("Line with markers") : AppLocalized("Line")
        case "area": AppLocalized("Area")
        case "scatter": AppLocalized("Scatter")
        case "pie": AppLocalized("Pie")
        case "doughnut": AppLocalized("Doughnut")
        case "bubble": AppLocalized("Bubble")
        case "radar": AppLocalized("Radar")
        case "histogram": AppLocalized("Histogram")
        case "waterfall": AppLocalized("Waterfall")
        case "funnel": AppLocalized("Funnel")
        case "treemap": AppLocalized("Treemap")
        case "sunburst": AppLocalized("Sunburst")
        case "boxWhisker": AppLocalized("Box and whisker")
        case "stock": AppLocalized("Stock")
        case "combo": AppLocalized("Combo")
        default: AppLocalized("Other (chart type)")
        }
    }

    /// A choice's name in the type picker, in the app's language; the engine's (English) label
    /// only for a type the app has no name for.
    static func choiceName(_ choice: SheetChartTypes.Choice) -> String {
        if !knownTypes.contains(SheetChart.family(choice.type)), let label = choice.label { return label }
        let kind = choice.type + (choice.subtype.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "")
        switch (choice.type, choice.subtype) {
        case ("column", "clustered"), ("bar", "clustered"): return chartTypeName(choice.type)
        case (_, "stacked"): return String(format: AppLocalized("%@, stacked"), chartTypeName(choice.type))
        case (_, "stacked100"): return String(format: AppLocalized("%@, 100%%"), chartTypeName(choice.type))
        default: return chartTypeName(kind)
        }
    }

    /// The placeholder's title for a chart Senko can't draw: its own name from `type` (localized,
    /// never the engine's English; review R5e, M10).
    static func unsupportedTitle(_ chart: SheetChart) -> String {
        let type = (chart.unsupportedType ?? "").lowercased()
        if type.contains("surface") { return AppLocalized("Surface chart") }
        if type.contains("map") { return AppLocalized("Map chart") }
        return chart.title ?? AppLocalized("Chart (untitled chart)")
    }

    /// "Sales, column chart"; an untitled chart says so.
    func chartLabel(_ chart: SheetChart) -> String {
        if chart.isUnsupported { return SheetsDroppedList.joined([Self.unsupportedTitle(chart), AppLocalized("Senko can't draw this chart yet.")]) }
        let title = chart.title ?? AppLocalized("Untitled")
        // Mid-sentence the type is lowercase ("Sales, column chart"), except in German, whose nouns keep their capital.
        let type = Self.chartTypeName(chart.kind)
        let locale = AppBundle.locale
        return String(format: AppLocalized("%@, %@ chart"), title, locale.language.languageCode == .german ? type : type.lowercased(with: locale))
    }

    // MARK: Charts: selecting and the menu

    func selectChart(_ key: String?) {
        guard selectedChart != key else { return }
        selectedChart = key
        grid.setSelectedChart(key)
    }

    var selectedChartValue: SheetChart? { selectedChart.flatMap { key in charts.first { $0.key == key } } }

    /// Show Data: the cells a chart inserted in this session charts (file charts carry no source
    /// range in the chart list, so it isn't offered for them; R5e ruling).
    func chartSource(_ chart: SheetChart) -> (sheet: Int, range: SheetRange)? {
        chart.id.flatMap { chartSources[$0] }
    }

    /// The chart's menu: Change Type, Title, Legend, Show Data and Delete (Show Data even when changes
    /// wait for U-3: it changes nothing).
    func chartMenu(_ chart: SheetChart) -> UIMenu? {
        var items: [UIMenuElement] = []
        let can = { (id: String) in self.commands.isEnabled(id) && self.acceptsInput }
        if let id = chart.id, !chart.isUnsupported {
            items.append(action(AppLocalized("Change Chart Type…"), "chart.bar.xaxis", "sheets.chart.changeType", enabled: can("chart.set")) {
                self.requestChangeChartType(id, kind: chart.kind)
            })
            items.append(action(AppLocalized("Chart Title…"), "textformat", "sheets.chart.title", enabled: can("chart.set")) {
                self.requestChartTitle(id, title: chart.autoTitle ? "" : chart.title ?? "")
            })
            items.append(UIMenu(title: AppLocalized("Legend"), image: UIImage(systemName: "list.bullet.rectangle"), children: [
                action(AppLocalized("Show Legend"), "eye", "sheets.chart.legendOn", enabled: can("chart.set")) { self.setChartLegend(id, on: true) },
                action(AppLocalized("Hide Legend"), "eye.slash", "sheets.chart.legendOff", enabled: can("chart.set")) { self.setChartLegend(id, on: false) },
            ]))
            items.append(action(AppLocalized("Data Range…"), "tablecells", "sheets.chart.dataRange", enabled: can("chart.setValuesRange")) {
                self.requestChartRange(id)
            })
            if chartSource(chart) != nil {
                items.append(action(AppLocalized("Show Data"), "tablecells", "sheets.chart.showData", enabled: true) { self.showChartData(chart) })
            }
            let delete = action(AppLocalized("Delete Chart"), "trash", "sheets.chart.delete", enabled: can("chart.delete")) { self.deleteChart(id) }
            delete.attributes.insert(.destructive)
            items.append(UIMenu(options: .displayInline, children: [delete]))
        } else {
            let info = UIAction(title: AppLocalized("Senko can't draw this chart yet."), attributes: .disabled) { _ in }
            items.append(info)
        }
        return UIMenu(title: chartLabel(chart), children: items)
    }

    private func action(_ title: String, _ image: String, _ id: String, enabled: Bool, _ run: @escaping @MainActor () -> Void) -> UIAction {
        let item = UIAction(title: title, image: UIImage(systemName: image)) { _ in MainActor.assumeIsolated { run() } }
        item.accessibilityIdentifier = id
        if !enabled { item.attributes = .disabled }
        return item
    }

    /// The chart menu's actions for VoiceOver (each selects the chart first).
    func chartAccessibilityActions(_ chart: SheetChart) -> [UIAccessibilityCustomAction] {
        guard let menu = chartMenu(chart) else { return [] }
        func leaves(_ element: UIMenuElement) -> [UIAction] {
            if let action = element as? UIAction { return action.attributes.contains(.disabled) ? [] : [action] }
            return (element as? UIMenu)?.children.flatMap(leaves) ?? []
        }
        return menu.children.flatMap(leaves).map { item in
            UIAccessibilityCustomAction(name: item.title, image: item.image) { [weak self] _ in
                self?.selectChart(chart.key)
                item.performWithSender(nil, target: nil)
                return true
            }
        }
    }

    // MARK: Charts: commands

    /// GridCraft's chart commands act on its active sheet: the shown sheet is made active first, in the
    /// same lane step.
    private func chartPrelude() -> [Step] {
        [Self.step("selection.set", ["range": selection.a1, "active": selection.a1, "sheet": sheet])]
    }

    /// The selection as a chart's or a PivotTable's source: whole rows and columns cut to the data, and
    /// one cell grown to the sheet's data (its used range).
    func chartSourceRange(_ selection: SheetSelection) -> String {
        if selection.isSingleCell, let used = layout?.used { return SheetSelection.a1(used) }
        return sortRange(selection)
    }

    /// Insert › Chart: U-3 first, then the type picker (the engine's recommendations, then the main
    /// types), then `insert.chart` on the selection.
    func requestInsertChart() {
        guard acceptsInput, commands.isEnabled("insert.chart") else { return }
        let range = chartSourceRange(currentSelection), sheet = self.sheet
        requestChange { [weak self] in
            guard let self else { return }
            self.lane.submit { [weak self] in
                guard let self, self.acceptsInput else { return }
                var recommended: [SheetChartTypes.Choice] = []
                if let output = try? await self.engine.run(Self.command("insert.chartRecommendations", ["range": range]), revision: self.revision) {
                    recommended = SheetChartTypes.recommendations(((try? JSONSerialization.jsonObject(with: output.bytes)) as? [String: Any])?["result"])
                }
                self.chartTypeRequest = SheetsChartTypeRequest(target: .insert(range: range, sheet: sheet), choices: SheetChartTypes.merge(recommended))
            }
        }
    }

    func requestChangeChartType(_ chart: Int, kind: String) {
        requestChange { [weak self] in
            self?.chartTypeRequest = SheetsChartTypeRequest(target: .change(chart: chart), choices: SheetChartTypes.main,
                                                            current: SheetChartTypes.choice(forKind: kind))
        }
    }

    /// The picker's choice: insert the chart, or change the chart's type.
    func chooseChartType(_ request: SheetsChartTypeRequest, _ choice: SheetChartTypes.Choice) {
        chartTypeRequest = nil
        var params: [String: Any] = ["type": choice.type]
        if let subtype = choice.subtype { params["subtype"] = subtype }
        switch request.target {
        case .insert(let range, let sheet):
            params["range"] = range
            enqueueEdit([Self.step("insert.chart", params)], prelude: chartPrelude()) { [weak self] outcome in
                guard let self, case .done(let result) = outcome, let id = SheetChart.int(result?["chart"]) else { return }
                if let source = SheetRange(a1: range) { self.chartSources[id] = (sheet, source) }
                self.selectChart("c\(id)")
                self.revealChart("c\(id)")
            }
        case .change(let chart):
            params["chart"] = chart
            enqueueEdit([Self.step("chart.set", params)], prelude: chartPrelude())
        }
    }

    func requestChartTitle(_ chart: Int, title: String) {
        requestChange { [weak self] in self?.chartTitleRequest = SheetsChartTitleRequest(chart: chart, title: title) }
    }

    /// The title as typed; empty removes it.
    func setChartTitle(_ chart: Int, _ title: String) {
        chartTitleRequest = nil
        enqueueEdit([Self.step("chart.set", ["chart": chart, "title": title])], prelude: chartPrelude())
    }

    func setChartLegend(_ chart: Int, on: Bool) {
        requestChange { [weak self] in
            guard let self else { return }
            self.enqueueEdit([Self.step("chart.set", ["chart": chart, "legend": on ? "right" : "none"])], prelude: self.chartPrelude())
        }
    }

    func deleteChart(_ chart: Int) {
        requestChange { [weak self] in
            guard let self else { return }
            self.enqueueEdit([Self.step("chart.delete", ["chart": chart])], prelude: self.chartPrelude()) { [weak self] outcome in
                if case .done = outcome { self?.selectChart(nil) }
            }
        }
    }

    /// A chart dragged to a cell: `chart.move` puts its top-left there.
    func moveChart(_ chart: SheetChart, to cell: SheetCell) {
        guard let id = chart.id, !chart.isUnsupported else { return }
        requestChange { [weak self] in
            guard let self else { return }
            self.enqueueEdit([Self.step("chart.move", ["chart": id, "at": cell.a1])], prelude: self.chartPrelude())
        }
    }

    /// Show Data: the chart's source cells, selected on their sheet.
    func showChartData(_ chart: SheetChart) {
        guard let source = chartSource(chart) else { return }
        if source.sheet != sheet { show(sheet: source.sheet) }
        lane.submit { [weak self] in
            guard let self, self.sheet == source.sheet else { return }
            self.select(range: source.range, active: SheetCell(row: source.range.row, col: source.range.col))
            self.grid.scroll(to: SheetCell(row: source.range.row, col: source.range.col))
        }
    }

    /// Scrolls a chart into view (a new chart).
    func revealChart(_ key: String) {
        guard let chart = charts.first(where: { $0.key == key }) else { return }
        grid.scroll(to: SheetCell(row: chart.anchor.row, col: chart.anchor.col))
    }

    // MARK: PivotTables

    /// The PivotTable whose report holds the active cell, on the shown sheet.
    var pivotAtSelection: SheetPivots.Pivot? {
        let name = sheets.indices.contains(sheet) ? sheets[sheet].name : nil
        return pivots.first { $0.holds(sheet: name, row: selection.row, col: selection.col) }
    }

    /// Reads every PivotTable again (`pivot.list`; a read), and the open panel's fields. In a lane
    /// step (or the open).
    func refreshPivots() async {
        guard !closed else { return }
        guard let output = try? await engine.run(Self.command("pivot.list", [:]), revision: revision),
              let json = (try? JSONSerialization.jsonObject(with: output.bytes)) as? [String: Any] else { return }
        let list = SheetPivots.list(json["result"])
        if list != pivots { pivots = list }
        if pivotPanelOpen { await loadPivotPanel(pivotPanel?.pivot.name ?? pivotAtSelection?.name) }
        pivotSelectionChanged()
    }

    /// Reads a PivotTable's fields (`pivot.fields`) for the panel. In a lane step.
    func loadPivotPanel(_ name: String?) async {
        guard let name, let pivot = pivots.first(where: { $0.name == name }) else {
            pivotPanel = nil
            return
        }
        guard let output = try? await engine.run(Self.command("pivot.fields", ["pivot": name]), revision: revision),
              let json = (try? JSONSerialization.jsonObject(with: output.bytes)) as? [String: Any] else { return }
        let panel = SheetPivotPanel(pivot: pivot, fields: SheetPivots.fields(json["result"]))
        if panel != pivotPanel { pivotPanel = panel }
    }

    /// The active cell moved: entering a PivotTable's report opens its field panel (leaving closes it).
    func pivotSelectionChanged() {
        guard let pivot = pivotAtSelection else {
            pivotPanelDismissed = nil
            if pivotPanelOpen { pivotPanelOpen = false }
            if pivotPanel != nil { pivotPanel = nil }
            return
        }
        if pivotPanelOpen && pivotPanel?.pivot.name == pivot.name { return }
        if pivotPanelDismissed == pivot.name { return }
        openPivotPanel()
    }

    /// The menu's PivotTable Fields, or entering a report: the panel opens on the selection's PivotTable.
    func openPivotPanel() {
        guard let name = pivotAtSelection?.name else { return }
        pivotPanelDismissed = nil
        pivotPanelOpen = true
        lane.submit { [weak self] in await self?.loadPivotPanel(name) }
    }

    /// The panel's Close: it stays closed until the selection leaves this PivotTable.
    func closePivotPanel() {
        pivotPanelDismissed = pivotPanel?.pivot.name ?? pivotAtSelection?.name
        pivotPanelOpen = false
    }

    /// Insert › PivotTable: the selection (or the sheet's data around one cell) onto a new sheet, which
    /// then shows with the report's first cell selected, so the field panel opens.
    func insertPivotTable() {
        guard acceptsInput, commands.isEnabled("insert.pivotTable") else { return }
        let source = chartSourceRange(currentSelection)
        runPivot("insert.pivotTable", SheetPivots.create(source: source), sheetOps: true, prelude: chartPrelude()) { [weak self] result in
            guard let self, let sheetName = result?["sheet"] as? String else { return }
            let anchor = (result?["anchor"] as? String).flatMap(SheetRange.init(a1:))
            self.show(sheetNamed: sheetName)
            self.lane.submit { [weak self] in
                guard let self, let anchor else { return }
                self.select(SheetCell(row: anchor.row, col: anchor.col), scroll: true)
            }
        }
    }

    /// One PivotTable command: U-3, the lane, one undo step. A refusal is shown by its `reason`, never
    /// its English: `would_overwrite` asks "Replace the data?" and sends the same command with
    /// `replace: true`; `no_pivot` and `bad_field` read the PivotTables again (the edit's refresh does).
    func runPivot(_ id: String, _ params: [String: Any], sheetOps: Bool = false, prelude: [Step] = [],
                  then: (@MainActor ([String: Any]?) -> Void)? = nil) {
        requestChange { [weak self] in
            guard let self else { return }
            self.enqueueEdit([Self.step(id, params)], prelude: prelude, sheetOps: sheetOps, alert: false) { [weak self] outcome in
                guard let self else { return }
                switch outcome {
                case .done(let result): then?(result)
                case .failed(let error): self.pivotRefused(error, id: id, params: params, sheetOps: sheetOps, then: then)
                case .skipped: break
                }
            }
        }
    }

    private func pivotRefused(_ error: SheetsEngine.BridgeError, id: String, params: [String: Any], sheetOps: Bool,
                              then: (@MainActor ([String: Any]?) -> Void)?) {
        guard error.code == "engine" || error.reason != nil else {
            errorMessage = Self.message(for: error)
            return
        }
        let refusal = SheetPivots.refusal(error.reason)
        if refusal == .replace {
            pivotReplace = SheetsPivotReplace(command: id, params: params, sheetOps: sheetOps, then: then)
            return
        }
        errorMessage = SheetPivots.message(refusal, engine: error.message)
    }

    /// "Replace the data?": Replace sends the same command again with `replace: true`.
    func confirmPivotReplace(_ replace: SheetsPivotReplace) {
        pivotReplace = nil
        runPivot(replace.command, SheetPivots.replacing(replace.params), sheetOps: replace.sheetOps,
                 prelude: replace.command == "insert.pivotTable" ? chartPrelude() : [], then: replace.then)
    }

    func cancelPivotReplace() { pivotReplace = nil }

    /// The panel's field list: tick or untick a source field.
    func togglePivotField(_ field: SheetPivots.Field) {
        guard let panel = pivotPanel else { return }
        let command = panel.toggle(field)
        runPivot(command.id, command.params)
    }

    func addPivotField(_ field: String, to area: SheetPivots.Area) {
        guard let name = pivotPanel?.pivot.name else { return }
        runPivot("pivot.addField", SheetPivots.add(name, field: field, to: area))
    }

    func removePivotEntry(_ entry: SheetPivotPanel.Entry) {
        guard let name = pivotPanel?.pivot.name else { return }
        runPivot("pivot.removeField", SheetPivots.remove(name, field: entry.name, from: entry.area))
    }

    func movePivotEntry(_ entry: SheetPivotPanel.Entry, by step: Int) {
        guard let command = pivotPanel?.move(entry, by: step) else { return }
        runPivot(command.id, command.params)
    }

    func movePivotEntry(_ entry: SheetPivotPanel.Entry, to area: SheetPivots.Area) {
        guard let name = pivotPanel?.pivot.name else { return }
        runPivot("pivot.moveField", SheetPivots.move(name, field: entry.name, from: entry.area, to: area))
    }

    func setPivotFunction(_ entry: SheetPivotPanel.Entry, _ function: SheetPivots.Function) {
        guard let name = pivotPanel?.pivot.name else { return }
        runPivot("pivot.valueSettings", SheetPivots.aggregate(name, caption: entry.name, function: function))
    }

    func refreshPivot() {
        guard let name = pivotPanel?.pivot.name else { return }
        runPivot("pivot.refresh", SheetPivots.named(name))
    }

    func requestPivotSource() {
        guard let pivot = pivotPanel?.pivot else { return }
        requestChange { [weak self] in self?.pivotSourceRequest = SheetsPivotSourceRequest(pivot: pivot.name, source: pivot.source) }
    }

    func changePivotSource(_ request: SheetsPivotSourceRequest, to source: String) {
        pivotSourceRequest = nil
        runPivot("pivot.changeSource", SheetPivots.changeSource(request.pivot, source: source))
    }

    func removePivot() {
        guard let name = pivotPanel?.pivot.name else { return }
        runPivot("pivot.delete", SheetPivots.named(name)) { [weak self] _ in
            self?.pivotPanelOpen = false
            self?.pivotPanel = nil
        }
    }

    // MARK: PDF options

    /// Export as PDF or Print asks for its options first.
    func requestPDF(_ action: SheetsPdfRequest.Action) {
        guard acceptsInput else { return }
        var options = SheetPdfOptions()
        options.paper = SheetPdfOptions.defaultPaper(locale())
        pdfRequest = SheetsPdfRequest(action: action, options: options, offersSelection: SheetPdfOptions.offersSelection(currentSelection))
    }

    /// The options JSON for this screen's sheet and selection (whole rows and columns cut to the data).
    func pdfOptionsJSON(_ options: SheetPdfOptions) -> String {
        options.json(sheet: sheet, selection: SheetRange(a1: sortRange(currentSelection)))
    }
}

#if DEBUG
extension SheetsDocumentModel {
    /// Screenshot tours: scrolls so the first chart not yet shown whole sits at the top-left of the
    /// scrolling cells, then counts every chart now shown whole. `tourRemaining` is what is left.
    func chartTourNext() {
        let pending = charts.filter { !tourShown.contains($0.key) }.sorted { ($0.anchor.row, $0.anchor.col) < ($1.anchor.row, $1.anchor.col) }
        guard let next = pending.first else {
            tourRemaining = 0
            return
        }
        selectChart(nil)
        let grid = self.grid
        let rect = grid.chartSheetRect(next)
        let scroll = grid.scrollView
        let maxX = max(0, scroll.contentSize.width - scroll.bounds.width), maxY = max(0, scroll.contentSize.height - scroll.bounds.height)
        scroll.contentOffset = CGPoint(x: min(maxX, max(0, rect.minX - grid.frozenWidth - 8)), y: min(maxY, max(0, rect.minY - grid.frozenHeight - 8)))
        grid.layoutIfNeeded()
        let offset = scroll.contentOffset
        let body = CGRect(x: offset.x + grid.frozenWidth, y: offset.y + grid.frozenHeight,
                          width: grid.bounds.width - grid.headerSize.width - grid.frozenWidth,
                          height: grid.bounds.height - grid.headerSize.height - grid.frozenHeight)
        tourShown.insert(next.key)
        for chart in charts where body.contains(grid.chartSheetRect(chart)) { tourShown.insert(chart.key) }
        tourRemaining = charts.filter { !tourShown.contains($0.key) }.count
    }
}
#endif
