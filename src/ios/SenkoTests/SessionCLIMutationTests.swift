import Foundation
import XCTest
@testable import Senko

@MainActor
final class SessionCLIMutationTests: XCTestCase {
    private var h: AgentLoopHarness!
    private var scratch: URL!

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        ViewModelCache.shared.cacheDraft(h.vm, sessionId: h.sid)
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("session-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        h.vm.promptQueue = []
        h.vm.cancel()
        h.providers.forEach { $0.releaseStalls() }
        _ = await h.waitUntil(timeout: 5) { !self.h.vm.isProcessing }
        ViewModelCache.shared.remove(sessionId: h.sid)
        await h.stop()
        try? FileManager.default.removeItem(at: scratch)
        h = nil
    }

    private func file(_ name: String, text: String) throws -> URL {
        let path = scratch.appendingPathComponent(name)
        try Data(text.utf8).write(to: path)
        return path
    }

    private func draft() throws -> InputAttachment {
        let chip = InputAttachment(fileName: "private-draft.txt", cacheURL: try file("private-draft.txt", text: "PRIVATE-ATTACHMENT"), kind: .document)
        h.vm.inputText = "PRIVATE-DRAFT"
        h.vm.attachments = [chip]
        return chip
    }

    private func settle(requests: Int = 1) async {
        let settled = await h.waitUntil(timeout: 15) { self.h.provider.requests.count >= requests && !self.h.vm.isProcessing }
        XCTAssertTrue(settled)
        try? await Task.sleep(nanoseconds: 200_000_000)
    }

    func testSendProtectsTheRealComposerAndProviderRequest() async throws {
        let chip = try draft()
        h.provider.script(.reply(AgentScript.text("done") + [AgentScript.endTurn]))
        let result = await SessionsOffloadBridge.sendPrompt(sessionId: h.sid, prompt: "cli prompt", attachmentPaths: [], modelEntryId: nil, source: "cli", store: .shared).object
        XCTAssertEqual(result["status"] as? String, "Running")
        XCTAssertEqual(result["attachments_added"] as? Int, 0)
        XCTAssertEqual(h.vm.inputText, "PRIVATE-DRAFT")
        XCTAssertEqual(h.vm.attachments.map(\.id), [chip.id])
        await settle()
        let text = h.provider.requests.flatMap(\.messages).flatMap(\.parts).compactMap { part -> String? in
            if case .text(let value) = part { return value }; return nil
        }.joined(separator: "\n")
        XCTAssertTrue(text.contains("cli prompt"))
        XCTAssertFalse(text.contains("PRIVATE-DRAFT"))
        XCTAssertFalse(text.contains("PRIVATE-ATTACHMENT"))
        XCTAssertEqual(h.vm.inputText, "PRIVATE-DRAFT")
        XCTAssertEqual(h.vm.attachments.map(\.id), [chip.id])
    }

    func testBusySendQueuesOnlyCLIFilesAndRestoresDraft() async throws {
        let chip = try draft()
        let path = try file("cli.txt", text: "CLI-FILE")
        h.vm.isProcessing = true
        let result = await SessionsOffloadBridge.sendPrompt(sessionId: h.sid, prompt: "queued prompt", attachmentPaths: [path.path], modelEntryId: nil, source: "cli", store: .shared).object
        XCTAssertEqual(result["status"] as? String, "Queued")
        XCTAssertEqual(result["attachments_added"] as? Int, 1)
        XCTAssertEqual(h.vm.promptQueue.last?.text, "queued prompt")
        XCTAssertEqual(h.vm.promptQueue.last?.attachments.map(\.fileName), ["cli.txt"])
        XCTAssertEqual(h.vm.inputText, "PRIVATE-DRAFT")
        XCTAssertEqual(h.vm.attachments.map(\.id), [chip.id])
        XCTAssertTrue(h.provider.requests.isEmpty)
        h.vm.promptQueue = []
        h.vm.isProcessing = false
    }

    func testBusySendThatQueuesNothingFailsAndRestoresDraft() async throws {
        let chip = try draft()
        h.vm.isProcessing = true
        let result = await SessionsOffloadBridge.sendPrompt(sessionId: h.sid, prompt: "  \n ", attachmentPaths: [], modelEntryId: nil, source: "cli", store: .shared).object
        XCTAssertEqual(result["error"] as? String, "send_not_started")
        XCTAssertTrue(h.vm.promptQueue.isEmpty)
        XCTAssertEqual(h.vm.inputText, "PRIVATE-DRAFT")
        XCTAssertEqual(h.vm.attachments.map(\.id), [chip.id])
        h.vm.isProcessing = false
    }

