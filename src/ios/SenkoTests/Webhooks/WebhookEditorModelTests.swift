import XCTest
@testable import Senko

@MainActor
final class WebhookEditorModelTests: XCTestCase {
    private var directory: URL!
    private var store: AutomationStore!
    private var subscriber = true
    private var created = 0
    private var account: String?
    private var lapsed = 0

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = AutomationStore(url: directory.appendingPathComponent("automations.json"))
        subscriber = true
        created = 0
        account = "acct-a"
        lapsed = 0
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func model(_ server: ScriptedWebhookServer) -> WebhookEditorModel {
        WebhookEditorModel(backend: server.backend, store: store, isSubscriber: { [unowned self] in subscriber },
                           accountId: { [unowned self] in account },
                           subscriptionChanged: { [unowned self] in lapsed += 1 },
                           webhookSaved: { [unowned self] in created += 1 })
    }

    private func remote(_ id: String = "hook-1", name: String = "Deploys", url: String? = nil,
                        enabled: Bool = true) -> [String: Any] {
        var json: [String: Any] = ["id": id, "name": name, "enabled": enabled,
                                   "created_at": "2026-12-24T10:00:00+00:00", "event_count": 0]
        if let url { json["url"] = url }
        return json
    }

    private func saved(_ name: String = "Deploys") -> SenkoAutomation {
        var automation = SenkoAutomation(name: name, prompt: "Summarise it")
        automation.webhook = .init(id: "hook-1", url: "https://api.example/hooks/old", owner: "acct-a")
        store.save(automation)
        return automation
    }

    private func stored(_ automation: SenkoAutomation) -> SenkoAutomation? { store.automation(id: automation.id) }

    private let offline = "Connect to the internet to change a webhook."

    func testFirstSaveCreatesTheWebhookThenStoresItsURL() async {
        let server = ScriptedWebhookServer([.reply(201, remote(url: "https://api.example/hooks/a"))])
        let draft = SenkoAutomation(name: "Deploys", prompt: "Summarise it")

        let result = await model(server).save(draft, wantsWebhook: true)

        XCTAssertEqual(server.sent, ["POST /v1/webhooks"])
        XCTAssertEqual(server.body(0), ["name": "Deploys"])
        XCTAssertEqual(result?.webhook, .init(id: "hook-1", url: "https://api.example/hooks/a", owner: "acct-a"))
        XCTAssertEqual(stored(draft)?.webhook, result?.webhook)
        XCTAssertEqual(created, 1)
    }

    func testAStaleDraftKeepsTheStoredWebhook() async {
        var draft = saved()
        draft.webhook = nil
        let server = ScriptedWebhookServer([])

        let result = await model(server).save(draft, wantsWebhook: true)

        XCTAssertEqual(result?.webhook?.url, "https://api.example/hooks/old")
        XCTAssertEqual(server.sent, [])
    }

    func testACreateRefusedForNoSubscriptionSavesNothing() async {
        let server = ScriptedWebhookServer([.failure(402, "subscription_required")])
        let model = model(server)

        let result = await model.save(SenkoAutomation(name: "Deploys", prompt: "p"), wantsWebhook: true)

        XCTAssertNil(result)
        XCTAssertEqual(store.automations, [])
        XCTAssertEqual(model.message, "Webhooks need a Senko subscription.")
        XCTAssertFalse(model.working)
    }

    func testANonSubscriberMakesNoRequest() async {
        subscriber = false
        let automation = saved()
        let server = ScriptedWebhookServer([])
        let model = model(server)

        let fresh = await model.save(SenkoAutomation(name: "New", prompt: "p"), wantsWebhook: true)
        var renamed = automation
        renamed.name = "Releases"
        _ = await model.save(renamed, wantsWebhook: true)
        _ = await model.regenerate(automation)
        await model.loadEvents(for: automation)
        await model.syncPending()
        let orphans = await model.orphans()

        XCTAssertNil(fresh)
        XCTAssertEqual(orphans, [])
        XCTAssertEqual(server.sent, [])
        XCTAssertEqual(stored(automation)?.name, "Releases")
        XCTAssertEqual(stored(automation)?.webhook?.needsSync, true)
    }

