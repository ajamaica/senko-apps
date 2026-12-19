import SwiftUI

/// Owns one selection attempt, including draft creation and its lifetime.
@MainActor final class SessionModelSelection: ObservableObject {
    enum Choice { case group(ModelGroup), entry(ModelEntry, ModelGroup?) }
    struct Confirmation: Identifiable {
        let id = UUID()
        let choice: Choice
        let entry: ModelEntry
        let output: String
    }
    let sessionId: String?
    private let store: ProviderConfigStore
    private let ensureSessionId: (() async -> String)?
    private var dismiss: () -> Void
    @Published private(set) var confirmation: Confirmation?
    @Published private(set) var isBinding = false
    private var work: Task<Void, Never>?
    private var generation = UUID()
    private var acceptsSelection = true
    private var committed = false

    init(sessionId: String?, ensureSessionId: (() async -> String)? = nil,
         store: ProviderConfigStore = .shared, dismiss: @escaping () -> Void = {}) {
        self.sessionId = sessionId; self.ensureSessionId = ensureSessionId
        self.store = store; self.dismiss = dismiss
    }
    func activate() { acceptsSelection = !committed }
    func onCompletion(_ action: @escaping () -> Void) { dismiss = action }
    var currentEntryId: String? {
        if let sessionId, let binding = store.binding(for: sessionId) {
            switch binding.primarySource {
            case .directEntry(let id, _): return id
            case .group(_, let id): return id
            }
        }
        guard let groupId = store.defaultPrimaryGroupId, let group = store.group(for: groupId) else { return nil }
        return group.memberEntryIds.first { id in
            guard let entry = store.entry(for: id), !entry.isHidden,
                  let instance = store.instance(for: entry.providerInstanceId), instance.isEnabled else { return false }
            return true
        } ?? group.memberEntryIds.first
    }
    var currentGroupId: String? {
        guard let sessionId, let binding = store.binding(for: sessionId) else { return store.defaultPrimaryGroupId }
        if case .group(let id, _) = binding.primarySource { return id }
        return nil
    }
    /// Collapses single-model wrapper groups to nil so the chat picker marks the underlying model row directly.
    var effectiveCurrentGroupId: String? {
        ModelPickerSelection.effectiveGroupId(currentGroupId, groups: store.modelGroups)
    }
    func nonTextOutputLabel(for model: LLMModel) -> String? {
        guard let flags = model.modalityOverride else { return nil }
        if flags.contains(.imageOutput) { return AppLocalized("images") }
        if flags.contains(.audioOutput) { return AppLocalized("audio") }
        if flags.contains(.videoOutput) { return AppLocalized("video") }
        return nil
    }
    func choose(_ entry: ModelEntry, in group: ModelGroup? = nil) {
        guard acceptsSelection, !committed, !isBinding, confirmation == nil else { return }
        if group == nil,
           entry.providerInstanceId == SenkoManaged.instanceID,
           let managedGroup = store.group(for: ModelPickerSelection.managedDefaultGroupId),
           managedGroup.memberEntryIds == [entry.id] {
            offer(.group(managedGroup), checking: entry)
            return
        }
        offer(.entry(entry, group), checking: entry)
    }
    func choose(_ group: ModelGroup) {
        guard acceptsSelection, !committed, !isBinding, confirmation == nil else { return }
        let entry = sessionId.flatMap { ModelGroupRouter.resolve(group: group, sessionId: $0, store: store) }.flatMap(store.entry(for:))
        offer(.group(group), checking: entry)
    }
    private func offer(_ choice: Choice, checking entry: ModelEntry?) {
        if let entry, let output = nonTextOutputLabel(for: entry.model) {
            confirmation = .init(choice: choice, entry: entry, output: output)
        } else { start(choice) }
    }
    func clearConfirmation() { confirmation = nil }
    func acceptConfirmation(_ pending: Confirmation) {
        guard confirmation == nil || confirmation?.id == pending.id else { return }
        confirmation = nil
        start(pending.choice)
    }
    func resolveSessionId() async -> String? {
        if let sessionId { return sessionId }
        return await ensureSessionId?()
    }
    func bindToGroup(_ group: ModelGroup) { start(.group(group)) }
    func bindToEntry(_ entry: ModelEntry, inGroup group: ModelGroup?) { start(.entry(entry, group)) }

    private func start(_ choice: Choice) {
        guard acceptsSelection, !committed, !isBinding else { return }
        isBinding = true
        let token = UUID(); generation = token
        work = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == token { isBinding = false; work = nil }
            }
            guard !Task.isCancelled, generation == token else { return }
            guard let id = await resolveSessionId(), !Task.isCancelled, generation == token else { return }
            let source: SessionModelSource
            let group: ModelGroup?
            let entry: ModelEntry?
            switch choice {
            case .group(let selected):
                group = selected
                let reference = ModelGroupRouter.resolve(group: selected, sessionId: id, store: store) ?? ""
                source = .group(groupId: selected.id, resolvedEntryId: reference)
                entry = store.entry(for: reference)
            case .entry(let selected, let selectedGroup):
                group = selectedGroup; entry = selected
                source = selectedGroup.map { .group(groupId: $0.id, resolvedEntryId: selected.id) } ?? .directEntry(modelEntryId: selected.id)
            }
            committed = true
            let old = store.binding(for: id)
            store.setBinding(.init(sessionId: id, primarySource: source, subModelSource: old?.subModelSource), for: id)
            if let level = group?.defaultThinkingLevel {
                var inference = store.inferenceConfig(for: id) ?? .init()
                inference.thinkingLevel = level
                store.setInferenceConfig(inference, for: id)
            }
            var info: [String: Any] = ["sessionId": id]
            if let group { info["groupId"] = group.id }
            NotificationCenter.default.post(name: .sessionModelBindingChanged, object: nil, userInfo: info)
            // Once committed, finish the matching chat metadata write even if the view leaves.
            if let entry { await ChatStore.shared.updateSessionModelId(id, modelId: entry.model.id) }
            if !Task.isCancelled, generation == token { dismiss() }
        }
    }
    func cancel() {
        dismiss = {}
        acceptsSelection = false
        generation = UUID()
        work?.cancel(); work = nil
        confirmation = nil; isBinding = false
    }
}
