import XCTest
@testable import Senko

@MainActor
final class ConnectedServicesSettingsTests: XCTestCase {
    private func oauthDraft() -> MCPDraft {
        var draft = MCPDraft(server: nil)
        draft.name = " fixture "
        draft.url = " https://example.invalid/mcp "
        draft.authMode = .oauthStatic
        draft.oauthClientId = " client "
        draft.oauthClientSecret = " fixture-secret-with-spaces "
        draft.oauthAuthEndpoint = " https://example.invalid/authorize "
        draft.oauthTokenEndpoint = " https://example.invalid/token "
        return draft
    }

    func testSTDIOConversionPreservesArgumentTabsAndValueBytes() {
        var draft = MCPDraft(server: nil)
        draft.name = " fixture "
        draft.transport = .stdio
        draft.command = " fixture-command "
        draft.argsText = " one\ttwo  three "
        draft.env = [
            .init(key: " ", value: "ignored"),
            .init(key: " A ", value: "first"),
            .init(key: "A", value: " last=with:separators ")
        ]
        draft.url = "https://example.invalid/unused"
        draft.note = " \n "
        let config = draft.config()
        XCTAssertEqual(config.id, "fixture")
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.command, "fixture-command")
        XCTAssertEqual(config.args, ["one\ttwo", "three"])
        XCTAssertEqual(config.env, ["A": " last=with:separators "])
        XCTAssertNil(config.url)
        XCTAssertNil(config.note)
        for (text, expected) in [("", nil), ("invalid", nil), ("0", 0), (" 45 ", 45)] as [(String, Int?)] {
            draft.startupTimeoutText = text
            XCTAssertEqual(draft.config().startupTimeoutSeconds, expected)
        }
        draft.argsText = " "
        draft.env = []
        XCTAssertNil(draft.config().args)
        XCTAssertNil(draft.config().env)
    }

    func testEditingPreservesIdentityAndEnabledWhileOwnerControlsTimestamps() {
        let original = MCPServerConfig(id: "fixed", enabled: false, createdAt: 123,
                                       updatedAt: 456, url: "https://example.invalid/mcp")
        var draft = MCPDraft(server: original)
        XCTAssertEqual(draft.transport, .http)
        draft.name = "changed"
        draft.transport = .sse
        draft.headers = [.init(key: " X-Test ", value: " a:b ")]
        let config = draft.config()
        XCTAssertEqual(config.id, "fixed")
        XCTAssertFalse(config.enabled)
        XCTAssertNil(config.createdAt)
        XCTAssertNil(config.updatedAt)
        XCTAssertNil(config.command)
        XCTAssertEqual(config.headers, ["X-Test": " a:b "])
        XCTAssertEqual(MCPDraft(server: config).transport, .http)
    }

    func testOAuthSavePersistsBeforeRawSecretAndBridgeWithoutEncodingSecret() throws {
        let draft = oauthDraft()
        var events: [String] = []
        draft.save(
            persist: { config in
                events.append("persist")
                XCTAssertEqual(config.oauth?.clientId, "client")
                XCTAssertEqual(config.url, "https://example.invalid/mcp")
            },
            secret: { value, id in
                events.append("secret")
                XCTAssertEqual(value, draft.oauthClientSecret)
                XCTAssertEqual(id, "fixture")
            },
            bridge: { id, oauth in
                events.append("bridge")
                XCTAssertEqual(id, "fixture")
                XCTAssertEqual(oauth.tokenEndpoint, "https://example.invalid/token")
            }
        )
        XCTAssertEqual(events, ["persist", "secret", "bridge"])
        let encoded = try JSONEncoder().encode(draft.config())
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(draft.oauthClientSecret))
    }

    func testAuthorizePersistsBeforeSecretAndPropagatesCancellation() async {
        let draft = oauthDraft()
        var events: [String] = []
        do {
            try await draft.authorize(
                persist: { _ in events.append("persist") },
                secret: { value, _ in
                    events.append("secret")
                    XCTAssertEqual(value, " fixture-secret-with-spaces ")
                },
                authorize: { id, oauth in
                    events.append("authorize")
                    XCTAssertEqual(id, "fixture")
                    XCTAssertEqual(oauth.clientId, "client")
                    throw CancellationError()
                }
            )
            XCTFail("Cancellation must propagate to the presentation owner")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(events, ["persist", "secret", "authorize"])
        XCTAssertEqual(draft.oauthClientSecret, " fixture-secret-with-spaces ")
    }

    func testSwitchingStaticOAuthToSTDIOWritesSecretWithoutBridge() {
        var draft = oauthDraft()
        draft.transport = .stdio
        draft.command = "fixture-command"
        var events: [String] = []
        draft.save(
            persist: { config in
                events.append("persist")
                XCTAssertNil(config.oauth)
            },
            secret: { value, _ in
                events.append("secret")
                XCTAssertEqual(value, draft.oauthClientSecret)
            },
            bridge: { _, _ in XCTFail("STDIO does not refresh an OAuth bridge") }
        )
        XCTAssertEqual(events, ["persist", "secret"])
    }

    func testReferencesRespectExistingWhitespaceAndURLConcatenation() {
        XCTAssertEqual(MCPDraft.appendingReference("TOKEN", to: "Bearer"), "Bearer $$TOKEN")
        XCTAssertEqual(MCPDraft.appendingReference("TOKEN", to: "Bearer\t"), "Bearer\t$$TOKEN")
        XCTAssertEqual(MCPDraft.appendingReference("TOKEN", to: ""), "$$TOKEN")
        XCTAssertEqual(
            MCPDraft.appendingReference("TOKEN", to: "https://example.invalid/", separator: ""),
            "https://example.invalid/$$TOKEN"
        )
    }

    func testImportOnlyCommitsCurrentNonemptyPreviewAndRetainsInvalidText() {
        enum FixtureError: LocalizedError {
            case invalid
            var errorDescription: String? { "Fixture parse error" }
        }
        var draft = MCPImportDraft()
        let fixture = MCPServerConfig(id: "fixture", enabled: false, url: "https://example.invalid/mcp")
        var commits: [[MCPServerConfig]] = []
        draft.text = "valid-fixture"
        draft.parse { text in
            XCTAssertEqual(text, "valid-fixture")
            return [fixture]
        }
        XCTAssertEqual(draft.parsed.map(\.id), ["fixture"])
        XCTAssertTrue(draft.commit { commits.append($0) })
        XCTAssertEqual(commits.count, 1)
        draft.text = "invalid-fixture"
        XCTAssertTrue(draft.parsed.isEmpty)
        XCTAssertNil(draft.errorMessage)
        XCTAssertFalse(draft.commit { commits.append($0) })
        draft.parse { _ in throw FixtureError.invalid }
        XCTAssertEqual(draft.text, "invalid-fixture")
        XCTAssertEqual(draft.errorMessage, "Fixture parse error")
        XCTAssertFalse(draft.commit { commits.append($0) })
        draft.text = "{}"
        draft.parse { _ in [] }
        XCTAssertFalse(draft.commit { commits.append($0) })
        XCTAssertEqual(commits.count, 1)
    }
}
