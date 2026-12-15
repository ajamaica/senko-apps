import SwiftUI

/// Move: picks a folder inside the project, one level at a time (`SE_LIST_DIR`), starting at the root. The folder being
/// moved and what is under it can't be picked, nor can the folder the entry is already in. Android twin: the move
/// dialog in code/ui/CodeFileTree.kt.
struct CodeFolderPicker: View {
    let model: CodeWorkspaceModel
    /// The entry being moved.
    let moving: String
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Level(model: model, moving: moving, folder: "", pick: pick)
                .senkoSheetClose(accessibilityID: "code.move.close") { dismiss() }
        }
        .tint(SenkoColor.ember)
    }

    /// One folder's subfolders, with Move here for the folder itself.
    private struct Level: View {
        let model: CodeWorkspaceModel
        let moving: String
        let folder: String
        let pick: (String) -> Void
        @State private var folders: [CodeEntry] = []
        @Environment(\.dismiss) private var up

        var body: some View {
            List {
                Section {
                    Button { pick(folder) } label: {
                        Label("Move here", systemImage: "folder.badge.arrow.forward")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .disabled(folder == (moving as NSString).deletingLastPathComponent)
                    .accessibilityIdentifier("code.move.here")
                }
                Section {
                    if !folder.isEmpty {
                        Button { up() } label: {
                            Label("Up one folder", systemImage: "chevron.backward").frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("code.move.up")
                    }
                    ForEach(folders, id: \.path) { entry in
                        let name = (entry.path as NSString).lastPathComponent
                        NavigationLink {
                            Level(model: model, moving: moving, folder: entry.path, pick: pick)
                        } label: {
                            Label { Text(verbatim: name) } icon: { Image(systemName: "folder") }
                                .frame(minHeight: 44)
                        }
                        .disabled(codePath(entry.path, isWithin: moving))
                        .accessibilityIdentifier("code.move.folder.\(entry.path)")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper)
            .navigationTitle(folder.isEmpty ? Text(verbatim: model.project.title)
                             : Text(verbatim: (folder as NSString).lastPathComponent))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { folders = model.folders(in: folder) }
        }
    }
}
