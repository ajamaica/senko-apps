import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationToolStreamTests: XCTestCase {
    func testInterleavedPreviewCompletionAndActivity() async throws {
        let h = AgentLoopHarness()
        await h.start()
        let vm = h.vm!
        let message = ChatMessage(role: .assistant, content: "")
        vm.messages = [message]
        SessionActivityTracker.shared.currentToolStatus = ""
        let pair = AsyncThrowingStream<AgentStreamEvent, Error>.makeStream()
        let task = Task { try await vm.processStreamEvents(stream: pair.stream, msgIdx: 0, provider: h.provider) }
        pair.continuation.yield(.contentBlockStart(.toolUse(id: "write", name: "file_write")))
        pair.continuation.yield(.contentBlockStart(.toolUse(id: "read", name: "file_read")))
        pair.continuation.yield(.toolInputDelta(name: "file_write", accumulated: "{\"path\":\"/tmp/out.txt\",\"content\":\"hello\",\"tool_title\":\"Write fixture\"}", id: "write"))
        pair.continuation.yield(.toolInputDelta(name: "file_read", accumulated: "{\"path\":\"/tmp/in.txt\",\"tool_title\":\"Read fixture\"}", id: "read"))
        let ready = await h.waitUntil { message.blocks.last?.toolSummary == "Read fixture" }
        XCTAssertTrue(ready)
        func snapshot() -> [String: Any] {
            let activity = SessionActivityTracker.shared.sessionToolInfo[h.sid]
            return ["ui": AgentTranscript.ui(vm), "files": message.blocks.map { $0.streamingFileContent ?? "<nil>" },
                "current": SessionActivityTracker.shared.currentToolStatus, "toolName": activity?.toolName ?? "<nil>",
                "toolStatus": activity?.toolStatus ?? "<nil>"]
        }
        let preview = snapshot()
        pair.continuation.yield(.toolCallComplete(id: "read", name: "file_read", args: ["path": "/tmp/in.txt", "tool_title": "Read fixture"], metadata: nil))
        pair.continuation.yield(.toolCallComplete(id: "write", name: "file_write", args: ["path": "/tmp/out.txt", "content": "hello", "tool_title": "Write fixture"], metadata: nil))
        pair.continuation.yield(AgentScript.toolUse)
        pair.continuation.finish()
        let result = try await task.value
        let record: [String: Any] = ["preview": preview, "complete": snapshot(),
            "toolIds": result.toolEntries.map(\.id), "indices": result.toolEntries.map(\.blockIdx)]
        let bytes = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        print("TOOL_STREAM_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("TOOL_STREAM_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "360f93db513a97aa26f2058f8aac49282b8039a4891c5ccbe78d88cb142efec7", "Frozen original interleaved tool output")
        await h.stop()
    }
}
