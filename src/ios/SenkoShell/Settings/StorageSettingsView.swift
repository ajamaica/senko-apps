import SwiftUI

struct StorageManagementView: View {
    @StateObject private var vm = StorageManagementViewModel()
    var body: some View {
        List {
            if let overview = vm.overview {
                Section {
                    usage("Device environment",symbol: "terminal",bytes: overview.environment)
                    usage("Chat database",symbol: "cylinder",bytes: overview.database)
                    usage("Chat files",symbol: "doc",bytes: overview.chats.reduce(0) { $0 + $1.bytes })
                    if overview.incomplete { incompleteStorageNotice }
                }.listRowBackground(SenkoColor.surface)
                Section("Chats") {
                    if overview.chats.isEmpty { Text("No chats yet").foregroundStyle(SenkoColor.secondary) }
                    ForEach(overview.chats) { chat in
                        NavigationLink { SessionStorageDetailView(session: chat,vm: vm) } label: {
                            HStack {
                                let title = chat.title?.isEmpty == false ? chat.title! : AppLocalized("Chat")
                                Text(verbatim: title).senkoType(.body, emphasis: true).lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading).readsInOwnDirection(title)
                                Spacer()
                                Text(vm.format(chat.bytes)).foregroundStyle(SenkoColor.secondary).monospacedDigit()
                            }.frame(minHeight: 48)
                        }.accessibilityIdentifier("storage.chat.\(chat.id)")
                    }
                }.listRowBackground(SenkoColor.surface)
            } else {
                SenkoSpinner().frame(maxWidth: .infinity,minHeight: 72).accessibilityIdentifier("storage.loading").listRowBackground(SenkoColor.surface)
            }
        }.senkoSettingsChrome().senkoNavigationTitle(Text("Storage"))
            .task { await vm.load() }.refreshable { await vm.load() }
    }
    private func usage(_ title: LocalizedStringKey,symbol: String,bytes: Int64) -> some View {
        HStack { SenkoSettingsRowLabel(title: title,symbol: symbol);Spacer();Text(vm.format(bytes)).foregroundStyle(SenkoColor.secondary).monospacedDigit() }
    }
}

private var incompleteStorageNotice: some View {
    Text("Some files could not be read or deleted. Shown sizes may be incomplete.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
}

struct SessionStorageDetailView: View {
    let session: StorageChat
    @ObservedObject var vm: StorageManagementViewModel
    @State private var confirm = false
    @State private var clearing = false
    @State private var failed = false
    @State private var canBrowse = false
    private var bytes: Int64 { vm.overview?.chats.first { $0.id == session.id }?.bytes ?? session.bytes }
    var body: some View {
        List {
            Section {
                NavigationLink {
                    FileBrowserView(rootPath: vm.storage.workspace(id: session.id))
                } label: {
                    HStack { SenkoSettingsRowLabel(title: "Browse files",symbol: "folder");Spacer();Text(vm.format(bytes)).foregroundStyle(SenkoColor.secondary) }
                }.accessibilityIdentifier("storage.browse").disabled(clearing || !canBrowse)
                if bytes == 0 { Text("No Senko files").foregroundStyle(SenkoColor.secondary) }
                if failed || vm.overview?.incomplete == true { incompleteStorageNotice }
            }.listRowBackground(SenkoColor.surface)
            Section {
                Button(role: .destructive) { confirm = true } label: {
                    HStack { SenkoSettingsRowLabel(title: "Clear chat files",symbol: "trash",color: SenkoColor.error);Spacer();if clearing { SenkoSpinner() } }
                }.accessibilityIdentifier("storage.clear").disabled(clearing || bytes == 0)
            } footer: { Text("Deletes this chat’s files and keeps the conversation.") }.listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome().senkoNavigationTitle(Text(session.title ?? AppLocalized("Chat")))
            .task(id: session.id) { canBrowse = await vm.storage.workspaceExists(id: session.id) }
            .alert("Clear chat files?",isPresented: $confirm) {
                Button("Cancel",role: .cancel) {}
                Button("Clear chat files",role: .destructive) {
                    guard !clearing else { return }
                    clearing = true
                    Task { let result = await vm.clear(id: session.id);failed = result.incomplete;canBrowse = await vm.storage.workspaceExists(id: session.id);clearing = false }
                }
            } message: { Text("Deletes this chat’s files and keeps the conversation.") }
    }
}
