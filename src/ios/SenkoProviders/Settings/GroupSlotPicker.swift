import SwiftUI

@MainActor struct GroupSlotPicker: View {
    let label: LocalizedStringKey
    @Binding var selection: String?
    var voiceDirection: VoiceDirection? = nil
    var isVision = false
    @ObservedObject private var store = ProviderConfigStore.shared
    @State private var creating = false

    var body: some View {
        Menu {
            Button { selection = nil } label: { Label("None", systemImage: "minus.circle") }
            ForEach(store.modelGroups) { group in
                Button { selection = group.id } label: {
                    if selection == group.id { Label(group.name, systemImage: "checkmark") }
                    else { Text(group.name) }
                }
            }
            Divider()
            Button { creating = true } label: { Label("Create Group", systemImage: "plus") }
        } label: {
            HStack {
                Text(label).foregroundStyle(SenkoColor.ink); Spacer()
                Text(selection.flatMap(store.group(for:))?.name ?? AppLocalized("None"))
                    .foregroundStyle(SenkoColor.secondary)
                Image(systemName: "chevron.up.chevron.down").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary)
            }.frame(minHeight: 48)
        }
        .sheet(isPresented: $creating) { NavigationStack { UnifiedModelPicker(config: createGroupConfig()) } }
    }

    private func createGroupConfig() -> ModelPickerConfig {
        let modality: [ModelModality]? = isVision ? [.imageInput] : voiceDirection.map { [$0 == .input ? .audioInput : .audioOutput] }
        let note = isVision ? AppLocalized("Choose models that can understand images.") : voiceDirection?.filterNote
        return ModelPickerConfig(title: "Create Group", mode: .multi, explicitPreferModality: modality,
            groupScope: .none, headerNote: note, showGroups: false, onAddMulti: { ids in
                guard !ids.isEmpty else { return }
                let base = Self.suggestedName(for: self.voiceDirection, isVision: self.isVision)
                let taken = Set(self.store.modelGroups.map(\.name))
                var name = base
                var suffix = 2
                while taken.contains(name) { name = "\(base) \(suffix)"; suffix += 1 }
                let group = ModelGroup(name: name, memberEntryIds: ids.sorted())
                self.store.addGroup(group)
                self.selection = group.id
            })
    }
    static func suggestedName(for dir: VoiceDirection?, isVision: Bool = false) -> String {
        if isVision { return AppLocalized("Vision Input") }
        if let dir { return dir == .input ? AppLocalized("Voice Input") : AppLocalized("Voice Output") }
        return AppLocalized("New Group")
    }
}
