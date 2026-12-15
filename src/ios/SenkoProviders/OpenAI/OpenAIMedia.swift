import Foundation

extension OpenAIProvider {
    struct RawPassthroughResult {
        let data: Data
        let status: Int
        let contentType: String?
        let url: String
    }

    func generateImage(prompt: String, n: Int = 1, size: String? = nil, quality: String? = nil) async throws -> LLMResponse {
        var body: [String: Any] = ["model": isManaged ? "senko-image" : model.id, "prompt": prompt, "n": n]
        if let size { body["size"] = size }
        if let quality { body["quality"] = quality }
        if isManaged { return try await imageResult(SenkoManagedMedia.request("v1/images/generations", body: body)) }
        body.merge(imageExtraBody) { _, override in override }; body["model"] = model.id
        let automaticFormat = body["response_format"] == nil
        if automaticFormat { body["response_format"] = "b64_json" }
        let url = try endpoint(imagePathOverride ?? "images/generations", override: true, overrideBeforeAzure: true)
        let token = try await credential()
        for attempt in 0...1 {
            let request = request(url: url, token: token, body: try jsonData(body, sorted: false))
            let (data, response) = try await exchange(request)
            if (200..<300).contains(response.statusCode) { return try await imageResult(data) }
            let text = String(decoding: data, as: UTF8.self)
            if attempt == 0, automaticFormat, response.statusCode == 400,
               text.lowercased().contains("response_format") || text.contains("b64_json") {
                body["response_format"] = nil
                continue
            }
            throw mapHTTPError(statusCode: response.statusCode, body: text)
        }
        throw LLMError.providerError(message: AppLocalized("The image could not be generated."))
    }

