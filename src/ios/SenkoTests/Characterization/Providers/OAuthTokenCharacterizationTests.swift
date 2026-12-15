import Foundation
import XCTest
@testable import Senko

/// Pins the subscription OAuth token handling that stays after the rewrite
/// (providers spec §5.9, §6.1–§6.4; test gaps §5.18 24, 25, 27 and §6.12 16,
/// 19–21): the Keychain token blobs, when `validAccessToken` refreshes, the
/// exact refresh request each manager sends, single flight, and which refresh
/// failures delete credentials. Google (Gemini/Antigravity) sign-in is out of
/// scope because that flow is being removed.
@MainActor
final class OAuthTokenCharacterizationTests: XCTestCase {

    private var ids: [String] = []

    override func tearDown() async throws {
        CharHTTPStub.deactivate()
        for id in ids { ProviderKeychainHelper.deleteOAuthToken(instanceId: id) }
    }

    private func newID(_ label: String) -> String {
        let id = "char-oauth-\(label)-\(UUID().uuidString.prefix(8))"
        ids.append(id)
        return id
    }

    private func rawBlob(_ id: String) -> String {
        CharWire.canonical(data: ProviderKeychainHelper.loadRawOAuthToken(instanceId: id) ?? Data())
    }

    // MARK: Keychain blobs (gaps 5.25, 6.21)

