import Foundation

enum ModelPickerSelection {
    enum EntryState: Equatable { case selected, inUse, none }

    static let managedDefaultGroupId = "senko-managed-default"
    private static let internalChoicePrefix = "senko-choice-"
    private static let managedMediaGroupIds: Set<String> = ["senko-managed-images", "senko-managed-voice"]

    /// Groups the chat picker offers: the default group (Recommended) first, then
    /// the chat's own group when it differs. Listing the chat's group keeps a
    /// group-bound chat's choice visible; its member rows only say "in use".
    static func chatGroupIds(currentGroupId: String?, defaultGroupId: String?) -> [String] {
        var ids: [String] = []
        for id in [defaultGroupId, currentGroupId].compactMap({ $0 }) where !ids.contains(id) {
            ids.append(id)
        }
        return ids
    }

    /// A model is selected when bound directly, and in use when a group is bound
    /// and currently routes to it.
    static func entryState(entryId: String, currentEntryId: String?, currentGroupId: String?) -> EntryState {
        guard let currentEntryId, entryId == currentEntryId else { return .none }
        return currentGroupId == nil ? .selected : .inUse
    }

    /// True for internal single-model wrapper groups that represent one direct model row in its provider section.
    static func isSingleModelWrapperGroup(_ group: ModelGroup) -> Bool {
        if group.id.hasPrefix(internalChoicePrefix) { return true }
        return group.id == managedDefaultGroupId && group.memberEntryIds.count <= 1
    }

    /// Collapses single-model wrapper groups to nil so the actual model row shows a direct checkmark
    /// instead of duplicating the model as a separate group row.
    static func effectiveGroupId(_ groupId: String?, groups: [ModelGroup]) -> String? {
        guard let groupId else { return nil }
        if groupId.hasPrefix(internalChoicePrefix) { return nil }
        if let group = groups.first(where: { $0.id == groupId }), isSingleModelWrapperGroup(group) {
            return nil
        }
        return groupId
    }

    /// Chat-usable groups shown in both Settings (Default model) and the Chat model picker:
    /// excludes internal single-model wrappers, Senko media groups, and voice/vision slots.
    static func isSelectableChatGroup(_ group: ModelGroup, excludedSlotIds: Set<String>) -> Bool {
        guard !isSingleModelWrapperGroup(group),
              !managedMediaGroupIds.contains(group.id),
              !excludedSlotIds.contains(group.id) else { return false }
        return true
    }

    static func isChatCapable(_ entry: ModelEntry) -> Bool {
        entry.model.capabilities.supportedModalities.contains(.textOutput)
    }

    /// Consistent label for the default model across Settings → AI connection and the Chat title pill.
    static func defaultDisplayName(defaultGroupId: String?, groups: [ModelGroup], entryName: (String) -> String?) -> String? {
        guard let defaultGroupId, let group = groups.first(where: { $0.id == defaultGroupId }) else { return nil }
        if group.id.hasPrefix(internalChoicePrefix), let first = group.memberEntryIds.first, let name = entryName(first) {
            return name
        }
        return group.name
    }
}

extension UnifiedModelPicker {
    static func systemEntry(for id: String) -> ModelEntry? { ModelPickerSystem.entry(id) }
}
