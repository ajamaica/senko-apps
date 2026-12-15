import SwiftUI

/// Two folders are the same group to a person when their names match
/// ignoring case and surrounding spaces, so no second one may be made.
enum FolderNames {
    static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The other folder already called `name`, if any. Never the folder
    /// being renamed, so re-saving its own name is fine.
    static func clash(_ name: String, in folders: [ChatFolder], excluding id: String? = nil) -> ChatFolder? {
        let wanted = key(name)
        guard !wanted.isEmpty else { return nil }
        return folders.first { $0.id != id && key($0.name) == wanted }
    }
}

// MARK: - Rename and dissolve alerts

/// The folder menu's alerts. A modifier of its own so ContentView's body
/// stays within the compiler's type-check budget.
struct FolderAlertsModifier: ViewModifier {
    @Binding var folderToRename: ChatFolder?
    @Binding var renameFolderText: String
    @Binding var renameFolderDesc: String
    @Binding var folderToDissolve: ChatFolder?
    let allFolders: [ChatFolder]
    let memberCount: (String) -> Int
    let onRename: (ChatFolder, String, String) -> Void
    let onDissolve: (ChatFolder) -> Void
    /// Move `source`'s chats into the existing folder with the same name.
    let onMergeInto: (_ source: ChatFolder, _ target: ChatFolder) -> Void

    /// A rename stopped because the name is taken: (renamed folder, folder with that name).
    @State private var collision: (source: ChatFolder, target: ChatFolder)?

    func body(content: Content) -> some View {
        content
            .alert("Rename Group", isPresented: present($folderToRename)) {
                TextField("Group Name", text: $renameFolderText)
                // The auto-grouping description is edited only here.
                TextField("Description (optional)", text: $renameFolderDesc)
                Button("Cancel", role: .cancel) { folderToRename = nil }
                Button("Rename", action: rename)
            }
            .alert("Group Already Exists", isPresented: present($collision), presenting: collision) { pair in
                // The typed name stays in the field for editing.
                Button("Change Name") { folderToRename = pair.source; collision = nil }
                Button("Move Chats There") { onMergeInto(pair.source, pair.target); collision = nil }
                Button("Cancel", role: .cancel) { collision = nil }
            } message: { pair in
                Text("A group named “\(pair.target.name)” already exists. Choose a different name, or move this group's chats into it.")
            }
            .alert("Dissolve Group?", isPresented: present($folderToDissolve), presenting: folderToDissolve) { folder in
                Button("Cancel", role: .cancel) { folderToDissolve = nil }
                Button("Dissolve") { onDissolve(folder); folderToDissolve = nil }
            } message: { folder in
                // Says plainly that nothing is deleted: Delete All sits one menu away.
                Text("\(memberCount(folder.id)) sessions will move back to the main list. No session will be deleted.")
            }
    }

    /// A blank name does nothing; a taken one asks first (two folders with one
    /// name couldn't be told apart in the picker).
    private func rename() {
        let name = renameFolderText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let folder = folderToRename, !name.isEmpty {
            if let taken = FolderNames.clash(name, in: allFolders, excluding: folder.id) {
                collision = (source: folder, target: taken)
            } else {
                onRename(folder, name, renameFolderDesc)
            }
        }
        folderToRename = nil
    }

    private func present<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

// MARK: - Move to group

/// Moving chats into a group, from the selection toolbar or a row's menu.
struct FolderPickerRequest: Identifiable {
    let id = UUID()
    let sessionIds: Set<String>
    let fromMultiSelect: Bool
    let anyFiled: Bool
}

/// The one picker every "move to group" entry point uses: a new group
/// (typed, or suggested by AI), an existing one, or none.
struct FolderPickerSheet: View {
    enum Choice {
        case existing(String)
        case create(name: String, desc: String?)
        case removeFromFolder
    }

    /// A group as the home list's folder card shows it: icon, chat count and
    /// its description (else its newest chat's title).
    struct FolderItem: Identifiable {
        let folder: ChatFolder
        let glyphs: [FolderGlyph]
        let count: Int
        let subtitle: String?
        var id: String { folder.id }

        /// One row per folder: up to three of its chats' category glyphs,
        /// newest first and one per category.
        static func rows(folders: [ChatFolder], sessions: [ChatSession]) -> [FolderItem] {
            let members = Dictionary(grouping: sessions.filter { $0.folderId != nil }) { $0.folderId! }
            return folders.map { folder in
                let chats = (members[folder.id] ?? []).sorted { $0.updatedAt > $1.updatedAt }
                var glyphs: [FolderGlyph] = []
                var categories = Set<String>()
                for chat in chats where glyphs.count < 3 && categories.insert(chat.category ?? "").inserted {
                    let icon = sessionCategoryIcon(for: chat.category)
                    glyphs.append(FolderGlyph(systemName: icon.systemName, color: icon.color))
                }
                let description = folder.desc?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return FolderItem(folder: folder, glyphs: glyphs, count: chats.count,
                                  subtitle: description.isEmpty ? chats.first?.title : description)
            }
        }
    }

    let items: [FolderItem]
    let sessionIds: [String]
    let anyFiled: Bool
    let onChoose: (Choice) -> Void

    @State private var name = ""
    @State private var description = ""
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var suggesting = false
    @State private var suggestedMerge: (folderId: String, folderName: String)?
    @State private var suggestFailed = false

