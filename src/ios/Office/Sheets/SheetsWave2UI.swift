import SwiftUI
import UIKit

// R5 wave 2's screens on the Sheets editor: the chart type picker (Insert › Chart, Change Type), the
// chart title field, the PivotTable field panel (a sheet on phones, a side panel on wide windows),
// Change Source, "Replace the data?", Export as PDF's and Print's options, and the `.xls` note.
// Android: SheetsWave2Ui.kt.

/// The editor's wave-2 sheets and alerts.
struct SheetsWave2Presentations: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    let wide: Bool
    /// The tool panel's sheet is out of the way.
    let active: Bool
    /// U-3's Edit a Copy, for the prompts the phone's field panel hosts while it is up.
    let editCopy: () async -> Void
    /// The options were chosen: make the PDF and share or print it.
    let onPDF: (SheetsPdfRequest.Action, SheetPdfOptions) -> Void
    /// The options chosen, run once the options sheet has gone: a print panel presented while it is still
    /// leaving goes with it (nothing shows, though UIKit says it presented).
    @State private var chosenPDF: (action: SheetsPdfRequest.Action, options: SheetPdfOptions)?

    private func item<T>(_ keyPath: ReferenceWritableKeyPath<SheetsDocumentModel, T?>) -> Binding<T?> {
        Binding(get: { active ? model[keyPath: keyPath] : nil }, set: { if active { model[keyPath: keyPath] = $0 } })
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: item(\.chartTypeRequest)) { request in
                SheetsChartTypePicker(request: request) { choice in model.chooseChartType(request, choice) }
            }
            .sheet(item: item(\.chartTitleRequest)) { request in
                SheetsChartTitleSheet(title: request.title) { model.setChartTitle(request.chart, $0) }
            }
            .sheet(item: item(\.pivotSourceRequest)) { request in
                SheetsPivotSourceSheet(source: request.source) { model.changePivotSource(request, to: $0) }
            }
            .sheet(item: item(\.pdfRequest), onDismiss: {
                guard let chosen = chosenPDF else { return }
                chosenPDF = nil
                onPDF(chosen.action, chosen.options)
            }) { request in
                SheetsPdfOptionsSheet(request: request) { options in
                    chosenPDF = (request.action, options)
                    model.pdfRequest = nil
                }
            }
            // Phones: the field panel as a sheet over the grid, which stays usable above it.
            .formatSheet(isPresented: Binding(get: { active && model.pivotPanelOpen && !wide && !model.closing },
                                              set: { if !$0, active { model.closePivotPanel() } }), queue: model.pivotSheet) {
                SheetsPivotPanelView(model: model, inSheet: true)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .modifier(SheetsPromptHost(model: model, editCopy: editCopy))
                    .modifier(SheetsPivotReplacePrompt(model: model, active: true))
            }
            .modifier(SheetsPivotReplacePrompt(model: model, active: active && model.promptHosts == 0))
    }
}

/// "Replace the data?": a PivotTable would cover cells holding data (`would_overwrite`). Hosted by the
/// editor, or by the phone's field panel while it is up.
struct SheetsPivotReplacePrompt: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    let active: Bool

    func body(content: Content) -> some View {
        content.alert(AppLocalized("Replace the data?"), isPresented: Binding(get: { active && model.pivotReplace != nil },
                                                                              set: { if !$0, active { model.cancelPivotReplace() } }),
                      presenting: model.pivotReplace) { replace in
            Button(AppLocalized("Replace"), role: .destructive) { model.confirmPivotReplace(replace) }
                .accessibilityIdentifier("sheets.pivot.replace")
            Button("Cancel", role: .cancel) { model.cancelPivotReplace() }
        } message: { _ in
            Text(SheetPivots.message(.replace, engine: ""))
        }
    }
}

