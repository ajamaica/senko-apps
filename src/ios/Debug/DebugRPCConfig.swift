#if DEBUG
import Foundation

/// Parameter translation for the blocking config bridge. The bridge may wait for
/// MainActor presentation, so every invocation is dispatched to a worker queue.
enum DebugRPCConfig {
    private static func requiredString(_ key: String, in values: [String: Any], label: String? = nil) throws -> String {
        guard let value = values[key] as? String else {
            throw DebugRPCErr(-32602, "Missing required param: \(label ?? key)")
        }
        return value
    }

    private static func bridge(_ operation: @escaping () -> [String: Any]) async -> [String: Any] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: operation())
            }
        }
    }

    static func get(params: [String: Any]) async throws -> [String: Any] {
        let path = try requiredString("path", in: params)
        let filter = params["filter"] as? String
        let page = params["page"] as? Int ?? 0
        let pageSize = params["pageSize"] as? Int ?? 0
        return await bridge {
            ConfigOffloadBridge.readField(path: path, filter: filter, page: page, pageSize: pageSize) as? [String: Any] ?? [:]
        }
    }

    static func set(params: [String: Any]) async throws -> [String: Any] {
        let batch: [[String: Any]]
        if let supplied = params["items"] as? [[String: Any]] {
            batch = try supplied.map { item in
                ["path": try requiredString("path", in: item, label: "items[].path"),
                 "value_json": item["value_json"] as? String ?? "null"]
            }
        } else {
            batch = [["path": try requiredString("path", in: params),
                      "value_json": params["value_json"] as? String ?? "null"]]
        }
        guard !batch.isEmpty else { throw DebugRPCErr(-32602, "No items to write") }
        let caption = params["caption"] as? String ?? "debug rpc config.set"
        let actor = params["actor"] as? String ?? "agent"
        let session = params["sessionId"] as? String
        let skip = params["skipConfirmation"] as? Bool ?? false
        return await bridge {
            ConfigOffloadBridge.writeFieldsForDebug(items: batch.map { $0 as NSDictionary }, caption: caption,
                                                   actorRaw: actor, sessionId: session, skipConfirmation: skip) as? [String: Any] ?? [:]
        }
    }

    static func topics(params: [String: Any]) async throws -> [String: Any] {
        await bridge { ["topics": ConfigOffloadBridge.allTopics()] }
    }

    static func topicHelp(params: [String: Any]) async throws -> [String: Any] {
        let topic = try requiredString("topic", in: params)
        return await bridge { ["topic": topic, "fields": ConfigOffloadBridge.fieldsForTopic(topic)] }
    }

    static func audit(params: [String: Any]) async throws -> [String: Any] {
        let limit = params["limit"] as? Int ?? 20
        let scope = params["scope"] as? String
        return await bridge { ConfigOffloadBridge.auditList(limit: limit, scope: scope) as? [String: Any] ?? [:] }
    }
}
#endif
