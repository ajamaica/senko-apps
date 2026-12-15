#if DEBUG
import Foundation

@MainActor
enum DebugRPCMCP {
    static func list() -> [String: Any] {
        let rows: [[String: Any]] = MCPStore.shared.servers.map { server in
            var fields: [String: Any] = ["id": server.id, "enabled": server.enabled,
                                         "transport": server.isHTTP ? "http" : server.isSTDIO ? "stdio" : "unknown"]
            fields["note"] = server.note
            fields["createdAt"] = server.createdAt
            fields["url"] = server.url
            fields["headers"] = server.headers
            fields["command"] = server.command
            fields["args"] = server.args
            fields["env"] = server.env
            return fields
        }
        return ["count": rows.count, "servers": rows]
    }

    static func importJSON(params: [String: Any]) throws -> [String: Any] {
        guard let json = params["json"] as? String, !json.isEmpty else {
            throw DebugRPCErr(-32602, "importJSON needs a non-empty `json` string argument")
        }
        let imported = try MCPStore.shared.importJSON(json)
        return ["ok": true, "importedCount": imported.count, "importedIds": imported.map(\.id),
                "allServerIds": MCPStore.shared.servers.map(\.id)]
    }

    static func delete(params: [String: Any]) throws -> [String: Any] {
        guard let id = params["id"] as? String, !id.isEmpty else {
            throw DebugRPCErr(-32602, "delete needs a non-empty `id` string argument")
        }
        let existed = MCPStore.shared.servers.contains { $0.id == id }
        MCPStore.shared.delete(id: id)
        return ["ok": true, "id": id, "deleted": existed, "allServerIds": MCPStore.shared.servers.map(\.id)]
    }
}
#endif
