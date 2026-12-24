import SwiftUI
import UIKit

// The Analyze tools' screens on the Sheets editor (GridCraft v0.20.0): Quick Analysis totals, Pick from
// List, a chart's data range, Move Cells, Outline, Solver and "Replace the data?".
// Android: SheetsToolsUi.kt.

/// The tools' sheets and prompts. The editor hosts them (`level` 0); the phone's tools sheet hosts them
/// while it is up (`level` 1), since the editor can't present over its own sheet.
struct SheetsToolsPresentations: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    let level: Int
    var editCopy: () async -> Void = {}
    /// What a sheet chose, run once it has gone (U-3's prompt or a refusal may show then).
    @State private var pending: (@MainActor () -> Void)?

    private var active: Bool { (model.tools.hostedBySheet ? 1 : 0) == level && !model.closing }

    private func item<T>(_ keyPath: ReferenceWritableKeyPath<SheetsDocumentModel, T?>) -> Binding<T?> {
        Binding(get: { active ? model[keyPath: keyPath] : nil }, set: { if active { model[keyPath: keyPath] = $0 } })
    }

    private func runPending() {
        let action = pending
        pending = nil
        action?()
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: item(\.tools.totals), onDismiss: runPending) { request in
                SheetsTotalsSheet(request: request) { function, direction in
                    pending = { model.addTotal(request, function, direction) }
                    model.tools.totals = nil
                }
            }
            .sheet(item: item(\.tools.pickList), onDismiss: runPending) { request in
                SheetsPickListSheet(model: model, request: request) { picked in
                    pending = { model.pick(picked, for: request) }
                    model.tools.pickList = nil
                }
            }
            .sheet(item: item(\.tools.chartRange), onDismiss: runPending) { request in
                SheetsChartRangeSheet { range in
                    pending = { model.setChartRange(request, range) }
                    model.tools.chartRange = nil
                }
            }
            .sheet(item: item(\.tools.move), onDismiss: runPending) { request in
                SheetsMoveSheet(request: request) { cell in
                    pending = { model.move(request.source, to: cell) }
                    model.tools.move = nil
                } onDrag: {
                    pending = { model.startMoving() }
                    model.tools.move = nil
                }
            }
            .sheet(isPresented: Binding(get: { active && model.tools.outlineOpen }, set: { if !$0, active { model.tools.outlineOpen = false } })) {
                SheetsOutlineSheet(model: model)
                    .modifier(SheetsPromptHost(model: model, editCopy: editCopy))
            }
            .sheet(isPresented: Binding(get: { active && model.tools.solver != nil }, set: { if !$0, active { model.closeSolver() } })) {
                SheetsSolverSheet(model: model)
                    .modifier(SheetsPromptHost(model: model, editCopy: editCopy))
                    .modifier(SheetsToolReplacePrompt(model: model, active: true))
            }
            .modifier(SheetsToolReplacePrompt(model: model, active: active && model.tools.solver == nil && !model.tools.outlineOpen
                                              && (level == 1 || model.promptHosts == 0)))
    }
}

/// "Replace the data?": a tool would write over cells holding data (`would_overwrite`).
struct SheetsToolReplacePrompt: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    let active: Bool

    func body(content: Content) -> some View {
        content.alert(AppLocalized("Replace the data?"), isPresented: Binding(get: { active && model.tools.replace != nil },
                                                                              set: { if !$0, active { model.cancelToolReplace() } }),
                      presenting: model.tools.replace) { replace in
            Button(AppLocalized("Replace"), role: .destructive) { model.confirmToolReplace(replace) }
                .accessibilityIdentifier("sheets.tools.replace")
            Button("Cancel", role: .cancel) { model.cancelToolReplace() }
        } message: { _ in
            Text(SheetTools.message(.replace, engine: ""))
        }
    }
}