    func editImage(prompt: String, images: [LLMMessage.ImageAttachment], n: Int = 1,
                   size: String? = nil, quality: String? = nil) async throws -> LLMResponse {
        guard !images.isEmpty else { throw LLMError.providerError(message: AppLocalized("Choose at least one image to edit.")) }
        if isManaged {
            var body: [String: Any] = ["model": "senko-image", "prompt": prompt, "n": n,
                "images": images.map { ["mime_type": $0.mimeType, "data": $0.data.base64EncodedString()] }]
            if let size { body["size"] = size }
            if let quality { body["quality"] = quality }
            return try await imageResult(SenkoManagedMedia.request("v1/images/edits", body: body))
        }
        let boundary = "Boundary-" + UUID().uuidString
        var body = Data()
        func text(_ value: String) { body.append(Data(value.utf8)) }
        var fields = [("model", model.id), ("prompt", prompt), ("n", String(n)), ("response_format", "b64_json")]
        if let size { fields.append(("size", size)) }
        if let quality { fields.append(("quality", quality)) }
        for (key, value) in fields {
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n")
        }
        for (index, image) in images.enumerated() {
            let suffix = image.mimeType.split(separator: "/").last.map(String.init) ?? "png"
            let name = index == 0 ? "image" : "image[]"
            text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"image\(index).\(suffix)\"\r\nContent-Type: \(image.mimeType)\r\n\r\n")
            body.append(image.data); text("\r\n")
        }
        text("--\(boundary)--\r\n")
        let token = try await credential()
        // An absolute endpoint override (senko-model-use --endpoint /path) applies to edits too.
        let request = try request(url: endpoint("images/edits", override: true, overrideBeforeAzure: true), token: token, body: body,
                                  contentType: "multipart/form-data; boundary=" + boundary)
        return try await imageResult(perform(request))
    }

    private func imageResult(_ data: Data) async throws -> LLMResponse {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.providerError(message: AppLocalized("The provider returned an unreadable response."))
        }
        guard let items = json["data"] as? [[String: Any]] else {
            if json["choices"] != nil { throw LLMError.providerError(message: "[404] " + AppLocalized("This provider does not support the image endpoint.")) }
            return LLMResponse(text: "", stopReason: "end_turn", usage: nil)
        }
        var attachments: [LLMMediaAttachment] = []
        let prompts = items.compactMap { $0["revised_prompt"] as? String }.filter { !$0.isEmpty }
        for item in items {
            if let base64 = item["b64_json"] as? String, let data = Data(base64Encoded: base64) {
                attachments.append(.init(type: .image, mimeType: item["mime_type"] as? String ?? Self.imageMIME(data), data: data))
            } else if let value = item["url"] as? String, let url = URL(string: value) {
                var request = URLRequest(url: url); request.timeoutInterval = 600
                if let (data, response) = try? await Self.mediaSession.data(for: request),
                   let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) {
                    let mime = item["mime_type"] as? String ?? response.value(forHTTPHeaderField: "Content-Type") ?? Self.imageMIME(data)
                    attachments.append(.init(type: .image, mimeType: mime, data: data))
                }
            }
        }
        return LLMResponse(text: prompts.joined(separator: "\n"), stopReason: "end_turn", usage: nil, mediaAttachments: attachments)
    }

    private static func imageMIME(_ data: Data) -> String {
        let bytes = Array(data.prefix(4))
        guard bytes.count == 4 else { return "image/png" }
        if bytes.starts(with: [0xff, 0xd8]) { return "image/jpeg" }
        if bytes == [0x52, 0x49, 0x46, 0x46] { return "image/webp" }
        if bytes.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
        return "image/png"
    }

    func rawPassthroughRequest(endpoint: String?, method: String, headers: [String: String], bodyObject: [String: Any]?) async throws -> RawPassthroughResult {
        guard !isManaged else { throw SenkoAccountError.unavailable }
        let url: URL
        if let endpoint, endpoint.hasPrefix("/") {
            guard let resolved = hostRootURL(endpoint) else {
                throw LLMError.providerError(message: AppLocalized("Enter a complete provider URL without spaces."))
            }
            url = resolved
        } else { url = try self.endpoint(endpoint ?? "chat/completions", azure: false) }
        let body = method.uppercased() == "GET" ? nil : try bodyObject.map { try jsonData($0) }
        var request = try await request(url: url, token: credential(), body: body, method: method)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        var loggedURL = URLComponents(url: url, resolvingAgainstBaseURL: false)
        loggedURL?.query = nil; loggedURL?.fragment = nil
        AppLogger(category: "OpenAI").info("Passthrough \(method) \(loggedURL?.string ?? url.host ?? "")")
        let (data, response) = try await exchange(request)
        return RawPassthroughResult(data: data, status: response.statusCode,
            contentType: response.value(forHTTPHeaderField: "Content-Type"), url: url.absoluteString)
    }

    func generateImageViaCodexResponses(prompt: String, inputImages: [LLMMessage.ImageAttachment] = [],
                                        topLevelModel: String? = nil, size: String? = nil, quality: String? = nil) async throws -> LLMResponse {
        guard !isManaged else { throw SenkoAccountError.unavailable }
        let instruction = "Use the image generation tool to create: " + prompt
        let content: Any
        if inputImages.isEmpty { content = instruction }
        else {
            content = [["type": "input_text", "text": instruction]] + inputImages.map {
                ["type": "input_image", "image_url": "data:\($0.mimeType);base64,\($0.data.base64EncodedString())", "detail": "auto"]
            }
        }
        let body: [String: Any] = [
            "model": topLevelModel ?? model.id, "instructions": "You are a helpful assistant. Use tools when available.",
            "input": [["role": "user", "content": content]], "store": false,
            "tools": [["type": "image_generation"]], "reasoning": ["effort": "low"], "include": [],
            "tool_choice": "auto", "parallel_tool_calls": true, "stream": true,
        ]
        let (lines, _) = try await streamRaw(body: body, isResponsesAPI: true)
        var image: Data?, revised = "", refusal = "", failed = false
        func inspect(_ item: [String: Any]) {
            switch item["type"] as? String {
            case "image_generation_call":
                if item["status"] as? String == "failed" { failed = true }
                if let base64 = item["result"] as? String, let decoded = Data(base64Encoded: base64) { image = decoded }
                if let prompt = item["revised_prompt"] as? String { revised = prompt }
            case "message":
                refusal += (item["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
            case "output_text": refusal += item["text"] as? String ?? ""
            default: break
            }
        }
        do {
            for try await line in lines {
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
                switch event["type"] as? String {
                case "response.output_item.done": if let item = event["item"] as? [String: Any] { inspect(item) }
                case "response.output_text.delta": refusal += event["delta"] as? String ?? ""
                case "response.output_text.done": refusal += event["text"] as? String ?? ""
                case "response.completed":
                    if image == nil, let response = event["response"] as? [String: Any] {
                        (response["output"] as? [[String: Any]] ?? []).forEach(inspect)
                    }
                case "response.failed", "error":
                    let response = event["response"] as? [String: Any]
                    let error = response?["error"] as? [String: Any] ?? event["error"] as? [String: Any]
                    throw LLMError.providerError(message: error?["message"] as? String ?? AppLocalized("The image could not be generated."))
                default: break
                }
            }
        } catch let error as LLMError { throw error }
        catch { throw LLMError.networkError(underlying: error) }
        if let image {
            return LLMResponse(text: revised, stopReason: "end_turn", usage: nil,
                mediaAttachments: [.init(type: .image, mimeType: Self.imageMIME(image), data: image)])
        }
        if failed || !refusal.isEmpty {
            throw LLMError.providerError(message: String(format: AppLocalized("Image generation was declined for safety reasons: %@"), refusal))
        }
        throw LLMError.providerError(message: AppLocalized("The provider finished without returning an image."))
    }
}
