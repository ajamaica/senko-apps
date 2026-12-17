import SwiftUI

struct EnvironmentVariablesView: View {
    @ObservedObject private var store = EnvVarStore.shared
    @ObservedObject private var privacy = EnvVarPrivacyStore.shared
    @ObservedObject private var deepLink = DeepLinkCoordinator.shared
    @State private var search = ""
    @State private var draft: EnvVarDraft?
    @State private var visible: Set<String> = []
    @State private var copied: String?
    @State private var copyTask: Task<Void,Never>?
    @State private var replacement: Replacement?
    private struct Replacement { let id: String;let key: String;let value: String }
    private var matches: [EnvVarEntry] {
        store.entries.filter { search.isEmpty || $0.key.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        List {
            Section {
                Toggle(isOn: $privacy.enabled) { SenkoSettingsRowLabel(title: "Mask values sent to AI",symbol: "eye.slash") }
            } footer: { Text("Hide values in AI messages.") }.listRowBackground(SenkoColor.surface)
            Section {
                if store.entries.isEmpty {
                    Text("Add environment variables for your tools.").foregroundStyle(SenkoColor.secondary)
                } else if matches.isEmpty {
                    Text("No matches").foregroundStyle(SenkoColor.secondary)
                } else {
                    ForEach(matches) { entry in row(entry) }
                        .onDelete { indexes in
                            let ids = indexes.map { matches[$0].id }
                            for id in ids { store.delete(id: id) }
                        }
                }
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome().senkoNavigationTitle(Text("Environment variables"))
        .searchable(text: $search,prompt: "Name")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Add",systemImage: "plus") { present(.init()) } } }
        .sheet(item: $draft,onDismiss: consumeLink) { initial in
            EnvironmentVariableForm(initial: initial,onSave: { edited in
                edited.save(add: { store.add(key: $0,value: $1,note: $2) },
                            update: { store.update(id: $0,key: $1,value: $2,note: $3) })
            },onDelete: initial.entryID.map { id in { store.delete(id: id) } })
        }
        .onAppear(perform: consumeLink)
        .onChange(of: deepLink.pendingEnvVarCreate.map { [$0.key,$0.value,$0.note] }) { _ in consumeLink() }
        .alert("Replace existing value?",isPresented: Binding(get: { replacement != nil },set: { if !$0 { replacement = nil } })) {
            Button("Replace",role: .destructive) {
                guard let pending = replacement else { return }
                store.update(id: pending.id,key: pending.key,value: pending.value)
                replacement = nil
            }
            Button("Cancel",role: .cancel) { replacement = nil }
        } message: { Text(replacement?.key ?? "") }
    }
    private func row(_ entry: EnvVarEntry) -> some View {
        let value = store.value(forKey: entry.key) ?? ""
        return HStack(spacing: 8) {
            Button {
                present(.init(entryID: entry.id,key: entry.key,value: value,note: entry.note))
            } label: {
                VStack(alignment: .leading,spacing: 6) {
                    Text(entry.key).senkoType(.headline, plain: true).monospaced().foregroundStyle(SenkoColor.ink)
                    Text(visible.contains(entry.id) ? value : String(repeating: "•",count: min(value.count,20)))
                        .lineLimit(2).foregroundStyle(SenkoColor.secondary)
                    if !entry.note.isEmpty { Text(entry.note).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                }.frame(maxWidth: .infinity,minHeight: 48,alignment: .leading)
            }.buttonStyle(.plain)
            Button {
                if visible.contains(entry.id) { visible.remove(entry.id) } else { visible.insert(entry.id) }
            } label: { Image(systemName: visible.contains(entry.id) ? "eye.slash" : "eye").frame(width: 48,height: 48) }
                .accessibilityLabel(visible.contains(entry.id) ? "Hide value" : "Show value").buttonStyle(.borderless)
            Button {
                UIPasteboard.general.string = "\(entry.key)=\(value)"
                copyTask?.cancel();copied = entry.id
                copyTask = Task { do { try await Task.sleep(nanoseconds: 1_500_000_000);copied = nil } catch {} }
            } label: { Image(systemName: copied == entry.id ? "checkmark" : "doc.on.doc").frame(width: 48,height: 48) }
                .accessibilityLabel("Copy").buttonStyle(.borderless)
        }
    }
    private func present(_ value: EnvVarDraft) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to: nil,from: nil,for: nil)
        draft = value
    }
    private func consumeLink() {
        guard draft == nil,let pending = deepLink.pendingEnvVarCreate else { return }
        deepLink.pendingEnvVarCreate = nil
        switch EnvVarLinkAction.resolve(pending,entries: store.entries,value: store.value(forKey:)) {
        case .none: break
        case .add(let value): present(value)
        case .fill(let id,let key,let value): store.update(id: id,key: key,value: value)
        case .replace(let id,let key,let value): replacement = .init(id: id,key: key,value: value)
        }
    }
}

private struct EnvironmentVariableForm: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var draft: EnvVarDraft
    @State private var confirmDelete = false
    let onSave: (EnvVarDraft) -> Void
    let onDelete: (() -> Void)?
    init(initial: EnvVarDraft,onSave: @escaping (EnvVarDraft) -> Void,onDelete: (() -> Void)? = nil) {
        _draft = State(initialValue: initial);self.onSave = onSave;self.onDelete = onDelete
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name",text: $draft.key).senkoType(.headline, plain: true).monospaced()
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($nameFocused).onChange(of: draft.key) { draft.key = $0.uppercased() }
                        .frame(minHeight: 48)
                } footer: {
                    if !draft.isValid { Text("Use A–Z, 0–9 and underscores; start with a letter.") }
                }.listRowBackground(SenkoColor.surface)
                Section("Value") { TextField("Value",text: $draft.value,axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 48) }.listRowBackground(SenkoColor.surface)
                Section("Note") { TextField("Note",text: $draft.note,axis: .vertical).frame(minHeight: 48) }.listRowBackground(SenkoColor.surface)
                if onDelete != nil {
                    Section { Button(role: .destructive) { confirmDelete = true } label: { SenkoSettingsRowLabel(title: "Delete",symbol: "trash",color: SenkoColor.error) } }.listRowBackground(SenkoColor.surface)
                }
            }.senkoSettingsChrome().senkoNavigationTitle(draft.isEditing ? Text("Edit variable") : Text("Add variable"))
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(draft.isEditing ? "Save" : "Add") { onSave(draft);dismiss() }.disabled(!draft.isValid)
                    }
                }
                .confirmationDialog("Delete variable?",isPresented: $confirmDelete,titleVisibility: .visible) {
                    Button("Delete",role: .destructive) { onDelete?();dismiss() }
                }
                .task {
                    guard !draft.isEditing else { return }
                    do { try await Task.sleep(nanoseconds: 450_000_000);nameFocused = true } catch {}
                }
        }.presentationDetents([.medium,.large])
    }
}
