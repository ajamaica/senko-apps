import Foundation

private let logger = AppLogger(category: "AIChatVM")

/// Decides which model a session is bound to and writes that binding into
/// the provider store.
///
/// New sessions walk four tiers [T-newchat-default-model-fallback-ios]:
///  0. the group picked with a long press on the new-chat button,
///  1. the default primary group,
///  2. the model of the most recent session that still resolves to a
///     usable entry here (the session row's `modelId` is the record),
///  3. the newest usable provider's newest text-output model,
/// so a fresh install with a single provider can chat straight away.
/// A session that arrived by sync gets the default group instead, routed to
/// the member running the session's own model when there is one.
///
/// "Usable" means not hidden, on an enabled instance that has a credential,
/// matching `ModelGroupRouter`.
@MainActor
struct SessionBindingResolver {
    let store: ProviderConfigStore
    /// Sessions newest first; `ChatStore.listSessions` in the app.
    let recentSessions: () async -> [ChatSession]

    /// How many recent sessions tier 2 looks at.
    static let lastUsedScanLimit = 20

    enum Tier: String {
        case longPressGroup = "tier=0 longpress-group"
        case defaultGroup = "tier=1 default-group"
        case lastUsed = "tier=2 last-used"
        case latestProvider = "tier=3 latest-provider"
    }

    /// A binding that was written.
    struct Outcome {
        let binding: SessionModelBinding
        let tier: Tier?
        /// The bound model's id, for the session row's `model_id`. Nil when
        /// the entry can't be looked up.
        let modelId: String?
    }

    init(store: ProviderConfigStore, recentSessions: @escaping () async -> [ChatSession]) {
        self.store = store
        self.recentSessions = recentSessions
    }

    // MARK: New sessions

    /// Binds a session that was just created. `keepThinkingLevel` is true
    /// when the user already picked a level before the first send, which
    /// the group's default must not overwrite [T-first-msg-thinking-level-clobber].
    func bindNewSession(_ sessionId: String, longPressGroupId: String?, keepThinkingLevel: Bool) async -> Outcome? {
        let sid = sessionId.prefix(8)
        if let outcome = bindToGroup(sessionId, longPressGroupId: longPressGroupId, keepThinkingLevel: keepThinkingLevel) {
            return outcome
        }
        logger.info("[NewSessionDefault] tier=1 default-group MISS sid=\(sid) defaultGroupId=\(store.defaultPrimaryGroupId?.prefix(8) ?? "nil") — falling through to tier=2 last-used")

        if let entry = await lastUsedEntry(excluding: sessionId) {
            return bindDirectly(sessionId, to: entry, tier: .lastUsed)
        }
        logger.info("[NewSessionDefault] tier=2 last-used MISS sid=\(sid) — falling through to tier=3 latest-provider")

        if let entry = latestProviderTextEntry() {
            return bindDirectly(sessionId, to: entry, tier: .latestProvider)
        }
        logger.warning("[NewSessionDefault] tier=3 latest-provider MISS sid=\(sid) — no usable provider; session left without binding")
        return nil
    }

    private func bindToGroup(_ sessionId: String, longPressGroupId: String?, keepThinkingLevel: Bool) -> Outcome? {
        guard let groupId = longPressGroupId ?? store.defaultPrimaryGroupId,
              let group = store.group(for: groupId),
              let entryId = ModelGroupRouter.resolve(group: group, sessionId: sessionId, store: store) else { return nil }
        let binding = SessionModelBinding(sessionId: sessionId,
                                          primarySource: .group(groupId: groupId, resolvedEntryId: entryId),
                                          subModelSource: subGroupSource(for: sessionId))
        store.setBinding(binding, for: sessionId)
        seedThinkingLevel(from: group, sessionId: sessionId, keepExisting: keepThinkingLevel)
        let tier: Tier = longPressGroupId != nil ? .longPressGroup : .defaultGroup
        let modelId = store.entry(for: entryId)?.model.id
        logger.info("[NewSessionDefault] \(tier.rawValue) sid=\(sessionId.prefix(8)) groupId=\(groupId.prefix(8)) entry=\(entryId.prefix(8)) modelId=\(modelId ?? "(entry missing in store)")")
        return Outcome(binding: binding, tier: tier, modelId: modelId)
    }

    private func bindDirectly(_ sessionId: String, to entry: ModelEntry, tier: Tier) -> Outcome {
        let binding = SessionModelBinding(sessionId: sessionId,
                                          primarySource: .directEntry(modelEntryId: entry.id),
                                          subModelSource: nil)
        store.setBinding(binding, for: sessionId)
        logger.info("[NewSessionDefault] \(tier.rawValue) sid=\(sessionId.prefix(8)) entry=\(entry.id.prefix(8)) modelId=\(entry.model.id) provider=\(entry.providerInstanceId.prefix(8))")
        return Outcome(binding: binding, tier: tier, modelId: entry.model.id)
    }

    // MARK: Synced sessions

