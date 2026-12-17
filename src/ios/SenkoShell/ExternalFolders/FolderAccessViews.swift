import SwiftUI
import UniformTypeIdentifiers

func mountedDefaultName(for url: URL) -> String {
    var name = url.lastPathComponent
    if name == "Documents" {
        let parent = url.deletingLastPathComponent().lastPathComponent
        if parent.hasPrefix("iCloud~") {
            let suffixes: Set<String> = ["inc","ltd","llc","app","co","corp","gmbh"]
            let parts = parent.dropFirst("iCloud~".count).split { $0 == "~" || $0 == "." }.map(String.init)
            name = parts.last { !suffixes.contains($0.lowercased()) } ?? parent
        } else { name = parent }
    }
    name = name.replacingOccurrences(of: "/",with: "-")
    return name.isEmpty ? "mount" : name
}

struct MountedFolderRow: View {
    let entry: MountedFolderEntry
    let state: MountActivationState?
    let sourceURL: URL?
    var body: some View {
        HStack(alignment: .top,spacing: 14) {
            SenkoRowGlyph("folder", width: .settings).foregroundStyle(SenkoColor.ink).accessibilityHidden(true)
            VStack(alignment: .leading,spacing: 6) {
                Text(entry.name).senkoType(.body, emphasis: true)
                HStack { if state == nil { SenkoSpinner(.small) };Text(mountedFolderStatus(entry,state: state)) }.senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                Text(verbatim: "\(AIChatViewModel.senkoMountsLinuxDir)/\(entry.name)").senkoType(.caption).monospaced().textSelection(.enabled)
                Text(verbatim: "← \(sourceURL?.path ?? entry.sourceDisplayName)").senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(2)
            }
        }.padding(.vertical,6).frame(minHeight: 48)
    }
}

struct MountedFoldersSettingsView: View {
    @ObservedObject private var manager: MountedFoldersManager
    @State private var picker = false
    @State private var pickedURL: URL?
    @State private var addition: FolderAddition?
    private struct FolderAddition: Identifiable { let id = UUID();let url: URL }
    init(manager: MountedFoldersManager = .shared) { self.manager = manager }
    var body: some View {
        List {
            Section { Text("Choose folders your tools can access.").foregroundStyle(SenkoColor.secondary) }.listRowBackground(SenkoColor.surface)
            Section {
                if manager.entries.isEmpty { Text("No external folders connected.").foregroundStyle(SenkoColor.secondary) }
                ForEach(manager.entries) { entry in
                    NavigationLink { ExternalFolderDetailView(id: entry.id,manager: manager) } label: {
                        MountedFolderRow(entry: entry,state: manager.activationStates[entry.id],sourceURL: manager.resolvedURL(for: entry.id))
                    }.swipeActions(allowsFullSwipe: false) { Button("Disconnect",role: .destructive) { manager.remove(id: entry.id) } }
                }
            } header: { Text(verbatim: "\(manager.entries.count.formatted()) / 10") }
              footer: { Text("Up to ten folders can be connected.") }.listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome().senkoNavigationTitle(Text("External folders"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Connect folder",systemImage: "plus") { picker = true }.disabled(manager.entries.count >= MountedFoldersManager.maxMountCount)
                }
            }
            .sheet(isPresented: $picker,onDismiss: {
                if let url = pickedURL { pickedURL = nil;addition = FolderAddition(url: url) }
            }) {
                ExternalFolderPicker { url in pickedURL = url;picker = false }
            }
            .sheet(item: $addition) { item in AddExternalFolderView(url: item.url,manager: manager) }
    }
}

private struct ExternalFolderPicker: UIViewControllerRepresentable {
    let finished: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder],asCopy: false)
        picker.allowsMultipleSelection = false;picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ view: UIDocumentPickerViewController,context: Context) {}
    final class Coordinator: NSObject,UIDocumentPickerDelegate {
        let finished: (URL?) -> Void
        init(finished: @escaping (URL?) -> Void) { self.finished = finished }
        func documentPicker(_ controller: UIDocumentPickerViewController,didPickDocumentsAt urls: [URL]) { finished(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finished(nil) }
    }
}

struct FolderWriteToggle: View {
    @Binding var allowWrite: Bool
    var body: some View {
        Section { Toggle(isOn: $allowWrite) { SenkoSettingsRowLabel(title: "Allow changes",symbol: "pencil") } }
        footer: { Text("Let tools edit files in this folder.") }.listRowBackground(SenkoColor.surface)
    }
}

