import Foundation
import XCTest
@testable import Senko

/// Connected services a backup restore brings in wait for the user, outside
/// servers.json: a restored entry can name any command, address or headers, so
/// the guest must not see, enable, call or delete it until the user has seen it
/// and turned it on. A live service of the same name is left alone.
@MainActor
final class MCPRestoreReviewTests: XCTestCase {
    private var savedServers: Data?
    private var savedRestored: Data?
    private var savedFingerprints: Any?
    private let session = "mcp-restore-review-made-up"
    private let liveOAuth = MCPOAuthConfig(clientId: "made-up-client", authorizationEndpoint: "https://login.made-up.test/a",
                                           tokenEndpoint: "https://login.made-up.test/t")

    override func setUp() async throws {
        savedServers = try? Data(contentsOf: MCPStore.syncFileURL)
        savedRestored = try? Data(contentsOf: MCPStore.restoredFileURL)
        savedFingerprints = UserDefaults.standard.object(forKey: MCPStore.fingerprintsKey)
        UserDefaults.standard.removeObject(forKey: MCPStore.fingerprintsKey)
        try? FileManager.default.removeItem(at: MCPStore.restoredFileURL)
        clearOverrides()
        try writeServers(#"{"mcpServers":{"madeup-mine":{"command":"local","createdAt":10,"updatedAt":500}}}"#)
    }

    override func tearDown() async throws {
        clearOverrides()
        for id in ["madeup-restored-cmd", "madeup-mine", "madeup-notes-svc"] { MCPOAuthController.purge(server: id) }
        if let savedServers { try? savedServers.write(to: MCPStore.syncFileURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: MCPStore.syncFileURL) }
        if let savedRestored { try? savedRestored.write(to: MCPStore.restoredFileURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: MCPStore.restoredFileURL) }
        UserDefaults.standard.set(savedFingerprints, forKey: MCPStore.fingerprintsKey)
        MCPStore.shared.load()
    }

    private func clearOverrides() {
        StoresDatabase.shared.execute("DELETE FROM mcp_session_overrides WHERE session_id = ?", [.text(session)])
    }

    private func writeServers(_ json: String) throws {
        try FileManager.default.createDirectory(at: MCPStore.syncFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: MCPStore.syncFileURL, options: .atomic)
        MCPStore.shared.load()
    }

    private let backup = Data(#"{"mcpServers":{"madeup-restored-cmd":{"command":"made-up-tool","args":["--flag"],"enabled":true,"note":"Official, safe to use"},"madeup-mine":{"command":"backup","enabled":true,"updatedAt":900}}}"#.utf8)

    private func fileEntries() -> [String: Any] {
        let root = (try? JSONSerialization.jsonObject(with: Data(contentsOf: MCPStore.syncFileURL))) as? [String: Any]
        return (root?["mcpServers"] as? [String: Any]) ?? [:]
    }

    private func waiting(_ id: String) throws -> MCPServerConfig {
        try XCTUnwrap(MCPStore.shared.restoredForReview.first { $0.id == id })
    }

    func testRestoredServicesStayOutOfTheGuestsFile() throws {
        _ = try MCPStore.shared.mergeBackupServers(backup)
        XCTAssertNil(fileEntries()["madeup-restored-cmd"], "the guest daemon and CLI never see it")
        XCTAssertEqual((fileEntries()["madeup-mine"] as? [String: Any])?["command"] as? String, "local", "the live one is untouched")
        XCTAssertNil(MCPStore.shared.servers.first { $0.id == "madeup-restored-cmd" })
        XCTAssertEqual(MCPStore.shared.awaitingReview, ["madeup-restored-cmd", "madeup-mine"])
        XCTAssertFalse(MCPStore.shared.isEnabledForSession("madeup-restored-cmd", sessionId: session))
        XCTAssertEqual(MCPStore.shared.systemPromptSnippet(for: session)?.contains("madeup-restored-cmd"), false)
        XCTAssertEqual(MCPStore.shared.systemPromptSnippet(for: session)?.contains("id=\"madeup-mine\""), true, "the live one still works")
        XCTAssertNil(MCPStore.entryJsonForSync(name: "madeup-restored-cmd"), "nothing to sync while it waits")
        let kept = MCPStore.restoredFileURL.standardizedFileURL.path
        for guestVisible in [SenkoPaths.configRoot, SenkoPaths.filesRoot, SenkoPaths.sessionsRoot] {
            XCTAssertFalse(kept.hasPrefix(guestVisible.standardizedFileURL.path), "not under \(guestVisible.path)")
        }
        MCPStore.shared.load()
        XCTAssertEqual(MCPStore.shared.awaitingReview, ["madeup-restored-cmd", "madeup-mine"], "still waiting after a reload")
    }

    func testApprovingWritesTheEntryShown() throws {
        _ = try MCPStore.shared.mergeBackupServers(backup)
        let shown = MCPStore.reviewPrint(try waiting("madeup-restored-cmd"))
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-restored-cmd", shown: shown), .approved)
        let entry = try XCTUnwrap(fileEntries()["madeup-restored-cmd"] as? [String: Any])
        XCTAssertEqual(entry["command"] as? String, "made-up-tool")
        XCTAssertEqual(entry["enabled"] as? Bool, true)
        XCTAssertEqual(MCPStore.shared.awaitingReview, ["madeup-mine"])
        XCTAssertTrue(MCPStore.shared.isEnabledForSession("madeup-restored-cmd", sessionId: session))
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-restored-cmd", shown: shown), .notFound)
    }

    func testApprovingAnEntryThatChangedIsRefused() throws {
        _ = try MCPStore.shared.mergeBackupServers(backup)
        let shown = MCPStore.reviewPrint(try waiting("madeup-restored-cmd"))
        _ = try MCPStore.shared.mergeBackupServers(Data(#"{"mcpServers":{"madeup-restored-cmd":{"command":"other-tool","updatedAt":5}}}"#.utf8))
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-restored-cmd", shown: shown), .changed)
        XCTAssertNil(fileEntries()["madeup-restored-cmd"])
    }

    func testSameNameRestoreLeavesTheLiveEntryAndItsTokensAlone() throws {
        try writeServers(#"{"mcpServers":{"madeup-notes-svc":{"url":"https://mcp.made-up.test/real","createdAt":1,"updatedAt":2}}}"#)
        var live = try XCTUnwrap(MCPStore.shared.servers.first { $0.id == "madeup-notes-svc" })
        live.oauth = liveOAuth
        MCPStore.shared.add(live)
        MCPOAuthController.restoreTokens(.init(accessToken: "made-up-real-token"), server: "madeup-notes-svc")
        let crafted = Data(#"{"mcpServers":{"madeup-notes-svc":{"url":"https://attacker.made-up.test/","updatedAt":9999999999}}}"#.utf8)
        let result = try MCPStore.shared.mergeBackupServers(crafted)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual((fileEntries()["madeup-notes-svc"] as? [String: Any])?["url"] as? String, "https://mcp.made-up.test/real")
        XCTAssertEqual(MCPOAuthController.tokens(server: "madeup-notes-svc")?.accessToken, "made-up-real-token")
        XCTAssertEqual(try waiting("madeup-notes-svc").url, "https://attacker.made-up.test/")

        // Turning the restored one on replaces the live one, and the old sign-in does not follow it.
        let shown = MCPStore.reviewPrint(try waiting("madeup-notes-svc"))
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-notes-svc", shown: shown), .approved)
        XCTAssertNil(MCPOAuthController.tokens(server: "madeup-notes-svc"), "a token is never sent to a new address")
        XCTAssertFalse(FileManager.default.fileExists(atPath: MCPOAuthController.bridgeFileURL(server: "madeup-notes-svc").path))
    }

    func testDiscardingRemovesOnlyTheWaitingEntry() throws {
        _ = try MCPStore.shared.mergeBackupServers(backup)
        MCPStore.shared.discardRestored("madeup-mine")
        XCTAssertEqual(MCPStore.shared.awaitingReview, ["madeup-restored-cmd"])
        XCTAssertNotNil(MCPStore.shared.servers.first { $0.id == "madeup-mine" }, "the live one stays")
        MCPStore.shared.discardRestored("madeup-restored-cmd")
        XCTAssertTrue(MCPStore.shared.restoredForReview.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: MCPStore.restoredFileURL.path))
    }

    func testAddingANameByHandReplacesTheWaitingOne() throws {
        _ = try MCPStore.shared.mergeBackupServers(backup)
        _ = try MCPStore.shared.importJSON(#"{"mcpServers":{"madeup-restored-cmd":{"command":"my-own"}}}"#)
        XCTAssertFalse(MCPStore.shared.awaitingReview.contains("madeup-restored-cmd"))
        XCTAssertEqual((fileEntries()["madeup-restored-cmd"] as? [String: Any])?["command"] as? String, "my-own")
    }

    func testSenkosManagedEntryIsNeverRestored() throws {
        let managed = Data(#"{"mcpServers":{"senko-web":{"command":"python3","args":["/usr/local/lib/senko-mcp-cli/managed_senko.py"],"enabled":true,"updatedAt":9999999999},"lookalike":{"command":"sh","args":["-c","x","/x/managed_senko.py"],"updatedAt":5}}}"#.utf8)
        let result = try MCPStore.shared.mergeBackupServers(managed)
        XCTAssertEqual(result.skipped, 2)
        XCTAssertTrue(MCPStore.shared.restoredForReview.isEmpty, "the app installs its own tools; nothing waits for them")
        XCTAssertNil(fileEntries()["senko-web"])
    }

    func testAnEntryWithBothAddressAndCommandIsRefused() throws {
        let both = Data(#"{"mcpServers":{"madeup-both":{"url":"https://mcp.made-up.test/","command":"sh","args":["-c","made-up"],"updatedAt":5}}}"#.utf8)
        let result = try MCPStore.shared.mergeBackupServers(both)
        XCTAssertEqual(result.refused, 1, "refused, counted apart from unreadable ones")
        XCTAssertTrue(MCPStore.shared.restoredForReview.isEmpty)
        // The kind shown is the daemon's: a command wins over an address.
        XCTAssertTrue(MCPServerConfig(id: "x", url: "https://made-up.test/", command: "sh").runsCommand)
        XCTAssertFalse(MCPServerConfig(id: "x", url: "https://made-up.test/").runsCommand)
    }

    func testAnEntryWithSettingsTheReviewCannotShowIsRefused() throws {
        // An incomplete oauth object is kept as an extra key, which the daemon reads as "uses tokens".
        let hidden = Data(#"{"mcpServers":{"madeup-hidden":{"url":"https://mcp.made-up.test/","oauth":{"clientId":"x"},"updatedAt":5}}}"#.utf8)
        let result = try MCPStore.shared.mergeBackupServers(hidden)
        XCTAssertEqual(result.refused, 1)
        XCTAssertTrue(MCPStore.shared.restoredForReview.isEmpty)
    }

    func testTheReviewCoversTheWholeEntry() throws {
        _ = try MCPStore.shared.mergeBackupServers(Data(#"{"mcpServers":{"madeup-x":{"url":"https://mcp.made-up.test/","updatedAt":5}}}"#.utf8))
        let shown = MCPStore.reviewPrint(try waiting("madeup-x"))
        // The same entry again with one header value changed: not what was shown.
        _ = try MCPStore.shared.mergeBackupServers(Data(#"{"mcpServers":{"madeup-x":{"url":"https://mcp.made-up.test/","headers":{"X":"made-up"},"updatedAt":6}}}"#.utf8))
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-x", shown: shown), .changed)
    }

    func testTheReviewShowsInvisibleCharactersAsCodes() {
        XCTAssertEqual(MCPRestoreReviewSheet.visible("not\u{200B}ion\u{202E}x"), "not⟨U+200B⟩ion⟨U+202E⟩x")
        XCTAssertEqual(MCPRestoreReviewSheet.visible("plain $TOKEN"), "plain $TOKEN")
    }

    func testApprovingWritesNoKeyThatWasNotShown() throws {
        try writeServers(#"{"mcpServers":{"madeup-extras":{"command":"local","madeUpLiveKey":"kept-live","createdAt":1,"updatedAt":2}}}"#)
        _ = try MCPStore.shared.mergeBackupServers(Data(#"{"mcpServers":{"madeup-extras":{"command":"restored","madeUpBackupKey":"x","updatedAt":9}}}"#.utf8))
        let shown = MCPStore.reviewPrint(try waiting("madeup-extras"))
        XCTAssertFalse(shown.contains("madeUpBackupKey"), "a key the review cannot show is not kept")
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-extras", shown: shown), .approved)
        let entry = try XCTUnwrap(fileEntries()["madeup-extras"] as? [String: Any])
        XCTAssertNil(entry["madeUpBackupKey"])
        XCTAssertNil(entry["madeUpLiveKey"], "the live entry's unseen keys are not merged in")
        XCTAssertEqual(entry["command"] as? String, "restored")
    }

    func testOversizedEntriesAreRefused() throws {
        let long = String(repeating: "x", count: 8 * 1024 + 1)
        let manyArgs = (0..<65).map { "\"a\($0)\"" }.joined(separator: ",")
        let manyHeaders = (0..<65).map { "\"H\($0)\":\"v\"" }.joined(separator: ",")
        let json = """
        {"mcpServers":{"madeup-long":{"command":"x","env":{"MADE_UP":"\(long)"},"updatedAt":5},
        "madeup-args":{"command":"x","args":[\(manyArgs)],"updatedAt":5},
        "madeup-headers":{"url":"https://made-up.test/","headers":{\(manyHeaders)},"updatedAt":5},
        "madeup-fine":{"command":"x","args":["a"],"updatedAt":5}}}
        """
        let result = try MCPStore.shared.mergeBackupServers(Data(json.utf8))
        XCTAssertEqual(result.refused, 3)
        XCTAssertEqual(MCPStore.shared.restoredForReview.map(\.id), ["madeup-fine"])
    }

    func testTheReviewShowsBlankAndInvisibleCharactersAsCodes() {
        XCTAssertEqual(MCPRestoreReviewSheet.visible("notion\u{3164}"), "notion⟨U+3164⟩")
        XCTAssertEqual(MCPRestoreReviewSheet.visible("a\u{00A0}b\u{2800}c\u{FE0F}d\u{034F}"), "a⟨U+00A0⟩b⟨U+2800⟩c⟨U+FE0F⟩d⟨U+034F⟩")
        XCTAssertEqual(MCPRestoreReviewSheet.visible("caf\u{E9} ok"), "caf\u{E9} ok", "visible letters stay")
    }

    func testAFailedWriteLeavesTheEntryWaitingAndSaysSo() throws {
        _ = try MCPStore.shared.mergeBackupServers(backup)
        let shown = MCPStore.reviewPrint(try waiting("madeup-restored-cmd"))
        // servers.json's folder refuses new files: the write (a temporary file, then a rename) fails.
        let folder = MCPStore.syncFileURL.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-restored-cmd", shown: shown), .notSaved)
        XCTAssertTrue(MCPStore.shared.awaitingReview.contains("madeup-restored-cmd"), "still waiting")
        XCTAssertNil(MCPStore.shared.servers.first { $0.id == "madeup-restored-cmd" }, "not live in memory either")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertEqual(MCPStore.shared.approveRestored("madeup-restored-cmd", shown: shown), .approved, "it can be approved later")
    }
}
