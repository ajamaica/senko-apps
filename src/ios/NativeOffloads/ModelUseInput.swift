import Foundation

/// The input JSON of `senko-model-use run`, read as OpenAI Chat Completions
/// messages, plus the image references they carry.
struct ModelUseInput {
    let messages: [LLMMessage]
    /// Texts of `system` messages, in order.
    let systemTexts: [String]
    /// Content parts that were skipped, for a warning.
    let ignoredPartTypes: [String]

    static let notAnObject = "Input must be a JSON object with a 'messages' array"
    static let noMessages = "No valid user/assistant messages found in input"
    static let missingMessages = "The 'messages' array is missing. To generate an image, pass a top-level "
        + "\"prompt\" (for example {\"prompt\": \"a red fox in the snow\"}); to chat, pass a \"messages\" array."
    static let systemFromFlagWarning = "system messages in the input are ignored; pass the system prompt with --system or --system-file."

    var warnings: [String] {
        ignoredPartTypes.map { "content parts of type '\($0)' are not supported and were ignored." }
    }

    /// The system prompt the input carries, or nil when it has none.
    var systemPrompt: String? {
        systemTexts.isEmpty ? nil : systemTexts.joined(separator: "\n\n")
    }

    static func parse(_ json: String, files: (any ModelUseFileAccess)?) throws -> ModelUseInput {
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed]),
              let root = parsed as? [String: Any] else {
            throw ModelUseError.invalidInput(notAnObject)
        }
        guard let rawMessages = root["messages"] as? [Any],
              rawMessages.allSatisfy({ $0 is [String: Any] }) else {
            if let prompt = root["prompt"] as? String, !prompt.isEmpty {
                return ModelUseInput(messages: [LLMMessage(role: .user, content: prompt)], systemTexts: [], ignoredPartTypes: [])
            }
            throw ModelUseError.invalidInput(missingMessages)
        }
        var messages: [LLMMessage] = [], systemTexts: [String] = [], ignored: [String] = []
        func ignore(_ type: String) { if !ignored.contains(type) { ignored.append(type) } }

        for case let message as [String: Any] in rawMessages {
            guard let role = message["role"] as? String else { continue }
            let content = message["content"]
            if role == "system" {
                if let systemText = Self.text(of: content), !systemText.isEmpty { systemTexts.append(systemText) }
                continue
            }
            guard let kind = LLMMessage.Role(rawValue: role) else { continue }
            var texts: [String] = [], images: [LLMMessage.ImageAttachment] = [], audios: [LLMMessage.AudioAttachment] = []
            if let text = content as? String {
                texts.append(text)
            } else if let parts = content as? [Any] {
                for part in parts {
                    guard let part = part as? [String: Any] else { continue }
                    let type = part["type"] as? String ?? "unknown"
                    switch type {
                    case "text":
                        if let text = part["text"] as? String { texts.append(text) }
                    case "image_url":
                        if let url = (part["image_url"] as? [String: Any])?["url"] as? String ?? part["image_url"] as? String {
                            images.append(try image(url, files: files))
                        } else { ignore(type) }
                    case "input_audio":
                        audios.append(try audio(part["input_audio"]))
                    default:
                        ignore(type)
                    }
                }
            } else { continue }
            let text = texts.joined(separator: "\n")
            if text.isEmpty && images.isEmpty && audios.isEmpty { continue }
            messages.append(LLMMessage(role: kind, content: text, images: images, audios: audios))
        }
        guard !messages.isEmpty else { throw ModelUseError.invalidInput(noMessages) }
        return ModelUseInput(messages: messages, systemTexts: systemTexts, ignoredPartTypes: ignored)
    }

    /// The text of a string content or of the text parts of an array content.
    static func text(of content: Any?) -> String? {
        if let text = content as? String { return text }
        guard let parts = content as? [Any] else { return nil }
        let texts = parts.compactMap { part -> String? in
            guard let part = part as? [String: Any], part["type"] as? String == "text" else { return nil }
            return part["text"] as? String
        }
        return texts.joined(separator: "\n")
    }

    // MARK: Audio

    static let malformedAudio = "The input_audio block is malformed. Expected "
        + "{\"type\":\"input_audio\",\"input_audio\":{\"data\":\"<base64>\",\"format\":\"wav\"}}."

    static func audio(_ value: Any?) throws -> LLMMessage.AudioAttachment {
        guard let block = value as? [String: Any], let data = block["data"] as? String, !data.isEmpty else {
            throw ModelUseError.invalidInput(malformedAudio)
        }
        guard Data(base64Encoded: data, options: .ignoreUnknownCharacters) != nil else {
            throw ModelUseError.invalidInput("input_audio.data is not valid base64.")
        }
        let format = (block["format"] as? String)?.lowercased() ?? "wav"
        return LLMMessage.AudioAttachment(format: format, base64Data: data)
    }

    // MARK: Images

    static let unsupportedReference = "Use a data: URL or a local guest image path"
    static let remoteReference = "http(s) image URLs are not supported. Download the file into /var/senko/workspace/ "
        + "first (e.g. with curl), then reference the local path."
    static let malformedDataURL = "Malformed data: URL — expected `data:<mime>;base64,<...>`"
    static let undecodableDataURL = "data: URL base64 payload failed to decode"

    /// Reads an image reference: a data: URL, or (inside an invocation) a
    /// `senko://`, `file://` or absolute guest path.
    static func image(_ reference: String, files: (any ModelUseFileAccess)?) throws -> LLMMessage.ImageAttachment {
        if reference.hasPrefix("data:") { return try dataURL(reference) }
        guard let files else { throw ModelUseError.invalidInput(unsupportedReference) }
        let guest: String
        if reference.hasPrefix("senko://") {
            guard let url = URL(string: reference), let scope = url.host(percentEncoded: false) else {
                throw ModelUseError.invalidInput(unsupportedReference)
            }
            guest = "/var/senko/" + scope + url.path(percentEncoded: false)
        } else if reference.hasPrefix("file://") {
            guard let url = URL(string: reference) else { throw ModelUseError.invalidInput(unsupportedReference) }
            guest = url.path(percentEncoded: false)
        } else if reference.hasPrefix("/") {
            guest = reference
        } else {
            let lower = reference.lowercased()
            let remote = lower.hasPrefix("http://") || lower.hasPrefix("https://")
            throw ModelUseError.invalidInput(remote ? remoteReference : unsupportedReference)
        }
        guard !files.isCancelled, let host = files.hostPath(guest, writing: false),
              let data = FileManager.default.contents(atPath: host) else {
            throw ModelUseError.invalidInput("Image file is unavailable at '\(guest)'")
        }
        return LLMMessage.ImageAttachment(mimeType: imageMIMEType(forPath: guest), data: data)
    }

    static func dataURL(_ reference: String) throws -> LLMMessage.ImageAttachment {
        let body = reference.dropFirst("data:".count)
        guard let semicolon = body.firstIndex(of: ";"), let comma = body.firstIndex(of: ",") else {
            throw ModelUseError.invalidInput(malformedDataURL)
        }
        guard let data = Data(base64Encoded: String(body[body.index(after: comma)...])) else {
            throw ModelUseError.invalidInput(undecodableDataURL)
        }
        return LLMMessage.ImageAttachment(mimeType: String(body[..<semicolon]), data: data)
    }

    static func imageMIMEType(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": "image/jpeg"
        case "webp": "image/webp"
        case "gif": "image/gif"
        case "heic": "image/heic"
        case "heif": "image/heif"
        case "bmp": "image/bmp"
        default: "image/png"
        }
    }

    static let invalidReferences = "Reference images must be a path or data: URL, or a non-empty array of them."

    /// `image` then `images`, at the top level and then inside `extra_body`.
    static func managedReferenceImages(_ json: String, files: (any ModelUseFileAccess)?) throws -> [LLMMessage.ImageAttachment] {
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])
        let root = parsed as? [String: Any] ?? [:]
        var scopes = [root]
        if let extra = root["extra_body"] as? [String: Any] { scopes.append(extra) }
        var references: [String] = []
        for scope in scopes {
            for key in ["image", "images"] {
                guard let value = scope[key] else { continue }
                if let single = value as? String {
                    references.append(single)
                } else if let list = value as? [Any], !list.isEmpty, list.allSatisfy({ $0 is String }) {
                    references += list.compactMap { $0 as? String }
                } else {
                    throw ModelUseError.invalidInput(invalidReferences)
                }
            }
        }
        return try references.map { try image($0, files: files) }
    }
}
