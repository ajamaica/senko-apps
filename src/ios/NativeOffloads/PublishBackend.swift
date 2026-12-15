import Foundation

/// One published app as the backend describes it.
struct PublishedApp: Sendable, Equatable {
    let id: String
    var name: String?
    /// Missing for an app whose first publish never finished.
    var url: String?
    var status: String
    var pausedReason: String?
    var updatedAt: String?

    init(id: String, name: String? = nil, url: String? = nil, status: String = "active",
         pausedReason: String? = nil, updatedAt: String? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.status = status
        self.pausedReason = pausedReason
        self.updatedAt = updatedAt
    }

    init?(json: Any?) {
        guard let object = json as? [String: Any], let id = object["id"] as? String else { return nil }
        self.init(id: id, name: object["name"] as? String, url: object["url"] as? String,
                  status: object["status"] as? String ?? "", pausedReason: object["paused_reason"] as? String,
                  updatedAt: object["updated_at"] as? String)
    }
}

/// `GET /v1/apps`: the owner's apps and what this account may do.
struct PublishList: Sendable, Equatable {
    var apps: [PublishedApp]
    var limit: Int
    var termsAccepted: Bool
    var canPublish: Bool
}

/// An app's recent server errors, kept as the backend sent them so the agent reads them unchanged.
struct PublishAppErrors: @unchecked Sendable {
    let entries: [[String: Any]]
}

/// The `/v1/apps` endpoints, called by the host with the install's own token. The token never
/// reaches the sandbox: the guest only sees what `senko-publish` prints.
struct PublishBackend: Sendable {
    /// The terms the consent sheet shows. Accepting sends this version, so a backend with newer
    /// terms refuses until the app ships their text.
    static let termsVersion = "2026-11"
    static let deployTimeout: TimeInterval = 130
    static let timeout: TimeInterval = 30

    static let unavailable = PublishError(
        code: "unavailable",
        message: "Publishing is not available right now. Check the connection and that this phone has a Senko account, then try again.")

    /// What the client talks to; tests replace these.
    struct Dependencies: Sendable {
        var prepareBackend: @MainActor @Sendable () async throws -> Void
        var baseURL: @MainActor @Sendable () -> URL?
        var accessToken: @MainActor @Sendable () async throws -> String
        var send: @MainActor @Sendable (URLRequest) async throws -> (Data, URLResponse)

        static var live: Dependencies {
            Dependencies(
                prepareBackend: { try await SenkoManaged.prepareBackend() },
                baseURL: { SenkoManaged.baseURL },
                accessToken: { try await SenkoSessionStore.shared.accessToken() },
                send: { request in
                    let session = SenkoManagedStreams.shared.makeSession()
                    defer { session.finishTasksAndInvalidate() }
                    return try await session.data(for: request)
                })
        }
    }

    var dependencies: Dependencies

    func list() async throws -> PublishList {
        let reply: [String: Any]
        do { reply = try await call("GET", "v1/apps") }
        catch let error as PublishError where error.status == 404 {
            // The backend answers 404 for every publish route while publishing is switched off.
            throw PublishError(code: "unavailable", message: error.message, status: 404)
        }
        return PublishList(apps: (reply["apps"] as? [Any] ?? []).compactMap { PublishedApp(json: $0) },
                           limit: reply["limit"] as? Int ?? 0,
                           termsAccepted: reply["terms_accepted"] as? Bool ?? false,
                           canPublish: reply["can_publish"] as? Bool ?? false)
    }

    func acceptTerms() async throws {
        _ = try await call("POST", "v1/apps/terms", body: Self.json(["version": Self.termsVersion]))
    }

    func deploy(appID: String?, name: String, deleteClasses: [String],
                files: [(path: String, data: Data)]) async throws -> PublishedApp {
        let body = Self.deployBody(appID: appID, name: name, deleteClasses: deleteClasses, files: files)
        let reply = try await call("POST", "v1/apps/deploy", body: body, timeout: Self.deployTimeout)
        guard let app = PublishedApp(json: reply) else { throw Self.badReply }
        return app
    }

