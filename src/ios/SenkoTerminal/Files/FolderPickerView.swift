import SwiftUI

/// Chooses the destination folder for a copy or move. Starts at the browser's root and lists
/// only visible folders, leaving out the items being moved and everything inside them.
struct FolderPickerView: View {
    @ObservedObject var model: FileBrowserViewModel
    let moving: Set<URL>
    let isMove: Bool
    let onPick: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var components: [String] = []
    @StateObject private var listing = FolderPickerListing()

    private var folder: URL { components.reduce(model.rootPath) { $0.appendingPathComponent($1) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FileBreadcrumbBar(components: [model.rootLabel] + components, enabled: true) { index in
                    components = Array(components.prefix(index))
                }
                List { rows }.listStyle(.plain)
            }
            .senkoSettingsPage()
            .navigationTitle(isMove ? Text("Move to") : Text("Copy to"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onPick(folder)
                        dismiss()
                    } label: {
                        Label(isMove ? "Move here" : "Copy here", systemImage: isMove ? "folder.badge.plus" : "doc.on.doc")
                    }
                    .accessibilityIdentifier("files.picker.choose")
                }
            }
            .task(id: components) {
                await listing.load { [folder, moving, model] in
                    await model.destinationFolders(in: folder, excluding: moving)
                }
            }
        }
    }

    @ViewBuilder private var rows: some View {
        if listing.loading {
            SenkoSpinner().frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else if listing.folders.isEmpty {
            Label("No folders here", systemImage: "folder")
                .senkoType(.body)
                .foregroundStyle(SenkoColor.secondary).frame(minHeight: SenkoControl.hitArea)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else {
            ForEach(listing.folders) { item in
                Button { components.append(item.name) } label: {
                    HStack(spacing: 12) {
                        SenkoRowGlyph(item.rowSymbol, size: SenkoIconSize.large, width: .display)
                            .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                        Text(item.name).senkoType(.body).foregroundStyle(SenkoColor.ink)
                            .lineLimit(2).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small, weight: .semibold)
                            .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens this folder"))
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(SenkoColor.line)
                .alignmentGuide(.listRowSeparatorLeading) { _ in -16 }
            }
        }
    }
}

/// The picker's rows. Only the newest load publishes: a slow earlier one can't be cancelled
/// once it is reading, so it finishes and is dropped.
@MainActor
final class FolderPickerListing: ObservableObject {
    @Published private(set) var folders: [FileItem] = []
    @Published private(set) var loading = true
    private var token = 0

    func load(_ fetch: @MainActor () async -> [FileItem]) async {
        token &+= 1
        let mine = token
        loading = true
        let listed = await fetch()
        guard mine == token else { return }
        folders = listed
        loading = false
    }
}

/// The path bar: root label, then each component. Tapping one jumps there.
struct FileBreadcrumbBar: View {
    let components: [String]
    let enabled: Bool
    let onSelect: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(components.enumerated()), id: \.offset) { index, name in
                        if index > 0 {
                            Image(systemName: "chevron.compact.forward").foregroundStyle(SenkoColor.secondary)
                                .accessibilityHidden(true)
                        }
                        let isLast = index == components.count - 1
                        Button { onSelect(index) } label: {
                            Text(name)
                                .senkoType(.footnote, emphasis: isLast)
                                .foregroundStyle(isLast ? SenkoColor.ink : SenkoColor.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .frame(minWidth: 48, minHeight: 48)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!enabled)
                        .accessibilityLabel(Text(name))
                        .accessibilityHint(isLast ? Text("Current folder") : Text("Goes to this folder"))
                        .id(index)
                    }
                }
                .padding(.horizontal, 8)
            }
            .onAppear { proxy.scrollTo(components.count - 1, anchor: .trailing) }
            .onChange(of: components) { _, new in
                withSenkoAnimation(.standard) { proxy.scrollTo(new.count - 1, anchor: .trailing) }
            }
        }
        // A file path reads left to right (root on the left) in every language.
        .keepsLeftToRight()
        .background(SenkoColor.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 0.5) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Folder path"))
    }
}