/// A row that picks one of a few choices: its icon, its name and a tick on the chosen one.
private struct SheetsChoiceRow: View {
    let title: String
    let symbol: String
    let chosen: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: SenkoSpace.s12) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember).frame(width: 28)
                Text(title).foregroundStyle(SenkoColor.ink)
                Spacer()
                if chosen { Image(systemName: "checkmark").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// Quick Analysis › Totals: the function and whether each column or each row is totalled.
struct SheetsTotalsSheet: View {
    let request: SheetsTotalsRequest
    let onAdd: (SheetTools.Total, SheetTools.Direction) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var function = SheetTools.Total.sum
    @State private var direction = SheetTools.Direction.columns

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(AppLocalized("Total"), selection: $direction) {
                        ForEach(SheetTools.Direction.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("sheets.totals.direction")
                } header: {
                    Text(AppLocalized("Total"))
                } footer: {
                    Text(String(format: AppLocalized("Adds formulas beside %@."), request.range))
                }
                Section(AppLocalized("Function")) {
                    ForEach(SheetTools.Total.allCases) { total in
                        SheetsChoiceRow(title: total.title, symbol: total.symbol, chosen: total == function,
                                        id: "sheets.totals." + total.rawValue) { function = total }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("Totals")))
            .senkoQuickEditBar(onCancel: { dismiss() }, onConfirm: { onAdd(function, direction) })
        }
        .presentationDetents([.large])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.totals")
    }
}

/// Pick from List: a cell's list validation entries, with a search over them; a tap enters one.
struct SheetsPickListSheet: View {
    @Bindable var model: SheetsDocumentModel
    let request: SheetsPickListRequest
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    /// The entries now (a search replaces them in the model's request).
    private var current: SheetsPickListRequest { model.tools.pickList.flatMap { $0.id == request.id ? $0 : nil } ?? request }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(current.items.enumerated()), id: \.offset) { index, entry in
                        Button { onPick(entry) } label: {
                            HStack(spacing: SenkoSpace.s12) {
                                Image(systemName: "text.cursor").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember).frame(width: 28)
                                Text(verbatim: entry).foregroundStyle(SenkoColor.ink)
                                Spacer()
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sheets.pickList.item.\(index)")
                    }
                    if current.items.isEmpty {
                        Text(AppLocalized("No entries match.")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                            .accessibilityIdentifier("sheets.pickList.empty")
                    }
                } footer: {
                    if current.truncated { Text(AppLocalized("The list is long. Search to find more entries.")) }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(AppLocalized("Search the list")))
            .onChange(of: search) { _, text in model.searchPickList(text) }
            .senkoNavigationTitle(Text(String(format: AppLocalized("Pick for %@"), request.cell.a1)))
            .senkoSheetClose("Cancel", accessibilityID: "sheets.pickList.cancel") { dismiss() }
        }
        .presentationDetents([.large])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.pickList")
    }
}

/// A chart's Data Range: the block its series' values come from.
struct SheetsChartRangeSheet: View {
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var range = ""
    @FocusState private var focused: Bool

    private var trimmed: String { range.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(AppLocalized("Range, such as B2:C9"), text: $range)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keepsLeftToRight()
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { if !trimmed.isEmpty { onSave(trimmed) } }
                        .accessibilityIdentifier("sheets.chartRange.field")
                } footer: {
                    Text(AppLocalized("The cells the chart’s values come from: one column or row for each series, on the data’s sheet."))
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("Data Range")))
            .senkoQuickEditBar(confirmDisabled: trimmed.isEmpty, onCancel: { dismiss() }, onConfirm: { onSave(trimmed) })
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.chartRange")
    }
}

/// Move Cells: a destination for the block's top-left cell, or a drag on the sheet.
struct SheetsMoveSheet: View {
    let request: SheetsMoveRequest
    let onMove: (SheetCell) -> Void
    let onDrag: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var destination = ""
    @FocusState private var focused: Bool

    private var target: SheetCell? { SheetTools.destination(destination) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(AppLocalized("Top-left cell, such as D5"), text: $destination)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keepsLeftToRight()
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { if let target { onMove(target) } }
                        .accessibilityIdentifier("sheets.move.field")
                } header: {
                    Text(AppLocalized("Move to"))
                } footer: {
                    Text(String(format: AppLocalized("Moves %@. Formulas that read these cells follow them."), SheetSelection.a1(request.source)))
                }
                Section {
                    Button(action: onDrag) { Label(AppLocalized("Drag on the Sheet"), systemImage: "hand.draw") }
                        .accessibilityIdentifier("sheets.move.drag")
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("Move Cells")))
            .senkoQuickEditBar(confirmDisabled: target == nil, onCancel: { dismiss() }, onConfirm: { if let target { onMove(target) } })
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.move")
    }
}

/// Outline: group and ungroup the selection's rows or columns, collapse and expand them, show a level,
/// and where the summary lines sit. Each is one undo step; the sheet stays up.
struct SheetsOutlineSheet: View {
    @Bindable var model: SheetsDocumentModel

