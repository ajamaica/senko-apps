import Foundation

/// One webhook as the backend describes it.
struct RemoteWebhook: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let enabled: Bool
    let createdAt: Date
    let lastEventAt: Date?
    let eventCount: Int
    /// Only in the answer to create and regenerate: the server keeps no copy it could repeat.
    let url: String?
}

/// One request a webhook received.
struct WebhookEvent: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let receivedAt: Date
    let contentType: String
    let size: Int
    let truncated: Bool
    /// Only when the event is fetched on its own.
    let body: String?
}

enum WebhookError: Error, Equatable {
    case subscriptionRequired, limitReached, notFound, eventGone, signedOut, offline
    /// Offline, and the request never left the phone, so the server cannot have acted on it.
    case notSent
    case server(Int)
}

/// The `/v1/webhooks` and `/v1/push/devices` endpoints, called with the account's own token.
struct WebhookBackend: Sendable {
    static let timeout: TimeInterval = 30
    /// Failures to reach the server at all.
    private static let unreachable: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
    ]
    static let live = WebhookBackend(dependencies: .live)

    /// What the client talks to; tests replace these.
    struct Dependencies: Sendable {
        var prepareBackend: @MainActor @Sendable () async throws -> Void
        var baseURL: @MainActor @Sendable () -> URL?
        var accessToken: @MainActor @Sendable (_ forceRefresh: Bool) async throws -> String
        var send: @MainActor @Sendable (URLRequest) async throws -> (Data, URLResponse)

        static var live: Dependencies {
            Dependencies(
                prepareBackend: { try await SenkoManaged.prepareBackend() },
                baseURL: { SenkoManaged.baseURL },
                accessToken: { try await SenkoSessionStore.shared.accessToken(forceRefresh: $0) },
                send: { request in
                    let session = SenkoManagedStreams.shared.makeSession()
                    defer { session.finishTasksAndInvalidate() }
                    return try await session.data(for: request)
                })
        }
    }

    var dependencies: Dependencies

    func list() async throws -> (subscriber: Bool, webhooks: [RemoteWebhook]) {
        struct Reply: Decodable {
            let subscriber: Bool
            let webhooks: [RemoteWebhook]
        }
        let reply: Reply = try await read("GET", "v1/webhooks")
        return (reply.subscriber, reply.webhooks)
    }

    func create(name: String) async throws -> RemoteWebhook {
        try await read("POST", "v1/webhooks", body: ["name": name])
    }

    func update(_ id: String, name: String?, enabled: Bool?) async throws -> RemoteWebhook {
        var changes: [String: Any] = [:]
        if let name { changes["name"] = name }
        if let enabled { changes["enabled"] = enabled }
        return try await read("PATCH", try Self.path(id), body: changes)
    }

    func regenerate(_ id: String) async throws -> RemoteWebhook {
        try await read("POST", try Self.path(id) + "/regenerate")
    }

    func delete(_ id: String) async throws {
        _ = try await call("DELETE", try Self.path(id))
    }

    func events(of id: String) async throws -> [WebhookEvent] {
        struct Reply: Decodable { let events: [WebhookEvent] }
        let reply: Reply = try await read("GET", try Self.path(id) + "/events")
        return reply.events
    }

    func event(_ eventId: String, of id: String) async throws -> WebhookEvent {
        try await read("GET", try Self.path(id) + "/events/" + (try Self.segment(eventId)))
    }

    func registerDevice(token: String, environment: String) async throws {
        _ = try await call("PUT", "v1/push/devices",
                           body: ["platform": "ios", "token": token, "environment": environment])
    }

    func removeDevice(token: String) async throws {
        _ = try await call("DELETE", "v1/push/devices", body: ["platform": "ios", "token": token])
    }

    private static func path(_ id: String) throws -> String { "v1/webhooks/" + (try segment(id)) }

    /// An id can arrive in a push payload and becomes part of the path, so anything that is not a
    /// plain id is answered here, as the thing it cannot be, and never sent.
    private static func segment(_ id: String) throws -> String {
        let plain = id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
        guard !id.isEmpty, plain else { throw WebhookError.notFound }
        return id
    }

    private func read<Reply: Decodable>(_ method: String, _ path: String,
                                        body: [String: Any]? = nil) async throws -> Reply {
        let (data, status) = try await call(method, path, body: body)
        do { return try Self.decoder.decode(Reply.self, from: data) }
        catch { throw WebhookError.server(status) }
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? (try? Date(text, strategy: Date.ISO8601FormatStyle())) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Not an ISO 8601 date: \(text)"))
        }
        return decoder
    }

    /// Sends one request, with a second try on a fresh token when the first is refused.
    /// Every failure leaves as a `WebhookError` or a `CancellationError`.
    private func call(_ method: String, _ path: String,
                      body: [String: Any]? = nil) async throws -> (data: Data, status: Int) {
        let data: Data
        var status = 0
        var sending = false
        do {
            try await dependencies.prepareBackend()
            guard let base = await dependencies.baseURL() else { throw WebhookError.notSent }
            var request = URLRequest(url: base.appendingPathComponent(path))
            request.httpMethod = method
            request.timeoutInterval = Self.timeout
            if let body {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            var received = Data()
            for forceRefresh in [false, true] {
                let token = try await dependencies.accessToken(forceRefresh)
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                sending = true
                let (answer, response) = try await dependencies.send(request)
                sending = false
                received = answer
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status != 401 { break }
            }
            data = received
        } catch let error as CancellationError {
            throw error
        } catch let error as WebhookError {
            throw error
        } catch SenkoAccountError.signInRequired {
            throw WebhookError.signedOut
        } catch SenkoAccountError.http(let code) {
            throw WebhookError.server(code)
        } catch {
            // `URLError`, or no backend to talk to: either way nobody answered.
            let neverConnected = (error as? URLError).map { Self.unreachable.contains($0.code) } ?? false
            throw sending && !neverConnected ? WebhookError.offline : .notSent
        }
        guard (200..<300).contains(status) else { throw Self.refusal(status, data) }
        return (data, status)
    }

    private static func refusal(_ status: Int, _ data: Data) -> WebhookError {
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = (reply?["error"] as? [String: Any])?["code"] as? String
        switch (status, code) {
        case (0, _): return .offline
        case (401, _): return .signedOut
        case (402, _): return .subscriptionRequired
        case (409, "webhook_limit"): return .limitReached
        case (404, "event_gone"): return .eventGone
        case (404, _): return .notFound
        default: return .server(status)
        }
    }
}
