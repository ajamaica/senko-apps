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
    var parts: [AgentContentPart] { didSet { measure = Measure() } }
    var isInterrupted: Bool
    var reasoningContent: String? { didSet { measure = Measure() } }
    var reasoningEcho: ReasoningEcho?
    var dbMessageId: String?
    /// What the message adds to a context estimate (`ContextTokenEstimate.size`), worked out the first time it is
    /// asked for. A copy of the message shares it; a change to the parts or the reasoning starts a new one.
    private(set) var measure = Measure()

    /// One value, set once, that copies of a message share.
    final class Measure: @unchecked Sendable {
        private let lock = NSLock()
        private var size: ContextTokenEstimate.Size?

        func size(_ work: () -> ContextTokenEstimate.Size) -> ContextTokenEstimate.Size {
            lock.lock(); defer { lock.unlock() }
            if let size { return size }
            let worked = work()
            size = worked
            return worked
        }
    }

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
