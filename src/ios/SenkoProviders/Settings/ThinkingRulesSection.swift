import SwiftUI

struct ThinkingRuleEditorRequest: Identifiable, Equatable {
    let rule: ThinkingRule?
    let isNew: Bool
    var id: String { (rule?.id ?? "new") + (isNew ? ":new" : ":edit") }
}

@MainActor struct ThinkingRulesSection: View {
    let instanceId: String
    let sampleModelId: String?
    @Binding var editorRequest: ThinkingRuleEditorRequest?
    @ObservedObject private var store = ProviderConfigStore.shared
    private struct Snapshot {
        var custom: [ThinkingRule] = []
        var builtIns: [ThinkingRule] = []
    }
    @State private var snapshot = Snapshot()
    @State private var busy = false
    @State private var expanded = false
    @State private var failed = false
    private var supportsCustomRules: Bool {
        guard let provider = store.instance(for: instanceId) else { return false }
        if [.anthropic, .gemini, .antigravity, .openAIResponses].contains(provider.providerType) { return false }
        return provider.credentialType != .oauth || provider.effectiveCustomBaseURL != nil
    }
    var body: some View {
        Section {
            if supportsCustomRules {
                ForEach(snapshot.custom) { rule in
                    Button { editorRequest = .init(rule: rule, isNew: false) } label: { row(rule) }
                        .accessibilityIdentifier("thinking.rule." + rule.id)
                }.onDelete(perform: delete).onMove(perform: move)
                DisclosureGroup(isExpanded: $expanded) {
                    ForEach(snapshot.builtIns) { rule in
                        Button { editorRequest = .init(rule: rule, isNew: true) } label: { row(rule) }
                    }
                } label: {
                    HStack { Label("Built-in rules", systemImage: "lock"); Spacer(); Text(snapshot.builtIns.count, format: .number).foregroundStyle(SenkoColor.secondary) }
                }
                Button { editorRequest = .init(rule: nil, isNew: true) } label: { Label("Add Rule", systemImage: "plus") }
                    .accessibilityIdentifier("thinking.add")
            } else {
                Text("Senko manages thinking for this connection. Custom rules require Chat Completions.").foregroundStyle(SenkoColor.secondary)
            }
        } header: {
            HStack { Text("Thinking Rules"); Spacer(); if supportsCustomRules && !snapshot.custom.isEmpty { EditButton() }; if busy { SenkoSpinner() } }
        } footer: {
            if supportsCustomRules {
                VStack(alignment: .leading, spacing: 4) {
                    Text("The first matching rule is used. Built-in rules can be copied but not deleted.")
                    if let match = resolvedHitDescription() { Text(match) }
                }
            }
        }
        .disabled(busy)
        .task(id: instanceId) { await reload() }
        .onChange(of: editorRequest) { _, value in if value == nil { Task { await reload() } } }
        .alert("Could not save changes", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }
    private func row(_ rule: ThinkingRule) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(rule.label).foregroundStyle(SenkoColor.ink)
            Text(rule.scope.displayText).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            if let format = rule.wireFormat { Text(format.displaySummary).senkoType(.caption).monospaced().foregroundStyle(SenkoColor.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
    }
    private func resolvedHitDescription() -> String? {
        guard let sampleModelId, let match = (snapshot.custom + snapshot.builtIns).enumerated().first(where: { $0.element.scope.matches(sampleModelId) }) else { return nil }
        return "\(match.offset + 1). \(match.element.label)"
    }
    private func reload() async {
        let custom = await store.thinkingRules(for: instanceId)
        guard !Task.isCancelled else { return }
        snapshot = .init(custom: custom, builtIns: ThinkingRuleResolver.builtInRulesForDisplay(instanceId: instanceId))
    }
    private func delete(_ offsets: IndexSet) {
        guard !busy else { return }
        let ids = offsets.compactMap { snapshot.custom.indices.contains($0) ? snapshot.custom[$0].id : nil }
        busy = true
        Task {
            var succeeded = true
            for id in ids { if !(await store.deleteThinkingRule(id: id, instanceId: instanceId)) { succeeded = false } }
            await reload(); failed = !succeeded; busy = false
        }
    }
    private func move(_ offsets: IndexSet, _ destination: Int) {
        guard !busy else { return }
        var ordered = snapshot.custom
        ordered.move(fromOffsets: offsets, toOffset: destination)
        busy = true
        Task {
            let succeeded = await store.reorderThinkingRules(instanceId: instanceId, orderedIds: ordered.map(\.id))
            await reload(); failed = !succeeded; busy = false
        }
    }
}
