import Foundation

/// Compatibility entry points share the store's immutable catalog snapshots.
enum ModelsDevAPI {
    struct ReleaseEntry: Sendable {
        let date: Date
        let day: Int
        let outputCost: Double?
        let context: Int?
    }
    struct ReleaseIndex: Sendable {
        let byFullId: [String: ReleaseEntry]
        let byTail: [String: ReleaseEntry]
    }

    private static let liveStore = ModelsDevStore.live()

    static func fetchModels(forBaseURL baseURL: String) -> [LLMModel] {
        guard let snapshot = liveStore.catalog() else { return [] }
        return snapshot.models(forBaseURL: baseURL)
    }

    static func enrichModel(_ model: LLMModel) -> LLMModel {
        guard let snapshot = liveStore.catalog() else { return model }
        return snapshot.enrich(model)
    }

    static func enrichModels(_ models: [LLMModel]) -> [LLMModel] {
        guard let snapshot = liveStore.catalog() else { return models }
        return models.map { snapshot.enrich($0) }
    }

    static func normalizedModelKey(_ id: String) -> String {
        ModelsDevCatalog.normalizedKey(id)
    }

    static func releaseIndex() -> ReleaseIndex? {
        liveStore.catalog()?.releases
    }
}
