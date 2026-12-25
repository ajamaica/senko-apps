import Foundation

/// A refusal from the server, or no answer at all.
struct PeopleChatError: Error, Equatable, Sendable {
    /// The server's code (`chat_full`, `name_taken`, …); `unavailable` when nothing answered; `not_found` while the
    /// feature is switched off.
    var code: String
    var status: Int

    static let unavailable = PeopleChatError(code: "unavailable", status: 0)
    /// Every route answers 404 `not_found` while group chat is switched off on the server.
    var isSwitchedOff: Bool { status == 404 && code == "not_found" }
}

/// What the app needs from the group chat server. The store talks to this, so tests and the screenshot fixture can
/// stand in for the network.
protocol PeopleChatService: Sendable {
    func chats() async throws -> [PeopleChat]
    func create(title: String?) async throws -> PeopleChat
    func rename(chat: String, title: String) async throws -> PeopleChat
    func setProfile(chat: String, name: String?, cat: String?) async throws -> PeopleChat
    func suggestion(chat: String) async throws -> PeopleChatSuggestion
    func remove(chat: String, member: String) async throws
    func newInvite(chat: String) async throws -> PeopleChatInvite
    func inviteLife(chat: String) async throws -> Int
    func preview(code: String) async throws -> PeopleChatInvitePreview
    func join(code: String, name: String?, cat: String?) async throws -> PeopleChat
    /// `files`: ids of this person's uploads the message carries (a Senko answer only).
    func send(chat: String, clientID: UUID, kind: PeopleChatMessage.Kind, text: String, files: [String]) async throws -> PeopleChatMessage
    /// Keeps a file on the server for a message of the chat to carry.
    func upload(chat: String, name: String, mime: String, file: URL) async throws -> PeopleChatFile
    /// A file of the chat. Only people in the chat can read it.
    func download(chat: String, file: String) async throws -> Data
    func messages(chat: String, after: Int?, before: Int?, limit: Int) async throws -> PeopleChatPage
    func read(chat: String, seq: Int) async throws
    func activity(chat: String, state: PeopleChatActivity) async throws
    /// The live stream from the given positions (chat id → last seq held). It ends when the server closes it.
    func stream(since: [String: Int]) -> AsyncThrowingStream<PeopleChatStreamEvent, Error>
}

/// The real server, reached with the installation's own Senko session (there is no sign-in).
struct PeopleChatBackend: PeopleChatService {
    static let timeout: TimeInterval = 20
    /// A file can be 10 MB on a slow link.
    static let fileTimeout: TimeInterval = 120

    struct Dependencies: Sendable {
        var prepareBackend: @MainActor @Sendable () async throws -> Void
        var baseURL: @MainActor @Sendable () -> URL?
        var accessToken: @MainActor @Sendable (_ refresh: Bool) async throws -> String
        var send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
        var lines: @Sendable (URLRequest) async throws -> (AsyncThrowingStream<String, Error>, URLResponse)

        static var live: Dependencies {
            Dependencies(
                prepareBackend: { try await SenkoManaged.prepareBackend() },
                baseURL: { SenkoManaged.baseURL },
                accessToken: { try await SenkoSessionStore.shared.accessToken(forceRefresh: $0) },
                send: { request in
                    let session = SenkoManagedStreams.shared.makeSession()
                    defer { session.finishTasksAndInvalidate() }
                    return try await session.data(for: request)
                },
                lines: { request in
                    let session = SenkoManagedStreams.shared.makeSession()
                    let bytes: URLSession.AsyncBytes
                    let response: URLResponse
                    do { (bytes, response) = try await session.bytes(for: request) } catch {
                        session.invalidateAndCancel()
                        throw error
                    }
                    let stream = AsyncThrowingStream<String, Error> { continuation in
                        let task = Task {
                            do {
                                for try await line in bytes.lines { continuation.yield(line) }
                                continuation.finish()
                            } catch { continuation.finish(throwing: error) }
                            session.finishTasksAndInvalidate()
                        }
                        continuation.onTermination = { _ in task.cancel() }
                    }
                    return (stream, response)
                })
        }
    }

    var dependencies: Dependencies = .live

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    func chats() async throws -> [PeopleChat] {
        try Self.decode(PeopleChatList.self, await call("GET", "v1/chats")).chats
    }

    func create(title: String?) async throws -> PeopleChat {
        try Self.decode(PeopleChat.self, await call("POST", "v1/chats", body: Self.body(["title": title])))
    }

    func rename(chat: String, title: String) async throws -> PeopleChat {
        try Self.decode(PeopleChat.self, await call("PATCH", "v1/chats/\(chat)", body: Self.body(["title": title])))
    }

    func setProfile(chat: String, name: String?, cat: String?) async throws -> PeopleChat {
        try Self.decode(PeopleChat.self,
                        await call("PUT", "v1/chats/\(chat)/me", body: Self.body(["name": name, "cat": cat])))
    }

    func suggestion(chat: String) async throws -> PeopleChatSuggestion {
        try Self.decode(PeopleChatSuggestion.self, await call("POST", "v1/chats/\(chat)/me/suggestion"))
    }

    func remove(chat: String, member: String) async throws {
        _ = try await call("DELETE", "v1/chats/\(chat)/members/\(member)")
    }

    func newInvite(chat: String) async throws -> PeopleChatInvite {
        try Self.decode(PeopleChatInvite.self, await call("POST", "v1/chats/\(chat)/invites"))
    }

    func inviteLife(chat: String) async throws -> Int {
        try Self.decode(PeopleChatInviteLife.self, await call("GET", "v1/chats/\(chat)/invites")).expiresIn
    }

