import SwiftUI

@MainActor struct ProviderInstancesView: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @AppStorage("cloudSync.v2.enabled") private var syncEnabled = false
    @State private var editMode: EditMode = .inactive
    @State private var adding = false
    @State private var deleting: ProviderInstance?
    @State private var editing: ProviderInstance?
    @State private var syncing = false
    @State private var syncResult: String?
    private var presentation: ProviderListPresentation { .init(store: store) }
    private var hasInstances: Bool { store.instances.contains { $0.id != SenkoManaged.instanceID } }

    var body: some View {
        List {
            Group {
                if !hasInstances {
                    Section {
                        Text("Connect a provider to use its models.").foregroundStyle(SenkoColor.secondary)
                        Button { adding = true } label: { Label("Add provider", systemImage: "plus") }.buttonStyle(.senko(.secondary))
                    }
                }
                ForEach(ProviderType.allCases) { type in
                    let members = store.instances.filter { $0.providerType == type && $0.id != SenkoManaged.instanceID }
                    if !members.isEmpty {
                        Section(type.displayName) {
                            ForEach(members) { instance in
                                NavigationLink { ProviderInstanceDetailView(instanceId: instance.id) } label: { row(instance) }
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) { deleting = instance } label: { Label("Delete", systemImage: "trash") }
                                        Button { editing = store.instance(for: instance.id) } label: { Label("Edit", systemImage: "pencil") }
                                    }
                            }
                            .onMove { source, destination in
                                presentation.moveInstances(in: type, from: source, to: destination)
                            }
                        }
                    }
                }
                let shadows = store.shadowVoiceProviders()
                if !shadows.isEmpty {
                    Section {
                        ForEach(shadows) { shadow in
                            NavigationLink { ShadowVoiceProviderDetailView(instanceId: shadow.instanceId) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(shadow.displayName, systemImage: "waveform")
                                    HStack {
                                        if !shadow.inputModels.isEmpty { Text(String(format: AppLocalized("Speech recognition: %lld"), shadow.inputModels.count)) }
                                        if !shadow.outputModels.isEmpty { Text(String(format: AppLocalized("Speech synthesis: %lld"), shadow.outputModels.count)) }
                                    }.senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                                }.frame(minHeight: 48)
                            }
                        }
                    } header: { Text("Voice services") } footer: {
                        if store.hasFoldedShadowDuplicates() { Text("Duplicate voice services appear together.") }
                    }
                }

            }.listRowBackground(SenkoColor.surface)
        }
        .senkoNavigationTitle(Text("Custom providers"))
        .senkoSettingsChrome()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if hasInstances {
                    Button { withSenkoAnimation { editMode = editMode.isEditing ? .inactive : .active } } label: {
                        SenkoCircleLabel(symbol: editMode.isEditing ? "checkmark" : "pencil")
                    }.buttonStyle(.senkoCircle).accessibilityLabel(editMode.isEditing ? "Done" : "Edit")
                }
            }.sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .topBarTrailing) {
                if #available(iOS 17, *), syncEnabled {
                    Button { Task { await synchronize() } } label: { SenkoCircleLabel(symbol: "arrow.triangle.2.circlepath") }
                        .buttonStyle(.senkoCircle).accessibilityLabel("Sync now")
                        .disabled(syncing)
                }
                Button { adding = true } label: { SenkoCircleLabel(symbol: "plus") }.buttonStyle(.senkoCircle).accessibilityLabel("Add provider")
            }.sharedBackgroundVisibility(.hidden)
        }
        .environment(\.editMode, $editMode)
        .sheet(isPresented: $adding) { NavigationStack { AddProviderView() } }
        .navigationDestination(item: $editing) { ProviderInstanceDetailView(instanceId: $0.id) }
        .confirmationDialog("Delete provider?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { store.removeInstance(deleting.id) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
        .overlay(alignment: .top) {
            if let syncResult { Label(syncResult, systemImage: "arrow.triangle.2.circlepath").padding().background(.regularMaterial, in: Capsule()).accessibilityAddTraits(.updatesFrequently) }
        }
    }
    private func row(_ instance: ProviderInstance) -> some View {
        let credential = presentation.display(instance)
        let count = store.visibleEntries(for: instance.id).count
        return HStack(spacing: 12) {
            Circle().fill(credential.isConfigured && instance.isEnabled ? SenkoColor.success : SenkoColor.secondary).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(instance.label)
                Text(instance.providerType == .apple ? "Apple" : instance.credentialType == .apiKey ? "API Key" : "OAuth").senkoType(.caption)
                Text(credential.summary).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if count > 0 { Text(String(format: AppLocalized("%lld models"), count)).senkoType(.caption) }
                if !instance.isEnabled { Text("Disabled").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
            }
        }.frame(minHeight: 48).accessibilityElement(children: .combine)
    }
    private func synchronize() async {
        guard !syncing else { return }
        syncing = true
        _ = await ForceSyncHelper.markProvidersDirty()
        _ = await ForceSyncHelper.bidirectionalSync(recordTypes: ["ProviderConfig", "ProviderConfigV2", "ProviderInstanceV3", "ProviderModelEntryV3", "ProviderModelGroupV3", "ProviderThinkingRuleV3"])
        syncing = false
        syncResult = AppLocalized("Syncing providers via iCloud")
        try? await Task.sleep(for: .seconds(3))
        syncResult = nil
    }
}
