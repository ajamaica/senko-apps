import SwiftUI

@MainActor struct ModelEntryDetailSheet: View {
    let entry: ModelEntry
    @ObservedObject private var store = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var savedEntry: ModelEntry?
    @State private var draft = ModelEditorPolicy.Draft()
    @State private var ready = false
    @State private var showReset = false
    @State private var error: String?
    @State private var testing: TestTarget?
    private struct TestTarget: Identifiable { let id = UUID(); let entry: ModelEntry }
    private var currentEntry: ModelEntry { store.entry(for: entry.id) ?? savedEntry ?? entry }
    private var providerName: String {
        guard let instance = store.instance(for: entry.providerInstanceId) else { return currentEntry.model.provider }
        let label = instance.label.trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? instance.providerType.displayName : label
    }
    var body: some View {
        NavigationStack {
            Form {
                if ready {
                    ModelEditorFields(custom: currentEntry.isCustom, providerName: providerName,
                        contextPlaceholder: String(currentEntry.isCustom ? 128000 : currentEntry.baseModel.contextWindow ?? 128000),
                        baseThinking: currentEntry.baseModel.supportsReasoning, baseTokenLimit: currentEntry.baseModel.maxOutputTokens,
                        exceedsLimit: (try? evaluate(.review).exceedsLimit) ?? false, draft: $draft)
                    Section {
                        Button { testing = .init(entry: currentEntry) } label: { Label("Test model", systemImage: "play") }
                        if !currentEntry.isCustom && !currentEntry.overrides.isEmpty {
                            Button { showReset = true } label: { Label("Reset to Defaults", systemImage: "arrow.counterclockwise") }.accessibilityIdentifier("model-editor.reset")
                        }
                    }
                }
            }.senkoSettingsPage().senkoNavigationTitle(Text("Model details"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { persist(.save) } label: { Label("Save", systemImage: "checkmark") }.disabled(!ready).accessibilityIdentifier("model-editor.save")
                }
            }
            .task {
                do { draft = try evaluate(.seed).draft; ready = true }
                catch { self.error = error.localizedDescription }
            }
            .confirmationDialog("Reset to defaults?", isPresented: $showReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { persist(.reset) }
                Button("Cancel", role: .cancel) { }
            }
            .alert("Close and retry", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .sheet(item: $testing) { ModelQuickTestSheet(entry: $0.entry).presentationDetents([.medium, .large]) }
        }
    }
    private func evaluate(_ operation: ModelEditorPolicy.Operation) throws -> ModelEditorPolicy.Reply {
        try ModelEditorPolicy.evaluate(operation, entry: ModelEditorAdapter.snapshot(currentEntry), draft: operation == .seed ? nil : draft)
    }
    private func persist(_ operation: ModelEditorPolicy.Operation) {
        do {
            let result = try evaluate(operation)
            guard let patch = result.patch else { throw ModelEditorPolicy.Failure.policy }
            let saved = try ModelEditorAdapter.apply(patch, to: currentEntry)
            store.updateEntry(saved); savedEntry = saved; draft = result.draft
            if operation == .save { dismiss() }
        } catch { self.error = error.localizedDescription }
    }
}
