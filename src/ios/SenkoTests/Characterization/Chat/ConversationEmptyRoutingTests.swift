import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationEmptyRoutingTests: XCTestCase {
    func testProviderIdentityAfterEmptyGroupResponse() async throws {
        var records: [[String: Any]] = []
        for mode in ["backup-content", "all-empty"] {
            let h = AgentLoopHarness()
            await h.start(models: 2)
            let vm = h.vm!
            let reply = ChatMessage(role: .assistant, content: "")
            vm.messages = [reply]
            h.providers[0].script(.reply([AgentScript.endTurn]))
            if mode == "backup-content" {
                h.providers[0].script(.reply(AgentScript.text("Primary again.") + [AgentScript.endTurn]))
                h.providers[1].script(.reply(AgentScript.text("Backup answered.") + [AgentScript.endTurn]))
            } else {
                h.providers[0].script(.reply([AgentScript.endTurn]), .reply([AgentScript.endTurn]))
                h.providers[1].script(.reply([AgentScript.endTurn]), .reply([AgentScript.endTurn]))
            }
            var group: String? = h.groupId
            var entry: String? = h.entries[0].id
            var served: [String] = []
            let result = try await vm.streamWithGroupFallbackUntilContent(provider: h.provider,
                messages: [AgentMessage(role: .user, parts: [.text("fixture")])],
                baseSystemPrompt: "base", systemPrompt: "full", tools: [], model: h.provider.model,
                lastContextTokens: 0, chatMessage: reply, msgIdx: 0,
                activeGroupId: &group, activeEntryId: &entry, servedBy: { served.append($0.name) })
            let bound: Int
            if case .group(_, let id)? = ProviderConfigStore.shared.binding(for: h.sid)?.primarySource {
                bound = h.entries.firstIndex(where: { $0.id == id }) ?? -1
            } else { bound = -1 }
            records.append(["mode": mode, "text": result.assistantText, "served": served,
                "requests": h.providers.map { $0.requests.count }, "bound": bound,
                "activeEntry": h.entries.firstIndex(where: { $0.id == entry }) ?? -1,
                "reasons": vm.fallbackReasons.map(\.reason), "ui": AgentTranscript.ui(vm)])
            await h.stop()
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        print("EMPTY_ROUTING_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("EMPTY_ROUTING_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "2b63135d5796f2139db085f3ee5904a2e8ed60c3a8234ee6375258b9dbe80826", "Declared correction: use the selected fallback provider")
    }
}
