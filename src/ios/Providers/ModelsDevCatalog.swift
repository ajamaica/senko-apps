import Foundation

struct ModelsDevCatalog: Sendable {
    let releases: ModelsDevAPI.ReleaseIndex
    private let providers: [String: RegistryProvider]
    private let providerOrder: [String]
    private let aliases: [String: [String: RegistryModel]]
    private let shared: [String: RegistryModel]

    init(data: Data) throws {
        let decoded = try JSONDecoder().decode([String: RegistryProvider].self, from: data)
        providers = decoded
        providerOrder = decoded.keys.sorted()
        var local: [String: [String: RegistryModel]] = [:]
        var candidates: [String: [RegistryModel]] = [:]
        var full: [String: ModelsDevAPI.ReleaseEntry] = [:]
        var tail: [String: ModelsDevAPI.ReleaseEntry] = [:]
        for providerKey in providerOrder {
            let models = decoded[providerKey]?.models ?? [:]
            var lookup: [String: RegistryModel] = [:]
            for modelKey in models.keys.sorted() {
                guard let row = models[modelKey] else { continue }
                let alias = Self.normalizedKey(modelKey)
                if lookup[alias] == nil { lookup[alias] = row }
                candidates[alias, default: []].append(row)
                if let raw = row.release_date,
                   let parsed = ModelReleaseIndex.parseReleaseDate(raw) {
                    let entry = ModelsDevAPI.ReleaseEntry(date: parsed.date, day: parsed.day,
                        outputCost: row.cost?.output, context: row.limit?.context)
                    let fullKey = modelKey.lowercased()
                    let tailKey = Self.lastComponent(fullKey)
                    if full[fullKey] == nil || full[fullKey]!.date < entry.date { full[fullKey] = entry }
                    if tail[tailKey] == nil || tail[tailKey]!.date < entry.date { tail[tailKey] = entry }
                }
            }
            local[providerKey] = lookup
        }
        aliases = local
        shared = candidates.mapValues(Self.representative)
        releases = ModelsDevAPI.ReleaseIndex(byFullId: full, byTail: tail)
    }

    static func normalizedKey(_ id: String) -> String {
        lastComponent(id).lowercased().replacingOccurrences(of: "_", with: "-")
            .replacingOccurrences(of: ".", with: "-")
    }

    func models(forBaseURL baseURL: String) -> [LLMModel] {
        guard !baseURL.isEmpty else { return [] }
        let endpoint = Self.endpointKey(baseURL)
        let host = URL(string: baseURL)?.host?.lowercased()
        let available = providerOrder.compactMap { key -> RegistryProvider? in
            guard let provider = providers[key], let api = provider.api, !api.isEmpty else { return nil }
            return provider
        }
        let exact = available.first { Self.endpointKey($0.api!) == endpoint }
        let fallback = available.first {
            host != nil && URL(string: $0.api!)?.host?.lowercased() == host
        }
        guard let provider = exact ?? fallback else { return [] }
        let rows = provider.models ?? [:]
        return rows.keys.sorted().compactMap { key in
            guard let row = rows[key] else { return nil }
            let family = row.family?.lowercased() ?? ""
            guard !family.contains("embedding"), !family.contains("moderation") else { return nil }
            var model = LLMModel(id: row.id, displayName: row.name ?? row.id,
                provider: provider.name ?? provider.id)
            model = row.applying(to: model, authoritative: true)
            model.declaresNoEffortTiers = row.hasEmptyEffortDeclaration
            return model
        }
    }

    func enrich(_ original: LLMModel) -> LLMModel {
        let alias = Self.normalizedKey(original.id)
        let own: [String]
        switch original.provider {
        case "OpenAI": own = ["openai"]
        case "Anthropic": own = ["anthropic"]
        case "Google": own = ["google", "google-vertex"]
        case "OpenRouter": own = ["openrouter"]
        default: own = []
        }
        for key in own {
            if let row = providers[key]?.models?[original.id] ?? aliases[key]?[alias] {
                return row.applying(to: original, authoritative: true)
            }
        }
        return shared[alias]?.applying(to: original, authoritative: false) ?? original
    }

