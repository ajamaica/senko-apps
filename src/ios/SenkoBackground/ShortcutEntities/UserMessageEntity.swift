import AppIntents
import Foundation

@available(iOS 17.0, *)
struct UserMessageEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "User Message", numericFormat: "User Message")
    static var defaultQuery = UserMessageEntityQuery()
    let id: String
    let sessionId: String
    let preview: String
    let index: Int
    let sessionTitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "#\(index): \(preview)", subtitle: "\(sessionTitle)")
    }

    static func previewText(_ content: String) -> String {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "(attachment)" }
        return text.count > 80 ? String(text.prefix(80)) + "…" : text
    }

    static func loadFromDB(sessionId: String, sessionTitle: String) async -> [UserMessageEntity] {
        let rows = await ChatStore.shared.loadMessages(sessionId: sessionId)
        return rows.filter { $0.role == .user && !$0.isToolResultOnly }.enumerated().map { offset, row in
            let text = row.parts.compactMap { part -> String? in
                if case .text(let value) = part { return value }
                return nil
            }.joined(separator: " ")
            return UserMessageEntity(id: "\(sessionId):\(offset)", sessionId: sessionId,
                preview: previewText(text), index: offset + 1, sessionTitle: sessionTitle)
        }
    }
}

@available(iOS 17.0, *)
struct UserMessageEntityQuery: EntityQuery {
    @IntentParameterDependency<RetryRunIntent>(\.$session) var retryIntent

    func entities(for identifiers: [String]) async throws -> [UserMessageEntity] {
        var requested: [String: Set<Int>] = [:]
        for id in identifiers {
            let parts = id.split(separator: ":")
            guard parts.count == 2, let index = Int(parts[1]), index >= 0 else { continue }
            requested[String(parts[0]), default: []].insert(index)
        }
        var results: [UserMessageEntity] = []
        for (id, indexes) in requested {
            guard let session = await ChatStore.shared.getSession(id) else { continue }
            let messages = await UserMessageEntity.loadFromDB(sessionId: id, sessionTitle: session.title ?? "Untitled")
            results += messages.filter { indexes.contains($0.index - 1) }
        }
        return results
    }

    func suggestedEntities() async throws -> [UserMessageEntity] {
        if let session = retryIntent?.session {
            return await UserMessageEntity.loadFromDB(sessionId: session.id, sessionTitle: session.displayName)
        }
        let sessions = await ChatStore.shared.listSessions()
        var results: [UserMessageEntity] = []
        for session in sessions.prefix(10) {
            results += await UserMessageEntity.loadFromDB(sessionId: session.id, sessionTitle: session.title ?? "Untitled")
        }
        return results
    }
}
