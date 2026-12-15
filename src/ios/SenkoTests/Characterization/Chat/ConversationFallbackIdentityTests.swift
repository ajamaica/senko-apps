import XCTest
@testable import Senko

@MainActor final class ConversationFallbackIdentityTests: XCTestCase {
    func testEmptyFallbackUsesBackupPromptAndRecordsItsToolMetadata() async throws {
        let h = AgentLoopHarness()
        await h.start(models: 2)
        let vm = h.vm!
        let message = ChatMessage(role: .assistant, content: "")
        vm.messages = [message]
        h.providers[0].script(.reply([AgentScript.endTurn]))
        h.providers[1].script(.reply(AgentScript.tool("backup-tool", "file_read", ["path": "/tmp/fixture"],
            signature: "backup-signature") + [AgentScript.toolUse]))
        var group: String? = h.groupId
        var entry: String? = h.entries[0].id
        var served: [String] = []
        let result = try await vm.streamWithGroupFallbackUntilContent(provider: h.provider,
            messages: [AgentMessage(role: .user, parts: [.text("fixture")])],
            baseSystemPrompt: "base fixture", systemPrompt: "primary-only fixture", tools: [], model: h.provider.model,
            lastContextTokens: 0, chatMessage: message, msgIdx: 0,
            activeGroupId: &group, activeEntryId: &entry, servedBy: { served.append($0.name) })
        XCTAssertEqual(h.providers.map { $0.requests.count }, [1, 1])
        XCTAssertEqual(served, ["Scripted0", "Scripted1"])
        XCTAssertEqual(entry, h.entries[1].id)
        XCTAssertEqual(result.toolEntries.map(\.id), ["backup-tool"])
        XCTAssertTrue(h.providers[0].recordedSignatures.isEmpty)
        XCTAssertEqual(h.providers[1].recordedSignatures, ["backup-tool": "backup-signature"])
        let request = try XCTUnwrap(h.providers[1].requests.first)
        XCTAssertEqual(request.systemPrompt, vm.agentSystemPrompt(for: h.entries[1].model, base: "base fixture"))
        XCTAssertNotEqual(request.systemPrompt, h.providers[0].requests.first?.systemPrompt)
        await h.stop()
    }
}
