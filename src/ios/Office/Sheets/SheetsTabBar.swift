import SwiftUI

/// Sheet tabs: a colour dot for a tab colour, the selected tab as a pill; hidden sheets behind a
/// button with their count; very hidden sheets never. A long press (or a secondary click) on a
/// tab opens Rename, Duplicate, Move Left, Move Right, Hide and Delete (a hidden sheet: Unhide);
/// + adds a sheet, and its menu unhides one. A CSV holds one sheet: Add, Duplicate and Unhide
/// are off there.
struct SheetsTabBar: View {
    @Bindable var model: SheetsDocumentModel
    let onRename: (Int) -> Void
    let onDelete: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs, id: \.index) { tab in
                        button(tab.index, tab.info)
                    }
                }
                .padding(.horizontal, 12)
            }
            if !model.hiddenSheets.isEmpty {
                Menu {
                    ForEach(model.hiddenSheets, id: \.index) { tab in
                        Button(tab.info.name) { model.show(sheet: tab.index) }
                    }
                } label: {
                    Label("\(model.hiddenSheets.count) Hidden", systemImage: "eye.slash")
                        .senkoType(.footnote, emphasis: true)
                        .foregroundStyle(SenkoColor.secondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("sheets.hiddenSheets")
            }
            addButton
                .padding(.trailing, 8)
        }
        .frame(minHeight: OfficeShellMetrics.strip)
        .background(SenkoColor.paper)
    }

    /// The visible tabs, plus a hidden sheet while it shows.
    private var tabs: [(index: Int, info: SheetInfo)] {
        var tabs = model.visibleSheets
        if !tabs.contains(where: { $0.index == model.sheet }), model.sheets.indices.contains(model.sheet) {
            tabs.append((model.sheet, model.sheets[model.sheet]))
        }
        return tabs
    }

    /// + adds a sheet after the shown one; with hidden sheets, its menu offers Unhide › each.
    @ViewBuilder private var addButton: some View {
        let label = Image(systemName: "plus")
            .senkoIcon(SenkoIconSize.control, weight: .medium)
            .foregroundStyle(model.canAddSheets ? SenkoColor.ink : SenkoColor.secondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        if model.oneSheetOnly {
            Menu {
                Button {} label: {
                    Text("Add Sheet")
                    Text(SheetsOneSheetRule.note)
                }
                .disabled(true)
            } label: { label }
            .accessibilityLabel("Add Sheet")
            .accessibilityHint(SheetsOneSheetRule.note)
            .accessibilityIdentifier("sheets.addSheet")
        } else if model.hiddenSheets.isEmpty {
            Button { model.addSheet() } label: { label }
                .buttonStyle(.plain)
                .disabled(!model.canAddSheets)
                .accessibilityLabel("Add Sheet")
                .accessibilityIdentifier("sheets.addSheet")
        } else {
            Menu {
                Button { model.addSheet() } label: { Label("Add Sheet", systemImage: "plus") }
                    .disabled(!model.canAddSheets)
                Menu {
                    ForEach(model.hiddenSheets, id: \.index) { tab in
                        Button(tab.info.name) { model.unhideSheet(tab.index) }
                            .disabled(!model.canUnhideSheet(tab.index))
                    }
                } label: { Label("Unhide", systemImage: "eye") }
            } label: { label } primaryAction: {
                model.addSheet()
            }
            .accessibilityLabel("Add Sheet")
            .accessibilityHint("Hold for more, such as Unhide.")
            .accessibilityIdentifier("sheets.addSheet")
        }
    }

    private func button(_ index: Int, _ info: SheetInfo) -> some View {
        let selected = index == model.sheet
        return Button { model.show(sheet: index) } label: {
            HStack(spacing: 6) {
                if let color = info.tabColor {
                    Circle()
                        .fill(Color(uiColor: UIColor(sheet: color)))
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                Text(info.name)
                    .senkoType(.body, emphasis: selected)
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? SenkoColor.ink : SenkoColor.secondary)
            .padding(.horizontal, SenkoSpace.s14)
            .frame(minHeight: 36)
            .background {
                if selected {
                    Capsule().fill(SenkoColor.surface)
                        .overlay(Capsule().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { tabMenu(index, info) }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("sheets.tab.\(info.name)")
    }

    /// The tab's menu. A hidden sheet offers only Unhide (GridCraft won't delete or move it while
    /// it is the one other sheet).
    @ViewBuilder private func tabMenu(_ index: Int, _ info: SheetInfo) -> some View {
        if info.visibility != .visible {
            Button { model.unhideSheet(index) } label: { label("Unhide", "eye", note: model.oneSheetOnly) }
                .disabled(!model.canUnhideSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.unhide")
        } else {
            Button { onRename(index) } label: { Label("Rename", systemImage: "pencil") }
                .disabled(!model.acceptsInput)
                .accessibilityIdentifier("sheets.tabMenu.rename")
            Button { model.duplicateSheet(index) } label: { label("Duplicate", "plus.square.on.square", note: model.oneSheetOnly) }
                .disabled(!model.canDuplicateSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.duplicate")
            Button { model.moveSheet(index, by: -1) } label: { Label("Move Earlier", systemImage: "arrow.backward") }
                .disabled(model.moveTarget(index, by: -1) == nil)
                .accessibilityIdentifier("sheets.tabMenu.moveLeft")
            Button { model.moveSheet(index, by: 1) } label: { Label("Move Later", systemImage: "arrow.forward") }
                .disabled(model.moveTarget(index, by: 1) == nil)
                .accessibilityIdentifier("sheets.tabMenu.moveRight")
            Button { model.hideSheet(index) } label: { Label("Hide", systemImage: "eye.slash") }
                .disabled(!model.canHideSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.hide")
            Divider()
            Button(role: .destructive) { onDelete(index) } label: { Label("Delete", systemImage: "trash") }
                .disabled(!model.canDeleteSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.delete")
        }
    }

    /// A menu item with the CSV note under it when the one-sheet rule turns it off.
    private func label(_ title: LocalizedStringKey, _ image: String, note: Bool) -> some View {
        Label {
            Text(title)
            if note { Text(SheetsOneSheetRule.note) }
        } icon: { Image(systemName: image) }
    }
}

/// Renames a sheet: the field starts with the name; the engine's refusal shows under it and the
/// sheet stays open. An empty field is refused here.
struct SheetsRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var problem: String?
    @State private var working = false
    @FocusState private var focused: Bool
    let onRename: (String) async -> String?

    init(name: String, onRename: @escaping (String) async -> String?) {
        _name = State(initialValue: name)
        self.onRename = onRename
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Sheet Name", text: $name)
                        .focused($focused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(save)
                        .onChange(of: name) { _, _ in problem = nil }
                        .accessibilityIdentifier("sheets.renameSheet.field")
                } footer: {
                    if let problem {
                        Text(problem)
                            .foregroundStyle(SenkoColor.ember)
                            .accessibilityIdentifier("sheets.renameSheet.problem")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text("Rename Sheet"))
            .toolbar {
                // style: exception (System alerts, menus and lists: Cancel in the Rename Sheet dialog's own navigation bar, not the editor's)
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("sheets.renameSheet.cancel")
                }
                // style: exception (System alerts, menus and lists: Rename in the Rename Sheet dialog's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rename", action: save)
                        .disabled(name.isEmpty || working)
                        .accessibilityIdentifier("sheets.renameSheet.save")
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }

    private func save() {
        guard !working else { return }
        guard !name.isEmpty else {
            problem = AppLocalized("Enter a name for the sheet.")
            return
        }
        working = true
        Task {
            let refusal = await onRename(name)
            working = false
            if let refusal {
                problem = refusal
            } else {
                dismiss()
            }
        }
    }
}
