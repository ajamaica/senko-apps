import Foundation
import XCTest
@testable import Senko

/// Pins `servers.json` (shared with the guest `senko-mcp-cli`), the paste
/// import mapping, single-server export, and where MCP OAuth secrets live in
/// the Keychain (session-stores spec §4.1, §4.2, §4.6).
@MainActor
final class MCPStoreCharacterizationTests: XCTestCase {

    private var saved: Data?
    private var file: URL { MCPStore.syncFileURL }
    private let service = "com.usesenko.app.mcp-oauth"

    override func setUp() async throws {
        saved = try? Data(contentsOf: file)
    }

    override func tearDown() async throws {
        if let saved { try? saved.write(to: file, options: .atomic) } else { try? FileManager.default.removeItem(at: file) }
        MCPStore.shared.load()
        for s in ["char-oauth", "char-oauth-2"] {
            CharKeychain.delete(service: service, account: "\(s)#secret")
            CharKeychain.delete(service: service, account: "\(s)#tokens")
        }
    }

    private func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: file, options: .atomic)
        MCPStore.shared.load()
    }

    func testFileLocation() {
        XCTAssertEqual(file.path, SenkoPaths.mcpServers.appendingPathComponent("servers.json").path)
        XCTAssertTrue(file.path.contains("/SenkoConfig/"), "never in the Files-visible folder: \(file.path)")
    }

    func testSaveIsPrettySortedUnescapedAndKnownFieldsRoundTrip() throws {
        try write("""
            {"mcpServers":{
              "b-http":{"url":"https://mcp.example.com/sse","headers":{"Authorization":"Bearer $$TOKEN"},
                        "enabled":false,"note":"n/a","createdAt":1700000000,"updatedAt":1700000100,
                        "oauth":{"mode":"static","clientId":"cid","authorizationEndpoint":"https://a/auth",
                                 "tokenEndpoint":"https://a/token","scopes":"read write"}},
              "A-stdio":{"command":"python3","args":["/x/y.py","--flag"],"env":{"K":"$$V"},
                         "startupTimeoutSeconds":90,"createdAt":1700000200,"updatedAt":1700000300}
            }}
            """)
        XCTAssertEqual(MCPStore.shared.servers.map(\.id), ["A-stdio", "b-http"], "case-insensitive name sort")
        MCPStore.shared.save()
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(text, """
            {
              "mcpServers" : {
                "A-stdio" : {
                  "args" : [
                    "/x/y.py",
                    "--flag"
                  ],
                  "command" : "python3",
                  "createdAt" : 1700000200,
                  "enabled" : true,
                  "env" : {
                    "K" : "$$V"
                  },
                  "startupTimeoutSeconds" : 90,
                  "updatedAt" : 1700000300
                },
                "b-http" : {
                  "createdAt" : 1700000000,
                  "enabled" : false,
                  "headers" : {
                    "Authorization" : "Bearer $$TOKEN"
                  },
                  "note" : "n/a",
                  "oauth" : {
                    "authorizationEndpoint" : "https://a/auth",
                    "clientId" : "cid",
                    "mode" : "static",
                    "scopes" : "read write",
                    "tokenEndpoint" : "https://a/token"
                  },
                  "updatedAt" : 1700000100,
                  "url" : "https://mcp.example.com/sse"
                }
              }
            }
            """)
    }

    /// Keys the app does not model (the guest CLI or another tool may have
    /// written them) survive an app rewrite, at the entry and at the root.
    /// Changed in the clean-room rewrite: they used to be dropped.
    func testUnknownEntryKeysArePreservedOnRewrite() throws {
        try write(#"{"mcpServers":{"x":{"command":"node","createdAt":1,"updatedAt":2,"x-custom":{"a":1},"disabled":true}},"topLevelExtra":true}"#)
        MCPStore.shared.save()
        let root = CharJSON.object(try Data(contentsOf: file))
        XCTAssertEqual(CharJSON.sortedKeys(root), ["mcpServers", "topLevelExtra"])
        XCTAssertEqual(root?["topLevelExtra"] as? Bool, true)
        let entry = (root?["mcpServers"] as? [String: Any])?["x"] as? [String: Any]
        XCTAssertEqual(CharJSON.sortedKeys(entry), ["command", "createdAt", "disabled", "enabled", "updatedAt", "x-custom"])
        XCTAssertEqual(entry?["x-custom"] as? [String: Int], ["a": 1])
        XCTAssertEqual(entry?["enabled"] as? Bool, true, "`disabled` is only mapped by the paste importer")
    }

    func testTolerantReadAndCreatedAtBackfill() throws {
        let before = Date().timeIntervalSince1970
        try write(#"{"mcpServers":{"good":{"command":"node"},"bad":{"args":"not-an-array"},"ok2":{"url":"https://x"}}}"#)
        XCTAssertEqual(MCPStore.shared.servers.map(\.id), ["good", "ok2"])
        let good = MCPStore.shared.servers.first { $0.id == "good" }
        XCTAssertEqual(good?.enabled, true)
        XCTAssertGreaterThanOrEqual(good?.createdAt ?? 0, before.rounded(.down))
        let onDisk = CharJSON.object(try Data(contentsOf: file))?["mcpServers"] as? [String: Any]
        XCTAssertNotNil((onDisk?["good"] as? [String: Any])?["createdAt"], "backfilled createdAt is saved")

        try write("[1,2,3]")
        XCTAssertEqual(MCPStore.shared.servers.count, 0)
    }

    func testAddStampsClocksAndKeepsCreatedAt() throws {
        try write(#"{"mcpServers":{}}"#)
        var s = MCPServerConfig(id: "char-add", note: nil, enabled: true, createdAt: 1000, updatedAt: nil,
                                url: nil, headers: nil, oauth: nil, command: "node", args: ["a"], env: nil,
                                startupTimeoutSeconds: nil)
        MCPStore.shared.add(s)
        let first = MCPStore.shared.servers.first { $0.id == "char-add" }
        XCTAssertEqual(first?.createdAt, 1000)
        XCTAssertEqual(first?.updatedAt ?? 0, Date().timeIntervalSince1970, accuracy: 30)
        s.createdAt = 5000
        s.note = "changed"
        MCPStore.shared.update(s)
        XCTAssertEqual(MCPStore.shared.servers.first { $0.id == "char-add" }?.createdAt, 1000)
    }

    func testPasteImportShapesAndMapping() throws {
        let claude = try MCPStore.shared.parseImport("""
            {"mcpServers":{"fs":{"command":"npx","args":["-y","x"],"disabled":true,"startup_timeout_sec":"45"}}}
            """)
        XCTAssertEqual(claude.map(\.id), ["fs"])
        XCTAssertEqual(claude.first?.enabled, false)
        XCTAssertEqual(claude.first?.startupTimeoutSeconds, 45)

        let single = try MCPStore.shared.parseImport(#"{"name":"solo","url":"https://s","handshakeTimeout":12}"#)
        XCTAssertEqual(single.map(\.id), ["solo"])
        XCTAssertEqual(single.first?.startupTimeoutSeconds, 12)

        let bare = try MCPStore.shared.parseImport(#"{"one":{"command":"a"},"two":{"url":"https://b"},"skip":{"x":1}}"#)
        XCTAssertEqual(Set(bare.map(\.id)), ["one", "two"])

        for bad in ["", "   ", "{not json", #"{"nothing":"here"}"#] {
            XCTAssertThrowsError(try MCPStore.shared.parseImport(bad), bad)
        }
    }

    func testExportOmitsClocks() throws {
        let s = MCPServerConfig(id: "exp", note: "n", enabled: true, createdAt: 1, updatedAt: 2, url: "https://e/x",
                                headers: ["H": "v"], oauth: nil, command: nil, args: nil, env: nil,
                                startupTimeoutSeconds: nil)
        let json = try XCTUnwrap(MCPStore.shared.exportServerJSON(s))
        let root = CharJSON.object(json)
        let entry = (root?["mcpServers"] as? [String: Any])?["exp"] as? [String: Any]
        XCTAssertEqual(CharJSON.sortedKeys(root), ["mcpServers"])
        XCTAssertNil(entry?["createdAt"])
        XCTAssertNil(entry?["updatedAt"])
        XCTAssertEqual(entry?["url"] as? String, "https://e/x")
        XCTAssertEqual(entry?["headers"] as? [String: String], ["H": "v"])
    }

    // MARK: - Keychain naming

    func testClientSecretKeychainItem() throws {
        MCPOAuthController.setClientSecret("  s3cret \n", server: "char-oauth")
        let data = CharKeychain.data(service: service, account: "char-oauth#secret", synchronizable: false)
        XCTAssertEqual(data.flatMap { String(data: $0, encoding: .utf8) }, "s3cret")
        XCTAssertNil(CharKeychain.data(service: service, account: "char-oauth#secret", synchronizable: true),
                     "never synchronizable")
        let attrs = CharKeychain.attributes(service: service, account: "char-oauth#secret")
        XCTAssertEqual(attrs?[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        MCPOAuthController.setClientSecret("   ", server: "char-oauth")
        XCTAssertNil(CharKeychain.data(service: service, account: "char-oauth#secret"), "empty secret deletes")
    }

    func testTokensKeychainItemJSON() throws {
        MCPOAuthController.restoreTokens(.init(accessToken: "at", refreshToken: "rt", expiresAt: 1_700_000_000),
                                         server: "char-oauth")
        let data = try XCTUnwrap(CharKeychain.data(service: service, account: "char-oauth#tokens"))
        let obj = CharJSON.object(data)
        XCTAssertEqual(CharJSON.sortedKeys(obj), ["accessToken", "expiresAt", "refreshToken"])
        XCTAssertEqual(obj?["accessToken"] as? String, "at")
        XCTAssertEqual(obj?["expiresAt"] as? Double, 1_700_000_000)
        XCTAssertTrue(MCPOAuthController.isAuthorized(server: "char-oauth"))

        // A blob written by another build decodes as long as it has these keys.
        let foreign = Data(#"{"accessToken":"x","expiresAt":0}"#.utf8)
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: "char-oauth-2#tokens", kSecValueData as String: foreign]
        SecItemAdd(add as CFDictionary, nil)
        XCTAssertEqual(MCPOAuthController.tokens(server: "char-oauth-2")?.accessToken, "x")
        XCTAssertNil(MCPOAuthController.tokens(server: "char-oauth-2")?.refreshToken)

        MCPOAuthController.setClientSecret("keep", server: "char-oauth")
        MCPOAuthController.signOut(server: "char-oauth")
        XCTAssertNil(CharKeychain.data(service: service, account: "char-oauth#tokens"))
        XCTAssertNotNil(CharKeychain.data(service: service, account: "char-oauth#secret"), "sign-out keeps the secret")
        MCPOAuthController.purge(server: "char-oauth")
        XCTAssertNil(CharKeychain.data(service: service, account: "char-oauth#secret"))
    }

    func testBridgeFileLocationAndOAuthConstants() {
        XCTAssertEqual(MCPOAuthController.bridgeFileURL(server: "my server").path,
                       SenkoPaths.mcpServers.appendingPathComponent("oauth/my server.json").path)
        XCTAssertEqual(MCPOAuthController.loopbackPort, 54546)
        XCTAssertEqual(MCPOAuthController.defaultRedirectURI, "http://localhost:54546/callback")
        XCTAssertEqual(MCPOAuthController.canonicalResourceURI("https://mcp.example.com/api//#frag"),
                       "https://mcp.example.com/api")
        XCTAssertNil(MCPOAuthController.canonicalResourceURI("not a url"))
        XCTAssertNil(MCPOAuthController.canonicalResourceURI(""))
    }
}
