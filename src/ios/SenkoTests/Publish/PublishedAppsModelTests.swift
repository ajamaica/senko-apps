import XCTest
@testable import Senko

@MainActor
final class PublishedAppsModelTests: XCTestCase {
    private typealias Step = PublishScriptedServer.Step
    private let id = "11111111-1111-1111-1111-111111111111"
    private let other = "22222222-2222-2222-2222-222222222222"
    private let url = "https://trip-planner-abc234.apps.example"

    private func app(_ id: String, _ name: String = "Trip planner", status: String = "active", reason: String? = nil) -> [String: Any] {
        ["id": id, "name": name, "url": url, "status": status, "paused_reason": reason.map { $0 as Any } ?? NSNull(),
         "updated_at": "2026-11-23T10:00:00+00:00"]
    }

    private func listing(_ apps: [[String: Any]], canPublish: Bool = true) -> [String: Any] {
        ["apps": apps, "limit": canPublish ? 10 : 0, "terms_version": "2026-11", "terms_accepted": true, "can_publish": canPublish]
    }

    private func refusal(_ code: String, _ message: String) -> [String: Any] {
        ["error": ["code": code, "type": "senko_error", "message": message]]
    }

    private func model(_ server: PublishScriptedServer, links: PublishedAppLinks = PublishedAppLinks(file: nil),
                       ask: @escaping @Sendable (PublishConsentRequest) async -> PublishConsentAnswer = { _ in .accepted }) throws -> PublishedAppsModel {
        PublishedAppsModel(environment: .forScreens(files: try PublishTestFiles(), server: server, links: links, ask: ask))
    }

    private func apps(_ model: PublishedAppsModel) -> [PublishedApp] {
        if case .loaded(let apps, _) = model.state { return apps }
        return []
    }