    func testTheEleventhWebhookExplainsTheLimit() async {
        let server = ScriptedWebhookServer([.failure(409, "webhook_limit")])
        let model = model(server)

        let result = await model.save(SenkoAutomation(name: "Deploys", prompt: "p"), wantsWebhook: true)

        XCTAssertNil(result)
        XCTAssertEqual(model.message, "You can have up to 10 webhooks.")
    }

    func testRenamingOfflineSavesLocallyAndMarksNeedsSync() async {
        var draft = saved()
        draft.name = "Releases"
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet))])
        let model = model(server)

        let result = await model.save(draft, wantsWebhook: true)

        XCTAssertEqual(server.sent, ["PATCH /v1/webhooks/hook-1"])
        XCTAssertEqual(result?.name, "Releases")
        XCTAssertEqual(stored(draft)?.webhook?.needsSync, true)
        XCTAssertNil(model.message)
    }

    func testSyncPendingClearsTheMarkOnceTheServerAnswers() async {
        var automation = saved()
        automation.enabled = false
        automation.webhook?.needsSync = true
        store.save(automation)
        let server = ScriptedWebhookServer([.reply(200, remote(enabled: false))])

        await model(server).syncPending()

        XCTAssertEqual(server.body(0), ["name": "Deploys", "enabled": false])
        XCTAssertEqual(stored(automation)?.webhook?.needsSync, false)
    }

    func testDeletingOfflineKeepsTheAutomation() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet))])
        let model = model(server)

        let deleted = await model.delete(automation)

        XCTAssertFalse(deleted)
        XCTAssertNotNil(stored(automation))
        XCTAssertEqual(model.message, offline)
    }

    func testDeletingRemovesTheServerWebhookThenTheAutomation() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.reply(204, nil)])

        let deleted = await model(server).delete(automation)

        XCTAssertTrue(deleted)
        XCTAssertEqual(server.sent, ["DELETE /v1/webhooks/hook-1"])
        XCTAssertNil(stored(automation))
    }

    func testTurningOnAPlaceRemovesTheWebhookFirst() async {
        var draft = saved()
        draft.place = .init(name: "Office", latitude: 1, longitude: 2)
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet)), .reply(204, nil)])
        let model = model(server)

        let refused = await model.save(draft, wantsWebhook: false)
        XCTAssertNil(refused)
        XCTAssertNil(stored(draft)?.place)
        XCTAssertNotNil(stored(draft)?.webhook)
        XCTAssertEqual(model.message, offline)

        let result = await model.save(draft, wantsWebhook: false)
        XCTAssertEqual(server.sent, ["DELETE /v1/webhooks/hook-1", "DELETE /v1/webhooks/hook-1"])
        XCTAssertNotNil(result?.place)
        XCTAssertNil(stored(draft)?.webhook)
        XCTAssertNil(model.message)
    }

    func testRegeneratingReplacesOnlyTheURL() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.reply(200, remote(name: "Other", url: "https://api.example/hooks/new"))])

        let result = await model(server).regenerate(automation)

        var expected = automation
        expected.webhook?.url = "https://api.example/hooks/new"
        XCTAssertEqual(server.sent, ["POST /v1/webhooks/hook-1/regenerate"])
        XCTAssertEqual(result, expected)
        XCTAssertEqual(stored(automation), expected)
    }

    func testOrphansAreServerWebhooksNoAutomationPointsTo() async {
        _ = saved()
        let server = ScriptedWebhookServer([.reply(200, ["subscriber": true,
                                                         "webhooks": [remote(), remote("hook-2", name: "Pager")]])])

        let orphans = await model(server).orphans()

        XCTAssertEqual(orphans.map(\.id), ["hook-2"])
    }

    func testAdoptingAnOrphanRegeneratesAndCreatesAnAutomation() async throws {
        let server = ScriptedWebhookServer([
            .reply(200, ["subscriber": true, "webhooks": [remote("hook-2", name: "Pager")]]),
            .reply(200, remote("hook-2", name: "Pager", url: "https://api.example/hooks/b")),
        ])
        let model = model(server)
        let found = await model.orphans()
        let orphan = try XCTUnwrap(found.first)

        let adopted = await model.adopt(orphan)

        XCTAssertEqual(server.sent.last, "POST /v1/webhooks/hook-2/regenerate")
        XCTAssertEqual(adopted?.name, "Pager")
        XCTAssertEqual(adopted?.prompt, "")
        XCTAssertEqual(adopted?.webhook, .init(id: "hook-2", url: "https://api.example/hooks/b", owner: "acct-a"))
        XCTAssertEqual(store.automations.map(\.id), [adopted?.id])
    }

    func testAFirstSaveSwitchedOffTellsTheServer() async {
        let server = ScriptedWebhookServer([.reply(201, remote(url: "https://api.example/hooks/a")),
                                            .reply(200, remote(enabled: false))])
        var draft = SenkoAutomation(name: "Deploys", prompt: "p")
        draft.enabled = false

        let result = await model(server).save(draft, wantsWebhook: true)

        XCTAssertEqual(server.sent, ["POST /v1/webhooks", "PATCH /v1/webhooks/hook-1"])
        XCTAssertEqual(server.body(1), ["name": "Deploys", "enabled": false])
        XCTAssertEqual(result?.webhook?.needsSync, false)
    }

    func testAPlaceThatArrivesLateDoesNotRemoveTheWebhook() async {
        var draft = saved()
        draft.place = .init(name: "Office", latitude: 1, longitude: 2)
        let server = ScriptedWebhookServer([])

        let result = await model(server).save(draft, wantsWebhook: true)

        XCTAssertEqual(server.sent, [])
        XCTAssertNil(result?.place)
        XCTAssertEqual(stored(draft)?.webhook?.url, "https://api.example/hooks/old")
    }

    func testRemovingAnOrphanDeletesItOnTheServer() async throws {
        let server = ScriptedWebhookServer([
            .reply(200, ["subscriber": true, "webhooks": [remote("hook-2", name: "Pager")]]),
            .error(URLError(.notConnectedToInternet)),
            .reply(204, nil),
        ])
        let model = model(server)
        let found = await model.orphans()
        let orphan = try XCTUnwrap(found.first)

        let refused = await model.remove(orphan)
        XCTAssertFalse(refused)
        XCTAssertEqual(model.message, offline)

        let removed = await model.remove(orphan)
        XCTAssertTrue(removed)
        XCTAssertEqual(server.sent.last, "DELETE /v1/webhooks/hook-2")
        XCTAssertNil(model.message)
    }

    func testRegeneratingAWebhookDeletedElsewhereCreatesANewOne() async {
        var automation = saved()
        automation.enabled = false
        store.save(automation)
        let server = ScriptedWebhookServer([
            .failure(404, "webhook_not_found"),
            .reply(201, remote("hook-9", url: "https://api.example/hooks/new")),
            .reply(200, remote("hook-9", enabled: false)),
        ])
        let model = model(server)

        let result = await model.regenerate(automation)

        XCTAssertEqual(server.sent, ["POST /v1/webhooks/hook-1/regenerate", "POST /v1/webhooks",
                                     "PATCH /v1/webhooks/hook-9"])
        XCTAssertEqual(server.body(2), ["name": "Deploys", "enabled": false])
        XCTAssertEqual(result?.webhook, .init(id: "hook-9", url: "https://api.example/hooks/new", owner: "acct-a"))
        XCTAssertEqual(stored(automation)?.webhook, result?.webhook)
        XCTAssertNil(model.message)
    }

    func testAServerErrorIsNotBlamedOnTheConnection() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.reply(500, nil)])
        let model = model(server)

        let result = await model.regenerate(automation)

        XCTAssertNil(result)
        XCTAssertEqual(model.message, "That did not work. Try again.")
    }

    func testTheNewestEventsAreLoaded() async {
        let automation = saved()
        let event: [String: Any] = ["id": "e1", "received_at": "2026-12-24T10:00:00Z",
                                    "content_type": "application/json", "size": 2, "truncated": false]
        let server = ScriptedWebhookServer([.reply(200, ["events": [event]])])
        let model = model(server)

        await model.loadEvents(for: automation)

        XCTAssertEqual(model.events.map(\.id), ["e1"])
    }

    func testSubscriberRule() throws {
        func account(_ active: Bool, _ source: String, _ access: Bool) throws -> SenkoBillingAccount {
            let json = #"{"subscription_active":\#(active),"subscription_required":true,"# +
                #""entitlement_source":"\#(source)","access_active":\#(access)}"#
            return try SenkoAPIClient.decode(SenkoBillingAccount.self, data: Data(json.utf8))
        }
        XCTAssertTrue(WebhookEditorModel.isSubscriber(try account(true, "apple", true)))
        XCTAssertTrue(WebhookEditorModel.isSubscriber(try account(false, "development", true)))
        XCTAssertFalse(WebhookEditorModel.isSubscriber(try account(false, "development", false)))
        XCTAssertFalse(WebhookEditorModel.isSubscriber(try account(false, "beta", true)))
        XCTAssertFalse(WebhookEditorModel.isSubscriber(nil))
    }

    // MARK: Whose URL it is

    private func listReply(_ webhooks: [[String: Any]]) -> ScriptedWebhookServer.Step {
        .reply(200, ["subscriber": true, "webhooks": webhooks])
    }

    func testAnotherAccountIsNotShownTheURL() async {
        let automation = saved()
        account = "acct-b"
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet))])
        let model = model(server)

        _ = await model.orphans()

        XCTAssertNil(model.shownURL(of: stored(automation)!.webhook!))
        account = nil
        XCTAssertNil(model.shownURL(of: stored(automation)!.webhook!))
        account = "acct-a"
        XCTAssertEqual(model.shownURL(of: stored(automation)!.webhook!), "https://api.example/hooks/old")
    }

    func testAWebhookSavedWithoutAnOwnerStaysHiddenUntilAListNamesIt() async throws {
        let old = try JSONDecoder().decode(SenkoAutomation.Webhook.self,
                                           from: Data(#"{"id":"hook-1","url":"https://api.example/hooks/old"}"#.utf8))
        XCTAssertNil(old.owner)
        XCTAssertFalse(old.urlUncertain)
        var automation = saved()
        automation.webhook = old
        store.save(automation)
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet)), listReply([remote()])])
        let model = model(server)

        _ = await model.orphans()
        XCTAssertNil(model.shownURL(of: stored(automation)!.webhook!))
        _ = await model.orphans()

        XCTAssertEqual(stored(automation)?.webhook?.owner, "acct-a")
        XCTAssertEqual(model.shownURL(of: stored(automation)!.webhook!), "https://api.example/hooks/old")
    }

    func testAnotherAccountsChangeIsNotSent() async {
        var automation = saved()
        automation.webhook?.needsSync = true
        store.save(automation)
        account = "acct-b"
        let server = ScriptedWebhookServer([])

        await model(server).syncPending()

        XCTAssertEqual(server.sent, [])
        XCTAssertEqual(stored(automation)?.webhook?.needsSync, true)
    }

    func testAnotherAccountRegeneratingGetsItsOwnWebhook() async {
        let automation = saved()
        account = "acct-b"
        let server = ScriptedWebhookServer([.failure(404, "webhook_not_found"),
                                            .reply(201, remote("hook-9", url: "https://api.example/hooks/new"))])

        let result = await model(server).regenerate(automation)

        XCTAssertEqual(result?.webhook, .init(id: "hook-9", url: "https://api.example/hooks/new", owner: "acct-b"))
    }

    // MARK: A lapsed subscription

    func testARefusalForNoSubscriptionIsPassedOn() async throws {
        let automation = saved()
        let server = ScriptedWebhookServer([
            .failure(402, "subscription_required"),
            .failure(402, "subscription_required"),
            listReply([remote("hook-2", name: "Pager")]),
            .failure(402, "subscription_required"),
        ])
        let model = model(server)

        _ = await model.save(SenkoAutomation(name: "New", prompt: "p"), wantsWebhook: true)
        XCTAssertEqual(lapsed, 1)
        _ = await model.regenerate(automation)
        XCTAssertEqual(lapsed, 2)
        let orphans = await model.orphans()
        _ = await model.adopt(try XCTUnwrap(orphans.first))
        XCTAssertEqual(lapsed, 3)
    }

    // MARK: A URL the server may have replaced

    func testALostRegenerateHidesTheURLUntilTheNextOne() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.error(URLError(.timedOut)),
                                            .reply(200, remote(url: "https://api.example/hooks/new"))])
        let model = model(server)

        _ = await model.regenerate(automation)
        XCTAssertEqual(stored(automation)?.webhook?.urlUncertain, true)
        XCTAssertNil(model.shownURL(of: stored(automation)!.webhook!))
        _ = await model.regenerate(automation)

        XCTAssertEqual(stored(automation)?.webhook?.urlUncertain, false)
        XCTAssertEqual(model.shownURL(of: stored(automation)!.webhook!), "https://api.example/hooks/new")
    }

    func testARegenerateThatNeverLeftKeepsTheURL() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet))])
        let model = model(server)

        _ = await model.regenerate(automation)

        XCTAssertEqual(stored(automation)?.webhook?.urlUncertain, false)
        XCTAssertEqual(model.shownURL(of: stored(automation)!.webhook!), "https://api.example/hooks/old")
        XCTAssertEqual(model.message, offline)
    }

    func testAnEarlierDoubtSurvivesARegenerateThatNeverLeft() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.error(URLError(.networkConnectionLost)),
                                            .error(URLError(.cannotConnectToHost))])
        let model = model(server)

        _ = await model.regenerate(automation)
        _ = await model.regenerate(automation)

        XCTAssertEqual(stored(automation)?.webhook?.urlUncertain, true)
    }

    func testARefusedRegenerateKeepsTheURL() async {
        for (status, code) in [(402, "subscription_required"), (409, "webhook_limit"), (429, "rate_limited")] {
            let automation = saved()
            let model = model(ScriptedWebhookServer([.failure(status, code)]))

            _ = await model.regenerate(automation)

            XCTAssertEqual(stored(automation)?.webhook?.urlUncertain, false, "\(status)")
            store.delete(id: automation.id)
        }
    }

    func testAURLThatIsGoneStaysHiddenWhenItsReplacementFails() async {
        let automation = saved()
        let server = ScriptedWebhookServer([.failure(404, "webhook_not_found"),
                                            .error(URLError(.notConnectedToInternet))])
        let model = model(server)

        _ = await model.regenerate(automation)

        XCTAssertNil(model.shownURL(of: stored(automation)!.webhook!))
    }

    // MARK: Orphans

    func testAWebhookSavedAfterTheListIsNotOfferedOrAdopted() async throws {
        let server = ScriptedWebhookServer([listReply([remote()])])
        let model = model(server)
        let found = await model.orphans()
        let orphan = try XCTUnwrap(found.first)
        _ = saved()

        XCTAssertEqual(model.unclaimed(found), [])
        let adopted = await model.adopt(orphan)

        XCTAssertNil(adopted)
        XCTAssertEqual(server.sent, ["GET /v1/webhooks"])
        XCTAssertEqual(store.automations.count, 1)
    }
}
