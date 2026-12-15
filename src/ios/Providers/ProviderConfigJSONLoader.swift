import Foundation

/// Read and validate one byte snapshot, then repair a value without persistence.
enum ProviderConfigJSONLoader {
    enum Degradation { case none, unreadable, undecodable }

    struct Result {
        var config: ProviderConfig
        var degradation: Degradation = .none
        var discardedMembers = 0
        var removedGroupIDs: Set<String> = []
    }

    static func read(from url: URL, builtinID: String,
                     exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
                     bytes: (URL) throws -> Data = { try Data(contentsOf: $0) },
                     infer: (LLMModel) -> LLMModel = { $0.withInferredModality() }) -> Result {
        guard exists(url) else { return Result(config: .empty) }
        let data: Data
        do { data = try bytes(url) }
        catch { return Result(config: .empty, degradation: .unreadable) }
        guard let decoded = try? JSONDecoder().decode(ProviderConfig.self, from: data) else {
            return Result(config: .empty, degradation: .undecodable)
        }
        return normalize(decoded, builtinID: builtinID, infer: infer)
    }

    static func normalize(_ input: ProviderConfig, builtinID: String,
                          infer: (LLMModel) -> LLMModel) -> Result {
        var result = Result(config: input)
        let known = Set(input.modelEntries.flatMap { [$0.id, $0.uuid, $0.legacyColonCompositeKey] })
        // Validate repeated references once. Unresolved references belong to the
        // router; a missing entry can be a temporary gap between sync records.
        var accepted: [String: Bool] = [:]
        func keep(_ reference: String) -> Bool {
            if let cached = accepted[reference] { return cached }
            let valid = known.contains(reference) || UUID(uuidString: reference) != nil
                || reference == builtinID || reference.hasPrefix(builtinID + "/")
                || isComposite(reference)
            accepted[reference] = valid
            return valid
        }
        for index in result.config.modelGroups.indices {
            let members = input.modelGroups[index].memberEntryIds
            let retained = members.filter(keep)
            result.discardedMembers += members.count - retained.count
            result.config.modelGroups[index].memberEntryIds = retained
            if retained.isEmpty { result.removedGroupIDs.insert(input.modelGroups[index].id) }
        }
        if !result.removedGroupIDs.isEmpty {
            result.config.modelGroups.removeAll { result.removedGroupIDs.contains($0.id) }
            ProviderGroupEdits.removeReferences(to: result.removedGroupIDs, from: &result.config)
        }
        if result.config.defaultPrimaryGroupId == nil {
            result.config.defaultPrimaryGroupId = result.config.modelGroups.first?.id
        }
        result.config.modelEntries = input.modelEntries.map { entry in
            guard entry.baseModel.modalityOverride == nil else { return entry }
            let inferred = infer(entry.baseModel)
            guard inferred.modalityOverride != nil else { return entry }
            return ModelEntry(uuid: entry.uuid, providerInstanceId: entry.providerInstanceId,
                model: inferred, overrides: entry.overrides, isCustom: entry.isCustom,
                isHidden: entry.isHidden, userModifiedAt: entry.userModifiedAt)
        }
        return result
    }

    /// Both current slash keys and historical colon keys can arrive before the
    /// referenced entry. Model IDs may themselves contain either separator.
    private static func isComposite(_ reference: String) -> Bool {
        guard let separator = reference.firstIndex(where: { $0 == "/" || $0 == ":" }) else { return false }
        return separator != reference.startIndex && reference.index(after: separator) != reference.endIndex
    }
}