    func pause(_ id: String) async throws -> PublishedApp { try await change(id, "pause") }
    func resume(_ id: String) async throws -> PublishedApp { try await change(id, "resume") }

    func delete(_ id: String) async throws {
        _ = try await call("DELETE", "v1/apps/" + (try Self.segment(id)))
    }

    func errors(_ id: String) async throws -> PublishAppErrors {
        let reply = try await call("GET", "v1/apps/" + (try Self.segment(id)) + "/errors")
        return PublishAppErrors(entries: reply["errors"] as? [[String: Any]] ?? [])
    }

    private func change(_ id: String, _ action: String) async throws -> PublishedApp {
        let reply = try await call("POST", "v1/apps/" + (try Self.segment(id)) + "/" + action)
        guard let app = PublishedApp(json: reply) else { throw Self.badReply }
        return app
    }

    private static let badReply = PublishError(code: "publish_failed", message: "The server's answer could not be read.")

    static let notFound = PublishError(code: "not_found", message: "No such app.", status: 404)

    /// An id typed by the agent becomes part of the path, so anything that is not a plain id is
    /// answered here, as the app it cannot be, and never sent.
    private static func segment(_ id: String) throws -> String {
        let plain = id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
        guard !id.isEmpty, plain else { throw notFound }
        return id
    }

    private static func json(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed])) ?? Data("null".utf8)
    }

    /// Written piece by piece so a 20 MB app is not also held as one large dictionary of strings.
    static func deployBody(appID: String?, name: String, deleteClasses: [String],
                           files: [(path: String, data: Data)]) -> Data {
        var body = Data()
        body.append(Data("{\"app_id\":".utf8))
        body.append(appID.map { json($0) } ?? Data("null".utf8))
        body.append(Data(",\"name\":".utf8))
        body.append(json(name))
        body.append(Data(",\"delete_classes\":".utf8))
        body.append(json(deleteClasses))
        body.append(Data(",\"files\":[".utf8))
        for (index, file) in files.enumerated() {
            if index > 0 { body.append(Data(",".utf8)) }
            body.append(Data("{\"path\":".utf8))
            body.append(json(file.path))
            body.append(Data(",\"base64\":\"".utf8))
            body.append(file.data.base64EncodedData())
            body.append(Data("\"}".utf8))
        }
        body.append(Data("]}".utf8))
        return body
    }

    private func call(_ method: String, _ path: String, body: Data? = nil,
                      timeout: TimeInterval = PublishBackend.timeout) async throws -> [String: Any] {
        var request: URLRequest
        do {
            try await dependencies.prepareBackend()
            guard let base = await dependencies.baseURL() else { throw Self.unavailable }
            request = URLRequest(url: base.appendingPathComponent(path))
            request.httpMethod = method
            request.timeoutInterval = timeout
            if let body {
                request.httpBody = body
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            request.setValue("Bearer " + (try await dependencies.accessToken()), forHTTPHeaderField: "Authorization")
        } catch {
            // No backend address or no account: nothing was sent.
            throw Self.unavailable
        }
        let data: Data
        let status: Int
        do {
            let (received, response) = try await dependencies.send(request)
            data = received
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            // No network or a timeout. The request may still have arrived, so this is told apart
            // from "nothing was sent": a first deploy may have made an app nobody heard about.
            throw PublishError(code: Self.unavailable.code, message: Self.unavailable.message, status: PublishError.noReply)
        }
        guard status != 0 else {
            throw PublishError(code: Self.unavailable.code, message: Self.unavailable.message, status: PublishError.noReply)
        }
        // 401: this install has no working Senko session. Nothing about the app was refused.
        guard status != 401 else {
            throw PublishError(code: Self.unavailable.code, message: Self.unavailable.message, status: 401)
        }
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            let error = reply?["error"] as? [String: Any]
            throw PublishError(code: (error?["code"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "publish_failed",
                               message: error?["message"] as? String ?? "The server answered with status \(status).",
                               status: status)
        }
        return reply ?? [:]
    }
}
