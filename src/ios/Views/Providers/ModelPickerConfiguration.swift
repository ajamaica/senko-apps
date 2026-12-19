import SwiftUI
import AVFoundation

struct ModelPickerConfig {
    var title: LocalizedStringKey = "Choose model"
    var mode: Mode = .single
    var explicitPreferModality: [ModelModality]?
    var groupScope: GroupScope = .all
    var candidateFilter: ((ModelEntry) -> Bool)?
    var groupFilter: (@MainActor (ModelGroup) -> Bool)?
    var isDisabled: ((ModelEntry) -> Bool)?
    var existingIds: (@MainActor () -> Set<String>)?
    var headerNote: String?
    var showGroups = true
    var featuredGroupIds: (@MainActor () -> [String])?
    var showCreateGroup = false
    var createGroupDirection: VoiceDirection?
    var dismissOnSelect = true
    var currentEntryId: (@MainActor () -> String?)?
    var currentGroupId: (@MainActor () -> String?)?
    var defaultEntryId: (@MainActor () -> String?)?
    var defaultGroupId: (@MainActor () -> String?)?
    var onSelect: (@MainActor (ModelEntry) -> Void)?
    var onSelectGroup: (@MainActor (ModelGroup) -> Void)?
    var onSelectInGroup: (@MainActor (ModelEntry, ModelGroup) -> Void)?
    var onAddMulti: (@MainActor (Set<String>) -> Void)?

    enum Mode { case single, multi }
    enum GroupScope { case all, single(String?), none }

    @MainActor var effectivePreferModality: [ModelModality]? {
        if let explicitPreferModality { return explicitPreferModality }
        guard case .single(let identifier?) = groupScope else { return nil }
        let store = ProviderConfigStore.shared
        if identifier == store.voiceInputGroupId { return [.audioInput] }
        if identifier == store.voiceOutputGroupId { return [.audioOutput] }
        // Adding to the image-understanding group offers only models that accept images.
        if identifier == store.visionGroupId { return [.imageInput] }
        return nil
    }

    @MainActor static func voiceInput() -> Self { voiceConfiguration(input: true) }
    @MainActor static func voiceOutput() -> Self { voiceConfiguration(input: false) }

    @MainActor static func agentLoopAddModels() -> Self {
        var result = Self()
        result.mode = .multi
        result.groupScope = .none
        // Models already in the loop through one of its groups count as present too.
        result.existingIds = {
            let store = ProviderConfigStore.shared
            var present = Set(store.agentLoopModelEntryIds)
            for group in store.agentLoopGroupIds {
                present.formUnion(store.group(for: group)?.memberEntryIds ?? [])
            }
            return present
        }
        result.onAddMulti = { additions in
            for identifier in additions.sorted() {
                ProviderConfigStore.shared.addAgentLoopEntry(identifier)
            }
        }
        return result
    }

    @MainActor private static func voiceConfiguration(input: Bool) -> Self {
        let store = ProviderConfigStore.shared
        let selection = VoiceSelectionStore.shared
        var result = Self()
        result.title = input ? "Voice Input" : "Voice Output"
        let modality: ModelModality = input ? .audioInput : .audioOutput
        result.explicitPreferModality = [modality]
        result.groupScope = .single(input ? store.voiceInputGroupId : store.voiceOutputGroupId)
        result.showCreateGroup = true
        result.createGroupDirection = input ? .input : .output
        result.isDisabled = { !$0.model.capabilities.supportedModalities.contains(modality) }
        if !input {
            result.candidateFilter = { $0.providerInstanceId != SenkoManaged.instanceID }
        }
        result.currentEntryId = {
            if let identifier = input ? selection.inputEntryId : selection.outputEntryId {
                return identifier
            }
            let group = input ? store.voiceInputGroupId : store.voiceOutputGroupId
            return group == nil ? VoiceProviderResolver.systemEntryId : nil
        }
        result.currentGroupId = {
            let identifier = input ? selection.inputEntryId : selection.outputEntryId
            return identifier == nil ? (input ? store.voiceInputGroupId : store.voiceOutputGroupId) : nil
        }
        result.onSelect = { entry in
            var identifier = entry.id
            if entry.providerInstanceId == SystemVoiceProvider.builtinProviderId {
                let specific = input
                    ? ["system-asr-online", "system-asr-offline"].contains(entry.model.id)
                    : entry.model.id.contains(".")
                if !specific { identifier = VoiceProviderResolver.systemEntryId }
            }
            if input { selection.inputEntryId = identifier }
            else {
                selection.outputEntryId = identifier
                // Otherwise the player keeps speaking with the model it last used.
                VoiceOutputPlayer.shared.resetActiveModel()
            }
        }
        result.onSelectGroup = { group in
            let entries = group.memberEntryIds.compactMap {
                store.entry(for: $0) ?? ModelPickerSystem.entry($0)
            }
            guard let entry = entries.first(where: {
                $0.model.capabilities.supportedModalities.contains(modality)
            }) ?? entries.first else {
                if !input { VoiceOutputPlayer.shared.resetActiveModel() }
                return
            }
            if input { selection.inputEntryId = entry.id }
            else {
                selection.outputEntryId = entry.id
                VoiceOutputPlayer.shared.resetActiveModel()
            }
        }
        return result
    }
}

@MainActor enum ModelPickerSystem {
    static func entry(_ id: String, outputContext: Bool = false) -> ModelEntry? {
        guard VoiceProviderResolver.isSystemEntry(id) else { return nil }
        if let voice = VoiceProviderResolver.selectedSystemVoiceId(id),
           let catalogEntry = SystemVoiceCatalog.entry(forCompositeId: id) {
            return make(voice, catalogEntry.model.displayName, .audioOutput,
                        provider: catalogEntry.model.provider)
        }
        switch id.split(separator: "/").last.map(String.init) {
        case "system-asr-online": return .systemASROnline
        case "system-asr-offline": return .systemASROffline
        case "system-asr", "input": return .systemASR
        case "system-tts", "output": return .systemTTS
        default: return outputContext ? .systemTTS : .systemASR
        }
    }

    static func rowKey(_ id: String?) -> String {
        guard let id else { return "" }
        for key in ["system-asr-online", "system-asr-offline"] {
            if id.hasSuffix("/" + key) { return key }
        }
        return VoiceProviderResolver.selectedSystemVoiceId(id) ?? ""
    }

    nonisolated static func make(_ id: String, _ name: String, _ modality: ModelModality, provider: String = "system") -> ModelEntry {
        let model = LLMModel(id: id, displayName: name, provider: provider, modalityOverride: modality)
        return ModelEntry(uuid: id, providerInstanceId: SystemVoiceProvider.builtinProviderId,
                          model: model, isHidden: true)
    }
}

extension ModelEntry {
    static let systemASROnline = ModelPickerSystem.make("system-asr-online", AppLocalized("System Recognition (Online)"), .audioInput)
    static let systemASROffline = ModelPickerSystem.make("system-asr-offline", AppLocalized("System Recognition (Offline)"), .audioInput)
    static let systemASR = ModelPickerSystem.make("system-asr", AppLocalized("System Speech Recognition"), .audioInput)
    static let systemTTS = ModelPickerSystem.make("system-tts", AppLocalized("System Voice (Auto)"), .audioOutput)

    @MainActor static func systemTTSVoiceEntries() -> [ModelEntry] {
        SystemVoiceCatalog.ttsModels().map { model in
            ModelEntry(providerInstanceId: SystemVoiceProvider.builtinProviderId, model: model, isHidden: true)
        }
    }
}
