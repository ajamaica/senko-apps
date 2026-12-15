import Foundation

/// Rule reads stage complete maps. A newer request, database/provider change,
/// or accepted adoption revokes the old request's right to publish that map.
@MainActor
final class ProviderThinkingRulesLifecycle {
    struct Database {
        let load: (String) async -> [ThinkingRule]
        let save: (ThinkingRule, String, Int) async -> Bool
        let delete: (String) async -> Bool
        let reorder: (String, [String]) async -> Bool
    }

    enum Edit {
        case save(ThinkingRule, instanceID: String, position: Int)
        case delete(String)
        case reorder(instanceID: String, ids: [String])
    }

    fileprivate final class Request {}
    struct Read {
        let rules: [String: [ThinkingRule]]
        fileprivate let request: Request
    }
    private var active: Request?

    func invalidate() { active = nil }

    func read(instanceIDs: [String], load: ((String) async -> [ThinkingRule])?) async -> Read? {
        let request = Request()
        active = request
        func ownsResult() -> Bool { active === request && !Task.isCancelled }
        guard let load, ownsResult() else { return nil }
        var rules: [String: [ThinkingRule]] = [:]
        for id in instanceIDs {
            let fetched = await load(id)
            guard ownsResult() else { return nil }
            if !fetched.isEmpty { rules[id] = fetched }
        }
        return Read(rules: rules, request: request)
    }

    /// The owner checks again in its commit turn, after the async return.
    func accept(_ read: Read) -> Bool {
        guard active === read.request, !Task.isCancelled else { return false }
        active = nil
        return true
    }

    func perform(_ edit: Edit, database: Database, refresh: () async -> Void,
                 mark: (String, String) async -> Void) async -> Bool {
        invalidate()
        let succeeded: Bool
        let ids: [String]
        let operation: String
        switch edit {
        case .save(let rule, let instanceID, let position):
            succeeded = await database.save(rule, instanceID, position)
            ids = succeeded ? [rule.id] : []
            operation = "upsert"
        case .delete(let id):
            succeeded = await database.delete(id)
            // Explicit deletion intent also reaches peers when our row is gone
            // or the local write failed, matching the existing owner policy.
            ids = [id]
            operation = "delete"
        case .reorder(let instanceID, let orderedIDs):
            succeeded = await database.reorder(instanceID, orderedIDs)
            ids = succeeded ? orderedIDs : []
            operation = "upsert"
        }
        await refresh()
        for id in ids { await mark(id, operation) }
        return succeeded
    }
}