    func preview(code: String) async throws -> PeopleChatInvitePreview {
        try Self.decode(PeopleChatInvitePreview.self,
                        await call("POST", "v1/chats/invites/preview", body: Self.body(["code": code])))
    }

    func join(code: String, name: String?, cat: String?) async throws -> PeopleChat {
        try Self.decode(PeopleChat.self,
                        await call("POST", "v1/chats/join", body: Self.body(["code": code, "name": name, "cat": cat])))
    }

    func send(chat: String, clientID: UUID, kind: PeopleChatMessage.Kind, text: String, files: [String]) async throws -> PeopleChatMessage {
        let body = Self.body(["client_id": clientID.uuidString.lowercased(), "kind": kind.rawValue, "text": text,
                              "files": files.isEmpty ? nil : files])
        return try Self.decode(PeopleChatMessage.self, await call("POST", "v1/chats/\(chat)/messages", body: body))
    }

    func upload(chat: String, name: String, mime: String, file: URL) async throws -> PeopleChatFile {
        guard let bytes = try? Data(contentsOf: file) else { throw PeopleChatError(code: "invalid_file", status: 0) }
        return try Self.decode(PeopleChatFile.self, await call(
            "POST", "v1/chats/\(chat)/files", query: [URLQueryItem(name: "name", value: name)], body: bytes,
            contentType: mime, timeout: Self.fileTimeout))
    }

    func download(chat: String, file: String) async throws -> Data {
        try await call("GET", "v1/chats/\(chat)/files/\(file)", timeout: Self.fileTimeout)
    }

    func messages(chat: String, after: Int?, before: Int?, limit: Int) async throws -> PeopleChatPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let after { query.append(URLQueryItem(name: "after", value: String(after))) }
        if let before { query.append(URLQueryItem(name: "before", value: String(before))) }
        return try Self.decode(PeopleChatPage.self, await call("GET", "v1/chats/\(chat)/messages", query: query))
    }

    func read(chat: String, seq: Int) async throws {
        _ = try await call("POST", "v1/chats/\(chat)/read", body: Self.body(["seq": seq]))
    }

    func activity(chat: String, state: PeopleChatActivity) async throws {
        _ = try await call("POST", "v1/chats/\(chat)/activity", body: Self.body(["state": state.rawValue]))
    }

    func stream(since: [String: Int]) -> AsyncThrowingStream<PeopleChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let positions = since.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
                    let query = positions.isEmpty ? [] : [URLQueryItem(name: "since", value: positions)]
                    var request = try await request("GET", "v1/chats/stream", query: query, refresh: false)
                    request.timeoutInterval = 60
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    var (lines, response) = try await dependencies.lines(request)
                    if (response as? HTTPURLResponse)?.statusCode == 401 {
                        request = try await self.request("GET", "v1/chats/stream", query: query, refresh: true)
                        request.timeoutInterval = 60
                        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        (lines, response) = try await dependencies.lines(request)
                    }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(status) else {
                        throw PeopleChatError(code: status == 404 ? "not_found" : "unavailable", status: status)
                    }
                    for try await line in lines {
                        guard let event = Self.streamEvent(line) else { continue }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One stream line: `data: {json}`. Comments (`: keep-alive`) and anything unreadable are nil.
    static func streamEvent(_ line: String) -> PeopleChatStreamEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        return try? decoder.decode(PeopleChatStreamEvent.self, from: Data(json.utf8))
    }

    // MARK: Requests

    /// A JSON body from the values that are set.
    static func body(_ fields: [String: Any?]) -> Data {
        let set = fields.compactMapValues { $0 }
        return (try? JSONSerialization.data(withJSONObject: set)) ?? Data("{}".utf8)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, _ data: Data) throws -> Value {
        do { return try decoder.decode(type, from: data) }
        catch { throw PeopleChatError(code: "unreadable", status: 200) }
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                         contentType: String = "application/json", timeout: TimeInterval = PeopleChatBackend.timeout,
                         refresh: Bool) async throws -> URLRequest {
        do {
            try await dependencies.prepareBackend()
            guard let base = await dependencies.baseURL(),
                  var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
            else { throw PeopleChatError.unavailable }
            if !query.isEmpty { parts.queryItems = query }
            guard let url = parts.url else { throw PeopleChatError.unavailable }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.timeoutInterval = timeout
            if let body {
                request.httpBody = body
                request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
            request.setValue("Bearer " + (try await dependencies.accessToken(refresh)), forHTTPHeaderField: "Authorization")
            return request
        } catch {
            // No server address or no Senko session: nothing was sent.
            throw PeopleChatError.unavailable
        }
    }

    private func call(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                      contentType: String = "application/json", timeout: TimeInterval = PeopleChatBackend.timeout) async throws -> Data {
        func once(refresh: Bool) async throws -> (Data, Int) {
            let request = try await request(method, path, query: query, body: body, contentType: contentType,
                                            timeout: timeout, refresh: refresh)
            do {
                let (data, response) = try await dependencies.send(request)
                return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            } catch { throw PeopleChatError.unavailable }
        }
        var (data, status) = try await once(refresh: false)
        // A stale session is renewed once.
        if status == 401 { (data, status) = try await once(refresh: true) }
        guard (200..<300).contains(status) else { throw Self.refusal(data, status: status) }
        return data
    }

    static func refusal(_ data: Data, status: Int) -> PeopleChatError {
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = (reply?["error"] as? [String: Any])?["code"] as? String
        return PeopleChatError(code: code.flatMap { $0.isEmpty ? nil : $0 } ?? "unavailable", status: status)
    }
}