    var body: some View {
        NavigationStack {
            List {
                Section { newGroupRows }
                // No section at all when there is nothing to pick and nothing to clear.
                if !items.isEmpty || anyFiled {
                    Section("Groups") {
                        if anyFiled { noGroupRow }
                        ForEach(items) { item in
                            Button { onChoose(.existing(item.folder.id)) } label: { FolderPickerRow(item: item) }
                        }
                    }
                }
            }
            // Typed as keys: a ternary of literals would be a String and skip localization.
            .navigationTitle(anyFiled ? LocalizedStringKey("Change Group for \(sessionIds.count)")
                                      : LocalizedStringKey("Move \(sessionIds.count) to Group"))
            .navigationBarTitleDisplayMode(.inline)
            // A medium sheet: its ✕ stays in the bar (the rail slot sits above a sheet shorter than the window).
            .senkoSheetClose("Cancel", usesRail: false) { dismiss() }
        }
    }

    @ViewBuilder private var newGroupRows: some View {
        HStack {
            Image(systemName: "folder.badge.plus").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember)
            TextField("New Group Name", text: $name)
                .senkoType(.headline, plain: true)
                .focused($nameFocused)
                .submitLabel(.next)
        }
        // The auto-grouping description, at most 100 characters.
        TextField("Description (optional, guides auto-grouping)", text: $description, axis: .vertical)
            .lineLimit(1...2)
            .senkoType(.body)
            .onChange(of: description) { text in
                if text.count > 100 { description = String(text.prefix(100)) }
            }
        // Two tap targets in one row need borderless buttons.
        HStack {
            Button(action: suggest) {
                HStack {
                    if suggesting {
                        SenkoSpinner(.small)
                    } else {
                        SenkoMark.image(size: .inline).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    }
                    Text(suggestFailed ? "AI Suggest (failed — try again)" : "AI Suggest").senkoType(.headline, plain: true)
                }
            }
            .buttonStyle(.borderless)
            .disabled(suggesting)
            Spacer()
            Button("Create", action: create)
                .buttonStyle(.borderless)
                .senkoType(.headline)
                .disabled(typedName.isEmpty || taken != nil)
        }
        // A taken name: Create stays off, and filing into that group is one tap.
        if let taken {
            Button { onChoose(.existing(taken.id)) } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("“\(taken.name)” already exists").senkoType(.body)
                        Text("Rename to something else, or tap to use it").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SenkoColor.warning)
                }
            }
        }
        // AI Suggest never applies anything: a merge waits for this tap.
        if let merge = suggestedMerge {
            Button { onChoose(.existing(merge.folderId)) } label: {
                Label {
                    Text("Move into “\(merge.folderName)”?").senkoType(.headline, plain: true)
                } icon: {
                    SenkoMark.image(size: .inline).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                }
            }
        }
    }

    /// First in the list: as a trailing section it sat below the medium
    /// detent's edge and couldn't be tapped without scrolling. Only shown when
    /// something is filed, since for unfiled chats it would do nothing.
    private var noGroupRow: some View {
        Button { onChoose(.removeFromFolder) } label: {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(SenkoColor.raised).frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
                    Image(systemName: "folder.badge.minus").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Group").senkoType(.headline, plain: true).foregroundStyle(SenkoColor.ink).lineLimit(1)
                    Text("Remove from its current group")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("No Group"))
        .accessibilityHint(Text("Remove from its current group"))
    }

    private var typedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The group already called what is being typed.
    private var taken: ChatFolder? { FolderNames.clash(name, in: items.map(\.folder)) }

    private func create() {
        guard !typedName.isEmpty, taken == nil else { return }
        let note = description.trimmingCharacters(in: .whitespacesAndNewlines)
        onChoose(.create(name: typedName, desc: note.isEmpty ? nil : note))
    }

    /// The log line for a failed suggestion: the failure's kind, status and
    /// text length, never its text (a provider error carries the reply).
    nonisolated static func failureLogLine(_ error: Error) -> String {
        "Folder suggestion failed: " + SecretRedaction.logSummary(error)
    }

    /// A suggested merge shows its own row; a suggested new group fills the fields.
    private func suggest() {
        suggesting = true
        suggestFailed = false
        suggestedMerge = nil
        Task { @MainActor [sessionIds] in
            defer { suggesting = false }
            do {
                switch try await AIChatViewModel.suggestFolder(forSessionIds: sessionIds) {
                case .merge(let folderId, let folderName):
                    suggestedMerge = (folderId, folderName)
                case .create(let suggested, let desc):
                    name = suggested
                    if let desc { description = desc }
                    nameFocused = true
                }
            } catch {
                AppLogger(category: "AIChatVM").error(Self.failureLogLine(error))
                suggestFailed = true
            }
        }
    }
}

/// A group in the picker, laid out like its card on the home list.
private struct FolderPickerRow: View {
    let item: FolderPickerSheet.FolderItem

    var body: some View {
        HStack(spacing: 8) {
            FolderComposedIcon(glyphs: item.glyphs, diameter: SenkoControl.Circle.diameter)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.folder.name).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.ink).lineLimit(1)
                Group {
                    if let subtitle = item.subtitle {
                        Text("\(item.count) chats · \(subtitle)")
                    } else if item.count > 0 {
                        Text("\(item.count) chats")
                    } else {
                        Text("Empty group")
                    }
                }
                .senkoType(.footnote)
                .foregroundStyle(SenkoColor.secondary)
                .lineLimit(1)
            }
            Spacer()
        }
    }
}
