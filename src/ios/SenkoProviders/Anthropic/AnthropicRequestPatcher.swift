import Foundation

/// Immutable call options travel with the SDK invocation, including retries.
/// The transport snapshots them before leaving the caller's task context.
enum RequestBodyPatcher {
    struct Options: Sendable {
        var toolResultImages: [String: (data: Data, mimeType: String)] = [:]
        var extendedCacheTTL = false
        var thinkingBudget = 0
        var thinkingEffort: String? = nil
        var thinkingDisabled = false
        var reasoningHistory: [String?]? = nil
        var injectReasoningPlaceholder = false
    }
    @TaskLocal static var currentOptions = Options()

    static func apply(to request: NSMutableURLRequest, options: Options) {
        materializeBodyStream(request)
        normalizeKeyOrder(in: request)
        injectToolsCacheControl(into: request)
        injectEagerInputStreaming(into: request)
        patchToolResultsWithImages(into: request, options: options)
        injectCacheTTL(into: request, options: options)
        injectThinkingConfig(into: request, options: options)
        injectThinkingBlocksForCompatProxy(into: request, options: options)
        if let body = request.httpBody { request.setValue(String(body.count), forHTTPHeaderField: "Content-Length") }
    }
    static func materializeBodyStream(_ request: NSMutableURLRequest) {
        guard request.httpBody == nil, let stream = request.httpBodyStream else { return }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        request.httpBodyStream = nil
        request.httpBody = data
    }
    private static func edit(_ request: NSMutableURLRequest, _ change: (inout [String: Any]) -> Bool) {
        guard let bytes = request.httpBody,
              var json = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else { return }
        guard change(&json) else { return }
        guard let body = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { return }
        request.httpBody = body
        request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
    }
    static func normalizeKeyOrder(in request: NSMutableURLRequest) { edit(request) { _ in true } }
    static func injectToolsCacheControl(into request: NSMutableURLRequest) {
        edit(request) { json in
            guard var tools = json["tools"] as? [[String: Any]], !tools.isEmpty,
                  tools[tools.count - 1]["cache_control"] == nil else { return false }
            tools[tools.count - 1]["cache_control"] = ["type": "ephemeral"]
            json["tools"] = tools
            return true
        }
    }
    static func injectEagerInputStreaming(into request: NSMutableURLRequest) {
        edit(request) { json in
            guard var tools = json["tools"] as? [[String: Any]] else { return false }
            var changed = false
            for index in tools.indices where tools[index]["eager_input_streaming"] == nil {
                tools[index]["eager_input_streaming"] = true
                changed = true
            }
            json["tools"] = tools
            return changed
        }
    }
    static func patchToolResultsWithImages(into request: NSMutableURLRequest, options: Options) {
        guard !options.toolResultImages.isEmpty else { return }
        edit(request) { json in
            guard var messages = json["messages"] as? [[String: Any]] else { return false }
            var changed = false
            for index in messages.indices {
                guard var blocks = messages[index]["content"] as? [[String: Any]] else { continue }
                for block in blocks.indices {
                    guard blocks[block]["type"] as? String == "tool_result", let id = blocks[block]["tool_use_id"] as? String,
                          let image = options.toolResultImages[id] else { continue }
                    var content: [[String: Any]] = [["type": "image", "source": ["type": "base64", "media_type": image.mimeType, "data": image.data.base64EncodedString()]]]
                    if let text = blocks[block]["content"] as? String, !text.isEmpty { content.append(["type": "text", "text": text]) }
                    blocks[block]["content"] = content
                    changed = true
                }
                messages[index]["content"] = blocks
            }
            json["messages"] = messages
            return changed
        }
    }
    static func injectCacheTTL(into request: NSMutableURLRequest, options: Options) {
        guard options.extendedCacheTTL else { return }
        var changed = false
        func extend(_ blocks: [[String: Any]]) -> [[String: Any]] {
            blocks.map { original in
                var block = original
                if var cache = block["cache_control"] as? [String: Any], cache["ttl"] == nil {
                    cache["ttl"] = "1h"; block["cache_control"] = cache; changed = true
                }
                return block
            }
        }
        edit(request) { json in
            if let system = json["system"] as? [[String: Any]] { json["system"] = extend(system) }
            if var messages = json["messages"] as? [[String: Any]] {
                for index in messages.indices {
                    if let blocks = messages[index]["content"] as? [[String: Any]] { messages[index]["content"] = extend(blocks) }
                }
                json["messages"] = messages
            }
            return changed
        }
    }
    static func appendBeta(_ beta: String, to request: NSMutableURLRequest) {
        var values = (request.value(forHTTPHeaderField: "anthropic-beta") ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !values.contains(beta) { values.append(beta) }
        request.setValue(values.joined(separator: ","), forHTTPHeaderField: "anthropic-beta")
    }
    static func injectThinkingConfig(into request: NSMutableURLRequest, options: Options) {
        let enabled = options.thinkingBudget > 0 || options.thinkingEffort != nil
        guard enabled || options.thinkingDisabled else { return }
        edit(request) { json in
            let model = json["model"] as? String ?? ""
            guard enabled else {
                guard AnthropicProvider.modelAcceptsExplicitThinkingDisabled(model) else { return false }
                json["thinking"] = ["type": "disabled"]
                return true
            }
            if AnthropicProvider.modelUsesAdaptiveThinking(model) {
                appendBeta("effort-2025-11-24", to: request)
                json["thinking"] = ["type": "adaptive", "display": "summarized"]
                var output = json["output_config"] as? [String: Any] ?? [:]
                output["effort"] = options.thinkingEffort ?? "medium"
                json["output_config"] = output
            } else {
                appendBeta("interleaved-thinking-2025-05-14", to: request)
                json["thinking"] = ["type": "enabled", "budget_tokens": options.thinkingBudget > 0 ? options.thinkingBudget : 16384]
            }
            if AnthropicProvider.modelRejectsTemperature(model) { json.removeValue(forKey: "temperature") }
            else { json["temperature"] = 1 }
            return true
        }
    }
    static func injectThinkingBlocksForCompatProxy(into request: NSMutableURLRequest, options: Options) {
        guard options.reasoningHistory != nil || options.injectReasoningPlaceholder else { return }
        edit(request) { json in
            guard var messages = json["messages"] as? [[String: Any]] else { return false }
            var changed = false
            var turn = 0
            for index in messages.indices where messages[index]["role"] as? String == "assistant" {
                let reasoning = options.reasoningHistory.flatMap { turn < $0.count ? $0[turn] : nil } ?? ""
                turn += 1
                guard !reasoning.isEmpty || options.injectReasoningPlaceholder else { continue }
                var blocks = messages[index]["content"] as? [[String: Any]] ?? []
                if let text = messages[index]["content"] as? String, !text.isEmpty { blocks = [["type": "text", "text": text]] }
                guard blocks.first?["type"] as? String != "thinking" else { continue }
                blocks.insert(["type": "thinking", "thinking": reasoning], at: 0)
                messages[index]["content"] = blocks
                changed = true
            }
            json["messages"] = messages
            return changed
        }
    }
}
