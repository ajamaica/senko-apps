#if DEBUG
import Foundation

/// Token counts attached to a captured request once the turn finishes.
struct CapturedUsage: Equatable, Sendable {
    var inputTokens: Int
    var outputTokens: Int
    var cacheCreationTokens: Int
    var cacheReadTokens: Int
}

/// One provider request as the debug tools see it.
///
/// It is a value: `LastAPIRequestBody.set` returns a copy whose identity lets
/// the transport keep writing to its own entry while other requests run.
struct CapturedAPIRequest: Sendable, Identifiable {
    let id: UUID
    let provider: String
    let timestamp: Date
    var requestBody: String
    var requestHeaders: [String: String]?
    var requestURL: String?
    var requestMethod: String?
    var usage: CapturedUsage?
    var durationMs: Int?
    var responseStatusCode: Int?
    var responseHeaders: [String: String]?
    var responseBody: String?
    var tag: String?

    /// Header names whose values are credentials (compared lowercased).
    /// `api-key` is Azure OpenAI's; `set-cookie` can come back on responses.
    static let credentialHeaders: Set<String> = [
        "authorization", "proxy-authorization", "x-api-key", "x-goog-api-key", "api-key", "cookie", "set-cookie",
    ]

    /// Query parameters whose values are credentials (Gemini's `key=` and friends).
    static let credentialQueryItems: Set<String> = ["key", "api_key", "apikey", "access_token", "token"]

    static let redactedValue = "<redacted>"

    /// Request headers with every credential value replaced, for anything
    /// that leaves the process (the debug RPC, the clipboard).
    var redactedRequestHeaders: [String: String]? { requestHeaders.map(Self.redacting) }

    /// Response headers with cookies and any echoed credentials replaced.
    var redactedResponseHeaders: [String: String]? { responseHeaders.map(Self.redacting) }

    /// The request URL with credential query values replaced.
    var redactedRequestURL: String? { requestURL.map(Self.redactingQuery) }

    static func redacting(_ headers: [String: String]) -> [String: String] {
        headers.reduce(into: [:]) { result, header in
            result[header.key] = credentialHeaders.contains(header.key.lowercased()) ? redactedValue : header.value
        }
    }

    static func redactingQuery(_ url: String) -> String {
        guard var components = URLComponents(string: url), let items = components.queryItems,
              items.contains(where: { credentialQueryItems.contains($0.name.lowercased()) }) else { return url }
        components.queryItems = items.map { item in
            credentialQueryItems.contains(item.name.lowercased()) ? URLQueryItem(name: item.name, value: redactedValue) : item
        }
        return components.string ?? url
    }

