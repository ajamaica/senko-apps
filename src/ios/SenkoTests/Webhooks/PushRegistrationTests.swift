import XCTest
@testable import Senko

@MainActor
final class PushRegistrationTests: XCTestCase {
    private let suite = "PushRegistrationTests"
    private var defaults: UserDefaults!
    private var asked = 0

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        asked = 0
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func registration(_ server: ScriptedWebhookServer, hasWebhooks: Bool = true) -> PushRegistration {
        PushRegistration(backend: server.backend, hasWebhooks: { hasWebhooks },
                         register: { self.asked += 1 }, defaults: defaults)
    }

    func testNoTokenIsRequestedWithoutAWebhook() {
        let server = ScriptedWebhookServer([])
        registration(server, hasWebhooks: false).refresh()
        XCTAssertEqual(asked, 0)
        registration(server).refresh()
        XCTAssertEqual(asked, 1)
    }

    func testATokenIsUploadedOnceAsLowercaseHex() async {
        let server = ScriptedWebhookServer([.reply(204, nil)])
        let push = registration(server)
        await push.received(token: Data([0x00, 0x0A, 0xBC, 0xFF]))
        await push.received(token: Data([0x00, 0x0A, 0xBC, 0xFF]))
        XCTAssertEqual(server.sent, ["PUT /v1/push/devices"])
        XCTAssertEqual(server.body(0), ["platform": "ios", "token": "000abcff",
                                        "environment": PushRegistration.environment])
        XCTAssertEqual(defaults.string(forKey: "webhookPushToken"), "000abcff")
    }

    func testAChangedTokenIsUploadedAgain() async {
        let server = ScriptedWebhookServer([.reply(204, nil), .reply(204, nil)])
        let push = registration(server)
        await push.received(token: Data([0x01]))
        await push.received(token: Data([0x02]))
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertEqual(server.body(1)?["token"] as? String, "02")
        XCTAssertEqual(defaults.string(forKey: "webhookPushToken"), "02")
    }

    func testAFailedUploadIsRetriedOnTheNextRefresh() async {
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet)), .reply(204, nil)])
        let push = registration(server)
        await push.received(token: Data([0x01]))
        XCTAssertNil(defaults.string(forKey: "webhookPushToken"))
        push.refresh()
        XCTAssertEqual(asked, 1)
        await push.received(token: Data([0x01]))
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertEqual(defaults.string(forKey: "webhookPushToken"), "01")
    }
}