/// Insert › Chart and Change Type: the engine's recommended types first, then the main ones.
struct SheetsChartTypePicker: View {
    let request: SheetsChartTypeRequest
    let onChoose: (SheetChartTypes.Choice) -> Void
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        if case .change = request.target { return AppLocalized("Change Chart Type") }
        return AppLocalized("Insert Chart")
    }

    var body: some View {
        NavigationStack {
            List(request.choices) { choice in
                Button { onChoose(choice) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: Self.symbol(choice.type)).foregroundStyle(SenkoColor.ember).frame(width: 28)
                        Text(SheetsDocumentModel.choiceName(choice)).foregroundStyle(SenkoColor.ink)
                        Spacer()
                        if choice.key == request.current?.key { Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice.key == request.current?.key ? .isSelected : [])
                .accessibilityIdentifier("sheets.chartType.\(choice.id)")
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(title))
            .toolbar {
                // style: exception (System alerts, menus and lists: Cancel in the chart type sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("sheets.chartType.cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.chartType")
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case "bar": "chart.bar.xaxis"
        case "line", "stock": "chart.xyaxis.line"
        case "pie", "doughnut", "sunburst": "chart.pie"
        case "area": "chart.line.uptrend.xyaxis"
        case "scatter", "bubble": "chart.dots.scatter"
        default: "chart.bar"
        }
    }
}

/// A chart's title: as typed, or empty for none.
struct SheetsChartTitleSheet: View {
    @State var title: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(AppLocalized("Title (leave empty for none)"), text: $title)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { onSave(title) }
                        .accessibilityIdentifier("sheets.chartTitle.field")
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("Chart Title")))
            .toolbar {
                // style: exception (System alerts, menus and lists: Cancel in the Chart Title sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                // style: exception (System alerts, menus and lists: Save in the Chart Title sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalized("Save")) { onSave(title) }.accessibilityIdentifier("sheets.chartTitle.save")
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }
}

/// Change Source: the PivotTable's source as a range ("Sheet1!A1:D20") or a table's name.
struct SheetsPivotSourceSheet: View {
    @State var source: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(AppLocalized("Source"), text: $source)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { onSave(source) }
                        .accessibilityIdentifier("sheets.pivotSource.field")
                } footer: {
                    Text(AppLocalized("A range with a header row, such as Sheet1!A1:D20, or a table's name."))
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("Change Source")))
            .toolbar {
                // style: exception (System alerts, menus and lists: Cancel in the Change Source sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                // style: exception (System alerts, menus and lists: Change in the Change Source sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalized("Change")) { onSave(source) }
                        .disabled(source.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("sheets.pivotSource.save")
                }
            }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }
}

/// The PivotTable field panel: the source fields (tick to add, untick to remove), the four areas with
/// their entries (move up or down, to another area, remove; a value's aggregation), then Refresh,
/// Change Source and Remove. Each change is one undo step behind U-3.
struct SheetsPivotPanelView: View {
    @Bindable var model: SheetsDocumentModel
    var inSheet = false
    @State private var confirmingRemove = false

