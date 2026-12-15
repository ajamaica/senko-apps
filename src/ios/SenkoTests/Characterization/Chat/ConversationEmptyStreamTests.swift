import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationEmptyStreamTests: XCTestCase {
    func testTerminalStreamStates() async throws {
        let cases: [(String, [AgentStreamEvent])] = [
            ("no-events", []), ("text-without-done", AgentScript.text("Partial text.")),
            ("reasoning-without-done", [.reasoningContent("A reason")]),
            ("token-limit", [.done(stopReason: .maxTokens)]), ("refusal", [.done(stopReason: .refusal)]),
            ("thinking-only", [.thinkingDelta("Thinking"), AgentScript.endTurn]),
            ("empty-done", [AgentScript.endTurn])]
        var records: [[String: Any]] = []
        for (name, events) in cases {
            let h = AgentLoopHarness()
            await h.start()
            let vm = h.vm!
            let message = ChatMessage(role: .assistant, content: "")
            vm.messages = [message]
            h.provider.script(.reply(events))
            var group: String? = nil
            var entry: String? = h.entries[0].id
            var served: [String] = []
            var record: [String: Any] = ["case": name]
            do {
                let result = try await vm.streamWithGroupFallbackUntilContent(provider: h.provider,
                    messages: [AgentMessage(role: .user, parts: [.text("fixture")])],
                    baseSystemPrompt: "base", systemPrompt: "full", tools: [], model: h.provider.model,
                    lastContextTokens: 0, chatMessage: message, msgIdx: 0,
                    activeGroupId: &group, activeEntryId: &entry, servedBy: { served.append($0.name) })
                record["text"] = result.assistantText
                record["thinking"] = result.thinkingText
                record["reasoning"] = result.reasoningContent ?? "<nil>"
                record["stop"] = String(describing: result.stopReason)
                record["error"] = "<nil>"
            } catch { record["error"] = error.localizedDescription }
            record["served"] = served
            record["requests"] = h.provider.requests.count
            record["reasons"] = vm.fallbackReasons.map(\.reason)
            record["ui"] = AgentTranscript.ui(vm)
            records.append(record)
            await h.stop()
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        print("EMPTY_STREAM_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("EMPTY_STREAM_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 7)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "04dca407cc22be633a57967c813fc5e10cbe1c4b95347fbece5b4488a4510637", "Frozen original terminal stream matrix")
    }
}