    private static func lastComponent(_ id: String) -> String {
        id.split(separator: "/").last.map(String.init) ?? id
    }

    private static func endpointKey(_ url: String) -> String {
        var key = url
        while key.last == "/" { key.removeLast() }
        if key.hasSuffix("/v1") { key.removeLast(3) }
        return key
    }

    private static func representative(_ rows: [RegistryModel]) -> RegistryModel {
        var counts: [[String]: Int] = [:]
        for row in rows {
            if let values = row.effortValues { counts[values, default: 0] += 1 }
        }
        let highest = counts.values.max()
        if let highest, let chosen = rows.first(where: { row in
            guard let values = row.effortValues else { return false }
            return counts[values] == highest
        }) { return chosen }
        return rows[0]
    }
}

private struct RegistryProvider: Decodable, Sendable {
    let id: String
    let name: String?
    let api: String?
    let models: [String: RegistryModel]?
}

private struct RegistryModel: Decodable, Sendable {
    let id: String
    let name: String?
    let family: String?
    let modalities: RegistryMedia?
    let limit: RegistryLimits?
    let reasoning: Bool?
    let cost: RegistryPrices?
    let reasoning_options: [RegistryOption]?
    let release_date: String?
    let interleaved: RegistryInterleaving?

    var effortValues: [String]? {
        guard let values = reasoning_options?.first(where: { $0.type == "effort" })?.values?.strings,
              !values.isEmpty else { return nil }
        return values.map { $0.lowercased() }
    }

    var hasEmptyEffortDeclaration: Bool {
        reasoning_options != nil && effortValues == nil
    }

    func applying(to original: LLMModel, authoritative: Bool) -> LLMModel {
        var result = original
        if let media = modalities?.mask { result.modalityOverride = media }
        if let context = limit?.context { result.contextWindow = context }
        if let output = limit?.output { result.maxOutputTokens = output }
        if let reasoning { result.supportsReasoning = reasoning }
        if let field = interleaved?.field { result.interleavedReasoningField = field }
        if let values = effortValues {
            result.reasoningEffortValues = values
            result.effortDeclarationIsAuthoritative = authoritative
        }
        if hasEmptyEffortDeclaration { result.declaresNoEffortTiers = true }
        return result
    }
}

private struct RegistryLimits: Decodable, Sendable {
    let context: Int?
    let output: Int?
}

private struct RegistryPrices: Decodable, Sendable {
    let input: Double?
    let output: Double?
}

private struct RegistryMedia: Decodable, Sendable {
    let input: [String]?
    let output: [String]?

    var mask: ModelModality? {
        let incoming: [String: ModelModality] = ["text": .textInput, "image": .imageInput,
            "audio": .audioInput, "video": .videoInput, "pdf": .pdfInput]
        let outgoing: [String: ModelModality] = ["text": .textOutput, "image": .imageOutput,
            "audio": .audioOutput, "video": .videoOutput]
        var mask: ModelModality = []
        for word in input ?? [] { if let flag = incoming[word] { mask.formUnion(flag) } }
        for word in output ?? [] { if let flag = outgoing[word] { mask.formUnion(flag) } }
        return mask.isEmpty ? nil : mask
    }
}

private struct RegistryOption: Decodable, Sendable {
    let type: String?
    let values: RegistryStrings?
}

private struct RegistryStrings: Decodable, Sendable {
    let strings: [String]

    init(from decoder: Decoder) throws {
        guard var elements = try? decoder.unkeyedContainer() else { strings = []; return }
        var result: [String] = []
        while !elements.isAtEnd {
            let item = try elements.superDecoder()
            if let string = try? item.singleValueContainer().decode(String.self) { result.append(string) }
        }
        strings = result
    }
}

private struct RegistryInterleaving: Decodable, Sendable {
    let field: String?
    private enum Key: String, CodingKey { case field }

    init(from decoder: Decoder) throws {
        if (try? decoder.singleValueContainer().decode(Bool.self)) == true {
            field = "reasoning_content"
        } else if let object = try? decoder.container(keyedBy: Key.self) {
            field = try? object.decode(String.self, forKey: .field)
        } else { field = nil }
    }
}
