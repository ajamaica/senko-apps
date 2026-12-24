import SwiftUI

/// The "Home ▾" formatting sheet (design spec §6): font, size, B I U S,
/// superscript and subscript, highlight, font color, clear formatting,
/// alignment and indent on the Home tab, pictures and page breaks on Insert,
/// and the style gallery on Styles. The page stays tappable behind it.
struct OfficeFormatSheet: View {
    @Bindable var model: OfficeEditorModel
    /// A sheet over the page, or the side panel beside it (plan ruling 8).
    var presentation: Presentation = .sheet
    /// The open tab. The editor holds it, so it goes with Format between the sheet and the panel
    /// (a rotation or an unfold) and starts on Home at each new opening, as Android's formatTab.
    @Binding var tab: Tab

    enum Presentation { case sheet, panel }
    /// The Insert › Table picker (SPEC.md "Table editing" rule 7): 1–20 × 1–10, 3 × 3 at first.
    @State private var choosingTable = false
    @State private var tableRows = 3
    @State private var tableColumns = 3

    enum Tab: String, CaseIterable, Identifiable {
        case home = "Home"
        case insert = "Insert"
        case styles = "Styles"
        /// Review, Layout, View and the contextual tools.
        case more = "More"
        var id: String { rawValue }

        /// The tab's name in the user's language. Home is Word's ribbon tab ("Start" in German),
        /// a different word from the app's Home screen, so it has its own key.
        var title: String {
            switch self {
            case .home: AppLocalized("Home (Format tab)")
            case .insert: AppLocalized("Insert")
            case .styles: AppLocalized("Styles")
            case .more: AppLocalized("More")
            }
        }
    }

    /// The controls, shared with the ribbon (OfficeFormatControls).
    private var controls: OfficeFormatControls { OfficeFormatControls(model: model, choosingTable: $choosingTable) }

    private func item(_ item: OfficeFormatControls.Item) -> some View {
        controls.view(item, style: .sheet)
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            ScrollView {
                switch tab {
                case .home: homeTab
                case .insert: insertTab
                case .styles: stylesTab
                case .more: OfficeToolSections(model: model)
                }
            }
        }
        .padding(.top, 16)
        .padding(.horizontal, 16)
        // The panel fills its column's height; the sheet sizes to its detent.
        .frame(maxHeight: presentation == .panel ? .infinity : nil, alignment: .top)
        .background(Color(OfficeChrome.chromeBar).ignoresSafeArea())
        // Follows the system with WordCraft (D2); light with the old editor (the Debug fallback).
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(presentation == .panel ? "office.format.panel" : "office.format.sheet")
    }

    /// The tabs beside the header's buttons when their labels fit there, else on a row of their own
    /// above them (as Android's two-row header, Phase 5 ruling 10): "Formatvorlagen" or "Вставка"
    /// beside four buttons would be cut at phone width (Task 6, Review Focus 2).
    private var header: some View {
        SenkoPanelHeader { tabPicker } actions: { headerButtons }
    }

    private var tabPicker: some View {
        OfficeFormatTabPicker(tab: $tab)
    }

    @ViewBuilder private var headerButtons: some View {
        // Ask Senko: the sheet steps aside, then the panel opens with the text selection on its chip (OfficeEditorView).
        // The id is Draft with Senko's, which the UI tests key on.
        SenkoIconButton(label: Text("Ask Senko"), action: { model.requestAsk(withSelection: true) }) {
            SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember)
        }
        .accessibilityIdentifier("office.format.draft")
        SenkoIconButton("arrow.uturn.backward", label: "Undo", tone: .ember) { model.perform(.undo) }
            .disabled(!model.canUndo)
        SenkoIconButton("arrow.uturn.forward", label: "Redo", tone: .ember) { model.perform(.redo) }
            .disabled(!model.canRedo)
        SenkoCloseButton { model.showingFormat = false }
            .accessibilityIdentifier("office.format.close")
    }

    // MARK: Home

    private var homeTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                item(.font)
                item(.size)
            }
            HStack(spacing: 6) {
                ForEach([OfficeFormatControls.Item.bold, .italic, .underline, .strike, .superscript, .subscript], id: \.self, content: item)
            }
            HStack(spacing: 10) {
                item(.highlight)
                item(.color)
                item(.clear)
            }
            HStack(spacing: 6) {
                ForEach([OfficeFormatControls.Item.alignLeft, .alignCenter, .alignRight, .justify], id: \.self, content: item)
            }
            HStack(spacing: 6) {
                item(.bullets)
                item(.numbering)
                Spacer(minLength: 8)
                item(.outdent)
                item(.indent)
            }
            OfficeToolGrid(model: model, tools: model.tools(.home))
        }
        .padding(.bottom, 24)
    }

    // MARK: Insert

    private var insertTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The Table tab's commands show here while the caret is in a table (the ribbon has them as its Table tab):
            // first, since they are what the caret's place calls for and the list below is long.
            if model.tableTabAvailable {
                Text("Table").senkoType(.headline).foregroundStyle(SenkoColor.ink)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(OfficeEditorModel.TableCommand.allCases, id: \.self) { item(.table($0)) }
                    ForEach(model.tools(.table)) { OfficeToolCell(model: model, tool: $0, style: .sheet) }
                }
                .accessibilityIdentifier("office.insert.table")
                Text("Insert").senkoType(.headline).foregroundStyle(SenkoColor.ink)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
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
        .padding(.bottom, 24)
    }

    // MARK: Styles

    private var stylesTab: some View {
        VStack(spacing: 8) {
            ForEach(OfficeFormatControls.groups(.styles, model: model)[0], id: \.self, content: item)
        }
        .padding(.bottom, 24)
    }
}

/// The sheet's tabs as a segmented control whose segments are as wide as their names: with four tabs, equal
/// segments would cut a long name ("Formatvorlagen") at phone width.
private struct OfficeFormatTabPicker: UIViewRepresentable {
    @Binding var tab: OfficeFormatSheet.Tab

    func makeCoordinator() -> Coordinator { Coordinator(tab: $tab) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: OfficeFormatSheet.Tab.allCases.map(\.title))
        control.apportionsSegmentWidthsByContent = true
        control.accessibilityIdentifier = "office.format.tab"
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.tab = $tab
        for (index, tab) in OfficeFormatSheet.Tab.allCases.enumerated() where control.titleForSegment(at: index) != tab.title {
            control.setTitle(tab.title, forSegmentAt: index)
        }
        control.selectedSegmentIndex = OfficeFormatSheet.Tab.allCases.firstIndex(of: tab) ?? 0
    }

    /// Its own width beside the header's buttons; the whole row when it has one to itself.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        let own = uiView.intrinsicContentSize
        return CGSize(width: proposal.width.map { $0.isFinite ? max($0, 1) : own.width } ?? own.width, height: own.height)
    }

    final class Coordinator: NSObject {
        var tab: Binding<OfficeFormatSheet.Tab>

        init(tab: Binding<OfficeFormatSheet.Tab>) { self.tab = tab }

        @objc func changed(_ control: UISegmentedControl) {
            let tabs = OfficeFormatSheet.Tab.allCases
            if tabs.indices.contains(control.selectedSegmentIndex) { tab.wrappedValue = tabs[control.selectedSegmentIndex] }
        }
    }
}
