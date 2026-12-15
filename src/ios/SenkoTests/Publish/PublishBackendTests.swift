import XCTest
@testable import Senko

@MainActor
final class PublishBackendTests: XCTestCase {
    private typealias Step = PublishScriptedServer.Step
    private let id = "11111111-1111-1111-1111-111111111111"
    private var app: [String: Any] {
        ["id": id, "name": "Trip planner", "url": "https://trip.apps.example", "status": "active",
         "paused_reason": NSNull(), "updated_at": "2026-11-23T10:00:00+00:00"]
    }

    private func failure(_ status: Int, _ code: String, _ message: String) -> [String: Any] {
        ["error": ["code": code, "type": "senko_error", "message": message]]
    }

    private func thrown(_ body: () async throws -> Void) async -> PublishError? {
        do {
            try await body()
            XCTFail("The call did not fail")
            return nil
        } catch { return error as? PublishError }
    }

    func testListReadsAppsAndWhatTheAccountMayDo() async throws {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: [
            "apps": [app], "limit": 10, "terms_version": "2026-11", "terms_accepted": true, "can_publish": true,
        ])])
        let list = try await server.backend.list()
        XCTAssertEqual(list.apps, [PublishedApp(id: id, name: "Trip planner", url: "https://trip.apps.example",
                                                status: "active", updatedAt: "2026-11-23T10:00:00+00:00")])
        XCTAssertEqual(list.limit, 10)
        XCTAssertTrue(list.termsAccepted)
        XCTAssertTrue(list.canPublish)
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.requests.first?.timeoutInterval, 30)
        XCTAssertNil(server.requests.first?.httpBody)
    }

    func testAcceptTermsSendsTheVersionTheSheetShows() async throws {
        let server = PublishScriptedServer([Step("POST", "/v1/apps/terms", body: ["version": "2026-11"])])
        try await server.backend.acceptTerms()
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0)
    }

    func testDeploySendsFilesAsBase64AndWaitsLonger() async throws {
        let server = PublishScriptedServer([Step("POST", "/v1/apps/deploy",
            body: ["app_id": NSNull(), "name": "Trip \"planner\"", "delete_classes": ["Old"],
                   "files": [["path": "index.html", "base64": "PHA+"], ["path": "img/a b.png", "base64": "AAEC"]]],
            json: ["id": id, "url": "https://trip.apps.example", "status": "active"])])
        let deployed = try await server.backend.deploy(appID: nil, name: "Trip \"planner\"", deleteClasses: ["Old"], files: [
            (path: "index.html", data: Data("<p>".utf8)), (path: "img/a b.png", data: Data([0, 1, 2])),
        ])
        XCTAssertEqual(deployed.id, id)
        XCTAssertEqual(deployed.url, "https://trip.apps.example")
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.requests.first?.timeoutInterval, 130)
        XCTAssertEqual(server.requests.first?.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testDeployToAnExistingAppNamesIt() async throws {
        let server = PublishScriptedServer([Step("POST", "/v1/apps/deploy", body: ["app_id": id, "delete_classes": [String]()], files: 0,
                                                 json: ["id": id, "url": "https://trip.apps.example", "status": "active"])])
        _ = try await server.backend.deploy(appID: id, name: "Trip", deleteClasses: [], files: [])
        XCTAssertEqual(server.problems, [])
    }

    func testPauseResumeDeleteAndErrorsUseTheAppsOwnPaths() async throws {
        var paused = app
        paused["status"] = "paused"
        paused["paused_reason"] = "owner"
        let server = PublishScriptedServer([
            Step("POST", "/v1/apps/\(id)/pause", json: paused),
            Step("POST", "/v1/apps/\(id)/resume", json: app),
            Step("GET", "/v1/apps/\(id)/errors", json: ["errors": [["t": 1, "path": "/api/x", "message": "boom"]]]),
            Step("DELETE", "/v1/apps/\(id)", json: ["deleted": true]),
        ])
        let backend = server.backend
        let first = try await backend.pause(id)
        XCTAssertEqual(first.status, "paused")
        XCTAssertEqual(first.pausedReason, "owner")
        let second = try await backend.resume(id)
        XCTAssertEqual(second.status, "active")
        XCTAssertNil(second.pausedReason)
        let errors = try await backend.errors(id)
        XCTAssertTrue(PublishFixtures.contains(errors.entries, [["t": 1, "path": "/api/x", "message": "boom"]]))
        try await backend.delete(id)
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0)
    }

    func testAnIdCannotReachAnotherPath() async throws {
        let server = PublishScriptedServer([])
        for id in ["../terms", "deploy?x", "a/b", "", "a%2Fb"] {
            let error = await thrown { try await server.backend.delete(id) }
            XCTAssertEqual(error?.code, "not_found", id)
        }
        XCTAssertEqual(server.requests.count, 0)
    }

    func testRefusalKeepsTheBackendsCodeMessageAndStatus() async {
        let server = PublishScriptedServer([Step("POST", "/v1/apps/deploy", status: 400,
                                                 json: failure(400, "class_removed", "This would delete stored data."))])
        let error = await thrown { _ = try await server.backend.deploy(appID: nil, name: "Trip", deleteClasses: [], files: []) }
        XCTAssertEqual(error, PublishError(code: "class_removed", message: "This would delete stored data.", status: 400))
    }

    func testReplyWithoutAnErrorBodyIsOurFailure() async {
        let server = PublishScriptedServer([Step("POST", "/v1/apps/\(id)/pause", status: 502, json: nil)])
        let error = await thrown { _ = try await server.backend.pause(self.id) }
        XCTAssertEqual(error?.code, "publish_failed")
        XCTAssertEqual(error?.status, 502)
    }

    func testNoReplyIsUnavailableAndToldApartFromNothingSent() async {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", status: 0, json: nil)])
        let error = await thrown { _ = try await server.backend.list() }
        XCTAssertEqual(error?.code, "unavailable")
        XCTAssertEqual(error?.status, PublishError.noReply)
    }

    func testNoWorkingSessionIsUnavailableWithItsStatus() async {
        let server = PublishScriptedServer([Step("POST", "/v1/apps/deploy", status: 401,
                                                 json: failure(401, "unauthorized", "Sign-in required."))])
        let error = await thrown { _ = try await server.backend.deploy(appID: nil, name: "Trip", deleteClasses: [], files: []) }
        XCTAssertEqual(error?.code, "unavailable")
        XCTAssertEqual(error?.status, 401)
    }

    func testPublishingSwitchedOffIsUnavailable() async {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", status: 404,
                                                 json: failure(404, "not_found", "Publishing is not available."))])
        let error = await thrown { _ = try await server.backend.list() }
        XCTAssertEqual(error?.code, "unavailable")
        XCTAssertEqual(error?.message, "Publishing is not available.")
    }

    func testNotFoundOnAnAppStaysNotFound() async {
        let server = PublishScriptedServer([Step("POST", "/v1/apps/deploy", status: 404, json: failure(404, "not_found", "No such app."))])
        let error = await thrown { _ = try await server.backend.deploy(appID: self.id, name: "Trip", deleteClasses: [], files: []) }
        XCTAssertEqual(error, PublishError(code: "not_found", message: "No such app.", status: 404))
    }

    func testNoAccountIsUnavailableAndNothingIsSent() async {
        let server = PublishScriptedServer([])
        server.token = nil
        let error = await thrown { _ = try await server.backend.list() }
        XCTAssertEqual(error?.code, "unavailable")
        XCTAssertEqual(error?.status, 0, "Nothing was sent")
        XCTAssertEqual(server.requests.count, 0)
    }

    func testNoBackendAddressIsUnavailable() async {
        var dependencies = PublishScriptedServer([]).backend.dependencies
        dependencies.baseURL = { nil }
        let backend = PublishBackend(dependencies: dependencies)
        let error = await thrown { _ = try await backend.list() }
        XCTAssertEqual(error?.code, "unavailable")
    }
}