    var body: some View {
        NavigationStack {
            Group {
                if let panel = model.pivotPanel {
                    List {
                        Section(AppLocalized("Fields")) {
                            ForEach(panel.fields, id: \.name) { field in fieldRow(panel, field) }
                        }
                        ForEach(SheetPivots.Area.allCases, id: \.self) { area in
                            Section(area.title) {
                                let entries = panel.entries(area)
                                if entries.isEmpty {
                                    Text(AppLocalized("Empty")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                                }
                                ForEach(entries) { entry in entryRow(panel, entry) }
                            }
                            .accessibilityIdentifier("sheets.pivot.area.\(area.rawValue)")
                        }
                        Section {
                            Button { model.showPivotDetails() } label: { Label(AppLocalized("Show Details"), systemImage: "list.bullet.rectangle") }
                                .disabled(!model.canShowPivotDetails)
                                .accessibilityIdentifier("sheets.pivot.showDetails")
                            Toggle(AppLocalized("Allow Show Details"), isOn: Binding(get: { panel.pivot.enableShowDetails },
                                                                                     set: { model.setPivotShowDetails($0) }))
                                .disabled(!model.acceptsInput || !model.commands.isEnabled("pivot.options"))
                                .accessibilityIdentifier("sheets.pivot.allowDetails")
                        } footer: {
                            Text(AppLocalized("Lists the source rows behind the selected value on a new sheet."))
                        }
                        Section {
                            Button { model.refreshPivot() } label: { Label(AppLocalized("Refresh (PivotTable)"), systemImage: "arrow.clockwise") }
                                .accessibilityIdentifier("sheets.pivot.refresh")
                            Button { model.requestPivotSource() } label: { Label(AppLocalized("Change Source…"), systemImage: "tablecells") }
                                .accessibilityIdentifier("sheets.pivot.changeSource")
                            Button(role: .destructive) { confirmingRemove = true } label: {
                                Label(AppLocalized("Remove PivotTable"), systemImage: "trash")
                            }
                            .accessibilityIdentifier("sheets.pivot.remove")
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                } else {
                    SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("PivotTable Fields")))
            .toolbar {
                // style: exception (System alerts, menus and lists: Close in the PivotTable Fields panel's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) {
                    Button { model.closePivotPanel() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(AppLocalized("Close"))
                        .accessibilityIdentifier("sheets.pivot.close")
                }
            }
            .alert(AppLocalized("Remove this PivotTable?"), isPresented: $confirmingRemove) {
                Button(AppLocalized("Remove"), role: .destructive) { model.removePivot() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AppLocalized("Its cells are cleared. You can undo this."))
            }
        }
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.pivot.panel")
    }

    private func fieldRow(_ panel: SheetPivotPanel, _ field: SheetPivots.Field) -> some View {
        let used = panel.isUsed(field)
        return HStack {
            Button { model.togglePivotField(field) } label: {
                HStack(spacing: 10) {
                    Image(systemName: used ? "checkmark.square.fill" : "square").foregroundStyle(used ? SenkoColor.ember : SenkoColor.secondary)
                    Text(field.name).foregroundStyle(SenkoColor.ink)
                    Spacer()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(used ? .isSelected : [])
            .accessibilityIdentifier("sheets.pivot.field.\(field.name)")
            Menu {
                ForEach(SheetPivots.Area.allCases, id: \.self) { area in
                    Button(area.title) { model.addPivotField(field.name, to: area) }
                }
            } label: {
                Image(systemName: "plus.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel(String(format: AppLocalized("Add %@ to an area"), field.name))
            .accessibilityIdentifier("sheets.pivot.add.\(field.name)")
        }
    }

    private func entryRow(_ panel: SheetPivotPanel, _ entry: SheetPivotPanel.Entry) -> some View {
        HStack(spacing: 8) {
            Text(entry.name).foregroundStyle(SenkoColor.ink).lineLimit(1)
                .accessibilityIdentifier("sheets.pivot.entryName.\(entry.area.rawValue).\(entry.name)")
            Spacer()
            if let function = entry.function {
                Menu {
                    ForEach(SheetPivots.Function.allCases, id: \.self) { choice in
                        Button { model.setPivotFunction(entry, choice) } label: {
                            if choice.rawValue == function { Label(choice.title, systemImage: "checkmark") } else { Text(choice.title) }
                        }
                    }
                } label: {
                    Text(SheetPivots.Function.title(of: function)).senkoType(.body, emphasis: true)
                        .padding(.horizontal, SenkoSpace.s10).frame(minHeight: 32)
                        .background(SenkoColor.raised, in: Capsule())
                }
                .accessibilityLabel(String(format: AppLocalized("Summarize %@ by"), entry.name))
                .accessibilityValue(SheetPivots.Function.title(of: function))
                .accessibilityIdentifier("sheets.pivot.func.\(entry.name)")
            }
            Menu {
                Button { model.movePivotEntry(entry, by: -1) } label: { Label(AppLocalized("Move Up"), systemImage: "arrow.up") }
                    .disabled(!entry.canMoveUp)
                Button { model.movePivotEntry(entry, by: 1) } label: { Label(AppLocalized("Move Down"), systemImage: "arrow.down") }
                    .disabled(!entry.canMoveDown)
                ForEach(panel.destinations(for: entry), id: \.self) { area in
                    Button { model.movePivotEntry(entry, to: area) } label: {
                        Label(String(format: AppLocalized("Move to %@"), area.title), systemImage: "arrow.forward")
                    }
                }
                Divider()
                Button(role: .destructive) { model.removePivotEntry(entry) } label: {
                    Label(String(format: AppLocalized("Remove %@"), entry.name), systemImage: "minus.circle")
                }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel(String(format: AppLocalized("%@ options"), entry.name))
            .accessibilityIdentifier("sheets.pivot.entry.\(entry.area.rawValue).\(entry.name)")
        }
    }
}

/// Export as PDF's and Print's options: what to include, fit, orientation and paper.
struct SheetsPdfOptionsSheet: View {
    let request: SheetsPdfRequest
    let onDone: (SheetPdfOptions) -> Void
    @State private var options: SheetPdfOptions
    @Environment(\.dismiss) private var dismiss

    init(request: SheetsPdfRequest, onDone: @escaping (SheetPdfOptions) -> Void) {
        self.request = request
        self.onDone = onDone
        _options = State(initialValue: request.options)
    }

    private var scopes: [SheetPdfOptions.Scope] {
        request.offersSelection ? SheetPdfOptions.Scope.allCases : [.workbook, .sheet]
    }

    var body: some View {
        NavigationStack {
            Form {
                // "Pages", not "Print": this sheet also heads Export as PDF (review R5e, M8).
                Section(AppLocalized("Pages")) {
                    Picker(AppLocalized("Pages"), selection: $options.scope) {
                        ForEach(scopes, id: \.self) { scope in Text(Self.title(scope)).tag(scope) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("sheets.pdf.scope")
                }
                Section(AppLocalized("Layout")) {
                    Picker(AppLocalized("Fit"), selection: $options.fit) {
                        Text(AppLocalized("Page")).tag(SheetPdfOptions.Fit.page)
                        Text(AppLocalized("Width")).tag(SheetPdfOptions.Fit.width)
                    }
                    .accessibilityIdentifier("sheets.pdf.fit")
                    Picker(AppLocalized("Orientation"), selection: $options.orientation) {
                        Text(AppLocalized("Portrait")).tag(SheetPdfOptions.Orientation.portrait)
                        Text(AppLocalized("Landscape")).tag(SheetPdfOptions.Orientation.landscape)
                    }
                    .accessibilityIdentifier("sheets.pdf.orientation")
                    Picker(AppLocalized("Paper"), selection: $options.paper) {
                        Text(AppLocalized("Letter")).tag(SheetPdfOptions.Paper.letter)
                        Text(AppLocalized("A4")).tag(SheetPdfOptions.Paper.a4)
                    }
                    .accessibilityIdentifier("sheets.pdf.paper")
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(request.action == .export ? AppLocalized("Export as PDF") : AppLocalized("Print")))
            .toolbar {
                // style: exception (System alerts, menus and lists: Cancel in the PDF options sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("sheets.pdf.cancel")
                }
                // style: exception (System alerts, menus and lists: Export or Print in the PDF options sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) {
                    Button(request.action == .export ? AppLocalized("Export") : AppLocalized("Print")) { onDone(options) }
                        .accessibilityIdentifier("sheets.pdf.go")
                }
            }
        }
        .presentationDetents([.large])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.pdf")
    }

    static func title(_ scope: SheetPdfOptions.Scope) -> String {
        switch scope {
        case .workbook: AppLocalized("Whole workbook")
        case .sheet: AppLocalized("This sheet")
        case .selection: AppLocalized("Selection")
        }
    }
}

/// The `.xls` note, in U-3's style, until the first save made the `.xlsx`.
struct SheetsXlsNote: View {
    let text: String

    var body: some View {
        // A full-width strip under the bar (not a floating banner): the glyph at the first line, the text wrapping.
        HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s10) {
            Image(systemName: "info.circle.fill").senkoIcon(SenkoIconSize.control)
                .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            Text(verbatim: text)
                .senkoType(.footnote)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sheets.xlsNote.text")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SenkoSpace.s14)
        .padding(.vertical, SenkoSpace.s10)
        .background(SenkoColor.raised)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sheets.xlsNote")
    }
}
