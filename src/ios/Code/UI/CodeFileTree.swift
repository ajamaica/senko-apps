import SwiftUI

/// The Files tab: Search, New file and New folder above (Go to file is in the workspace's bar) the project tree (`CodeFileTreeModel`). Tapping a file
/// opens a preview tab (pinned by a double tap in the tab strip, or an edit); rows' hold menus and swipes create, rename, move (a folder picker
/// inside the project) and delete (asks, names the entry, and says when unsaved edits go with it; it goes to the
/// engine's trash). Every change goes through the engine. Android twin: code/ui/CodeFileTree.kt.
struct CodeFileTree: View {
    let model: CodeWorkspaceModel
    /// Search in the project (`CodeSearchPane`).
    let search: () -> Void
    /// A file opened from the tree: the phone switches to the Code tab.
    let opened: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var toolsWidth: CGFloat = 0
    @State private var toolsNeeded: CGFloat = 0
    @State private var prompt: Prompt?
    @State private var name = ""
    @State private var deleting: String?
    @State private var moving: String?

    /// A name being asked for.
    private enum Prompt: Equatable {
        case newFile(String), newFolder(String), rename(String)
    }

    private var tree: CodeFileTreeModel { model.tree }

    var body: some View {
        VStack(spacing: 0) {
            toolRow
            if tree.rows.isEmpty, !model.loading {
                SenkoEmptyState(title: "No files yet", message: "Add a file or a folder to this project.",
                                symbol: "folder") { EmptyView() }
                    .accessibilityIdentifier("code.files.empty")
            } else {
                list
            }
        }
        .background(SenkoColor.paper)
        .sheet(isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            NameSheet(title: promptTitle, confirm: promptConfirm, confirmSymbol: promptSymbol, name: $name,
                      done: confirmPrompt, cancel: { prompt = nil })
        }
        .alert(deleteTitle, isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { path in
            Button("Delete", role: .destructive) {
                model.deleteEntry(path)
                deleting = nil
            }
            .accessibilityIdentifier("code.files.delete.confirm")
            Button("Cancel", role: .cancel) { deleting = nil }
                .accessibilityIdentifier("code.files.delete.cancel")
        } message: { path in
            if model.hasUnsavedTabs(under: path) {
                Text("It moves to Code’s trash. Unsaved changes will be lost.")
            } else {
                Text("It moves to Code’s trash.")
            }
        }
        .sheet(isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } })) {
            if let moving {
                CodeFolderPicker(model: model, moving: moving) { folder in
                    model.moveEntry(moving, into: folder)
                    self.moving = nil
                }
            }
        }
    }

    // MARK: Parts

    /// Search, New file and New folder: icon and label while all three fit; in a narrower Files pane (it can be dragged
    /// to 200 pt, and German or Japanese labels are long) they become compact circles with their accessibility labels,
    /// so none is cut off or scrolled out of sight. Android twin: the tool row in code/ui/CodeFileTree.kt.
    private var toolRow: some View {
        // The row sits in an overlay of a clear strip, so its own width never widens the pane: the strip's width is the
        // room there is, and a hidden copy says how much the labelled row needs.
        // The strip takes the labelled row's height (a hidden, zero-width copy: at least 60 pt, taller at large text
        // sizes, never wider than the pane), so no button is cut.
        labelledTools.padding(.vertical, 8).fixedSize().hidden().accessibilityHidden(true)
            .frame(width: 0, alignment: .leading)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolsWidth = $0 }
            .background(alignment: .leading) {
                labelledTools.padding(.horizontal, 16).padding(.vertical, 8).fixedSize().hidden().accessibilityHidden(true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolsNeeded = $0 }
            }
            .overlay(alignment: .leading) {
                if toolsCompact {
                    HStack(spacing: 8) {
                        compact("magnifyingglass", "Search", "code.files.search", action: search)
                        compact("doc.badge.plus", "New file", "code.files.newFile") { ask(.newFile("")) }
                        compact("folder.badge.plus", "New folder", "code.files.newFolder") { ask(.newFolder("")) }
                    }
                    .padding(.horizontal, 12)
                } else {
                    labelledTools.padding(.horizontal, 16)
                }
            }
            .disabled(model.session == nil)
    }

    private var toolsCompact: Bool { toolsWidth > 0 && toolsNeeded > toolsWidth }

    private var labelledTools: some View {
        HStack(spacing: 8) {
            Button(action: search) { Label("Search", systemImage: "magnifyingglass") }
                .accessibilityIdentifier("code.files.search")
            Button { ask(.newFile("")) } label: { Label("New file", systemImage: "doc.badge.plus") }
                .accessibilityIdentifier("code.files.newFile")
            Button { ask(.newFolder("")) } label: { Label("New folder", systemImage: "folder.badge.plus") }
                .accessibilityIdentifier("code.files.newFolder")
        }
        .buttonStyle(.senko(.secondary))
        .fixedSize()
    }

    private func compact(_ symbol: String, _ label: LocalizedStringKey, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SenkoCircleLabel(symbol: symbol) }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel(Text(label))
            .accessibilityIdentifier(id)
    }

    private var list: some View {
        ScrollViewReader { reader in
            List {
                ForEach(tree.rows) { row in
                    Group {
                        if row.note == .linkInPath {
                            CodeFolderLinkNote(depth: row.depth)
                        } else {
                            CodeFileRow(row: row, expanded: tree.isExpanded(row.entry.path),
                                        active: model.active?.path == row.entry.path,
                                        tap: { tap(row) },
                                        action: perform)
                        }
                    }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(SenkoColor.paper)
                        .id(row.id)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 44)
            .accessibilityIdentifier("code.files.tree")
            .onChange(of: tree.revealed) { _, path in
                guard let path else { return }
                withAnimation(reduceMotion ? nil : .default) { reader.scrollTo(path, anchor: .center) }
                tree.revealed = nil
            }
            .onAppear {
                if let path = tree.revealed { reader.scrollTo(path, anchor: .center); tree.revealed = nil }
            }
        }
    }

    // MARK: Actions

    private func tap(_ row: CodeFileTreeModel.Row) {
        if row.entry.dir {
            tree.toggle(row.entry.path)
        } else {
            Task {
                await model.open(row.entry.path, preview: true)
                if model.active?.path == row.entry.path { opened() }
            }
        }
    }

    private func perform(_ action: CodeFileAction) {
        switch action {
        case .newFile(let folder): ask(.newFile(folder))
        case .newFolder(let folder): ask(.newFolder(folder))
        case .rename(let path): ask(.rename(path))
        case .move(let path): moving = path
        case .delete(let path): deleting = path
        }
    }

    private func ask(_ next: Prompt) {
        if case .rename(let path) = next { name = (path as NSString).lastPathComponent } else { name = "" }
        prompt = next
    }

    private func confirmPrompt() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { prompt = nil }
        guard !typed.isEmpty, let prompt else { return }
        switch prompt {
        case .newFile(let folder): Task { await model.createEntry(named: typed, in: folder, dir: false) }
        case .newFolder(let folder): Task { await model.createEntry(named: typed, in: folder, dir: true) }
        case .rename(let path): model.renameEntry(path, to: typed)
        }
    }

    private var promptTitle: LocalizedStringKey {
        switch prompt {
        case .newFolder: "New folder"
        case .rename: "Rename"
        default: "New file"
        }
    }

    private var promptConfirm: LocalizedStringKey {
        if case .rename = prompt { return "Rename" }
        return "Create"
    }

    private var promptSymbol: String {
        switch prompt {
        case .rename: "pencil"
        case .newFolder: "folder.badge.plus"
        default: "doc.badge.plus"
        }
    }

    private var deleteTitle: Text {
        let name = deleting.map { ($0 as NSString).lastPathComponent } ?? ""
        return Text("Delete \(name)?")
    }
}

