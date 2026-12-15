import Foundation

enum ModelPickerSelection {
    enum EntryState: Equatable { case selected, inUse, none }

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
}

extension UnifiedModelPicker {
    static func systemEntry(for id: String) -> ModelEntry? { ModelPickerSystem.entry(id) }
}
