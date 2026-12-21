import SwiftUI
#if !targetEnvironment(macCatalyst)
import FileProvider
#endif

struct SharedFolderEntry: Identifiable,Hashable {
    let name: String
    let label: String
    let iconName: String
    let isWritableFromFiles: Bool
    var id: String { name }
    var displayName: String { Bundle.main.localizedString(forKey: label,value: label,table: nil) }
    var linuxPath: String { "/var/senko/" + name }
    var hostURL: URL { AIChatViewModel.senkoAppGroupRoot.appendingPathComponent(name,isDirectory: true) }
    static let all: [SharedFolderEntry] = [
        .init(name: "shared",label: "Shared",iconName: "folder",isWritableFromFiles: true),
        .init(name: "skills",label: "Skills",iconName: "puzzlepiece.extension",isWritableFromFiles: false),
        .init(name: "memory",label: "Memory",iconName: "brain",isWritableFromFiles: false)
    ]
}

struct SharedFoldersSettingsView: View {
    @State private var visible: [String: Bool] = [:]
    var body: some View {
        List {
            ForEach(SharedFolderEntry.all) { entry in
                NavigationLink { SharedFolderDetailView(entry: entry,onSaved: refresh) } label: {
                    HStack(alignment: .top,spacing: 14) {
                        SenkoRowGlyph(entry.iconName, width: .settings).foregroundStyle(SenkoColor.ink).accessibilityHidden(true)
                        VStack(alignment: .leading,spacing: 6) {
                            HStack { Text(entry.displayName).senkoType(.body, emphasis: true);Spacer();if visible[entry.name] == false { Text("Hidden").senkoType(.caption).foregroundStyle(SenkoColor.secondary) } }
                            Text(LocalizedStringKey(entry.isWritableFromFiles ? "Can edit" : "Read-only")).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            Text(entry.linuxPath).senkoType(.caption).monospaced()
                        }
                    }.padding(.vertical,6).frame(minHeight: 48)
                }.listRowBackground(SenkoColor.surface)
            }
        }.senkoSettingsChrome().senkoNavigationTitle(Text("Shared folders")).onAppear(perform: refresh)
    }
    private func refresh() { visible = Dictionary(uniqueKeysWithValues: SharedFolderEntry.all.map { ($0.name,SharedFolderVisibility.isVisible($0.name)) }) }
}

struct SharedFolderDetailView: View {
    let entry: SharedFolderEntry
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var visible: Bool
    private let original: Bool
    init(entry: SharedFolderEntry,onSaved: @escaping () -> Void) {
        self.entry = entry;self.onSaved = onSaved
        let saved = SharedFolderVisibility.isVisible(entry.name)
        original = saved;_visible = State(initialValue: saved)
    }
    var body: some View {
        Form {
            Section {
                Toggle(isOn: $visible) { SenkoSettingsRowLabel(title: "Show in Files app",symbol: "folder") }
                Text(entry.linuxPath).senkoType(.caption).monospaced().textSelection(.enabled)
            }.listRowBackground(SenkoColor.surface)
            if !entry.isWritableFromFiles {
                Section { Text("Files can open this folder but cannot change it.").foregroundStyle(SenkoColor.secondary) }.listRowBackground(SenkoColor.surface)
            }
            Section {
                NavigationLink { FileBrowserView(rootPath: entry.hostURL, rootLabel: entry.linuxPath) } label: { SenkoSettingsRowLabel(title: "Browse files",symbol: "folder") }
            }.listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome().senkoNavigationTitle(Text(entry.displayName))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        SharedFolderVisibility.setVisible(entry.name,to: visible)
                        #if !targetEnvironment(macCatalyst)
                        let domain = NSFileProviderDomain(identifier: .init("com.usesenko.app.files"),displayName: "Senko")
                        NSFileProviderManager(for: domain)?.signalEnumerator(for: .rootContainer) { _ in }
                        #endif
                        onSaved();dismiss()
                    }.disabled(visible == original)
                }
            }
    }
}