    func testTokenBlobEncodingUsesReferenceDateSeconds() {
        let claude = newID("blob-claude"), codex = newID("blob-codex"), kimi = newID("blob-kimi")
        let t = Date(timeIntervalSinceReferenceDate: 800_000_000)
        ProviderKeychainHelper.saveOAuthToken(ClaudeTokenStorage(accessToken: "a", refreshToken: "r", expireDate: t, lastRefresh: t),
                                           instanceId: claude)
        ProviderKeychainHelper.saveOAuthToken(CodexTokenStorage(accessToken: "a", refreshToken: nil, idToken: "i", expireDate: t,
                                                             lastRefresh: nil, accountId: "acc", planType: "plus"),
                                           instanceId: codex)
        ProviderKeychainHelper.saveOAuthToken(KimiTokenStorage(accessToken: "a", refreshToken: "r", expireDate: nil, deviceId: "dev",
                                                            lastRefresh: t), instanceId: kimi)
        CharGolden.assertEqual([rawBlob(claude), rawBlob(codex), rawBlob(kimi)].joined(separator: "\n"), #"""
            {"accessToken":"a","expireDate":800000000,"lastRefresh":800000000,"refreshToken":"r"}
            {"accessToken":"a","accountId":"acc","expireDate":800000000,"idToken":"i","planType":"plus"}
            {"accessToken":"a","deviceId":"dev","lastRefresh":800000000,"refreshToken":"r"}
            """#, "oauth-token-blobs")
    }

    func testStoredBlobsFromTwoPointOhDecode() {
        let id = newID("decode")
        ProviderKeychainHelper.saveRawOAuthToken(Data(#"{"accessToken":"acc","refreshToken":"ref","expireDate":800000000,"lastRefresh":799999000}"#.utf8),
                                              instanceId: id)
        let claude = ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: ClaudeTokenStorage.self)
        XCTAssertEqual(claude?.accessToken, "acc")
        XCTAssertEqual(claude?.expireDate, Date(timeIntervalSinceReferenceDate: 800_000_000))
        XCTAssertNil(ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: KimiTokenStorage.self),
                     "Kimi requires deviceId")
    }

    func testMaskToken() {
        XCTAssertEqual(ClaudeOAuthManager.maskToken("abcd"), "****")
        let token = "0123456789abcdefghij0123456789"
        CharGolden.assertEqual(ClaudeOAuthManager.maskToken(token), "0123456789**********0123456789", "oauth-mask-30")
    }

    // MARK: Claude refresh (gap 5.24)

    private func storeClaude(_ id: String, expiresIn: TimeInterval?, refresh: String? = "old-refresh") {
        ProviderKeychainHelper.saveOAuthToken(ClaudeTokenStorage(accessToken: "old-access", refreshToken: refresh,
                                                              expireDate: expiresIn.map { Date().addingTimeInterval($0) },
                                                              lastRefresh: nil), instanceId: id)
    }

    func testClaudeRefreshWindowRequestAndRotation() async throws {
        let id = newID("claude")
        storeClaude(id, expiresIn: 299)
        CharHTTPStub.activate([.json(200, #"{"access_token":"new-access","expires_in":3600}"#)])
        let token = try await ClaudeOAuthManager.shared.validAccessToken(instanceId: id)
        let posts = CharHTTPStub.captured
        CharHTTPStub.deactivate()
        XCTAssertEqual(token, "new-access")
        XCTAssertEqual(posts.count, 1)
        CharGolden.assertEqual("\(posts.first?.method ?? "") \(posts.first?.url ?? "")\n\(CharWire.headerLines(posts.first?.headers ?? [:]).joined(separator: "\n"))\n\(CharWire.canonical(data: posts.first?.body ?? Data()))",
                               #"""
                                   POST https://console.anthropic.com/v1/oauth/token
                                   content-length: 111
                                   content-type: application/json
                                   {"client_id":"9d1c250a-e61b-44d9-88ed-5944d1962f5e","grant_type":"refresh_token","refresh_token":"old-refresh"}
                                   """#, "oauth-claude-refresh-request")
        let stored = ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: ClaudeTokenStorage.self)
        XCTAssertEqual(stored?.refreshToken, "old-refresh", "a response without refresh_token keeps the old one")
        let remaining = stored?.expireDate?.timeIntervalSinceNow ?? 0
        XCTAssertEqual(remaining, 3600, accuracy: 5)

        for (label, expiry) in [("301s", Optional<TimeInterval>(301)), ("none", nil)] {
            let other = newID("claude-\(label)")
            storeClaude(other, expiresIn: expiry)
            CharHTTPStub.activate([.json(500, "{}")])
            let t = try await ClaudeOAuthManager.shared.validAccessToken(instanceId: other)
            XCTAssertEqual(t, "old-access", label)
            XCTAssertEqual(CharHTTPStub.captured.count, 0, "\(label): no refresh")
            CharHTTPStub.deactivate()
        }
    }

    func testClaudeConcurrentCallersShareOneRefresh() async throws {
        let id = newID("claude-flight")
        storeClaude(id, expiresIn: 10)
        CharHTTPStub.activate { _, _ in
            .http(status: 200, headers: ["Content-Type": "application/json"],
                  chunks: [Data(#"{"access_token":"flight","refresh_token":"r2","expires_in":3600}"#.utf8)], gap: 0.3)
        }
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<5 { group.addTask { try await ClaudeOAuthManager.shared.validAccessToken(instanceId: id) } }
            var out: [String] = []
            for try await t in group { out.append(t) }
            return out
        }
        XCTAssertEqual(tokens, Array(repeating: "flight", count: 5))
        XCTAssertEqual(CharHTTPStub.captured.count, 1)
    }

    func testClaudeRefreshFailureDeletesOnlyOnInvalidGrant() async {
        let fatal = newID("claude-fatal"), transient = newID("claude-transient")
        storeClaude(fatal, expiresIn: -10)
        CharHTTPStub.activate([.json(400, #"{"error":"invalid_grant","error_description":"Refresh token revoked"}"#)])
        var fatalError = ""
        do { _ = try await ClaudeOAuthManager.shared.validAccessToken(instanceId: fatal) } catch { fatalError = CharEvents.error(error) }
        CharHTTPStub.deactivate()
        XCTAssertNil(ProviderKeychainHelper.loadRawOAuthToken(instanceId: fatal), "revoked → deleted")

        storeClaude(transient, expiresIn: 100)
        CharHTTPStub.activate([.json(500, #"{"error":"server_error"}"#)])
        let kept = try? await ClaudeOAuthManager.shared.validAccessToken(instanceId: transient)
        CharHTTPStub.deactivate()
        XCTAssertEqual(kept, "old-access", "transient failure with a still-valid token keeps it")
        XCTAssertNotNil(ProviderKeychainHelper.loadRawOAuthToken(instanceId: transient))
        CharGolden.assertEqual(fatalError, #"""
            invalidAPIKey(Claude: Reconnect your account to continue.)
            """#, "oauth-claude-fatal-error")
    }

    // MARK: Codex (gap 6.16)

    private func jwt(_ claims: [String: Any]) -> String {
        func b64(_ d: Data) -> String {
            d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return "\(b64(Data(#"{"alg":"none"}"#.utf8))).\(b64(try! JSONSerialization.data(withJSONObject: claims))).sig"
    }

    func testCodexRefreshRequestAndAccountClaims() async throws {
        let top = newID("codex-top"), nested = newID("codex-nested")
        for id in [top, nested] {
            ProviderKeychainHelper.saveOAuthToken(CodexTokenStorage(accessToken: "old", refreshToken: "codex-refresh", idToken: nil,
                                                                 expireDate: Date().addingTimeInterval(299), lastRefresh: nil,
                                                                 accountId: "stored-acc", planType: "stored-plan"),
                                               instanceId: id)
        }
        let topToken = jwt(["chatgpt_account_id": "acc-top", "chatgpt_plan_type": "pro"])
        CharHTTPStub.activate([.json(200, #"{"access_token":"n1","expires_in":3600,"id_token":"\#(topToken)"}"#)])
        _ = try await CodexOAuthManager.shared.validAccessToken(instanceId: top)
        let post = CharHTTPStub.captured.first
        CharHTTPStub.deactivate()
        CharGolden.assertEqual("\(post?.method ?? "") \(post?.url ?? "")\n\(CharWire.headerLines(post?.headers ?? [:]).joined(separator: "\n"))\n\(CharWire.canonical(data: post?.body ?? Data()))",
                               #"""
                                   POST https://auth.openai.com/oauth/token
                                   content-length: 151
                                   content-type: application/json
                                   {"client_id":"app_EMoamEEZ73f0CkXaXp7hrann","grant_type":"refresh_token","refresh_token":"codex-refresh","scope":"openid profile email offline_access"}
                                   """#, "oauth-codex-refresh-request")
        XCTAssertEqual(CodexOAuthManager.shared.accountId(instanceId: top), "acc-top")
        XCTAssertEqual(CodexOAuthManager.shared.planType(instanceId: top), "pro")

        let nestedToken = jwt(["https://api.openai.com/auth": ["chatgpt_account_id": "acc-nested", "chatgpt_plan_type": "team"]])
        CharHTTPStub.activate([.json(200, #"{"access_token":"n2","refresh_token":"r2","expires_in":3600,"id_token":"\#(nestedToken)"}"#)])
        _ = try await CodexOAuthManager.shared.validAccessToken(instanceId: nested)
        CharHTTPStub.deactivate()
        // Decision D4 is open: claims only under the namespaced key are not read,
        // and the stored account is overwritten with nil.
        XCTAssertNil(CodexOAuthManager.shared.accountId(instanceId: nested))
        XCTAssertNil(CodexOAuthManager.shared.planType(instanceId: nested))
        XCTAssertEqual(ProviderKeychainHelper.loadOAuthToken(instanceId: nested, as: CodexTokenStorage.self)?.refreshToken, "r2")
    }

    // MARK: Kimi (gap 6.19)

    private var kimiClientID: String { KimiOAuthManager.shared.clientID }

    private func redactKimi(_ s: String) -> String {
        kimiClientID.isEmpty ? s : s.replacingOccurrences(of: kimiClientID, with: "<clientID>")
    }

    func testKimiRefreshRequestAndFailureClassification() async throws {
        let id = newID("kimi"), revoked = newID("kimi-revoked"), transient = newID("kimi-transient")
        for i in [id, revoked, transient] {
            ProviderKeychainHelper.saveOAuthToken(KimiTokenStorage(accessToken: "k-old", refreshToken: "k-refresh",
                                                                expireDate: Date().addingTimeInterval(i == transient ? 100 : 10),
                                                                deviceId: "dev-1", lastRefresh: nil), instanceId: i)
        }
        CharHTTPStub.activate([.json(200, #"{"access_token":"k-new","expires_in":900}"#)])
        let token = try await KimiOAuthManager.shared.validAccessToken(instanceId: id)
        let post = CharHTTPStub.captured.first
        CharHTTPStub.deactivate()
        XCTAssertEqual(token, "k-new")
        CharGolden.assertEqual(redactKimi("\(post?.method ?? "") \(post?.url ?? "")\n\(CharWire.headerLines(post?.headers ?? [:]).joined(separator: "\n"))\n\(CharWire.sortedForm(post?.bodyText ?? ""))"),
                               #"""
                                   POST https://auth.kimi.com/api/oauth/token
                                   content-length: 95
                                   content-type: application/x-www-form-urlencoded
                                   client_id=<clientID>&grant_type=refresh_token&refresh_token=k-refresh
                                   """#, "oauth-kimi-refresh-request")
        let stored = ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: KimiTokenStorage.self)
        XCTAssertEqual(stored?.deviceId, "dev-1")
        XCTAssertEqual(stored?.refreshToken, "k-refresh")

        CharHTTPStub.activate([.json(400, #"{"error":"invalid_grant"}"#)])
        _ = try? await KimiOAuthManager.shared.validAccessToken(instanceId: revoked)
        CharHTTPStub.deactivate()
        XCTAssertNil(ProviderKeychainHelper.loadRawOAuthToken(instanceId: revoked))

        CharHTTPStub.activate([.json(400, #"{"error":"server_error"}"#)])
        let kept = try? await KimiOAuthManager.shared.validAccessToken(instanceId: transient)
        CharHTTPStub.deactivate()
        XCTAssertEqual(kept, "k-old")
        XCTAssertNotNil(ProviderKeychainHelper.loadRawOAuthToken(instanceId: transient))
    }

    func testKimiDeviceLogin() async throws {
        let id = newID("kimi-login")
        guard KimiOAuthManager.shared.isLoginAvailable else {
            do {
                try await KimiOAuthManager.shared.login(instanceId: id, present: { _ in })
                XCTFail("login without a client id must throw")
            } catch {
                XCTAssertEqual(CharEvents.error(error), "invalidAPIKey(Kimi: OAuth client ID not configured — login unavailable)")
            }
            return
        }
        // The responder runs under the stub's lock: count with the index it is given.
        CharHTTPStub.activate { request, index in
            if request.url.hasSuffix("/device_authorization") {
                return .json(200, #"{"device_code":"DC","user_code":"UC-1","verification_uri":"https://kimi.example/device","verification_uri_complete":"https://kimi.example/device?c=UC-1","expires_in":30,"interval":1}"#)
            }
            return index < 2
                ? .json(400, #"{"error":"authorization_pending"}"#)
                : .json(200, #"{"access_token":"kimi-a","refresh_token":"kimi-r","expires_in":900}"#)
        }
        var shown: KimiOAuthManager.DeviceLoginPresentation?
        try await KimiOAuthManager.shared.login(instanceId: id, present: { shown = $0 })
        let calls = CharHTTPStub.captured
        CharHTTPStub.deactivate()
        XCTAssertEqual(shown?.userCode, "UC-1")
        XCTAssertEqual(shown?.verificationURL, "https://kimi.example/device?c=UC-1")
        CharGolden.assertEqual(redactKimi(calls.map { "\($0.url)\n\(CharWire.sortedForm($0.bodyText))" }.joined(separator: "\n")), #"""
            https://auth.kimi.com/api/oauth/device_authorization
            client_id=<clientID>
            https://auth.kimi.com/api/oauth/token
            client_id=<clientID>&device_code=DC&grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code
            https://auth.kimi.com/api/oauth/token
            client_id=<clientID>&device_code=DC&grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code
            """#, "oauth-kimi-login-calls")
        let stored = ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: KimiTokenStorage.self)
        XCTAssertEqual(stored?.accessToken, "kimi-a")
        XCTAssertEqual(stored?.deviceId.count, 36, "a fresh UUID device id")
    }
}
