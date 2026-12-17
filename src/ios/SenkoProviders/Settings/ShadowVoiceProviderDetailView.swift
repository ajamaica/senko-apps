import SwiftUI

@MainActor struct ShadowVoiceProviderDetailView: View {
    let instanceId: String
    @ObservedObject private var store = ProviderConfigStore.shared
    @State private var test: TestTarget?
    private struct TestTarget: Identifiable { let id = UUID(); let entry: ModelEntry }
    private var instance: ProviderInstance? { store.instance(for: instanceId) }
    private var shadow: ProviderConfigStore.ShadowVoiceProvider? { store.shadowVoiceProviders().first { $0.instanceId == instanceId } }
    var body: some View {
        List {
            Section {
                if let instance {
                    Text(instance.label)
                    if let endpoint = instance.effectiveCustomBaseURL { Text(endpoint).senkoType(.caption).monospaced().lineLimit(1).truncationMode(.middle) }
                }
                Text("Credentials and connection settings are shared with the provider.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                Toggle("Show in Voice Services", isOn: Binding(get: { !store.isVoiceShadowDisabled(instanceId) }, set: { store.setVoiceShadowDisabled(!$0, for: instanceId) }))
            }
            if let shadow {
                Section("Speech recognition") { ForEach(shadow.inputModels) { row($0, symbol: "mic") } }
                Section("Speech synthesis (TTS)") { ForEach(shadow.outputModels) { row($0, symbol: "speaker.wave.2") } }
            }
        }.senkoSettingsPage().senkoNavigationTitle(Text(shadow?.displayName ?? instance?.label ?? AppLocalized("Voice services")))
        .sheet(item: $test) { ModelQuickTestSheet(entry: $0.entry).presentationDetents([.medium, .large]) }
    }
    private func row(_ entry: ModelEntry, symbol: String) -> some View {
        Button { test = .init(entry: entry) } label: {
            Label(entry.model.displayName.isEmpty ? entry.model.id : entry.model.displayName, systemImage: symbol).frame(minHeight: 48)
        }
    }
}
