import SwiftUI

/// Files: Search, New file and New folder (`CodeFileActions`; the shell's stage bar on phones) above the project tree
/// (`CodeFileTreeModel`). Tapping a file
/// opens a preview tab (pinned by a double tap in the tab strip, or an edit); rows' hold menus and swipes create, rename, move (a folder picker
/// inside the project) and delete (asks, names the entry, and says when unsaved edits go with it; it goes to the
/// engine's trash). Every change goes through the engine. Android twin: code/ui/CodeFileTree.kt.
struct CodeFileTree: View {
    let model: CodeWorkspaceModel
    /// Search in the project (`CodeSearchPane`).
    let search: () -> Void
    /// A file opened from the tree: the phone switches to the Code mode.
    let opened: () -> Void
    /// Search, New file and New folder are in the shell's stage bar.
    var actionsInBar = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tree: CodeFileTreeModel { model.tree }

    var body: some View {
        VStack(spacing: 0) {
            if !actionsInBar {
                CodeFileActions(model: model, search: search)
                    .padding(.horizontal, SenkoSpace.s12).padding(.vertical, SenkoSpace.s8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if tree.rows.isEmpty, !model.loading {
                SenkoEmptyState(title: "No files yet", message: "Add a file or a folder to this project.",
                                symbol: "folder") { EmptyView() }
                    .accessibilityIdentifier("code.files.empty")
            } else {
                // A `List` that touches the safe area's edge runs on under the side rail, where its rows would still take
                // touches and show their swipe actions. A line's width of room keeps it beside the rail.
                list.padding(.horizontal, SenkoBorder.regular)
            }
        }
        .background(SenkoColor.paper)
    }

    // MARK: Parts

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
        case .newFile(let folder): model.filePrompts.ask(.newFile(folder))
        case .newFolder(let folder): model.filePrompts.ask(.newFolder(folder))
        case .rename(let path): model.filePrompts.ask(.rename(path))
        case .move(let path): model.filePrompts.moving = path
        case .delete(let path): model.filePrompts.deleting = path
        }
    }
}

/// Files' actions: Search, New file and New folder, labelled where they fit, else circles with their accessibility labels, so
/// none is cut off or scrolled out of sight.
struct CodeFileActions: View {
    let model: CodeWorkspaceModel
    let search: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s8) { buttons { Label($0, systemImage: $1).fixedSize() }.codeBarActionStyle(circle: false, .secondary) }
            HStack(spacing: SenkoSpace.s8) { buttons { SenkoCircleLabel(symbol: $1) }.buttonStyle(.senkoCircle) }
        }
        .disabled(model.session == nil)
    }

    @ViewBuilder private func buttons(@ViewBuilder label: (LocalizedStringKey, String) -> some View) -> some View {
        Button(action: search) { label("Search", "magnifyingglass") }
            .accessibilityLabel(Text("Search")).accessibilityIdentifier("code.files.search")
        Button { model.filePrompts.ask(.newFile("")) } label: { label("New file", "doc.badge.plus") }
            .accessibilityLabel(Text("New file")).accessibilityIdentifier("code.files.newFile")
        Button { model.filePrompts.ask(.newFolder("")) } label: { label("New folder", "folder.badge.plus") }
            .accessibilityLabel(Text("New folder")).accessibilityIdentifier("code.files.newFolder")
    }
}

/// What Files is asking for: a name (New file, New folder, Rename), a folder to move to, or Delete's confirmation. The
/// workspace keeps it, so a fold or a change of mode loses nothing typed (`CodeFilePromptSheets` shows it).
@MainActor @Observable
final class CodeFilePrompts {
    enum Prompt: Equatable {
        case newFile(String), newFolder(String), rename(String)
    }

    var prompt: Prompt?
    var name = ""
    var deleting: String?
    var moving: String?

    var isAsking: Bool { prompt != nil || deleting != nil || moving != nil }

    func ask(_ next: Prompt) {
        if case .rename(let path) = next { name = (path as NSString).lastPathComponent } else { name = "" }
        prompt = next
    }
}

/// The sheets and the alert of `CodeFilePrompts`, on the workspace. `open` is false while the Project menu is up.
struct CodeFilePromptSheets: ViewModifier {
    let model: CodeWorkspaceModel
    let open: Bool

    private var prompts: CodeFilePrompts { model.filePrompts }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { open && prompts.prompt != nil }, set: { if !$0 { prompts.prompt = nil } })) {
                NameSheet(title: promptTitle, confirm: promptConfirm, confirmSymbol: promptSymbol,
                          name: Binding(get: { prompts.name }, set: { prompts.name = $0 }),
                          done: confirmPrompt, cancel: { prompts.prompt = nil })
            }
            .alert(deleteTitle, isPresented: Binding(get: { open && prompts.deleting != nil }, set: { if !$0 { prompts.deleting = nil } }),
                   presenting: prompts.deleting) { path in
                Button("Delete", role: .destructive) {
                    model.deleteEntry(path)
                    prompts.deleting = nil
                }
                .accessibilityIdentifier("code.files.delete.confirm")
                Button("Cancel", role: .cancel) { prompts.deleting = nil }
                    .accessibilityIdentifier("code.files.delete.cancel")
            } message: { path in
                if model.hasUnsavedTabs(under: path) {
                    Text("It moves to Code’s trash. Unsaved changes will be lost.")
                } else {
                    Text("It moves to Code’s trash.")
                }
            }
            .sheet(isPresented: Binding(get: { open && prompts.moving != nil }, set: { if !$0 { prompts.moving = nil } })) {
                if let moving = prompts.moving {
                    CodeFolderPicker(model: model, moving: moving) { folder in
                        model.moveEntry(moving, into: folder)
                        prompts.moving = nil
                    }
                }
            }
    }

    private func confirmPrompt() {
        let typed = prompts.name.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { prompts.prompt = nil }
        guard !typed.isEmpty, let prompt = prompts.prompt else { return }
        switch prompt {
        case .newFile(let folder): Task { await model.createEntry(named: typed, in: folder, dir: false) }
        case .newFolder(let folder): Task { await model.createEntry(named: typed, in: folder, dir: true) }
        case .rename(let path): model.renameEntry(path, to: typed)
        }
    }

    private var promptTitle: LocalizedStringKey {
        switch prompts.prompt {
        case .newFolder: "New folder"
        case .rename: "Rename"
        default: "New file"
        }
    }

    private var promptConfirm: LocalizedStringKey {
        if case .rename = prompts.prompt { return "Rename" }
        return "Create"
    }

    private var promptSymbol: String {
        switch prompts.prompt {
        case .rename: "pencil"
        case .newFolder: "folder.badge.plus"
        default: "doc.badge.plus"
        }
    }

    private var deleteTitle: Text {
        let name = prompts.deleting.map { ($0 as NSString).lastPathComponent } ?? ""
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
