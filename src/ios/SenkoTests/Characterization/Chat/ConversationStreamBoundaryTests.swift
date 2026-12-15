import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationStreamBoundaryTests: XCTestCase {
    func testStreamMutationAndSuspensionMatrix() async throws {
        var records: [[String: Any]] = []
        for mode in ["live", "scroll-suspended", "transition-suspended", "message-deleted", "blocks-deleted"] {
            let h = AgentLoopHarness()
            await h.start()
            let vm = h.vm!
            let reply = ChatMessage(role: .assistant, content: "")
            reply.isAwaitingModelResponse = true
            vm.messages = [reply]
            if mode == "scroll-suspended" { vm.setStreamingUIUpdatesSuspended(true) }
            if mode == "transition-suspended" { vm.setSuspendedForTransition(true) }
            let pair = AsyncThrowingStream<AgentStreamEvent, Error>.makeStream()
            let task = Task { try await vm.processStreamEvents(stream: pair.stream, msgIdx: 0, provider: h.provider) }
            for event in AgentScript.text("**Opening** ", "text.") { pair.continuation.yield(event) }
            let opened = await h.waitUntil { !reply.blocks.isEmpty }
            XCTAssertTrue(opened, mode)
            if mode == "message-deleted" { vm.messages = [] }
            if mode == "blocks-deleted" { reply.blocks = [] }
            let events = AgentScript.tool("same", "shell_execute", ["command": "printf fixture", "tool_title": "First"], signature: "sig-a")
                + AgentScript.thinking("Think ", "carefully.")
                + AgentScript.text("Between.")
                + AgentScript.tool("same", "file_read", ["path": "/tmp/fixture.txt", "tool_title": "Second"], signature: "sig-b")
                + AgentScript.text("**Final** ", "answer.")
                + [AgentScript.usage(12, 7, create: 3, read: 4), AgentScript.endTurn]
            for event in events { pair.continuation.yield(event) }
            pair.continuation.finish()
            let result = try await task.value
            let beforeResume = AgentTranscript.ui(vm)
            vm.setSuspendedForTransition(false)
            vm.setStreamingUIUpdatesSuspended(false)
            let afterResume = AgentTranscript.ui(vm)
            let toolRecords: [[String: Any]] = result.toolEntries.map {
                ["id": $0.id, "name": $0.name, "args": $0.args, "block": $0.blockIdx,
                 "signature": $0.metadata?.thoughtSignature ?? "<nil>", "chunks": $0.inputChunkRing]
            }
            records.append(["mode": mode, "beforeResume": beforeResume, "afterResume": afterResume,
                "text": result.assistantText, "thinking": result.thinkingText,
                "reasoning": result.reasoningContent ?? "<nil>", "stop": String(describing: result.stopReason),
                "tools": toolRecords, "signatures": h.provider.recordedSignatures,
                "usage": [result.turnUsage.inputTokens, result.turnUsage.outputTokens,
                          result.turnUsage.cacheCreationTokens, result.turnUsage.cacheReadTokens],
                "markdown": vm.messages.flatMap(\.blocks).map { $0.cachedMarkdown != nil },
                "attributed": vm.messages.flatMap(\.blocks).map { $0.cachedAttributedString != nil }])
            await h.stop()
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        let base64 = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: base64.count, by: 4096).enumerated() {
            let a = base64.index(base64.startIndex, offsetBy: start)
            let b = base64.index(a, offsetBy: min(4096, base64.count - start))
            print("STREAM_BOUNDARY_CHUNK \(n) \(base64[a..<b]) END_CHUNK")
        }
        print("STREAM_BOUNDARY_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 5)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "7e2d99dfc8f6184e9590933a55bb7884582b2f78fa83d848383700bed9d69594", "Frozen original stream-boundary matrix")
    }

    func testCancellationFlushesText() async throws {
        let h = AgentLoopHarness()
        await h.start()
        let vm = h.vm!
        let reply = ChatMessage(role: .assistant, content: "")
        vm.messages = [reply]
        let pair = AsyncThrowingStream<AgentStreamEvent, Error>.makeStream()
        let task = Task { try await vm.processStreamEvents(stream: pair.stream, msgIdx: 0, provider: h.provider) }
        for event in AgentScript.text("A complete cancellation fixture.") { pair.continuation.yield(event) }
        let rendered = await h.waitUntil { reply.blocks.first?.content == "A complete cancellation fixture." }
        XCTAssertTrue(rendered)
        task.cancel()
        pair.continuation.finish()
        do { _ = try await task.value; XCTFail("Cancellation must propagate") }
        catch is CancellationError {}
        catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(reply.blocks.first?.content, "A complete cancellation fixture.")
        XCTAssertNotNil(reply.blocks.first?.cachedMarkdown)
        XCTAssertNotNil(reply.blocks.first?.cachedAttributedString)
        await h.stop()
    }
}
