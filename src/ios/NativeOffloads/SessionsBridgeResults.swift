import Foundation

/// Values cross actor boundaries without Foundation collection bridging.
/// JSON dictionaries are formed only when a caller is ready to print a result.
enum SessionBridgeResult: Sendable {
    case sessions([SessionBridgeSummary])
    case matches([SessionBridgeMatch])
    case page(SessionBridgePage)
    case turn(SessionBridgeTurn)
    case opened(id: String, title: String)
    case status(SessionBridgeStatus)
    case failure(code: String, sessionID: String? = nil, modelEntryID: String? = nil, action: String? = nil)

    var succeeded: Bool {
        if case .failure = self { return false }
        return true
    }

    var object: [String: Any] {
        switch self {
        case .sessions(let rows): return ["count": rows.count, "sessions": rows.map(\.object)]
        case .matches(let rows): return ["count": rows.count, "messages": rows.map(\.object)]
        case .page(let page): return page.object
        case .turn(let turn): return turn.object
        case .opened(let id, let title): return ["ok": true, "action": "open", "session_id": id, "title": title]
        case .status(let status): return ["ok": true, "action": "status", "data": status.object]
        case .failure(let code, let sessionID, let modelEntryID, let action):
            var value: [String: Any] = ["ok": false, "error": code]
            value["session_id"] = sessionID
            value["model_entry_id"] = modelEntryID
            value["action"] = action
            return value
        }
    }
}

struct SessionBridgeSummary: Sendable {
    let id: String
    let title: String?
    let preview: String?
    let source: String?
    let startedAt: String
    let lastActive: String
    let messageCount: Int
    var object: [String: Any] {
        var value: [String: Any] = ["session_id": id, "started_at": startedAt,
                                  "last_active": lastActive, "message_count": messageCount]
        value["title"] = title; value["preview"] = preview; value["source"] = source
        return value
    }
}

struct SessionBridgeMatch: Sendable {
    let sessionID: String
    let sessionTitle: String
    let messageID: String
    let role: String
    let createdAt: String
    let snippet: String
    var object: [String: Any] {
        ["session_id": sessionID, "session_title": sessionTitle, "message_id": messageID,
         "role": role, "created_at": createdAt, "snippet": snippet]
    }
}

struct SessionBridgeMessage: Sendable {
    let id: String
    let role: String
    let createdAt: String
    let text: String
    let truncated: Bool
    var object: [String: Any] {
        var value: [String: Any] = ["message_id": id, "role": role, "created_at": createdAt, "text": text]
        if truncated { value["truncated"] = true }
        return value
    }
}

struct SessionBridgePage: Sendable {
    let sessionID: String
    let offset: Int
    let limit: Int
    let full: Bool
    let maxChars: Int
    let total: Int
    let messages: [SessionBridgeMessage]
    var object: [String: Any] {
        ["session_id": sessionID, "offset": offset, "limit": limit, "full": full,
         "max_chars": maxChars, "total": total, "count": messages.count, "messages": messages.map(\.object)]
    }
}

struct SessionBridgeTurn: Sendable {
    enum Action: String, Sendable { case send, retry }
    let action: Action
    let sessionID: String
    let modelName: String
    let status: String
    let prompt: String
    var messageID: String? = nil
    var isNewSession: Bool? = nil
    var attachmentsAdded = 0
    var attachmentsSkipped: [String] = []
    var object: [String: Any] {
        var value: [String: Any] = ["ok": true, "action": action.rawValue, "session_id": sessionID,
            "model_name": modelName, "status": status, "prompt": prompt, "response_text": "",
            "attachments_added": attachmentsAdded]
        value["message_id"] = messageID; value["is_new_session"] = isNewSession
        if !attachmentsSkipped.isEmpty { value["attachments_skipped"] = attachmentsSkipped }
        return value
    }
}

struct SessionBridgeStatus: Sendable {
    let sessionID: String
    let title: String
    let modelName: String
    let running: Bool
    let lastMessage: String
    let lastTool: String
    let updatedAt: String
    var object: [String: Any] {
        ["session_id": sessionID, "title": title, "model_name": modelName, "is_running": running,
         "last_message": lastMessage, "last_tool": lastTool, "updated_at": updatedAt]
    }
}
