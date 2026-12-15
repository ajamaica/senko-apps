import AppIntents
import Foundation

/// The prefixed identifiers are stored by Shortcuts, independently of provider availability.
struct ModelSelectionEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Default Model"
    static var defaultQuery = ModelSelectionEntityQuery()
    let id: String
    let displayName: String
    let subtitle: String

    init(group: ModelGroup) {
        id = "group:" + group.id
        displayName = group.name
        let count = group.memberEntryIds.count
        subtitle = "Group · \(count) \(count == 1 ? "model" : "models")"
    }

    init(entry: ModelEntry) {
        id = "entry:" + entry.compositeKey
        displayName = entry.model.displayName
        subtitle = "\(entry.model.provider) · \(entry.model.id)"
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)", subtitle: "\(subtitle)")
    }

    @MainActor
    func toSessionModelBinding(sessionId: String, store: ProviderConfigStore) -> SessionModelBinding? {
        if id.hasPrefix("group:") {
            guard let group = store.group(for: String(id.dropFirst(6))),
                  let first = group.memberEntryIds.first else { return nil }
            return SessionModelBinding(sessionId: sessionId, primarySource: .group(groupId: group.id, resolvedEntryId: first))
        }
        guard id.hasPrefix("entry:"), let entry = store.entry(for: String(id.dropFirst(6))) else { return nil }
        return SessionModelBinding(sessionId: sessionId, primarySource: .directEntry(modelEntryId: entry.id, compositeKey: entry.compositeKey))
    }
}

struct ModelSelectionEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ModelSelectionEntity] {
        identifiers.compactMap { resolve($0, store: .shared) }
    }

    @MainActor
    func entities(matching string: String) async throws -> IntentItemCollection<ModelSelectionEntity> {
        let store = ProviderConfigStore.shared
        if string.hasPrefix("group:") || string.hasPrefix("entry:") {
            return IntentItemCollection(items: resolve(string, store: store).map { [$0] } ?? [])
        }
        let needle = string.lowercased()
        guard !needle.isEmpty else { return IntentItemCollection(items: []) }
        let groups = store.modelGroups
            .filter { $0.name.lowercased().contains(needle) }
            .map(ModelSelectionEntity.init(group:))
        let entries = offerable(store)
            .filter { entry in
                [entry.model.displayName, entry.model.id, entry.compositeKey].contains { $0.lowercased().contains(needle) }
            }
            .map(ModelSelectionEntity.init(entry:))
        return IntentItemCollection(items: groups + entries)
    }

    @MainActor
    func suggestedEntities() async throws -> IntentItemCollection<ModelSelectionEntity> {
        let store = ProviderConfigStore.shared
        var sections: [IntentItemSection<ModelSelectionEntity>] = []
        let groups = store.modelGroups.map(ModelSelectionEntity.init(group:))
        if !groups.isEmpty {
            sections.append(section("Model Groups", items: groups.map { entity in
                IntentItem(entity, title: "\(entity.displayName)", subtitle: "\(entity.subtitle)")
            }))
        }
        var instanceOrder: [String] = []
        var byInstance: [String: [ModelEntry]] = [:]
        for entry in offerable(store) {
            if byInstance[entry.providerInstanceId] == nil { instanceOrder.append(entry.providerInstanceId) }
            byInstance[entry.providerInstanceId, default: []].append(entry)
        }
        for instanceId in instanceOrder {
            let items = byInstance[instanceId, default: []].map { entry in
                IntentItem(ModelSelectionEntity(entry: entry), title: "\(entry.model.displayName)", subtitle: "\(entry.model.id)")
            }
            let title: LocalizedStringResource = store.instance(for: instanceId).map { "\($0.label)" } ?? "Unknown Provider"
            sections.append(section(title, items: items))
        }
        return IntentItemCollection(sections: sections)
    }

    @MainActor
    private func resolve(_ id: String, store: ProviderConfigStore) -> ModelSelectionEntity? {
        if id.hasPrefix("group:") {
            return store.group(for: String(id.dropFirst(6))).map(ModelSelectionEntity.init(group:))
        }
        if id.hasPrefix("entry:") {
            return store.entry(for: String(id.dropFirst(6))).map(ModelSelectionEntity.init(entry:))
        }
        return nil
    }

    @MainActor
    private func offerable(_ store: ProviderConfigStore) -> [ModelEntry] {
        store.config.modelEntries.filter { !$0.isHidden && store.instance(for: $0.providerInstanceId)?.isEnabled == true }
    }

    private func section(_ title: LocalizedStringResource, items: [IntentItem<ModelSelectionEntity>]) -> IntentItemSection<ModelSelectionEntity> {
        if #available(iOS 16.4, macOS 13.3, *) {
            return IntentItemSection(title, items: items)
        }
        return IntentItemSection(items: items)
    }
}
