import Foundation

/// Voice selection and fallback rules captured by the native routing contracts.
@MainActor enum VoiceProviderResolver {
    static let systemEntryId = SystemVoiceProvider.builtinProviderId
    enum SystemInputMode { case auto, online, offline }

    private static let diagnostics = AppLogger(category: "VoiceResolver")
    private static var store: ProviderConfigStore { .shared }
    private static var selection: VoiceSelectionStore { .shared }
    private static var inputGroup: ModelGroup? { store.voiceInputGroupId.flatMap { store.group(for: $0) } }
    private static var outputGroup: ModelGroup? { store.voiceOutputGroupId.flatMap { store.group(for: $0) } }

    static func isSystemEntry(_ entryId: String?) -> Bool {
        guard let entryId else { return false }
        return entryId == systemEntryId || entryId.hasPrefix(systemEntryId + "/")
    }

    static func selectedSystemVoiceId(_ entryId: String?) -> String? {
        let prefix = systemEntryId + "/"
        guard let entryId, entryId.hasPrefix(prefix) else { return nil }
        let voice = String(entryId.dropFirst(prefix.count))
        return voice.contains(".") ? voice : nil
    }

    static func resolvedSystemOutputVoiceId() -> String? {
        if let voice = selectedSystemVoiceId(selection.outputEntryId) { return voice }
        return outputGroup?.memberEntryIds.lazy.compactMap { selectedSystemVoiceId($0) }.first
    }

    static func resolvedSystemInputMode() -> SystemInputMode {
        let references = [selection.inputEntryId].compactMap { $0 } + (inputGroup?.memberEntryIds ?? [])
        for reference in references {
            if reference.hasSuffix("/system-asr-online") { return .online }
            if reference.hasSuffix("/system-asr-offline") { return .offline }
        }
        return .auto
    }

    static func resolvedInputEntry() -> ModelEntry? {
        if isSystemEntry(selection.inputEntryId) { return nil }
        if let override = eligible(selection.inputEntryId, direction: .input) { return override }
        let fallback = entries(in: inputGroup, direction: .input).first
        if let ignored = selection.inputEntryId {
            let label = fallback?.model.displayName ?? "System"
            diagnostics.info("inputEntryId override '\(ignored)' not usable → fallback to \(label)")
        }
        return fallback
    }

    static func resolvedInputCandidates(loadBalanceSeed: Int = 0) -> [ModelEntry] {
        if isSystemEntry(selection.inputEntryId) { return [] }
        let override = eligible(selection.inputEntryId, direction: .input)
        let group = inputGroup
        var candidates = entries(in: group, direction: .input)
        if group?.strategy == .loadBalance, candidates.count > 1 {
            let offset = Int(loadBalanceSeed.magnitude % UInt(candidates.count))
            candidates = Array(candidates.dropFirst(offset)) + candidates.prefix(offset)
        }
        return unique([override].compactMap { $0 } + candidates)
    }

    static func resolvedOutputCandidates(sessionId: String? = nil) -> [ModelEntry] {
        if store.usesSenko(sessionId: sessionId) {
            return [eligible(SenkoManaged.instanceID + "/senko-voice", direction: .output)].compactMap { $0 }
        }
        let override = eligible(selection.outputEntryId, direction: .output)
        let candidates = [override].compactMap { $0 } + entries(in: outputGroup, direction: .output)
        return unique(candidates.filter { $0.providerInstanceId != SenkoManaged.instanceID })
    }

    static func resolvedOutputEntry(sessionId: String? = nil) -> ModelEntry? {
        if !store.usesSenko(sessionId: sessionId), isSystemEntry(selection.outputEntryId) { return nil }
        return resolvedOutputCandidates(sessionId: sessionId).first
    }

    static func outputProvider(sessionId: String? = nil) -> any VoiceOutputCapable {
        if let entry = resolvedOutputEntry(sessionId: sessionId), let provider = outputProvider(for: entry) {
            diagnostics.info("Resolved voice provider from entry \(entry.id)")
            return provider
        }
        return SystemVoiceProvider.shared
    }

    static func senkoVoiceOutputProvider(sessionId: String? = nil) -> (any VoiceOutputCapable)? {
        guard store.usesSenko(sessionId: sessionId),
              let entry = eligible(SenkoManaged.instanceID + "/senko-voice", direction: .output),
              let provider = outputProvider(for: entry) else { return nil }
        diagnostics.info("Resolved Senko voice provider from entry \(entry.id)")
        return provider
    }

    static func inputProvider(for entry: ModelEntry) -> (any VoiceInputCapable)? {
        guard let instance = store.instance(for: entry.providerInstanceId),
              let provider = VoiceProviderFactory.make(for: instance), provider.supportsVoiceInput else { return nil }
        return provider
    }

    static func outputProvider(for entry: ModelEntry) -> (any VoiceOutputCapable)? {
        guard let instance = store.instance(for: entry.providerInstanceId),
              let provider = VoiceProviderFactory.make(for: instance), provider.supportsVoiceOutput else { return nil }
        return provider
    }

    static func inputModelLabel(includeInstance: Bool = true) -> String {
        guard let entry = resolvedInputEntry() else { return AppLocalized("System") }
        if includeInstance, !isSystemEntry(entry.id), let instance = store.instance(for: entry.providerInstanceId) {
            return entry.model.displayName + " · " + instance.label
        }
        return entry.model.displayName
    }

    static func inputGroupName() -> String? {
        guard let group = inputGroup else { return nil }
        guard let override = selection.inputEntryId else { return group.name }
        return group.memberEntryIds.contains(override) ? group.name : nil
    }

    private static func entries(in group: ModelGroup?, direction: VoiceDirection) -> [ModelEntry] {
        (group?.memberEntryIds ?? []).compactMap { eligible($0, direction: direction) }
    }

    private static func eligible(_ reference: String?, direction: VoiceDirection) -> ModelEntry? {
        guard let reference, let entry = store.entry(for: reference) else { return nil }
        let modalities = entry.model.capabilities.supportedModalities
        let acceptsAudio = direction == .input ? modalities.contains(.audioInput) : modalities.contains(.audioOutput)
        guard acceptsAudio, let instance = store.instance(for: entry.providerInstanceId),
              instance.isEnabled, (instance.id == systemEntryId || instance.hasAnyCredential) else { return nil }
        // Candidate eligibility only requires construction. Capability flags are
        // checked by the direct provider accessors, matching native behavior.
        return VoiceProviderFactory.make(for: instance) == nil ? nil : entry
    }

    private static func unique(_ entries: [ModelEntry]) -> [ModelEntry] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0.id).inserted }
    }
}
