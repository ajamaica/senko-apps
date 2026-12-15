import Foundation

struct ModelOverrides: Codable, Hashable {
    var displayName: String?
    var maxOutputTokens: Int?
    var modalityOverride: ModelModality?
    var contextWindow: Int?
    var supportsReasoning: Bool?
    var maxThinkingLevel: ThinkingLevel?

    init(displayName: String? = nil, maxOutputTokens: Int? = nil,
         modalityOverride: ModelModality? = nil, contextWindow: Int? = nil,
         supportsReasoning: Bool? = nil, maxThinkingLevel: ThinkingLevel? = nil) {
        self.displayName = displayName
        self.maxOutputTokens = maxOutputTokens
        self.modalityOverride = modalityOverride
        self.contextWindow = contextWindow
        self.supportsReasoning = supportsReasoning
        self.maxThinkingLevel = maxThinkingLevel
    }

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        displayName = try saved.decodeIfPresent(String.self, forKey: .displayName)
        maxOutputTokens = try saved.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        modalityOverride = try saved.decodeIfPresent(ModelModality.self, forKey: .modalityOverride)
        contextWindow = try saved.decodeIfPresent(Int.self, forKey: .contextWindow)
        supportsReasoning = try saved.decodeIfPresent(Bool.self, forKey: .supportsReasoning)
        maxThinkingLevel = try saved.decodeIfPresent(String.self, forKey: .maxThinkingLevel).map(ThinkingLevel.decoded)
    }

    var isEmpty: Bool { self == ModelOverrides() }
}

/// Catalog values and user edits have separate storage and a computed merged view.
struct ModelEntry: Codable, Hashable, Identifiable {
    let uuid: String
    let providerInstanceId: String
    let baseModel: LLMModel
    var overrides: ModelOverrides
    var isCustom: Bool
    var isHidden: Bool
    var userModifiedAt: Date?

    init(uuid: String = UUID().uuidString, providerInstanceId: String, model: LLMModel,
         overrides: ModelOverrides = .init(), isCustom: Bool = false, isHidden: Bool = false,
         userModifiedAt: Date? = nil) {
        self.uuid = uuid
        self.providerInstanceId = providerInstanceId
        self.baseModel = model
        self.overrides = overrides
        self.isCustom = isCustom
        self.isHidden = isHidden
        self.userModifiedAt = userModifiedAt
    }

    var id: String { compositeKey }
    var compositeKey: String { providerInstanceId + "/" + baseModel.id }
    var legacyColonCompositeKey: String { providerInstanceId + ":" + baseModel.id }
    var isUserModified: Bool { isCustom || isHidden || !overrides.isEmpty }

    var model: LLMModel {
        var result = baseModel
        if let value = overrides.displayName { result.displayName = value }
        if let value = overrides.maxOutputTokens { result.maxOutputTokens = value }
        if let value = overrides.modalityOverride { result.modalityOverride = value }
        if let value = overrides.contextWindow { result.contextWindow = value }
        if let value = overrides.supportsReasoning { result.supportsReasoning = value }
        return result
    }

    var effectiveMaxThinkingLevel: ThinkingLevel {
        overrides.maxThinkingLevel ?? model.catalogMaxThinkingLevel
    }

    var selectableThinkingLevels: [ThinkingLevel] {
        let ceiling = effectiveMaxThinkingLevel
        guard ceiling.isEnabled else { return [] }
        let declared = model.selectableThinkingLevels
        if declared.isEmpty { return ThinkingLevel.allCases.filter { $0.isEnabled && $0 <= ceiling } }
        let allowed = declared.filter { $0 <= ceiling }
        if allowed.isEmpty, let lowest = declared.min() { return [lowest] }
        return allowed
    }

    private enum Field: String, CodingKey {
        case uuid, providerInstanceId, model, overrides, isCustom, isHidden, userModifiedAt
    }

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: Field.self)
        uuid = try saved.decodeIfPresent(String.self, forKey: .uuid) ?? UUID().uuidString
        providerInstanceId = try saved.decode(String.self, forKey: .providerInstanceId)
        baseModel = try saved.decode(LLMModel.self, forKey: .model)
        isCustom = try saved.decode(Bool.self, forKey: .isCustom)
        isHidden = try saved.decode(Bool.self, forKey: .isHidden)
        userModifiedAt = try saved.decodeIfPresent(Date.self, forKey: .userModifiedAt)
        overrides = try saved.decodeIfPresent(ModelOverrides.self, forKey: .overrides) ?? ModelOverrides()
    }

    func encode(to encoder: Encoder) throws {
        var saved = encoder.container(keyedBy: Field.self)
        try saved.encode(uuid, forKey: .uuid)
        try saved.encode(providerInstanceId, forKey: .providerInstanceId)
        try saved.encode(baseModel, forKey: .model)
        try saved.encode(isCustom, forKey: .isCustom)
        try saved.encode(isHidden, forKey: .isHidden)
        try saved.encodeIfPresent(userModifiedAt, forKey: .userModifiedAt)
        if !overrides.isEmpty { try saved.encode(overrides, forKey: .overrides) }
    }
}