    func testBusyRetryReturnsErrorWithoutChangingComposer() async throws {
        let chip = try draft()
        let path = try file("cli.txt", text: "CLI-FILE")
        h.vm.isProcessing = true
        let result = await SessionsOffloadBridge.retryMessage(sessionId: h.sid, messageId: nil, attachmentPaths: [path.path], store: .shared, idleWaitSeconds: 0.01).object
        XCTAssertEqual(result as NSDictionary, ["ok": false, "error": "session_busy", "session_id": h.sid] as NSDictionary)
        XCTAssertEqual(h.vm.inputText, "PRIVATE-DRAFT")
        XCTAssertEqual(h.vm.attachments.map(\.id), [chip.id])
        XCTAssertTrue(h.provider.requests.isEmpty)
        h.vm.isProcessing = false
    }

    func testMissingSessionDoesNotCreateRowsOrCacheEntries() async {
        let id = "missing-\(UUID().uuidString)"
        let before = await ChatStore.shared.sessionCount()
        let send = await SessionsOffloadBridge.sendPrompt(sessionId: id, prompt: "hello", attachmentPaths: [], modelEntryId: nil, source: "cli", store: .shared)
        let retry = await SessionsOffloadBridge.retryMessage(sessionId: id, messageId: nil, attachmentPaths: [], store: .shared)
        let expected: NSDictionary = ["ok": false, "error": "session_not_found", "session_id": id]
        XCTAssertEqual(send.object as NSDictionary, expected)
        XCTAssertEqual(retry.object as NSDictionary, expected)
        XCTAssertNil(ViewModelCache.shared.get(for: id))
        let after = await ChatStore.shared.sessionCount()
        XCTAssertEqual(after, before)
    }

    func testInvalidModelDoesNotCreateAnOrphanSession() async {
        let before = await ChatStore.shared.sessionCount()
        let id = "invalid-\(UUID().uuidString)"
        let result = await SessionsOffloadBridge.sendPrompt(sessionId: nil, prompt: "hello", attachmentPaths: [], modelEntryId: id, source: "cli", store: .shared).object
        XCTAssertEqual(result as NSDictionary, ["ok": false, "error": "model_not_found", "model_entry_id": id] as NSDictionary)
        let after = await ChatStore.shared.sessionCount()
        XCTAssertEqual(after, before)
    }

    func testSendReportsReadAndSkippedFiles() async throws {
        let a = try file("a.txt", text: "CLI-CONTENT")
        let empty = try file("empty.txt", text: "")
        let missing = scratch.appendingPathComponent("missing.txt")
        h.provider.script(.reply(AgentScript.text("done") + [AgentScript.endTurn]))
        let result = await SessionsOffloadBridge.sendPrompt(sessionId: h.sid, prompt: "read this", attachmentPaths: [a.path, missing.path, empty.path], modelEntryId: nil, source: "cli", store: .shared).object
        XCTAssertEqual(result["status"] as? String, "Running")
        XCTAssertEqual(result["attachments_added"] as? Int, 1)
        XCTAssertEqual(result["attachments_skipped"] as? [String], [missing.path, empty.path])
        await settle()
    }

    func testStoredMessageIDStartsARealScriptedRetry() async throws {
        h.provider.script(.reply(AgentScript.text("first") + [AgentScript.endTurn]), .reply(AgentScript.text("retry") + [AgentScript.endTurn]))
        let sent = await SessionsOffloadBridge.sendPrompt(sessionId: h.sid, prompt: "original prompt", attachmentPaths: [], modelEntryId: nil, source: "cli", store: .shared)
        XCTAssertTrue(sent.succeeded)
        await settle()
        let rows = await h.rows()
        let stored = try XCTUnwrap(rows.first { $0.role == .user })
        let result = await SessionsOffloadBridge.retryMessage(sessionId: h.sid, messageId: stored.id.lowercased(), attachmentPaths: [], store: .shared).object
        XCTAssertEqual(result["status"] as? String, "Retrying")
        XCTAssertEqual(result["message_id"] as? String, stored.id)
        await settle(requests: 2)
        XCTAssertEqual(h.provider.requests.count, 2)
    }
}