    var body: some View {
        NavigationStack {
            Form {
                ForEach(SheetTools.Axis.allCases) { axis in
                    Section {
                        Button { model.group(axis) } label: { Label(AppLocalized("Group"), systemImage: "rectangle.3.group") }
                            .accessibilityIdentifier("sheets.outline.group.\(axis.rawValue)")
                        Button { model.ungroup(axis) } label: { Label(AppLocalized("Ungroup"), systemImage: "rectangle.dashed") }
                            .accessibilityIdentifier("sheets.outline.ungroup.\(axis.rawValue)")
                        Button { model.setDetail(axis, shown: false) } label: { Label(AppLocalized("Hide Detail"), systemImage: "minus.square") }
                            .accessibilityIdentifier("sheets.outline.hide.\(axis.rawValue)")
                        Button { model.setDetail(axis, shown: true) } label: { Label(AppLocalized("Show Detail"), systemImage: "plus.square") }
                            .accessibilityIdentifier("sheets.outline.show.\(axis.rawValue)")
                        let levels = SheetTools.levels(deepest(axis))
                        if !levels.isEmpty {
                            LabeledContent(AppLocalized("Show Level")) {
                                HStack(spacing: SenkoSpace.s8) {
                                    ForEach(levels, id: \.self) { level in
                                        Button { model.showLevel(axis, level) } label: {
                                            Text(verbatim: "\(level)").senkoType(.body, emphasis: true).monospacedDigit()
                                                .frame(minWidth: 36, minHeight: 36)
                                                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(format: AppLocalized("Level %lld"), level))
                                        .accessibilityIdentifier("sheets.outline.level.\(axis.rawValue).\(level)")
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(axis.title)
                    } footer: {
                        Text(axis == .rows ? String(format: AppLocalized("Rows %@"), model.currentSelection.rowsA1)
                            : String(format: AppLocalized("Columns %@"), model.currentSelection.columnsA1))
                    }
                }
                if let outline = model.outline {
                    Section(AppLocalized("Summary Lines")) {
                        Toggle(AppLocalized("Summary Rows Below"), isOn: Binding(get: { outline.summaryBelow }, set: { model.setSummary(below: $0) }))
                            .accessibilityIdentifier("sheets.outline.summaryBelow")
                        Toggle(AppLocalized("Summary Columns to the Right"), isOn: Binding(get: { outline.summaryRight }, set: { model.setSummary(right: $0) }))
                            .accessibilityIdentifier("sheets.outline.summaryRight")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .disabled(!model.acceptsInput)
            .senkoNavigationTitle(Text(AppLocalized("Outline")))
            .senkoSheetClose("Done", accessibilityID: "sheets.outline.close") { model.tools.outlineOpen = false }
        }
        .presentationDetents([.large])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.outline")
    }

    private func deepest(_ axis: SheetTools.Axis) -> Int {
        guard let outline = model.outline else { return 0 }
        return axis == .rows ? outline.rows : outline.cols
    }
}

/// Solver: the objective, the variable cells, the constraints and the method; Solve writes the solution
/// into the variable cells. The model can be saved to cells, loaded from them and reset.
struct SheetsSolverSheet: View {
    @Bindable var model: SheetsDocumentModel
    @State private var form = SheetTools.SolverModel()
    @State private var modelCell = ""
    @State private var loaded: UUID?

    private var request: SheetsSolverRequest? { model.tools.solver }
    private var busy: Bool { request?.busy ?? false }
    private var cell: String { modelCell.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLocalized("Objective")) {
                    reference(AppLocalized("Objective cell, such as B10"), text: $form.objective, id: "sheets.solver.objective")
                    Picker(AppLocalized("Goal"), selection: $form.goal) {
                        ForEach(SheetTools.SolverModel.Goal.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("sheets.solver.goal")
                    if form.goal == .value {
                        TextField(AppLocalized("Value"), text: $form.value)
                            .keyboardType(.numbersAndPunctuation).keepsLeftToRight()
                            .accessibilityIdentifier("sheets.solver.value")
                    }
                }
                Section(AppLocalized("Variable Cells")) {
                    reference(AppLocalized("Cells to change, such as B2:B4"), text: $form.variables, id: "sheets.solver.variables")
                }
                Section {
                    ForEach(form.constraints.indices, id: \.self) { index in
                        HStack(spacing: SenkoSpace.s8) {
                            reference(AppLocalized("Constraint"), capitals: false, text: Binding(get: { form.constraints.indices.contains(index) ? form.constraints[index] : "" },
                                                                                set: { if form.constraints.indices.contains(index) { form.constraints[index] = $0 } }),
                                      id: "sheets.solver.constraint.\(index)")
                            Button { form.constraints.remove(at: index) } label: {
                                Image(systemName: "minus.circle").senkoIcon(SenkoIconSize.control).frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(SenkoColor.error)
                            .accessibilityLabel(AppLocalized("Remove Constraint"))
                            .accessibilityIdentifier("sheets.solver.removeConstraint.\(index)")
                        }
                    }
                    Button { form.constraints.append("") } label: { Label(AppLocalized("Add Constraint"), systemImage: "plus.circle") }
                        .accessibilityIdentifier("sheets.solver.addConstraint")
                } header: {
                    Text(AppLocalized("Constraints"))
                } footer: {
                    Text(AppLocalized("One per line, such as B5 <= 10 or B2 >= 0. Write B2 int for a whole number."))
                }
                Section {
                    Picker(AppLocalized("Method"), selection: $form.method) {
                        ForEach(SheetTools.SolverModel.Method.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("sheets.solver.method")
                }
                Section {
                    Button { model.solve(form) } label: { Label(AppLocalized("Solve"), systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.senko(.primary))
                        .labelStyle(SenkoActionLabelStyle())
                        .senkoLoading(busy)
                        .disabled(!form.isComplete)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .accessibilityIdentifier("sheets.solver.solve")
                } footer: {
                    VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                        if let outcome = request?.outcome {
                            Text(outcome.message).foregroundStyle(outcome.solved ? SenkoColor.ink : SenkoColor.error)
                                .accessibilityIdentifier("sheets.solver.outcome")
                            if let objective = outcome.objective, outcome.solved {
                                Text(String(format: AppLocalized("Objective: %@"), objective.formatted(.number.precision(.significantDigits(1...10)))))
                                    .accessibilityIdentifier("sheets.solver.objectiveValue")
                            }
                        }
                        if let problem = request?.problem {
                            Text(verbatim: problem).foregroundStyle(SenkoColor.error).accessibilityIdentifier("sheets.solver.problem")
                        }
                    }
                }
                if request?.outcome?.solved == true {
                    Section {
                        Button { model.solverReport() } label: { Label(AppLocalized("Answer Report"), systemImage: "doc.text") }
                            .accessibilityIdentifier("sheets.solver.report")
                    }
                }
                Section {
                    reference(AppLocalized("First cell, such as H1"), text: $modelCell, id: "sheets.solver.modelCell")
                    Button { model.saveSolverModel(to: cell) } label: { Label(AppLocalized("Save Model to Cells"), systemImage: "square.and.arrow.down") }
                        .disabled(cell.isEmpty)
                        .accessibilityIdentifier("sheets.solver.save")
                    Button { model.loadSolverModel(from: cell) } label: { Label(AppLocalized("Load Model from Cells"), systemImage: "square.and.arrow.up") }
                        .disabled(cell.isEmpty)
                        .accessibilityIdentifier("sheets.solver.load")
                    Button(role: .destructive) { model.resetSolver() } label: { Label(AppLocalized("Reset Model"), systemImage: "arrow.counterclockwise") }
                        .accessibilityIdentifier("sheets.solver.reset")
                } header: {
                    Text(AppLocalized("Model"))
                } footer: {
                    if let note = request?.note { Text(verbatim: note).accessibilityIdentifier("sheets.solver.note") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .disabled(busy)
            .senkoNavigationTitle(Text(AppLocalized("Solver")))
            .senkoSheetClose("Done", accessibilityID: "sheets.solver.close") { model.closeSolver() }
            .onAppear(perform: load)
            // Load Model and Reset put the sheet's model in the form.
            .onChange(of: request?.model) { _, next in if let next, next != form { form = next } }
        }
        .presentationDetents([.large])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.solver")
    }

    private func load() {
        guard let request, loaded != request.id else { return }
        loaded = request.id
        form = request.model
    }

    private func reference(_ prompt: String, capitals: Bool = true, text: Binding<String>, id: String) -> some View {
        TextField(prompt, text: text)
            .textInputAutocapitalization(capitals ? .characters : .never)
            .autocorrectionDisabled()
            .keepsLeftToRight()
            .accessibilityIdentifier(id)
    }
}
