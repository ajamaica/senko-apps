import SwiftUI

// Disposable UI owners: the real form, fields, policy, adapter and model types
// are compiled unchanged. No production account, database or network is used.
struct FixtureProvider {
    var label = "Fixture provider"
    var providerType: FixtureProvider { self }
    var displayName: String { label }
}

@MainActor final class ProviderConfigStore: ObservableObject {
    static let shared = ProviderConfigStore()
    @Published var entries: [ModelEntry] = [
        ModelEntry(uuid: "custom", providerInstanceId: "fixture", model: LLMModel(id: "custom-one", displayName: "Sample model", provider: "Fixture", modalityOverride: .textOnly, contextWindow: 8192, maxOutputTokens: 1024), isCustom: true),
        ModelEntry(uuid: "builtin", providerInstanceId: "fixture", model: LLMModel(id: "builtin-one", displayName: "Catalog model", provider: "Fixture", modalityOverride: .textOnly, contextWindow: 8192, maxOutputTokens: 1024), overrides: ModelOverrides(displayName: "Old edit", maxThinkingLevel: .high))
    ]
    @Published var observation = "Nothing saved"
    func instance(for id: String) -> FixtureProvider? { FixtureProvider() }
    func entry(for id: String) -> ModelEntry? { entries.first { $0.id == id } }
    func updateEntry(_ entry: ModelEntry) {
        if let index = entries.firstIndex(where: { $0.uuid == entry.uuid }) { entries[index] = entry }
        observation = "Saved \(entry.model.displayName)|\(entry.baseModel.id)|hidden=\(entry.isHidden)|thinking=\(entry.model.supportsReasoning ?? false)|ceiling=\(entry.overrides.maxThinkingLevel?.rawValue ?? "nil")|context=\(entry.model.contextWindow ?? 0)|tokens=\(entry.model.maxOutputTokens ?? 0)"
    }
}
struct ModelQuickTestSheet: View {
    let entry: ModelEntry
    var body: some View { Text("Quick test fixture: \(entry.model.displayName)") }
}
extension View { func senkoSettingsPage() -> some View { self } }

@main struct EditorUIHarness: App {
    var body: some Scene { WindowGroup { FixtureRoot() } }
}
struct FixtureRoot: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @State private var editing: ModelEntry?
    var body: some View {
        VStack(spacing: 24) {
            Button("Edit custom") { editing = store.entries[0] }
            Button("Edit builtin") { editing = store.entries[1] }
            Text(store.observation).accessibilityIdentifier("saved-observation")
        }
        .sheet(item: $editing) { ModelEntryDetailSheet(entry: $0) }
    }
}
