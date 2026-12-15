import Combine
import Foundation

@MainActor
final class UsageStatsViewModel: ObservableObject {
    enum Attribution: String { case measured, estimated, measuredRemoved, unknownSession }
    struct ModelStats {
        let modelId: String
        let displayName: String
        let attribution: Attribution
        var providerGroupOverride: String?
        var inputTokens = 0
        var outputTokens = 0
        var cacheCreationTokens = 0
        var cacheReadTokens = 0
        var distinctDays: Set<String> = []
        var distinctSessions: Set<String> = []
        var rowKey: String { modelId + "#" + attribution.rawValue }
        var totalTokens: Int { inputTokens + outputTokens + cacheCreationTokens + cacheReadTokens }
        var dailyAvgTokens: Int { totalTokens / max(1, distinctDays.count) }
        var sessionAvgTokens: Int { totalTokens / max(1, distinctSessions.count) }
        var attributionCaveat: String? {
            switch attribution {
            case .unknownSession: return AppLocalized("Model unknown — the session record was deleted")
            case .measuredRemoved: return AppLocalized("No longer in your configured providers")
            case .measured, .estimated: return nil
            }
        }
    }
    struct ProviderGroup: Identifiable {
        let id: String
        var models: [ModelStats]
        var totalTokens: Int { models.reduce(0) { $0 + $1.totalTokens } }
    }
    @Published private(set) var providers: [ProviderGroup] = []
    @Published private(set) var grandTotalInput = 0
    @Published private(set) var grandTotalOutput = 0
    @Published private(set) var grandTotalCacheCreation = 0
    @Published private(set) var grandTotalCacheRead = 0
    @Published private(set) var isLoaded = false

    func load() async {
        let records = await ChatStore.shared.fetchUsageStats()
        let store = ProviderConfigStore.shared
        var lookup: [String: LLMModel] = [:]
        var builtInProviders: [String: String] = [:]
        var owners: [String: String] = [:]
        for model in LLMModel.allModels where lookup[model.id] == nil {
            lookup[model.id] = model
            builtInProviders[model.id] = model.provider
        }
        var configuredIDs: Set<String> = []
        for entry in store.modelEntries {
            if configuredIDs.insert(entry.model.id).inserted { lookup[entry.model.id] = entry.model }
            if let instance = store.instances.first(where: { $0.id == entry.providerInstanceId }) {
                owners[entry.model.id] = instance.providerType.displayName
            }
        }
        let day = DateFormatter()
        day.calendar = .current
        day.timeZone = .current
        day.dateFormat = "yyyy-MM-dd"
        var buckets: [String: ModelStats] = [:]
        for record in records {
            let attribution: Attribution
            if record.modelId.isEmpty { attribution = .unknownSession }
            else if !record.hasSnapshot { attribution = .estimated }
            else { attribution = lookup[record.modelId] == nil ? .measuredRemoved : .measured }
            let key = record.modelId + "#" + attribution.rawValue
            if buckets[key] == nil {
                let snapshotName = record.modelDisplayName.flatMap { $0.isEmpty ? nil : $0 }
                buckets[key] = ModelStats(modelId: record.modelId,
                    displayName: snapshotName ?? lookup[record.modelId]?.displayName ?? record.modelId,
                    attribution: attribution,
                    providerGroupOverride: record.providerType.flatMap { ProviderType(rawValue: $0)?.displayName })
            }
            buckets[key]!.inputTokens += record.usage.inputTokens
            buckets[key]!.outputTokens += record.usage.outputTokens
            buckets[key]!.cacheCreationTokens += record.usage.cacheCreationTokens
            buckets[key]!.cacheReadTokens += record.usage.cacheReadTokens
            buckets[key]!.distinctDays.insert(day.string(from: record.date))
            buckets[key]!.distinctSessions.insert(record.sessionId)
        }
        func providerName(_ row: ModelStats) -> String {
            if row.modelId == "senko-default" { return "Senko" }
            if let override = row.providerGroupOverride { return override }
            if let owner = owners[row.modelId] { return owner }
            guard let name = builtInProviders[row.modelId] else { return AppLocalized("Other") }
            switch name {
            case "Google", "Gemini", "Google Gemini": return ProviderType.gemini.displayName
            case "xAI": return ProviderType.xAI.displayName
            case "OpenRouter": return ProviderType.openRouter.displayName
            default: return name
            }
        }
        let grouped = Dictionary(grouping: buckets.values, by: providerName)
        var order: [String] = []
        for provider in ProviderType.allCases.map(\.displayName) where grouped[provider] != nil && !order.contains(provider) {
            order.append(provider)
        }
        order += grouped.keys.filter { !order.contains($0) }.sorted()
        providers = order.map { name in
            ProviderGroup(id: name, models: grouped[name, default: []].sorted {
                $0.totalTokens == $1.totalTokens ? $0.rowKey < $1.rowKey : $0.totalTokens > $1.totalTokens
            })
        }
        grandTotalInput = buckets.values.reduce(0) { $0 + $1.inputTokens }
        grandTotalOutput = buckets.values.reduce(0) { $0 + $1.outputTokens }
        grandTotalCacheCreation = buckets.values.reduce(0) { $0 + $1.cacheCreationTokens }
        grandTotalCacheRead = buckets.values.reduce(0) { $0 + $1.cacheReadTokens }
        isLoaded = true
    }
}

enum UsageCount {
    static func text(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 1_000 {
            return value.isMultiple(of: 1_000) ? "\(value / 1_000)k" : String(format: "%.1fk", Double(value) / 1_000)
        }
        return String(value)
    }
}
