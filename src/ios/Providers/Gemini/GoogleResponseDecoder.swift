import Foundation

/// The Google wire format is shared, but envelope, thought, and media policies differ.
/// Decode dictionaries once, then project the same snapshot for ordinary and tool calls.
enum GoogleResponseDecoder {
    enum Profile {
        case gemini
        case geminiCloudCode
        case antigravity

        fileprivate var unwrapsResponse: Bool { self != .gemini }
        fileprivate var separatesThoughts: Bool { self != .antigravity }
        fileprivate var includesMedia: Bool { self != .antigravity }
    }

    /// Retains the original dictionary for existing provider function-call references.
    struct FunctionCall {
        let functionCall: [String: Any]
        let thoughtSignature: String?
        fileprivate let name: String?
        fileprivate let arguments: [String: Any]

        init(functionCall: [String: Any], thoughtSignature: String?) {
            self.functionCall = functionCall
            self.thoughtSignature = thoughtSignature
            name = functionCall["name"] as? String
            arguments = functionCall["args"] as? [String: Any] ?? [:]
        }
    }

    /// Keep encoded bytes in the snapshot: tool and ordinary text streams never
    /// need media attachments. Base64 decoding belongs to the full-response projection.
    fileprivate struct InlineMedia {
        let mimeType: String
        let encoded: String

        var attachment: LLMMediaAttachment? {
            guard let data = Data(base64Encoded: encoded) else { return nil }
            let type: LLMMediaAttachment.MediaType
            if mimeType.hasPrefix("audio/") { type = .audio }
            else if mimeType.hasPrefix("video/") { type = .video }
            else { type = .image }
            return LLMMediaAttachment(type: type, mimeType: mimeType, data: data)
        }
    }

    fileprivate struct Part {
        let text: String?
        let isThought: Bool
        let functionCall: FunctionCall?
        let inlineMedia: InlineMedia?

        init(_ json: [String: Any], profile: Profile) {
            text = json["text"] as? String
            isThought = json["thought"] as? Bool ?? false
            functionCall = (json["functionCall"] as? [String: Any]).map {
                FunctionCall(functionCall: $0, thoughtSignature: json["thoughtSignature"] as? String)
            }
            if profile.includesMedia,
               let inline = json["inlineData"] as? [String: Any],
               let mime = inline["mimeType"] as? String,
               let encoded = inline["data"] as? String {
                inlineMedia = InlineMedia(mimeType: mime, encoded: encoded)
            } else {
                inlineMedia = nil
            }
        }
    }

    fileprivate struct Candidate {
        let parts: [Part]
        let finishReason: String?

        init?(_ json: [String: Any], profile: Profile) {
            // Whole-array casting deliberately rejects mixed arrays. Missing parts
            // also suppress finish reasons, whereas an empty parts array is valid.
            guard let content = json["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { return nil }
            self.parts = parts.map { Part($0, profile: profile) }
            switch json["finishReason"] as? String {
            case "STOP": finishReason = "end_turn"
            case "MAX_TOKENS": finishReason = "max_tokens"
            default: finishReason = nil
            }
        }
    }

    struct Snapshot {
        fileprivate let profile: Profile
        fileprivate let candidate: Candidate?
        let usage: LLMUsage?

        var text: String { candidate?.parts.compactMap(\.text).joined() ?? "" }
        var functionCalls: [FunctionCall] { candidate?.parts.compactMap(\.functionCall) ?? [] }

        var response: LLMResponse {
            var result = LLMResponse(text: text, stopReason: "end_turn", usage: usage)
            result.mediaAttachments = candidate?.parts.compactMap { $0.inlineMedia?.attachment } ?? []
            return result
        }

        var toolEvents: [GeminiStreamEvent] {
            var events: [GeminiStreamEvent] = []
            for part in candidate?.parts ?? [] {
                if let text = part.text, !text.isEmpty {
                    events.append(profile.separatesThoughts && part.isThought ? .thinkingDelta(text) : .textDelta(text))
                }
                if let call = part.functionCall, let name = call.name {
                    events.append(.functionCall(name: name, args: call.arguments, thoughtSignature: call.thoughtSignature))
                }
            }
            if let reason = candidate?.finishReason { events.append(.finishReason(reason)) }
            if let usage { events.append(.usage(usage)) }
            return events
        }
    }

    static func decode(_ json: [String: Any], profile: Profile) -> Snapshot {
        let effective = profile.unwrapsResponse ? (json["response"] as? [String: Any] ?? json) : json
        let first = (effective["candidates"] as? [[String: Any]])?.first
        let candidate = first.flatMap { Candidate($0, profile: profile) }
        let usage = (effective["usageMetadata"] as? [String: Any]).map {
            LLMUsage(inputTokens: $0["promptTokenCount"] as? Int ?? 0,
                     outputTokens: $0["candidatesTokenCount"] as? Int ?? 0,
                     cacheCreationInputTokens: nil, cacheReadInputTokens: nil)
        }
        return Snapshot(profile: profile, candidate: candidate, usage: usage)
    }
}
