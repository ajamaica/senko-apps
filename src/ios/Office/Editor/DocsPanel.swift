import SwiftUI

/// The body of Docs' tool panel for one of its groups (`OfficeEditorModel.shellGroups`); the shell draws the header and
/// presents it. Format: what is selected first (a picture, a chart), then font, size, run and paragraph formatting, Layout,
/// and the tools of the view that is on. Insert: the table commands while the caret is in a table, then the inserts.
/// Styles: the style gallery. Review: comments and tracked changes.
struct DocsPanel: View {
    @Bindable var model: OfficeEditorModel
    let group: String
    /// The Insert › Table picker (SPEC.md "Table editing" rule 7): 1–20 × 1–10, 3 × 3 at first.
    @State private var choosingTable = false
    @State private var tableRows = 3
    @State private var tableColumns = 3

    /// The controls, shared with the ribbon (OfficeFormatControls).
    private var controls: OfficeFormatControls { OfficeFormatControls(model: model, choosingTable: $choosingTable) }

    private func item(_ item: OfficeFormatControls.Item) -> some View {
        controls.view(item, style: .sheet)
    }

    var body: some View {
        ScrollView {
            Group {
                switch group {
                case "insert": insert
                case "styles": styles
                case "review": OfficeToolGrid(model: model, tools: model.tools(.review)).accessibilityIdentifier("office.tools.review")
                default: format
                }
            }
            .padding(.horizontal, SenkoSpace.s16)
            .padding(.bottom, SenkoSpace.s24)
        }
        // Each group starts at its top.
        .id(group)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("office.docs.panel")
    }

    // MARK: Format

    private var format: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s14) {
            if let title = model.contextTitle { section(Text(title), "context", model.tools(.context)) }
            HStack(spacing: SenkoSpace.s10) {
                item(.font)
                item(.size)
            }
            HStack(spacing: SenkoSpace.s6) {
                ForEach([OfficeFormatControls.Item.bold, .italic, .underline, .strike, .superscript, .subscript], id: \.self, content: item)
            }
            HStack(spacing: SenkoSpace.s10) {
                item(.highlight)
                item(.color)
                item(.clear)
            }
            HStack(spacing: SenkoSpace.s6) {
                ForEach([OfficeFormatControls.Item.alignLeft, .alignCenter, .alignRight, .justify], id: \.self, content: item)
            }
            HStack(spacing: SenkoSpace.s6) {
                item(.bullets)
                item(.numbering)
                Spacer(minLength: SenkoSpace.s8)
                item(.outdent)
                item(.indent)
            }
            OfficeToolGrid(model: model, tools: model.tools(.home))
            section(Text("Layout"), "layout", model.tools(.layout))
            section(Text("View"), "view", model.viewOptions)
        }
    }

    /// A titled grid of tools; nothing without tools.
    @ViewBuilder private func section(_ title: Text, _ id: String, _ tools: [DocsEditorTool]) -> some View {
        if !tools.isEmpty {
            title.senkoType(.headline).foregroundStyle(SenkoColor.ink)
                .accessibilityAddTraits(.isHeader)
            OfficeToolGrid(model: model, tools: tools)
                .accessibilityIdentifier("office.tools.\(id)")
        }
    }

    // MARK: Insert

    private var insert: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s12) {
            // The Table tab's commands show here while the caret is in a table (the ribbon has them as its Table tab):
            // first, since they are what the caret's place calls for and the list below is long.
            if model.tableTabAvailable {
                Text("Table").senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: SenkoSpace.s10)], spacing: SenkoSpace.s10) {
                    ForEach(OfficeEditorModel.TableCommand.allCases, id: \.self) { item(.table($0)) }
                    ForEach(model.tools(.table)) { OfficeToolCell(model: model, tool: $0, style: .sheet) }
                }
                .accessibilityIdentifier("office.insert.table")
                Text("Insert").senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: SenkoSpace.s10)], spacing: SenkoSpace.s10) {
                ForEach(OfficeFormatControls.groups(.insert, model: model)[0], id: \.self, content: item)
            }
            if choosingTable {
                OfficeFormatControls.tablePicker(rows: $tableRows, columns: $tableColumns) {
                    choosingTable = false
                    model.insertTable(rows: tableRows, columns: tableColumns)
                }
            }
            OfficeToolGrid(model: model, tools: model.tools(.insert))
        }
    }

    // MARK: Styles

    private var styles: some View {
        VStack(spacing: SenkoSpace.s8) {
            ForEach(OfficeFormatControls.groups(.styles, model: model)[0], id: \.self, content: item)
        }
    }
}