    /// A readable block for the clipboard and the debug RPC.
    func formatted(index: Int) -> String {
        var header = "#\(index) \(provider) \(Self.clock.string(from: timestamp))"
        if let durationMs { header += " \(durationMs)ms" }
        if let responseStatusCode { header += " HTTP \(responseStatusCode)" }
        if let shown = Self.anthropicStreamUsage(in: responseBody) ?? usage {
            header += " in=\(shown.inputTokens) out=\(shown.outputTokens)"
                + " cache_create=\(shown.cacheCreationTokens) cache_read=\(shown.cacheReadTokens)"
        }
        var lines = [header]
        if requestMethod != nil || requestURL != nil {
            lines.append([requestMethod, redactedRequestURL].compactMap { $0 }.joined(separator: " "))
        }
        // Credential headers are left out entirely, not just masked.
        let visible = (requestHeaders ?? [:])
            .filter { !Self.credentialHeaders.contains($0.key.lowercased()) }
            .sorted { $0.key.lowercased() < $1.key.lowercased() }
        if !visible.isEmpty {
            lines.append("Headers:")
            lines.append(contentsOf: visible.map { "  \($0.key): \($0.value)" })
        }
        lines.append("Request body:")
        lines.append(requestBody)
        if let responseBody {
            lines.append("Response:")
            lines.append(responseBody)
        }
        return lines.joined(separator: "\n")
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// Usage from an Anthropic event stream: input and cache counts from
    /// `message_start`, output from the last `message_delta`. Nil when the
    /// body is not such a stream.
    static func anthropicStreamUsage(in body: String?) -> CapturedUsage? {
        guard let body, body.contains("message_start") else { return nil }
        var usage: CapturedUsage?
        for line in body.split(whereSeparator: \.isNewline) {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            switch event["type"] as? String {
            case "message_start":
                let counts = (event["message"] as? [String: Any])?["usage"] as? [String: Any] ?? [:]
                usage = CapturedUsage(inputTokens: counts.int("input_tokens"), outputTokens: counts.int("output_tokens"),
                                      cacheCreationTokens: counts.int("cache_creation_input_tokens"),
                                      cacheReadTokens: counts.int("cache_read_input_tokens"))
            case "message_delta":
                guard let counts = event["usage"] as? [String: Any], counts["output_tokens"] != nil else { continue }
                if usage == nil { usage = CapturedUsage(inputTokens: 0, outputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 0) }
                usage?.outputTokens = counts.int("output_tokens")
            default: continue
            }
        }
        return usage
    }
}

private extension Dictionary where Key == String, Value == Any {
    /// A token count, or 0 when absent, not a number, fractional or out of
    /// `Int` range (a 1e100 must not trap or wrap).
    func int(_ key: String) -> Int {
        guard let number = self[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return 0 }
        return Int(exactly: number.doubleValue) ?? 0
    }
}

/// In-memory record of recent provider requests for debug builds.
///
/// Keeps the newest `ringCapacity` requests plus, per tag, the newest tagged
/// request even after it leaves the ring. Bodies are capped so a long chat
/// cannot grow the heap without bound. While paused nothing is recorded or
/// changed, so a captured state can be inspected as it was.
final class LastAPIRequestBody: @unchecked Sendable {
    static let shared = LastAPIRequestBody()

    static let ringCapacity = 5
    static let requestBodyLimit = 512 * 1024
    static let responseBodyLimit = 64 * 1024

    private struct Slot {
        var sequence: Int
        var request: CapturedAPIRequest
    }

    private let lock = NSLock()
    private let now: () -> Date
    private var ring: [Slot] = []
    private var sticky: [String: Slot] = [:]
    private var sequence = 0
    private var paused = false

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    var isPaused: Bool { lock.withLock { paused } }

    func setPaused(_ paused: Bool) {
        lock.withLock { self.paused = paused }
    }

    /// Records a new request and returns its handle, or nil while paused.
    /// The Anthropic transport records without naming itself.
    @discardableResult
    func set(_ body: String, provider: String = "Anthropic", tag: String? = nil) -> CapturedAPIRequest? {
        lock.withLock {
            guard !paused else { return nil }
            sequence += 1
            let request = CapturedAPIRequest(id: UUID(), provider: provider, timestamp: now(),
                                             requestBody: Self.capRequestBody(body), tag: tag)
            let slot = Slot(sequence: sequence, request: request)
            ring.append(slot)
            if ring.count > Self.ringCapacity { ring.removeFirst(ring.count - Self.ringCapacity) }
            if let tag { sticky[tag] = slot }
            return request
        }
    }

    @discardableResult
    func set(_ body: Data, provider: String = "Anthropic", tag: String? = nil) -> CapturedAPIRequest? {
        set(String(decoding: body, as: UTF8.self), provider: provider, tag: tag)
    }

    func updateLatest(usage: CapturedUsage?, durationMs: Int?) {
        mutate(nil) {
            if let usage { $0.usage = usage }
            if let durationMs { $0.durationMs = durationMs }
        }
    }

    /// A transport finishing after another request began must update its own
    /// receipt, rather than assigning its usage and duration to the newer one.
    func update(usage: CapturedUsage?, durationMs: Int?, on entry: CapturedAPIRequest) {
        mutate(entry) {
            if let usage { $0.usage = usage }
            if let durationMs { $0.durationMs = durationMs }
        }
    }

