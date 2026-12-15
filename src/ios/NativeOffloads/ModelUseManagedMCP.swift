import Foundation

/// A JSON-RPC reply for the guest's managed MCP shim.
struct ModelUseManagedMCPReply: @unchecked Sendable {
    let object: [String: Any]
}

/// `senko-model-use managed-mcp`: forwards one MCP message to Senko's managed
/// backend for a chat that uses Senko. The access token stays on the host.
enum ModelUseManagedMCP {
    static let fallbackMessage = "Senko web tools require an active Senko plan and a chat using Senko. "
        + "Check your connection or try again later."
    static let maxBytes = 16_000
    /// The tools that can start a paid run; lookups such as `run_status` cannot.
    static let paidTools: Set<String> = ["run", "web_search", "web_read"]
    /// Told to the agent when a paid tool call was sent and its reply never arrived.
    static let replyLostMessage = "The reply from Senko tools was lost, so the outcome of this call is unknown. It may have run and been charged: do not repeat it or use another offering for the same work unless the user agrees. list_runs shows it only if Senko saved it, so an empty list does not rule out a charge."

    /// The warning for `json` when it is a paid tool call, else nil.
    static func lostReply(to json: String) -> [String: Any]? {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              message["method"] as? String == "tools/call",
              let tool = (message["params"] as? [String: Any])?["name"] as? String,
              paidTools.contains(tool) else { return nil }
        let result: [String: Any] = ["content": [["type": "text", "text": replyLostMessage]], "isError": true]
        return ["jsonrpc": "2.0", "id": message["id"] ?? NSNull(), "result": result]
    }

    /// Records whether any of a request's body left the device.
    final class SendProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var sent = false
        var started: Bool {
            lock.lock()
            defer { lock.unlock() }
            return sent
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            lock.lock()
            sent = true
            lock.unlock()
        }
    }

    /// Whether a failed send may still have reached Senko.
    static func replyMayBeLost(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        // These fail while the connection is set up, before anything is sent.
        let unsent: [URLError.Code] = [
            .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet,
            .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
            .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection,
            .internationalRoamingOff, .dataNotAllowed,
        ]
        return !unsent.contains(code)
    }

    /// What the relay talks to; tests replace these.
    struct Dependencies {
        var prepareBackend: @MainActor () async throws -> Void
        var baseURL: @MainActor () -> URL?
        var usesSenko: @MainActor (String) -> Bool
        var accessToken: @MainActor () async throws -> String
        var send: @MainActor (URLRequest) async throws -> (Data, URLResponse)
        var report: @MainActor (Int, Data) -> Void

        static var live: Dependencies {
            Dependencies(
                prepareBackend: { try await SenkoManaged.prepareBackend() },
                baseURL: { SenkoManaged.baseURL },
                usesSenko: { ProviderConfigStore.shared.usesSenko(sessionId: $0) },
                accessToken: { try await SenkoSessionStore.shared.accessToken() },
                send: { request in
                    let session = SenkoManagedStreams.shared.makeSession()
                    defer { session.finishTasksAndInvalidate() }
                    let progress = SendProgress()
                    do {
                        return try await session.data(for: request, delegate: progress)
                    } catch {
                        // Nothing left the device, so no run can have started.
                        throw progress.started ? error : URLError(.cannotConnectToHost)
                    }
                },
                report: { SenkoAllowanceNotice.report(status: $0, body: $1) })
        }
    }

    @MainActor
    static func relay(_ json: String, sessionID: String?, isCancelled: () -> Bool,
                      dependencies: Dependencies) async -> ModelUseManagedMCPReply {
        var requestID: Any = NSNull()
        var sentCall = false
        let started = Date()
        do {
            if isCancelled() { throw CancellationError() }
            try await dependencies.prepareBackend()
            let bytes = Data(json.utf8)
            guard bytes.count <= maxBytes else { throw SenkoAccountError.invalidResponse }
            let parsed = try JSONSerialization.jsonObject(with: bytes)
            guard let message = parsed as? [String: Any], let base = dependencies.baseURL() else {
                throw SenkoAccountError.invalidResponse
            }
            requestID = message["id"] ?? NSNull()
            guard let sessionID, dependencies.usesSenko(sessionID) else { throw SenkoAccountError.unavailable }

            var request = URLRequest(url: base.appendingPathComponent("v1/mcp"))
            request.httpMethod = "POST"
            request.timeoutInterval = 130
            request.httpBody = bytes
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
            request.setValue("Bearer " + (try await dependencies.accessToken()), forHTTPHeaderField: "Authorization")
            // The native command waits 230 s and the request up to 130 s. If getting
            // ready took too long to leave room for it, stop before anything is sent,
            // so that a wait that runs out always means the call did go out.
            guard Date().timeIntervalSince(started) <= 90 else { throw SenkoAccountError.unavailable }
            sentCall = true
            let (data, response) = try await dependencies.send(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            dependencies.report(status, data)
            guard status == 200, let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw SenkoAccountError.http(status)
            }
            return ModelUseManagedMCPReply(object: reply)
        } catch {
            if sentCall, replyMayBeLost(error), let warning = lostReply(to: json) {
                // Senko may have received the call: a paid run could have started.
                ModelUseOffloadBridge.logger.warning("managed MCP reply was lost")
                return ModelUseManagedMCPReply(object: warning)
            }
            let message = (error as? SenkoAccountError)?.localizedDescription ?? fallbackMessage
            ModelUseOffloadBridge.logger.warning("managed MCP relay failed: \(message)")
            return ModelUseManagedMCPReply(object: [
                "jsonrpc": "2.0", "id": requestID, "error": ["code": -32000, "message": message],
            ])
        }
    }
}
