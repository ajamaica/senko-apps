import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationRetryBoundaryTests: XCTestCase {
    func testRetryBindingSwitchAndCancellation() async throws {
        let savedSleep = AIChatViewModel.retrySleep
        defer { AIChatViewModel.retrySleep = savedSleep }
        var records: [[String: Any]] = []
        for mode in ["switch", "cancel"] {
            let h = AgentLoopHarness()
            await h.start(models: 2)
            let vm = h.vm!
            let reply = ChatMessage(role: .assistant, content: "")
            vm.messages = [reply]
            h.providers[0].script(.refuse(LLMError.networkError(underlying: URLError(.timedOut))))
            h.providers[1].script(.refuse(LLMError.transientError(message: "second blip")),
                                  .reply(AgentScript.text("Switched successfully.") + [AgentScript.endTurn]))
            var countdown: [String] = []
            AIChatViewModel.retrySleep = { _ in
                await MainActor.run {
                    countdown.append("\(vm.autoRetryAttempt):\(vm.autoRetryCountdown):\(reply.error ?? "nil")")
                    if mode == "switch" {
                        ProviderConfigStore.shared.setBinding(SessionModelBinding(sessionId: h.sid,
                            primarySource: .directEntry(modelEntryId: h.entries[1].id)), for: h.sid)
                    }
                }
                if mode == "cancel" { throw CancellationError() }
            }
            var outcome = ""
            do {
                let stream = try await vm.streamWithAutoRetry(provider: h.providers[0],
                    messages: [AgentMessage(role: .user, parts: [.text("fixture")])], systemPrompt: "fixture-system",
                    tools: [], maxTokens: 321, chatMessage: reply)
                for try await event in stream {
                    if case .textDelta(let text) = event { outcome += text }
                }
            } catch is CancellationError { outcome = "CancellationError" }
            catch { outcome = String(describing: error) }
            records.append(["mode": mode, "outcome": outcome, "countdown": countdown,
                "attempt": vm.autoRetryAttempt, "remaining": vm.autoRetryCountdown,
                "messageError": reply.error ?? "<nil>",
                "requests": h.providers.map { $0.requests.count },
                "maxTokens": h.providers.map { $0.requests.map(\.maxTokens) },
                "prompts": h.providers.map { $0.requests.map { $0.systemPrompt ?? "<nil>" } }])
            await h.stop()
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        print("RETRY_BOUNDARY_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("RETRY_BOUNDARY_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "a9e6b6bbe5b9e5b6e6be6060d7ee0ae9aaf46a6e1364569d8dcffc10f9762a69", "Frozen original retry-boundary matrix")
    }
}