    func setRequestMeta(url: String?, method: String?, headers: [String: String]?, on entry: CapturedAPIRequest? = nil) {
        mutate(entry) {
            $0.requestURL = url
            $0.requestMethod = method
            $0.requestHeaders = headers
        }
    }

    func setRequestMeta(url: URL?, method: String?, headers: [String: String]?, on entry: CapturedAPIRequest? = nil) {
        setRequestMeta(url: url?.absoluteString, method: method, headers: headers, on: entry)
    }

    func setHTTPResponse(statusCode: Int, headers: [String: String]?, on entry: CapturedAPIRequest? = nil) {
        mutate(entry) {
            $0.responseStatusCode = statusCode
            $0.responseHeaders = headers
        }
    }

    func setHTTPResponse(statusCode: Int, headers: [AnyHashable: Any], on entry: CapturedAPIRequest? = nil) {
        let flat = headers.reduce(into: [String: String]()) { $0["\($1.key)"] = "\($1.value)" }
        setHTTPResponse(statusCode: statusCode, headers: flat, on: entry)
    }

    /// Accumulates streamed response text up to `responseBodyLimit`.
    func appendResponseBody(_ chunk: String, on entry: CapturedAPIRequest? = nil) {
        mutate(entry) { request in
            var body = request.responseBody ?? ""
            let room = Self.responseBodyLimit - body.utf8.count
            guard room > 0 else { return }
            body += chunk.utf8.count <= room ? chunk : Self.prefix(chunk, maxBytes: room)
            request.responseBody = body
        }
    }

    func appendResponseBody(_ chunk: Data, on entry: CapturedAPIRequest? = nil) {
        appendResponseBody(String(decoding: chunk, as: UTF8.self), on: entry)
    }

    /// Tags the newest request and keeps it past the ring under that tag.
    func tagLatest(_ tag: String) {
        lock.withLock {
            guard !paused, var last = ring.last else { return }
            last.request.tag = tag
            ring[ring.count - 1] = last
            sticky[tag] = last
        }
    }

    /// Ring entries plus sticky entries that have left it, oldest first.
    func getAll() -> [CapturedAPIRequest] {
        lock.withLock {
            var slots = ring
            let inRing = Set(ring.map(\.request.id))
            var added = Set<UUID>()
            for slot in sticky.values where !inRing.contains(slot.request.id) && added.insert(slot.request.id).inserted {
                slots.append(slot)
            }
            return slots.sorted { $0.sequence < $1.sequence }.map(\.request)
        }
    }

    func clear() {
        lock.withLock {
            ring.removeAll()
            sticky.removeAll()
        }
    }

    // MARK: Internals

    /// Applies a change to the entry `entry` names (or the newest one) in the
    /// ring and in any sticky slot that holds the same request.
    private func mutate(_ entry: CapturedAPIRequest?, _ change: (inout CapturedAPIRequest) -> Void) {
        lock.withLock {
            guard !paused else { return }
            let target: UUID
            if let entry { target = entry.id } else if let last = ring.last { target = last.request.id } else { return }
            for index in ring.indices where ring[index].request.id == target {
                change(&ring[index].request)
            }
            for (tag, slot) in sticky where slot.request.id == target {
                var updated = slot
                change(&updated.request)
                sticky[tag] = updated
            }
        }
    }

    static func capRequestBody(_ body: String) -> String {
        let size = body.utf8.count
        guard size > requestBodyLimit else { return body }
        return prefix(body, maxBytes: requestBodyLimit) + "\n… [truncated: \(size) bytes in total]"
    }

    /// The longest prefix of `text` that fits in `maxBytes` UTF-8 bytes
    /// without splitting a character.
    static func prefix(_ text: String, maxBytes: Int) -> String {
        var used = 0
        var end = text.startIndex
        for character in text {
            let width = character.utf8.count
            guard used + width <= maxBytes else { break }
            used += width
            end = text.index(after: end)
        }
        return String(text[..<end])
    }
}
#endif