    func testListLoadsWithItsLimit() async throws {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: listing([app(id), app(other, "Game", status: "paused", reason: "owner")]))])
        let list = try model(server)
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(list.state, .loading)
        await list.load()
        guard case .loaded(let apps, let limit) = list.state else { return XCTFail("not loaded: \(list.state)") }
        XCTAssertEqual(apps.map(\.id), [id, other])
        XCTAssertEqual(limit, 10)
        XCTAssertTrue(list.canPublish)
    }

    func testEmptyListWithAPlanIsLoadedAndEmpty() async throws {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: listing([]))])
        let list = try model(server)
        XCTAssertEqual(server.problems, [])
        await list.load()
        XCTAssertEqual(list.state, .loaded(apps: [], limit: 10))
    }

    func testNoPlanAndNoAppsIsNoSubscription() async throws {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: listing([], canPublish: false))])
        let list = try model(server)
        XCTAssertEqual(server.problems, [])
        await list.load()
        XCTAssertEqual(list.state, .noSubscription)
    }

    func testAppsOfAnEndedPlanAreStillListed() async throws {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: listing([app(id, status: "paused", reason: "plan")], canPublish: false))])
        let list = try model(server)
        XCTAssertEqual(server.problems, [])
        await list.load()
        XCTAssertEqual(apps(list).map(\.standing), [.pausedPlanEnded])
        XCTAssertFalse(list.canPublish)
    }

    func testPublishingOffOrOfflineIsUnavailableAndRetryLoads() async throws {
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", status: 404, json: refusal("not_found", "Publishing is not available.")),
            Step("GET", "/v1/apps", status: 0, json: nil),
            Step("GET", "/v1/apps", json: listing([app(id)])),
        ])
        let list = try model(server)
        XCTAssertEqual(server.problems, [])
        await list.load()
        XCTAssertEqual(list.state, .unavailable)
        await list.load()
        XCTAssertEqual(list.state, .unavailable)
        await list.load()
        XCTAssertEqual(apps(list).map(\.id), [id])
    }

    func testStandingCoversEveryStatusTheBackendSends() {
        XCTAssertEqual(PublishedApp(id: id, status: "active").standing, .live)
        XCTAssertEqual(PublishedApp(id: id, status: "paused", pausedReason: "owner").standing, .paused)
        XCTAssertEqual(PublishedApp(id: id, status: "paused", pausedReason: "plan").standing, .pausedPlanEnded)
        XCTAssertEqual(PublishedApp(id: id, status: "blocked").standing, .takenDown)
    }

    func testPauseMarksTheRowBusyThenShowsWhatTheBackendSaid() async throws {
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([app(id), app(other, "Game")])),
            Step("POST", "/v1/apps/\(id)/pause", json: app(id, status: "paused", reason: "owner")),
            Step("POST", "/v1/apps/\(id)/resume", json: app(id)),
        ])
        let list = try model(server)
        await list.load()
        let pausing = Task { await list.pause(self.id) }
        for _ in 0..<2_000 where list.busy.isEmpty && apps(list).first?.standing == .live { try? await Task.sleep(nanoseconds: 1_000_000) }
        await pausing.value
        XCTAssertEqual(apps(list).map(\.standing), [.paused, .live])
        XCTAssertTrue(list.busy.isEmpty)
        XCTAssertEqual(list.rowError, [:])
        await list.resume(id)
        XCTAssertEqual(apps(list).map(\.standing), [.live, .live])
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0)
    }

    func testRowIsBusyOnlyWhileItsActionRuns() async throws {
        let consent = PublishConsentCoordinator.forTests()
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: listing([app(id)]))])
        let list = try model(server) { await consent.ask($0) }
        await list.load()
        let deleting = Task { await list.delete(self.id) }
        for _ in 0..<2_000 where consent.current == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertEqual(list.busy, [id])
        // A second tap on the same row while the sheet is up starts nothing.
        await list.pause(id)
        XCTAssertEqual(server.unanswered, 0)
        XCTAssertEqual(consent.waitingCount, 1)
        if let request = consent.current { consent.answer(request.id, .cancelled) }
        await deleting.value
        XCTAssertTrue(list.busy.isEmpty)
        XCTAssertEqual(apps(list).map(\.id), [id], "Cancel keeps the app")
        XCTAssertEqual(list.rowError, [:], "Cancel is not an error")
    }

    func testFailedActionLeavesTheRowAsItWasAndSaysWhy() async throws {
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([app(id)])),
            Step("POST", "/v1/apps/\(id)/pause", status: 409, json: refusal("deploy_in_progress", "This app is being published. Try again shortly.")),
            Step("POST", "/v1/apps/\(id)/pause", status: 0, json: nil),
            Step("POST", "/v1/apps/\(id)/pause", status: 403, json: refusal("blocked", "This app was taken down and cannot be changed.")),
            Step("POST", "/v1/apps/\(id)/pause", json: app(id, status: "paused", reason: "owner")),
        ])
        let list = try model(server)
        await list.load()
        let before = apps(list)
        for message in ["This app is being published. Try again shortly.", AppLocalized("Publishing is not available right now."),
                        "This app was taken down and cannot be changed."] {
            await list.pause(id)
            XCTAssertEqual(apps(list), before)
            XCTAssertEqual(list.rowError[id], message)
            XCTAssertTrue(list.busy.isEmpty)
        }
        // The next try that works clears the message.
        await list.pause(id)
        XCTAssertNil(list.rowError[id])
        XCTAssertEqual(apps(list).first?.standing, .paused)
    }

    func testActionOnARowThatIsGoneIsAMessageNotACrash() async throws {
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([app(id)])),
            Step("POST", "/v1/apps/\(id)/resume", status: 404, json: refusal("not_found", "No such app.")),
            Step("GET", "/v1/apps", json: listing([])),
        ])
        let list = try model(server)
        await list.load()
        await list.resume(id)
        XCTAssertEqual(list.rowError[id], "No such app.")
        await list.pause("no-such-row")
        // Pull to refresh shows what the agent changed, and drops the stale row's message with it.
        await list.load()
        XCTAssertEqual(list.state, .loaded(apps: [], limit: 10))
        XCTAssertEqual(list.rowError, [:])
    }

    func testDeleteAsksThenRemovesTheRowAndEveryFolderRecord() async throws {
        let links = PublishedAppLinks(file: nil)
        links.set(id, chat: "chat-1", folder: "/var/senko/workspace/trip")
        links.set(id, chat: "chat-2", folder: "/var/senko/workspace/copy")
        links.set(other, chat: "chat-1", folder: "/var/senko/workspace/game")
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([app(id), app(other, "Game")])),
            Step("DELETE", "/v1/apps/\(id)", json: ["deleted": true]),
        ])
        let sheet = PublishAskRecorder(.accepted)
        let list = try model(server, links: links) { sheet.ask($0) }
        await list.load()
        await list.delete(id)
        XCTAssertEqual(sheet.asked.map(\.kind), [.delete(url: url)])
        XCTAssertEqual(sheet.asked.first?.name, "Trip planner")
        XCTAssertEqual(apps(list).map(\.id), [other])
        XCTAssertFalse(links.isLinked(appID: id))
        XCTAssertTrue(links.isLinked(appID: other))
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0)
    }

    func testDeleteThatFailsKeepsTheRowAndItsRecords() async throws {
        let links = PublishedAppLinks(file: nil)
        links.set(id, chat: "chat-1", folder: "/var/senko/workspace/trip")
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([app(id)])),
            Step("DELETE", "/v1/apps/\(id)", status: 502, json: refusal("publish_failed", "Publishing is not working right now. Try again.")),
        ])
        let list = try model(server, links: links)
        await list.load()
        await list.delete(id)
        XCTAssertEqual(apps(list).map(\.id), [id])
        XCTAssertEqual(list.rowError[id], "Publishing is not working right now. Try again.")
        XCTAssertTrue(links.isLinked(appID: id))
    }
}
