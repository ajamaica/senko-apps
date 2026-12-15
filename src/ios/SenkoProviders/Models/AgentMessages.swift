import Foundation

enum AgentContentPart: @unchecked Sendable {
    case text(String)
    case toolUse(id: String, name: String, input: [String: Any])
    case toolResult(id: String, name: String, content: String, isError: Bool,
                    imageData: Data? = nil, imageMimeType: String? = nil,
                    pageURL: String? = nil, imageLinuxPath: String? = nil)
    case imageData(data: Data, mimeType: String, linuxPath: String? = nil)
}

struct ReasoningEcho: Sendable {
    enum Item: Sendable {
        case openaiReasoning(id: String, encryptedContent: String?, summary: [String])
    }
    let providerKind: String
    let modelId: String
    let items: [Item]
}

struct AgentMessage: Sendable {
    enum Role: String, Sendable {
        case user
        case assistant
    }
    let role: Role
    var parts: [AgentContentPart]
    var isInterrupted: Bool
    var reasoningContent: String?
    var reasoningEcho: ReasoningEcho?
    var dbMessageId: String?

    init(role: Role, parts: [AgentContentPart], isInterrupted: Bool = false,
         reasoningContent: String? = nil, reasoningEcho: ReasoningEcho? = nil, dbMessageId: String? = nil) {
        self.role = role
        self.parts = parts
        self.isInterrupted = isInterrupted
        self.reasoningContent = reasoningContent
        self.reasoningEcho = reasoningEcho
        self.dbMessageId = dbMessageId
    }
}

func sanitizeToolId(_ id: String) -> String {
    // Iterate scalars: a grapheme can contain several independently replaced symbols.
    let permitted = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
    var result = String.UnicodeScalarView()
    for scalar in id.unicodeScalars {
        result.append(permitted.contains(scalar) ? scalar : "-")
    }
    return String(result)
}
