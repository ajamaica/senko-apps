import SwiftUI

struct MemoryManagementView: View {
    @State private var state: MemorySettingsState
    @AppStorage("cloudSync.v2.enabled") private var syncEnabled = false
    @AppStorage("memory.global.enabled") private var defaultMemory = true
    @State private var syncing = false
    init(access: MemorySettingsFiles? = nil) {
        _state = State(initialValue: MemorySettingsState(access: access ?? .live))
    }
    var body: some View {
        List {
            Section {
                Toggle(isOn: $defaultMemory) { SenkoSettingsRowLabel(title: "Memory for new chats",symbol: "brain") }
                    .accessibilityIdentifier("memory.default")
            } footer: { Text("Choose whether new chats use saved preferences and notes.") }.listRowBackground(SenkoColor.surface)
            if let error = state.error {
                Section { Text(error).foregroundStyle(SenkoColor.error).textSelection(.enabled).accessibilityIdentifier("memory.listError") }.listRowBackground(SenkoColor.surface)
            }
            Section {
                ForEach(state.files) { file in
                    NavigationLink {
                        MemoryEditorView(editor: MemorySettingsEditor(name: file.name,isGlobal: file.isGlobal,access: state.access))
                    } label: {
                        VStack(alignment: .leading,spacing: 8) {
                            HStack {
                                Text(file.name).senkoType(.headline).monospaced()
                                Spacer()
                                Text(file.fileSize).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            }
                            if file.isGlobal && file.preview.isEmpty {
                                Text("No saved preferences yet. Open this file to add them.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            } else if !file.preview.isEmpty { Text(file.preview).senkoType(.caption).lineLimit(2) }
                            Text(file.modifiedDate).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        }.padding(.vertical,6).frame(minHeight: 48)
                    }.accessibilityIdentifier("memory.file.\(file.name)")
                        .swipeActions {
                            if !file.isGlobal { Button("Delete",role: .destructive) { state.remove(file.name) } }
                        }
                }
            }.listRowBackground(SenkoColor.surface)
            if syncEnabled {
                Section {
                    Button {
                        guard !syncing else { return }
                        syncing = true
                        Task { _ = await state.access.sync();state.reload();syncing = false }
                    } label: {
                        HStack { SenkoSettingsRowLabel(title: "Sync now",symbol: "arrow.triangle.2.circlepath");Spacer();if syncing { SenkoSpinner() } }
                    }.disabled(syncing)
                }.listRowBackground(SenkoColor.surface)
            }
        }.senkoSettingsChrome().navigationTitle("Memory")
            .onAppear { state.reload() }
            .onReceive(NotificationCenter.default.publisher(for: .memoryFilesDidChange)) { _ in state.reload() }
    }
}

private struct MemoryEditorView: View {
    @State var editor: MemorySettingsEditor
    var body: some View {
        @Bindable var editable = editor
        return Form {
            if let error = editor.error {
                Text(error).foregroundStyle(SenkoColor.error).textSelection(.enabled).accessibilityIdentifier("memory.saveError")
                    .listRowBackground(SenkoColor.surface)
            }
            TextEditor(text: $editable.draft).senkoType(.headline, plain: true).monospaced()
                .frame(minHeight: 280).accessibilityIdentifier("memory.editor").listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome().navigationTitle(editor.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { editor.save() }.accessibilityIdentifier("memory.save")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .memoryFilesDidChange)) { _ in editor.refresh() }
    }
}
