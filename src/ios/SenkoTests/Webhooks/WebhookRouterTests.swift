import XCTest
@testable import Senko

@MainActor
final class WebhookRouterTests: XCTestCase {
    private var directory: URL!
    private var automations: AutomationStore!
    private var opened: WebhookOpenedStore!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        automations = AutomationStore(url: directory.appendingPathComponent("automations.json"))
        opened = WebhookOpenedStore(url: directory.appendingPathComponent("events.json"))
        WebhookRouter.automations = automations
        WebhookRouter.opened = opened
        WebhookNoticeCenter.shared.notice = nil
    }

    override func tearDown() async throws {
        WebhookRouter.backend = .live
        WebhookRouter.automations = .shared
        WebhookRouter.opened = .shared
        WebhookNoticeCenter.shared.notice = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func automation(enabled: Bool = true) -> SenkoAutomation {
        var automation = SenkoAutomation(name: "Deploys", prompt: "Summarise it")
        automation.enabled = enabled
        automation.webhook = .init(id: "hook-1", url: "https://api.example/h/secret")
        return automation
    }

    private func step(_ automations: [SenkoAutomation], opened: String? = nil) -> WebhookRouter.Step {
        WebhookRouter.step(webhookId: "hook-1", eventId: "event-1", automations: automations) { _ in opened }
    }

    func testAnEventOpenedBeforeGoesBackToItsChat() {
        XCTAssertEqual(step([automation()], opened: "s1"), .openExisting(sessionId: "s1"))
    }

    func testAFreshEventRunsItsAutomation() {
        let saved = automation()
        XCTAssertEqual(step([saved]), .run(automationId: saved.id))
    }

    func testAnEventForAWebhookNotOnThisPhoneNeedsAPrompt() {
        XCTAssertEqual(step([SenkoAutomation(name: "Other", prompt: "p")]), .needsPrompt(webhookId: "hook-1"))
    }

    func testADisabledAutomationDoesNotRun() {
        let saved = automation(enabled: false)
        XCTAssertEqual(step([saved]), .turnedOff(automationId: saved.id))
    }

    func testPayloadFileNameFollowsTheBody() {
        XCTAssertEqual(WebhookRouter.payloadFileName(contentType: "application/json", body: #"{"a":1}"#),
                       "webhook-event.json")
        XCTAssertEqual(WebhookRouter.payloadFileName(contentType: "application/x-www-form-urlencoded", body: "a=1&b=2"),
                       "webhook-event.txt")
        XCTAssertEqual(WebhookRouter.payloadFileName(contentType: "application/json", body: ""), "webhook-event.txt")
    }

    func testOpenedEventsPersistAndAreCapped() {
        for index in 0...500 { opened.record(eventId: "e\(index)", sessionId: "s\(index)") }
        let reloaded = WebhookOpenedStore(url: directory.appendingPathComponent("events.json"))
        XCTAssertNil(reloaded.sessionId(for: "e0"))
        XCTAssertEqual(reloaded.sessionId(for: "e1"), "s1")
        XCTAssertEqual(reloaded.sessionId(for: "e500"), "s500")
    }

    func testOtherNotificationsAreNotClaimed() async {
        let claimed = await WebhookRouter.handle(userInfo: ["sessionId": "x"])
        XCTAssertFalse(claimed)
        XCTAssertFalse(WebhookRouter.isWebhook(userInfo: ["senko": ["kind": "chat"]]))
    }

    func testAMalformedWebhookPushIsClaimedAndIgnored() async {
        let server = ScriptedWebhookServer([])
        WebhookRouter.backend = server.backend
        let claimed = await WebhookRouter.handle(userInfo: ["senko": ["kind": "webhook"]])
        XCTAssertTrue(claimed)
        XCTAssertTrue(server.requests.isEmpty)
        XCTAssertNil(WebhookNoticeCenter.shared.notice)
    }

    func testAPushForAWebhookNotOnThisPhoneAsksForAPrompt() async {
        let server = ScriptedWebhookServer([])
        WebhookRouter.backend = server.backend
        _ = await WebhookRouter.handle(userInfo: ["aps": [:], "senko": ["kind": "webhook", "webhook_id": "hook-1",
                                                                        "event_id": "event-1"]])
        XCTAssertEqual(WebhookNoticeCenter.shared.notice, .needsPrompt)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testASecondTapWhileTheFirstIsFetchingDoesNothing() async {
        automations.save(automation())
        let server = ScriptedWebhookServer([.failure(404, "event_gone")])
        WebhookRouter.backend = server.backend
        async let first: Void = WebhookRouter.start(eventId: "event-1", webhookId: "hook-1")
        async let second: Void = WebhookRouter.start(eventId: "event-1", webhookId: "hook-1")
        _ = await (first, second)
        XCTAssertEqual(server.sent, ["GET /v1/webhooks/hook-1/events/event-1"])
        XCTAssertEqual(WebhookNoticeCenter.shared.notice, .expired)
    }

    func testAFailedFetchShowsItsNoticeAndCanBeTriedAgain() async {
        automations.save(automation())
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet)),
                                            .failure(401, "unauthorized"), .failure(401, "unauthorized")])
        WebhookRouter.backend = server.backend
        await WebhookRouter.start(eventId: "event-1", webhookId: "hook-1")
        XCTAssertEqual(WebhookNoticeCenter.shared.notice, .offline)
        await WebhookRouter.start(eventId: "event-1", webhookId: "hook-1")
        XCTAssertEqual(WebhookNoticeCenter.shared.notice, .signedOut)
        XCTAssertTrue(automations.automations[0].runs.isEmpty)
    }
}