    /// Gives a session that came from another device (and so never went
    /// through `bindNewSession` here) the binding a local session would
    /// have had. No-op when it already has one, or nothing resolves.
    @discardableResult
    func bindSyncedSession(_ sessionId: String, cachedModelId: String) -> Outcome? {
        guard store.binding(for: sessionId) == nil else { return nil }
        guard let groupId = store.defaultPrimaryGroupId, let group = store.group(for: groupId) else {
            logger.info("🔀ENSURE binding skip: no default primary group for session=\(sessionId)")
            return nil
        }
        let ownModel = cachedModelId.isEmpty ? nil : group.memberEntryIds.first { memberId in
            guard let entry = store.entry(for: memberId), !entry.isHidden, entry.model.id == cachedModelId else {
                return false
            }
            return isUsable(instanceId: entry.providerInstanceId)
        }
        guard let entryId = ownModel ?? ModelGroupRouter.resolve(group: group, sessionId: sessionId, store: store) else {
            logger.info("🔀ENSURE binding skip: no resolvable entry in default group for session=\(sessionId)")
            return nil
        }
        let binding = SessionModelBinding(sessionId: sessionId,
                                          primarySource: .group(groupId: groupId, resolvedEntryId: entryId),
                                          subModelSource: subGroupSource(for: sessionId))
        store.setBinding(binding, for: sessionId)
        seedThinkingLevel(from: group, sessionId: sessionId, keepExisting: false)
        logger.info("🔀ENSURE binding created for synced session=\(sessionId): group=\(groupId) entry=\(entryId) (cachedModelId=\(cachedModelId))")
        return Outcome(binding: binding, tier: nil, modelId: store.entry(for: entryId)?.model.id)
    }

    // MARK: Tier helpers

    /// Tier 2: the first of the recent sessions (skipping `excluding`) whose
    /// model is still a usable entry here. A model that only matches
    /// unusable entries doesn't stop the scan.
    func lastUsedEntry(excluding sessionId: String) async -> ModelEntry? {
        var scanned = 0
        for session in await recentSessions() where session.id != sessionId {
            guard scanned < Self.lastUsedScanLimit else { break }
            scanned += 1
            let matches = store.modelEntries.filter { !$0.isHidden && $0.model.id == session.modelId }
            if let usable = matches.first(where: { isUsable(instanceId: $0.providerInstanceId) }) {
                logger.info("[NewSessionDefault] last-used scan: sourceSession=\(session.id.prefix(8)) modelId=\(session.modelId) → entry=\(usable.id.prefix(8)) (scanned=\(scanned))")
                return usable
            }
            if !matches.isEmpty {
                logger.info("[NewSessionDefault] last-used scan: sourceSession=\(session.id.prefix(8)) modelId=\(session.modelId) matched \(matches.count) unusable entries — continuing")
            }
        }
        logger.info("[NewSessionDefault] last-used scan: exhausted (scanned=\(scanned)) — no usable match")
        return nil
    }

    /// Tier 3: newest usable instance, then its newest visible text-output
    /// entry. "Newest" is the end of the store's lists (things are appended
    /// when added); entries come in the store's display order.
    func latestProviderTextEntry() -> ModelEntry? {
        for instance in store.instances.reversed() {
            guard instance.isEnabled, instance.hasAnyCredential else {
                logger.info("[NewSessionDefault] latest-provider scan: skip instance=\(instance.label) (enabled=\(instance.isEnabled))")
                continue
            }
            let candidates = store.modelEntries.filter {
                $0.providerInstanceId == instance.id && !$0.isHidden && Self.producesText($0.model)
            }
            if let newest = candidates.last {
                logger.info("[NewSessionDefault] latest-provider scan: picked instance=\(instance.label) entry=\(newest.id.prefix(8)) modelId=\(newest.model.id)")
                return newest
            }
        }
        return nil
    }

    /// False for a model whose modality override lists image, audio or
    /// video output, even alongside text output (so a text+image model is
    /// never auto-picked); true with no override.
    static func producesText(_ model: LLMModel) -> Bool {
        guard let modality = model.modalityOverride else { return true }
        return modality.isDisjoint(with: [.imageOutput, .audioOutput, .videoOutput])
    }

    private func isUsable(instanceId: String) -> Bool {
        guard let instance = store.instance(for: instanceId) else { return false }
        return instance.isEnabled && instance.hasAnyCredential
    }

    private func subGroupSource(for sessionId: String) -> SessionModelSource? {
        guard let groupId = store.defaultSubGroupId,
              let group = store.group(for: groupId),
              let entryId = ModelGroupRouter.resolve(group: group, sessionId: sessionId, store: store) else { return nil }
        return .group(groupId: groupId, resolvedEntryId: entryId)
    }

    // MARK: Session defaults

    /// Copies the group's default thinking level into the session's
    /// inference config. The group's context limit isn't copied: it's read
    /// live from the bound group on every capacity check.
    func seedThinkingLevel(from group: ModelGroup, sessionId: String, keepExisting: Bool) {
        guard !keepExisting, let level = group.defaultThinkingLevel else { return }
        var config = store.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
        config.thinkingLevel = level
        store.setInferenceConfig(config, for: sessionId)
    }

    // MARK: Reasoning

    /// Whether the bound model can think. For a group binding, any member
    /// that can is enough.
    func supportsReasoning(_ binding: SessionModelBinding) -> Bool {
        let allows = { (entryId: String) -> Bool in
            guard let entry = store.entry(for: entryId) else { return false }
            return AIChatViewModel.entryAllowsReasoning(entry, store: store)
        }
        switch binding.primarySource {
        case .directEntry(let entryId, _):
            return allows(entryId)
        case .group(let groupId, let resolvedEntryId):
            if allows(resolvedEntryId) { return true }
            return store.group(for: groupId)?.memberEntryIds.contains(where: allows) ?? false
        }
    }
}
