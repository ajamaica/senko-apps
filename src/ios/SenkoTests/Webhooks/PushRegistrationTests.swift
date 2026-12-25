import XCTest
@testable import Senko

@MainActor
final class PushRegistrationTests: XCTestCase {
    private let suite = "PushRegistrationTests"
    private var defaults: UserDefaults!
    private var asked = 0
    private var account: String?
    private var unregistered = 0

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        asked = 0
        unregistered = 0
        account = "first"
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func registration(_ server: ScriptedWebhookServer, hasWebhooks: Bool = true) -> PushRegistration {
        PushRegistration(backend: server.backend, hasWebhooks: { hasWebhooks },
                         account: { self.account }, register: { self.asked += 1 },
                         unregister: { self.unregistered += 1 }, defaults: defaults)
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
        XCTAssertEqual(cachedToken, "000abcff")
    }

    func testAChangedTokenIsUploadedAgain() async {
        let server = ScriptedWebhookServer([.reply(204, nil), .reply(204, nil)])
        let push = registration(server)
        await push.received(token: Data([0x01]))
        await push.received(token: Data([0x02]))
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertEqual(server.body(1)?["token"] as? String, "02")
        XCTAssertEqual(cachedToken, "02")
    }

    func testAFailedUploadIsRetriedOnTheNextRefresh() async {
        let server = ScriptedWebhookServer([.error(URLError(.notConnectedToInternet)), .reply(204, nil)])
        let push = registration(server)
        await push.received(token: Data([0x01]))
        XCTAssertNil(cachedToken)
        push.refresh()
        XCTAssertEqual(asked, 1)
        await push.received(token: Data([0x01]))
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertEqual(cachedToken, "01")
    }

    func testADifferentAccountUploadsTheSameTokenAgain() async {
        let server = ScriptedWebhookServer([.reply(204, nil), .reply(204, nil)])
        let push = registration(server)
        await push.received(token: Data([0x01]))
        account = "second"
        await push.received(token: Data([0x01]))
        await push.received(token: Data([0x01]))
        XCTAssertEqual(server.sent, Array(repeating: "PUT /v1/push/devices", count: 2))
    }

    func testNothingIsUploadedOrKeptWithoutAnAccount() async {
        account = nil
        let server = ScriptedWebhookServer([])
        await registration(server).received(token: Data([0x01]))
        XCTAssertEqual(server.requests.count, 0)
        XCTAssertNil(defaults.object(forKey: "webhookPushToken"))
    }

    func testSigningOutRemovesTheDeviceOnce() async {
        let server = ScriptedWebhookServer([.reply(204, nil), .reply(204, nil)])
        let push = registration(server)
        await push.received(token: Data([0x01]))
        await push.signedOut()
        await push.signedOut()
        XCTAssertEqual(server.sent, ["PUT /v1/push/devices", "DELETE /v1/push/devices"])
        XCTAssertEqual(server.body(1), ["platform": "ios", "token": "01"])
        XCTAssertNil(defaults.object(forKey: "webhookPushToken"))
    }

    /// An expired session cannot remove the token from the server, so the phone stops listening itself.
    func testSigningOutStopsNotificationsForAnUploadedToken() async {
        let server = ScriptedWebhookServer([.reply(204, nil), .failure(401, "unauthorized"), .failure(401, "unauthorized")])
        let push = registration(server, hasWebhooks: false)
        await push.received(token: Data([0x01]))
        await push.signedOut()
        XCTAssertEqual(unregistered, 1)
    }

    /// The upload may have failed or still be on its way.
    func testSigningOutStopsNotificationsForAPhoneWithWebhooks() async {
        let server = ScriptedWebhookServer([])
        await registration(server).signedOut()
        XCTAssertEqual(unregistered, 1)
        XCTAssertEqual(server.requests.count, 0)
    }

    /// iCloud sync uses silent pushes, so a phone that never needed a webhook token is left alone.
    func testSigningOutLeavesAPhoneWithoutWebhooksRegistered() async {
        let server = ScriptedWebhookServer([])
        await registration(server, hasWebhooks: false).signedOut()
        XCTAssertEqual(unregistered, 0)
    }

    /// The old account's automations stay, and the app refreshes on every return to the foreground.
    func testASignedOutPhoneDoesNotRegisterAgain() {
        account = nil
        let push = registration(ScriptedWebhookServer([]))
        push.refresh()
        XCTAssertEqual(asked, 0)
        account = "second"
        push.refresh()
        XCTAssertEqual(asked, 1)
    }

    func testSigningOutForgetsTheTokenWhenRemovalFails() async {
        let server = ScriptedWebhookServer([.reply(204, nil), .error(URLError(.notConnectedToInternet))])
        let push = registration(server)
        await push.received(token: Data([0x01]))
        await push.signedOut()
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertNil(defaults.object(forKey: "webhookPushToken"))
    }

    func testSigningOutCanUseTheLeavingSessionsBackend() async {
        let own = ScriptedWebhookServer([.reply(204, nil)])
        let leaving = ScriptedWebhookServer([.reply(204, nil)])
        let push = registration(own)
        await push.received(token: Data([0x01]))
        await push.signedOut(using: leaving.backend)
        XCTAssertEqual(own.sent, ["PUT /v1/push/devices"])
        XCTAssertEqual(leaving.sent, ["DELETE /v1/push/devices"])
    }

    func testASessionsIdentitySurvivesABackendMove() throws {
        let old = URL(string: "https://api.usesenko.com")!
        let saved = SenkoStoredSession(accessToken: "a", refreshToken: nil, expiresAt: .now, backend: old,
                                       tokenEndpoint: old, clientID: "", identity: "one")
        let moved = saved.forBackend(URL(string: "https://api.senko.computer")!)
        XCTAssertEqual(moved?.identity, "one")
    }

    private var cachedToken: String? {
        defaults.dictionary(forKey: "webhookPushToken")?["token"] as? String
    }
}
