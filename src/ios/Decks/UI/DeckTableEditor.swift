import SwiftUI
struct DeckTableEditor: View {
    @Bindable var model: DeckModel
    @State private var rangeMode = false
    @State private var anchor = [0, 0]
    @State private var end = [0, 0]
    @State private var choosingEnd = false
    private var from: DeckValue { .array(anchor.map { .number(Double($0)) }) }
    private var to: DeckValue { .array(end.map { .number(Double($0)) }) }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        SenkoChip("Select range", systemImage: "rectangle.dashed", isSelected: rangeMode) { rangeMode.toggle() }
                            .onChange(of: rangeMode) { choosingEnd = false }
                        Button("Merge", systemImage: "rectangle.compress.vertical") { run("table.merge", ["from": from, "to": to]) }.disabled(!rangeMode)
                        Button("Split", systemImage: "rectangle.split.2x1") { run("table.split", ["cell": from]) }
                        Menu {
                            Button("Insert row above") { run("table.insertRowAbove", ["row": .number(Double(anchor[0]))]) }
                            Button("Insert row below") { run("table.insertRowBelow", ["row": .number(Double(anchor[0]))]) }
                            Button("Insert column left") { run("table.insertColumnLeft", ["col": .number(Double(anchor[1]))]) }
                            Button("Insert column right") { run("table.insertColumnRight", ["col": .number(Double(anchor[1]))]) }
                            Button("Delete row", role: .destructive) { run("table.deleteRow", ["row": .number(Double(anchor[0]))]) }
                            Button("Delete column", role: .destructive) { run("table.deleteColumn", ["col": .number(Double(anchor[1]))]) }
                        } label: { Label("Rows and columns", systemImage: "tablecells") }
                        .menuStyle(.button)
                    }.buttonStyle(.senko(.secondary, emberLabel: true)).frame(minHeight: 56).padding(.horizontal, SenkoSpace.s12).disabled(model.busy)
                }
                Text(rangeMode ? AppLocalized("Tap a starting cell, then another cell to extend the range.") : AppLocalized("Tap a cell to edit its text.")).senkoType(.caption).foregroundStyle(SenkoColor.secondary).padding(SenkoSpace.s12)
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(model.tableData["rows"].array.enumerated()), id: \.offset) { row, data in
                            LazyHStack(spacing: 1) {
                                Text("\(row + 1)").frame(width: 36, height: 52)
                                ForEach(Array(data["cells"].array.enumerated()), id: \.offset) { column, cell in
                                    Button {
                                        if rangeMode {
                                            if choosingEnd { end = [row, column] } else { anchor = [row, column]; end = anchor }; choosingEnd.toggle()
                                            run("table.selectCells", ["from": from, "to": to])
                                        } else {
                                            anchor = [row, column]; end = anchor
                                            Task { await model.beginText(["id": model.tableData["id"], "cell": .array([.number(Double(row)), .number(Double(column))])]) }
                                        }
                                    } label: {
                                        Text(cell["covered"].flag ? AppLocalized("Merged") : cell["text"].text.isEmpty ? AppLocalized("Empty") : cell["text"].text).lineLimit(2).frame(width: 110, height: 52)
                                            .background(selected(row, column) ? SenkoColor.ember.opacity(0.15) : SenkoColor.surface)
                                    }.buttonStyle(.plain).disabled(model.busy || cell["covered"].flag)
                                        .accessibilityLabel("Row \(row + 1), column \(column + 1), \(cell["text"].text)")
                                }
                            }
                        }
                    }.padding(12)
                }
                if let error = model.error { Text(SlidesMessages.shown(error)).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.error).padding(SenkoSpace.s12) }
            // style: exception (System alerts, menus and lists: Done in the Table cells sheet's own navigation bar, not the editor's)
            }.background(SenkoColor.paper).senkoNavigationTitle(Text("Table cells")).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.tableEditing = false } } }
        }.tint(SenkoColor.ember).sheet(isPresented: $model.textEditing) { DeckTextEditor(model: model) }
            .task(id: model.state["revision"]) { await model.refreshTable() }
    }
    private func selected(_ row: Int, _ column: Int) -> Bool { row >= min(anchor[0], end[0]) && row <= max(anchor[0], end[0]) && column >= min(anchor[1], end[1]) && column <= max(anchor[1], end[1]) }
    private func run(_ id: String, _ params: [String: DeckValue]) { Task { await model.command(id, params, expected: model.tableData["revision"].number); await model.refreshTable() } }
}
