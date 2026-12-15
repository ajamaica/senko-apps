import Foundation

extension AIChatViewModel {
    private struct ProviderSelectionKey: Hashable {
        let session: String
        let model: String
        let group: String
        let config: UInt
        let auth: UInt
    }
    private enum ProviderSelection { case none, entry(String) }
    private static var providerSelections: [ProviderSelectionKey: ProviderSelection] = [:]

    func resolveCurrentEntry() -> ModelEntry? {
        #if DEBUG
        if forcesNoModel { return nil }
        if let entryOverride { return entryOverride }
        #endif
        let store = ProviderConfigStore.shared
        let key = ProviderSelectionKey(session: sessionId ?? "", model: cachedSessionModelId,
            group: store.defaultPrimaryGroupId ?? "", config: store.configRevision, auth: store.authRevision)
        if let saved = Self.providerSelections[key] {
            switch saved {
            case .none: return nil
            case .entry(let id): if let entry = store.entry(for: id) { return entry }
            }
        }
        let result = selectCurrentProvider(in: store)
        Self.providerSelections[key] = result.map { ProviderSelection.entry($0.id) } ?? ProviderSelection.none
        return result
    }

    private func selectCurrentProvider(in store: ProviderConfigStore) -> ModelEntry? {
        if let sessionId, let binding = store.binding(for: sessionId) {
            switch binding.primarySource {
            case .directEntry(let id, _):
                if let entry = store.entry(for: id) { return entry }
            case .group(let id, let resolved):
                if let cached = store.entry(for: resolved), Self.isAvailable(cached, in: store) { return cached }
                if let group = store.group(for: id), let reference = ModelGroupRouter.resolve(group: group, sessionId: sessionId, store: store),
                   let entry = store.entry(for: reference) { return entry }
            }
        }
        if !cachedSessionModelId.isEmpty {
            let candidates = store.modelEntries.filter { !$0.isHidden && $0.model.id == cachedSessionModelId }
            if let id = store.defaultPrimaryGroupId, let group = store.group(for: id) {
                let memberIDs = Set(group.memberEntryIds.compactMap { store.entry(for: $0)?.id })
                let grouped = candidates.filter { memberIDs.contains($0.id) }
                if let entry = grouped.first(where: { Self.isAvailable($0, in: store) }) ?? grouped.first { return entry }
            }
            if let entry = candidates.first(where: { Self.isAvailable($0, in: store) })
                ?? candidates.first(where: { store.instance(for: $0.providerInstanceId)?.isEnabled == true })
                ?? candidates.first { return entry }
        }
        if let id = store.defaultPrimaryGroupId, let group = store.group(for: id),
           let reference = ModelGroupRouter.resolve(group: group, sessionId: sessionId ?? "__resolve__", store: store) {
            return store.entry(for: reference)
        }
        return nil
    }

    func resolveSubEntry() -> ModelEntry? {
        let store = ProviderConfigStore.shared
        if let sessionId, let source = store.binding(for: sessionId)?.subModelSource,
           let entry = Self.resolveSourceForSubTasks(source, sessionId: sessionId, store: store) { return entry }
        return resolveCurrentEntry()
    }

    static func resolveSourceForSubTasks(_ source: SessionModelSource, sessionId: String, store: ProviderConfigStore) -> ModelEntry? {
        switch source {
        case .directEntry(let id, _): return store.entry(for: id)
        case .group(let id, let resolved):
            if let group = store.group(for: id), let reference = ModelGroupRouter.resolve(group: group, sessionId: sessionId, store: store),
               let entry = store.entry(for: reference) { return entry }
            if let entry = store.entry(for: resolved), isAvailable(entry, in: store) { return entry }
            return nil
        }
    }

    private static func isAvailable(_ entry: ModelEntry, in store: ProviderConfigStore) -> Bool {
        guard !entry.isHidden, let instance = store.instance(for: entry.providerInstanceId) else { return false }
        return instance.isEnabled && instance.hasAnyCredential
    }

    static func isTitleEligible(_ entry: ModelEntry) -> Bool {
        if let modality = entry.baseModel.modalityOverride, !modality.contains(.textOutput) { return false }
        let id = entry.model.id.lowercased()
        return !["tts", "voiceclone", "voicedesign", "embedding", "embed-", "whisper", "image", "video"].contains(where: id.contains)
    }

    static func regenerateTitleCandidates(sessionId: String) async -> [ModelEntry] {
        let store = ProviderConfigStore.shared
        var result: [ModelEntry] = []
        var seen: Set<String> = []
        func append(_ entry: ModelEntry?) {
            guard let entry, isAvailable(entry, in: store), isTitleEligible(entry), seen.insert(entry.id).inserted else { return }
            result.append(entry)
        }
        if let binding = store.binding(for: sessionId) {
            if let sub = binding.subModelSource { append(resolveSourceForSubTasks(sub, sessionId: sessionId, store: store)) }
            append(resolveSourceForSubTasks(binding.primarySource, sessionId: sessionId, store: store))
        }
        if result.isEmpty, let session = try? await ChatStore.shared.getSession(sessionId), !session.modelId.isEmpty {
            append(store.modelEntries.first { $0.model.id == session.modelId && isAvailable($0, in: store) && isTitleEligible($0) })
        }
        if let id = store.defaultPrimaryGroupId, let group = store.group(for: id),
           let reference = ModelGroupRouter.resolve(group: group, sessionId: sessionId, store: store) {
            append(store.entry(for: reference))
        }
        for entry in store.modelEntries { append(entry) }
        return result
    }
}