/// New file, New folder or Rename: a name field and the confirming action (icon and label), in a short sheet.
private struct NameSheet: View {
    let title: LocalizedStringKey
    let confirm: LocalizedStringKey
    let confirmSymbol: String
    @Binding var name: String
    let done: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { if !typed.isEmpty { done() } }
                    .senkoType(.headline, plain: true)
                    .padding(.horizontal, 14).frame(minHeight: 48)
                    .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(focused ? SenkoColor.ember : SenkoColor.line, lineWidth: SenkoBorder.regular))
                    .accessibilityIdentifier("code.files.name")
                Button(action: done) { Label(confirm, systemImage: confirmSymbol).frame(maxWidth: .infinity) }
                    .buttonStyle(.senko(.primary))
                    .disabled(typed.isEmpty)
                    .accessibilityIdentifier("code.files.name.confirm")
                Spacer(minLength: 0)
            }
            .padding(20)
            .background(SenkoColor.paper)
            .senkoNavigationTitle(Text(title))
            .senkoSheetClose("Cancel", usesRail: false, accessibilityID: "code.files.name.cancel", action: cancel)
        }
        .tint(SenkoColor.ember)
        .presentationDetents([.height(220)])
        .onAppear { focused = true }
    }
}

/// Under a folder whose listing answered `linkInPath` (it became a link since the project was opened): a quiet line
/// instead of an empty folder. Android twin: `code_files_link_folder` in CodeFileTree.kt.
struct CodeFolderLinkNote: View {
    let depth: Int

    var body: some View {
        Label {
            Text("This folder is now a link, so Code doesn’t open it.")
                .senkoType(.footnote)
        } icon: {
            Image(systemName: "link").senkoIcon(SenkoIconSize.small)
        }
        .foregroundStyle(SenkoColor.secondary)
        .padding(.leading, 12 + CGFloat(min(depth, 12)) * 16 + 22).padding(.trailing, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.files.linkFolder")
    }
}