private struct AddExternalFolderView: View {
    let url: URL
    @ObservedObject var manager: MountedFoldersManager
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var allowWrite = true
    @State private var error: String?
    init(url: URL,manager: MountedFoldersManager) { self.url = url;self.manager = manager;_name = State(initialValue: mountedDefaultName(for: url)) }
    private var normalized: String { name.trimmingCharacters(in: .whitespaces) }
    private var valid: Bool { MountedFolderEntry.isValidMountName(normalized) }
    private var unique: Bool { manager.isNameAvailable(normalized) }
    var body: some View {
        NavigationStack {
            Form {
                Section("Source") { Text(url.path).senkoType(.caption).textSelection(.enabled) }.listRowBackground(SenkoColor.surface)
                Section {
                    TextField("Folder name",text: $name).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 48)
                    if !valid { Text("Choose a folder name without slashes.").foregroundStyle(SenkoColor.secondary) }
                    else if !unique { Text("Another folder already uses this name.").foregroundStyle(SenkoColor.secondary) }
                }.listRowBackground(SenkoColor.surface)
                FolderWriteToggle(allowWrite: $allowWrite)
                if let error { Text(error).foregroundStyle(SenkoColor.error).textSelection(.enabled).listRowBackground(SenkoColor.surface) }
            }.senkoSettingsChrome().senkoNavigationTitle(Text("Connect folder"))
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Connect") {
                            do { _ = try manager.add(pickedURL: url,customName: normalized,userAllowWrite: allowWrite);dismiss() }
                            catch { self.error = error.localizedDescription }
                        }.disabled(!valid || !unique || manager.entries.count >= MountedFoldersManager.maxMountCount)
                    }
                }
        }
    }
}

struct ExternalFolderDetailView: View {
    let id: UUID
    @ObservedObject private var manager: MountedFoldersManager
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var allowWrite: Bool
    @State private var disconnect = false
    @State private var error: String?
    init(id: UUID,manager: MountedFoldersManager = .shared) {
        self.id = id;self.manager = manager
        let entry = manager.entries.first { $0.id == id }
        _name = State(initialValue: entry?.name ?? "");_allowWrite = State(initialValue: entry?.userAllowWrite ?? false)
    }
    private var entry: MountedFolderEntry? { manager.entries.first { $0.id == id } }
    private var normalized: String { name.trimmingCharacters(in: .whitespaces) }
    private var valid: Bool { MountedFolderEntry.isValidMountName(normalized) && manager.isNameAvailable(normalized,excludingId: id) }
    var body: some View {
        Form {
            if let entry {
                Section { MountedFolderRow(entry: entry,state: manager.activationStates[id],sourceURL: manager.resolvedURL(for: id)) }.listRowBackground(SenkoColor.surface)
                Section {
                    TextField("Folder name",text: $name).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 48)
                    if !MountedFolderEntry.isValidMountName(normalized) { Text("Choose a folder name without slashes.").foregroundStyle(SenkoColor.secondary) }
                    else if !manager.isNameAvailable(normalized,excludingId: id) { Text("Another folder already uses this name.").foregroundStyle(SenkoColor.secondary) }
                }.listRowBackground(SenkoColor.surface)
                FolderWriteToggle(allowWrite: $allowWrite).disabled(!entry.isWritable)
                Section {
                    if case .active(let url) = manager.activationStates[id] {
                        NavigationLink { FileBrowserView(rootPath: url, rootLabel: "\(AIChatViewModel.senkoMountsLinuxDir)/\(entry.name)") } label: { SenkoSettingsRowLabel(title: "Browse files",symbol: "folder") }
                    } else {
                        Text("Reconnect this folder to browse its files.").foregroundStyle(SenkoColor.secondary)
                        if case .failed(let reason) = manager.activationStates[id] { Text(reason).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                    }
                }.listRowBackground(SenkoColor.surface)
                if let error { Text(error).foregroundStyle(SenkoColor.error).textSelection(.enabled).listRowBackground(SenkoColor.surface) }
                Section { Button(role: .destructive) { disconnect = true } label: { SenkoSettingsRowLabel(title: "Disconnect",symbol: "eject",color: SenkoColor.error) } }
                footer: { Text("Disconnecting keeps the original files.") }.listRowBackground(SenkoColor.surface)
            } else { Text("No external folders connected.").foregroundStyle(SenkoColor.secondary).listRowBackground(SenkoColor.surface) }
        }.senkoSettingsChrome().senkoNavigationTitle(Text(entry?.name ?? AppLocalized("External folders")))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        do {
                            if normalized != entry?.name { try manager.rename(id: id,to: normalized) }
                            manager.setUserAllowWrite(id: id,to: allowWrite);dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(entry == nil || !valid || (normalized == entry?.name && allowWrite == entry?.userAllowWrite))
                }
            }
            .confirmationDialog("Disconnect folder?",isPresented: $disconnect,titleVisibility: .visible) {
                Button("Disconnect",role: .destructive) { manager.remove(id: id);dismiss() }
            } message: { Text("Disconnecting keeps the original files.") }
    }
}
