import Foundation

/// The HTTP layer owns the handle. A warmup finishing after a real turn cannot
/// write its duration onto the real turn's debug receipt.
final class AnthropicHTTPCapture: @unchecked Sendable {
    private let start = Date()
    private let lock = NSLock()
    private var ended = false
    private let logger = AppLogger(category: "AnthropicHTTP")
    #if DEBUG
    private let entry: CapturedAPIRequest?
    private var responseBytes = 0
    #endif
    init(_ request: URLRequest) {
        logger.info("Request \(request.httpMethod ?? "POST") \(request.url?.host ?? "")\(request.url?.path ?? "")")
        #if DEBUG
        let store = LastAPIRequestBody.shared
        if store.isPaused { entry = nil } else {
            let data = request.httpBody ?? Data()
            let cap = LastAPIRequestBody.requestBodyLimit - 64
            var preview = String(decoding: data.prefix(cap), as: UTF8.self)
            if data.count > cap { preview += "\n… [truncated: \(data.count) bytes in total]" }
            entry = store.set(preview, provider: "Anthropic")
            if let entry { store.setRequestMeta(url: request.url, method: request.httpMethod, headers: request.allHTTPHeaderFields, on: entry) }
        }
        #endif
    }
    func response(_ response: HTTPURLResponse) {
        logger.info("HTTP status=\(response.statusCode)")
        #if DEBUG
        if let entry { LastAPIRequestBody.shared.setHTTPResponse(statusCode: response.statusCode, headers: response.allHeaderFields, on: entry) }
        #endif
    }
    func append(_ data: Data) {
        #if DEBUG
        lock.withLock {
            guard let entry, !ended, !LastAPIRequestBody.shared.isPaused else { return }
            let room = LastAPIRequestBody.responseBodyLimit - responseBytes
            guard room > 0 else { return }
            let text = LastAPIRequestBody.prefix(String(decoding: data.prefix(room), as: UTF8.self), maxBytes: room)
            responseBytes += text.utf8.count
            LastAPIRequestBody.shared.appendResponseBody(text, on: entry)
        }
        #endif
    }
    func finish() {
        lock.withLock {
            guard !ended else { return }
            ended = true
            let duration = Int(Date().timeIntervalSince(start) * 1000)
            logger.info("Request finished durationMs=\(duration)")
            #if DEBUG
            if let entry { LastAPIRequestBody.shared.update(usage: nil, durationMs: duration, on: entry) }
            #endif
        }
    }
}
