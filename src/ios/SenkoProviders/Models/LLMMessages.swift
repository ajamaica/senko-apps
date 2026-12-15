import Foundation

struct LLMMessage: Sendable {
    enum Role: String, Sendable { case user, assistant }
    struct ImageAttachment: Sendable { let mimeType: String; let data: Data }
    struct AudioAttachment: Sendable { let format: String; let base64Data: String }
    let role: Role
    let content: String
    var images: [ImageAttachment]
    var audios: [AudioAttachment]
    init(role: Role, content: String, images: [ImageAttachment] = [], audios: [AudioAttachment] = []) {
        self.role = role; self.content = content; self.images = images; self.audios = audios
    }
}

struct LLMUsage: Sendable {
    let inputTokens: Int
    let outputTokens: Int
    let cacheCreationInputTokens: Int?
    let cacheReadInputTokens: Int?
}

struct LLMMediaAttachment: Sendable {
    enum MediaType: String, Sendable { case image, audio, video }
    let type: MediaType
    let mimeType: String
    let data: Data
}

struct LLMResponse: Sendable {
    let text: String
    let stopReason: String?
    let usage: LLMUsage?
    var mediaAttachments: [LLMMediaAttachment]
    init(text: String, stopReason: String?, usage: LLMUsage?, mediaAttachments: [LLMMediaAttachment] = []) {
        self.text = text; self.stopReason = stopReason; self.usage = usage; self.mediaAttachments = mediaAttachments
    }
}

enum LLMStreamChunk: Sendable {
    case started
    case text(String)
    case usage(LLMUsage)
    case finished(stopReason: String?)
}
