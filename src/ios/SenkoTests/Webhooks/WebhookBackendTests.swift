import XCTest
@testable import Senko

@MainActor
final class WebhookBackendTests: XCTestCase {
    private let id = "11111111-1111-1111-1111-111111111111"
    private let eventID = "22222222-2222-2222-2222-222222222222"
    /// 2026-12-24T10:00:00Z
    private let created = Date(timeIntervalSince1970: 1_798_106_400)

    private var hook: [String: Any] {
        ["id": id, "name": "Deploys", "enabled": true, "created_at": "2026-12-24T10:00:00+00:00",
         "last_event_at": NSNull(), "event_count": 0]
    }
    private var event: [String: Any] {
        ["id": eventID, "received_at": "2026-12-24T11:00:00.500000+01:00", "content_type": "application/json",
         "size": 7, "truncated": false]
    }
    private var remote: RemoteWebhook {
        RemoteWebhook(id: id, name: "Deploys", enabled: true, createdAt: created, lastEventAt: nil,
                      eventCount: 0, url: nil)
    }

    func testListReadsTheSubscriptionAndWebhooks() async throws {
        var busy = hook
        busy["last_event_at"] = "2026-12-24T10:00:00.250000+00:00"
        busy["event_count"] = 3
        let server = ScriptedWebhookServer([.reply(200, ["subscriber": true, "webhooks": [hook, busy]])])
        let list = try await server.backend.list()
        XCTAssertTrue(list.subscriber)
        XCTAssertEqual(list.webhooks.first, remote)
        XCTAssertEqual(list.webhooks.last?.eventCount, 3)
        let last = try XCTUnwrap(list.webhooks.last?.lastEventAt)
        XCTAssertEqual(last.timeIntervalSince(created), 0.25, accuracy: 0.001)
        XCTAssertEqual(server.sent, ["GET /v1/webhooks"])
        XCTAssertNil(server.requests.first?.httpBody)
        XCTAssertEqual(server.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer token-1")
    }

    func testCreateDecodesTheURLOnce() async throws {
        var made = hook
        made["url"] = "https://api.example/hooks/secret"
        let server = ScriptedWebhookServer([.reply(201, made), .reply(200, ["subscriber": true, "webhooks": [hook]])])
        let backend = server.backend
        let webhook = try await backend.create(name: "Deploys")
        XCTAssertEqual(webhook.url, "https://api.example/hooks/secret")
        XCTAssertEqual(webhook.createdAt, created)
        let list = try await backend.list()
        XCTAssertNil(list.webhooks.first?.url)
        XCTAssertEqual(server.sent.first, "POST /v1/webhooks")
        XCTAssertEqual(server.body(0), ["name": "Deploys"])
        XCTAssertEqual(server.requests.first?.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testUpdateSendsOnlyWhatChanges() async throws {
        let server = ScriptedWebhookServer([.reply(200, hook), .reply(200, hook), .reply(200, hook)])
        let backend = server.backend
        _ = try await backend.update(id, name: "Builds", enabled: nil)
        _ = try await backend.update(id, name: nil, enabled: false)
        let webhook = try await backend.update(id, name: "Builds", enabled: true)
        XCTAssertEqual(webhook, remote)
        XCTAssertEqual(server.sent, Array(repeating: "PATCH /v1/webhooks/\(id)", count: 3))
        XCTAssertEqual(server.body(0), ["name": "Builds"])
        XCTAssertEqual(server.body(1), ["enabled": false])
        XCTAssertEqual(server.body(2), ["name": "Builds", "enabled": true])
    }

    func testRegenerateReturnsTheNewURL() async throws {
        var made = hook
        made["url"] = "https://api.example/hooks/next"
        let server = ScriptedWebhookServer([.reply(200, made)])
        let webhook = try await server.backend.regenerate(id)
        XCTAssertEqual(webhook.url, "https://api.example/hooks/next")
        XCTAssertEqual(server.sent, ["POST /v1/webhooks/\(id)/regenerate"])
        XCTAssertNil(server.requests.first?.httpBody)
    }

    func testDeleteAcceptsAnEmptyAnswer() async throws {
        let server = ScriptedWebhookServer([.reply(204, nil)])
        try await server.backend.delete(id)
        XCTAssertEqual(server.sent, ["DELETE /v1/webhooks/\(id)"])
        XCTAssertNil(server.requests.first?.httpBody)
    }

    func testEventsAreListedWithoutBodies() async throws {
        let server = ScriptedWebhookServer([.reply(200, ["events": [event]])])
        let events = try await server.backend.events(of: id)
        XCTAssertEqual(events, [WebhookEvent(id: eventID, receivedAt: created.addingTimeInterval(0.5),
                                             contentType: "application/json", size: 7, truncated: false, body: nil)])
        XCTAssertEqual(server.sent, ["GET /v1/webhooks/\(id)/events"])
    }

    func testOneEventComesWithItsBody() async throws {
        var full = event
        full["received_at"] = "2026-12-24T10:00:00Z"
        full["body"] = "{\"a\":1}"
        full["truncated"] = true
        let server = ScriptedWebhookServer([.reply(200, full)])
        let fetched = try await server.backend.event(eventID, of: id)
        XCTAssertEqual(fetched.body, "{\"a\":1}")
        XCTAssertEqual(fetched.receivedAt, created)
        XCTAssertTrue(fetched.truncated)
        XCTAssertEqual(server.sent, ["GET /v1/webhooks/\(id)/events/\(eventID)"])
    }

    func testRegisterDeviceNamesThePlatformTokenAndEnvironment() async throws {
        let server = ScriptedWebhookServer([.reply(204, nil)])
        try await server.backend.registerDevice(token: "abc123", environment: "development")
        XCTAssertEqual(server.sent, ["PUT /v1/push/devices"])
        XCTAssertEqual(server.body(0), ["platform": "ios", "token": "abc123", "environment": "development"])
    }

    func testRemoveDeviceNamesThePlatformAndToken() async throws {
        let server = ScriptedWebhookServer([.reply(204, nil)])
        try await server.backend.removeDevice(token: "abc123")
        XCTAssertEqual(server.sent, ["DELETE /v1/push/devices"])
        XCTAssertEqual(server.body(0), ["platform": "ios", "token": "abc123"])
    }

    func testErrorsMapToPlainCases() async {
        let cases: [(ScriptedWebhookServer.Step, WebhookError)] = [
            (.failure(402, "subscription_required"), .subscriptionRequired),
            (.failure(409, "webhook_limit"), .limitReached),
            (.failure(409, "conflict"), .server(409)),
            (.failure(404, "event_gone"), .eventGone),
            (.failure(404, "webhook_not_found"), .notFound),
            (.reply(404, nil), .notFound),
            (.reply(500, nil), .server(500)),
            (.reply(200, ["unexpected": true]), .server(200)),
            (.error(URLError(.notConnectedToInternet)), .offline),
            (.error(URLError(.timedOut)), .offline),
        ]
        for (step, expected) in cases {
            let server = ScriptedWebhookServer([step])
            let error = await thrown { _ = try await server.backend.list() }
            XCTAssertEqual(error, expected)
        }
    }

    func testARejectedTokenIsRefreshedOnce() async throws {
        let server = ScriptedWebhookServer([.failure(401, "unauthorized"), .reply(204, nil)])
        try await server.backend.delete(id)
        XCTAssertEqual(server.forced, [false, true])
        XCTAssertEqual(server.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer token-2")
    }

    func testASecondRejectionIsSignedOut() async {
        let server = ScriptedWebhookServer([.failure(401, "unauthorized"), .failure(401, "unauthorized")])
        let error = await thrown { try await server.backend.delete(self.id) }
        XCTAssertEqual(error, .signedOut)
        XCTAssertEqual(server.requests.count, 2)
    }

    func testNoSessionIsSignedOutAndNothingIsSent() async {
        let server = ScriptedWebhookServer([])
        server.tokenError = SenkoAccountError.signInRequired
        let error = await thrown { _ = try await server.backend.list() }
        XCTAssertEqual(error, .signedOut)
        XCTAssertEqual(server.requests.count, 0)
    }

    func testARefreshWithoutANetworkIsOffline() async {
        let server = ScriptedWebhookServer([])
        server.tokenError = URLError(.notConnectedToInternet)
        let error = await thrown { _ = try await server.backend.list() }
        XCTAssertEqual(error, .offline)
        XCTAssertEqual(server.requests.count, 0)
    }

    func testAnIdWithASlashIsRefusedBeforeAnyRequest() async {
        let server = ScriptedWebhookServer([])
        let backend = server.backend
        for bad in ["a/b", "../x", "", "a%2Fb", "a?b"] {
            let calls: [() async throws -> Void] = [
                { _ = try await backend.update(bad, name: "x", enabled: nil) },
                { _ = try await backend.regenerate(bad) },
                { try await backend.delete(bad) },
                { _ = try await backend.events(of: bad) },
                { _ = try await backend.event(self.eventID, of: bad) },
                { _ = try await backend.event(bad, of: self.id) },
            ]
            for call in calls {
                let error = await thrown(call)
                XCTAssertEqual(error, .notFound, bad)
            }
        }
        XCTAssertEqual(server.requests.count, 0)
    }

    private func thrown(_ body: () async throws -> Void) async -> WebhookError? {
        do {
            try await body()
            XCTFail("The call did not fail")
            return nil
        } catch { return error as? WebhookError }
    }
}

/// A backend that answers a fixed list of calls in order and records what was asked.
@MainActor
private final class ScriptedWebhookServer {
    enum Step {
        case reply(Int, Any?)
        case error(URLError)

        static func failure(_ status: Int, _ code: String) -> Step {
            .reply(status, ["error": ["code": code, "message": "No."]])
        }
    }

    private var steps: [Step]
    private(set) var requests: [URLRequest] = []
    /// The `forceRefresh` of every token asked for.
    private(set) var forced: [Bool] = []
    var tokenError: Error?

    init(_ steps: [Step]) { self.steps = steps }

    var sent: [String] { requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } }

    func body(_ index: Int) -> NSDictionary? {
        requests[index].httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? NSDictionary
    }

    var backend: WebhookBackend {
        WebhookBackend(dependencies: .init(
            prepareBackend: {},
            baseURL: { URL(string: "https://api.example") },
            accessToken: { forceRefresh in
                if let error = self.tokenError { throw error }
                self.forced.append(forceRefresh)
                return "token-\(self.forced.count)"
            },
            send: { try self.answer($0) }))
    }

    private func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard !steps.isEmpty else {
            XCTFail("Unexpected call \(sent.last ?? "")")
            throw URLError(.badServerResponse)
        }
        switch steps.removeFirst() {
        case .error(let error): throw error
        case .reply(let status, let json):
            let data = try json.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: nil)!
            return (data, response)
        }
    }
}
