import XCTest
@testable import Senko

/// `StreamEventReducer` fed scripted event sequences, with a fake message
/// that hands out block indices and a read-aloud switch.
final class StreamEventReducerTests: XCTestCase {
    private typealias S = AgentScript

    /// Plays the reducer against a fake message and records effect names.
    private struct Driver {
        var reducer = StreamEventReducer()
        var log: [String] = []
        var blocks = 0
        var speech = false
        var messageGone = false
        var previewFound = true
        var leftover = ""
        var clock = Date(timeIntervalSince1970: 1_000)

        mutating func send(_ events: [AgentStreamEvent], step: TimeInterval = 0) {
            for event in events {
                clock = clock.addingTimeInterval(step)
                run(reducer.reduce(event, now: clock))
            }
        }

        mutating func run(_ effects: [StreamEffect]) {
            var queue = effects
            while !queue.isEmpty {
                let effect = queue.removeFirst()
                log.append(Self.name(effect))
                if let answer = respond(to: effect) {
                    queue.insert(contentsOf: reducer.answer(answer, now: clock), at: 0)
                }
            }
        }

        private mutating func respond(to effect: StreamEffect) -> StreamAnswer? {
            switch effect {
            case .openTextBlock, .openThinkingBlock, .completeTool:
                if messageGone { return .block(nil) }
                if case .completeTool = effect { return .block(blocks - 1) }
                blocks += 1
                return .block(blocks - 1)
            case .openToolBlock:
                blocks += 1
                return nil
            case .askSpeechEnabled: return .speechEnabled(speech)
            case .feedSpeech(_, let force): return force ? nil : .speechLeftover(leftover)
            case .previewTool: return .previewApplied(previewFound)
            default: return nil
            }
        }

        static func name(_ effect: StreamEffect) -> String {
            switch effect {
            case .dismissAwaitingIndicator: return "dismiss"
            case .sealThinkingBlock(let i): return "seal(\(i))"
            case .openTextBlock: return "openText"
            case .pushTextBeforeTool(let i, let t): return "beforeTool(\(i),\(t))"
            case .openToolBlock(let s): return "openTool(\(s.id),\(s.kind))"
            case .askSpeechEnabled: return "askSpeech"
            case .clearPreviousSpeech: return "clearSpeech"
            case .feedSpeech(let t, let force): return "feed(\(t.debugDescription)\(force ? ",force" : ""))"
            case .pushStreamingText(let i, let t): return "render(\(i),\(t))"
            case .previewTool(let p): return "preview(\(p.toolId ?? "nil"),\(p.byteCount)\(p.scroll ? ",scroll" : ""))"
            case .completeTool(let c): return "complete(\(c.id),flush:\(c.textFlush.map { "\($0.block)" } ?? "-"),speak:\(c.unspokenText.debugDescription))"
            case .recordToolMetadata(let id, let m): return "meta(\(id),\(m?.thoughtSignature ?? "nil"))"
            case .openThinkingBlock: return "openThinking"
            case .appendThinking(let i, let t): return "think(\(i),\(t))"
            case .publishThinking(let i): return "publishThinking(\(i))"
            case .setThinkingContent(let i, let t): return "thinkingContent(\(i),\(t))"
            case .pushFinalText(let i, let t): return "final(\(i),\(t))"
            }
        }
    }

    func testPlainTextOpensOneBlockAndRendersOnTheThrottle() {
        var d = Driver()
        d.send(S.text("Hel", "lo", " there") + [S.usage(3, 2), S.endTurn], step: 0.05)
        XCTAssertEqual(d.log, ["dismiss", "openText", "askSpeech", "render(0,Hel)", "askSpeech", "askSpeech"])
        XCTAssertEqual(d.reducer.result.assistantText, "Hello there")
        XCTAssertEqual(d.reducer.result.stopReason, .endTurn)
        XCTAssertEqual(d.reducer.result.turnUsage.inputTokens, 3)
        d.clock = d.clock.addingTimeInterval(1)
        d.send([.textDelta("!")])
        XCTAssertEqual(d.log.suffix(2), ["askSpeech", "render(0,Hello there!)"])
    }

    func testRenderIntervalGrowsWithLength() {
        XCTAssertEqual(StreamEventReducer.textRenderInterval(forLength: 0), 0.20)
        XCTAssertEqual(StreamEventReducer.textRenderInterval(forLength: 500), 0.30)
        XCTAssertEqual(StreamEventReducer.textRenderInterval(forLength: 2000), 0.50)
        XCTAssertEqual(StreamEventReducer.textRenderInterval(forLength: 32_000), 1.00)
        XCTAssertEqual(StreamEventReducer.textRenderInterval(forLength: 64_000), 1.50)
        XCTAssertEqual(StreamEventReducer.textRenderInterval(forLength: 128_000), 2.00)
    }

    func testNewlineRendersEarlyOnlyForShortTextWithFiftyPendingCharacters() {
        var d = Driver()
        d.send(S.text("a"))
        let line = String(repeating: "x", count: 49) + "\n"
        d.send([.textDelta(line)], step: 0.01)
        XCTAssertEqual(d.log.last, "render(0,a\(line))", "50 pending characters with a newline render at once")
        d.send([.textDelta("short\n")], step: 0.01)
        XCTAssertEqual(d.log.last, "askSpeech", "fewer than 50 pending characters wait for the throttle")
    }

    func testTextWithoutAnOpenBlockIsDropped() {
        var d = Driver()
        d.send([.textDelta("orphan"), S.endTurn])
        XCTAssertEqual(d.log, [])
        XCTAssertEqual(d.reducer.result.assistantText, "")
    }

    func testThinkingSegmentsGetTheirOwnBlocksAndSealBeforeText() {
        var d = Driver()
        d.send(S.thinking("a", "b"), step: 0.01)
        d.send(S.text("T"))
        d.send(S.thinking("c") + [S.endTurn])
        XCTAssertEqual(d.log, [
            "openThinking", "think(0,a)", "publishThinking(0)", "think(0,b)",
            "dismiss", "seal(0)", "openText", "askSpeech", "render(1,T)",
            "openThinking", "think(2,c)", "thinkingContent(2,c)",
        ])
    }

    func testEmptyThinkingBlockStaysOpenAcrossText() {
        var d = Driver()
        d.send([.thinkingDelta("")])
        d.send(S.text("x") + [.thinkingDelta("more")])
        XCTAssertFalse(d.log.contains("seal(0)"), "a thinking block without text is not sealed")
        XCTAssertEqual(d.log.last(where: { $0.hasPrefix("think(") }), "think(0,more)")
    }

    func testThinkingIsDroppedWhenTheMessageIsGone() {
        var d = Driver()
        d.messageGone = true
        d.send(S.thinking("lost") + [S.endTurn])
        XCTAssertEqual(d.log, ["openThinking"])
        XCTAssertEqual(d.reducer.result.thinkingText, "")
    }

    func testToolCallFlushesTextThenRecordsEntryAndResetsText() {
        var d = Driver()
        d.send(S.text("Look."))
        d.send(S.tool("t1", "shell_execute", ["command": "ls"], signature: "sig") + [S.toolUse])
        XCTAssertEqual(Array(d.log.suffix(6)), [
            "dismiss", "beforeTool(0,Look.)", "openTool(t1,shellTool(command: \"\"))",
            "preview(t1,\(AgentTranscript.json(["command": "ls"]).utf8.count),scroll)",
            "complete(t1,flush:0,speak:\"Look.\")", "meta(t1,sig)",
        ])
        let entry = d.reducer.result.toolEntries.first
        XCTAssertEqual(entry?.id, "t1")
        XCTAssertEqual(entry?.blockIdx, 1)
        XCTAssertEqual(entry?.inputChunkRing, [AgentTranscript.json(["command": "ls"])])
        XCTAssertEqual(d.reducer.result.assistantText, "")
        XCTAssertFalse(d.reducer.hasOpenTextBlock)
    }

    func testTextAfterToolStartStillGoesToTheEarlierTextBlock() {
        var d = Driver()
        d.send(S.text("a") + [.contentBlockStart(.toolUse(id: "t", name: "x")), .textDelta("b")])
        XCTAssertEqual(d.reducer.result.assistantText, "ab")
        XCTAssertTrue(d.reducer.hasOpenTextBlock)
    }

    func testDuplicateToolIdsAreRenamedPerStream() {
        var d = Driver()
        d.send(S.tool("dup", "a", [:]) + S.tool("dup", "b", [:]) + S.tool("dup", "c", [:]))
        XCTAssertEqual(d.reducer.result.toolEntries.map(\.id), ["dup", "dup-2", "dup-3"])
        XCTAssertTrue(d.log.contains("openTool(dup-2,shellTool(command: \"b\"))"))
        var other = ToolIdDeduper()
        XCTAssertEqual(other.claim("x").id, "x")
        XCTAssertEqual(other.claim("y").id, "y")
        XCTAssertEqual(other.claim("x").ordinal, 2)
    }

    func testCompletionWithoutAMessageKeepsTextAndAddsNoEntry() {
        var d = Driver()
        d.send(S.text("kept"))
        d.messageGone = true
        d.send([.toolCallComplete(id: "t", name: "x", args: [:], metadata: nil)])
        XCTAssertTrue(d.reducer.result.toolEntries.isEmpty)
        XCTAssertEqual(d.reducer.result.assistantText, "kept")
        XCTAssertTrue(d.reducer.hasOpenTextBlock)
        XCTAssertEqual(d.reducer.result.spokenTextOffset, 4, "the unspoken text was claimed for the tool cue")
    }

    func testToolInputPreviewThrottleAndChunkRing() {
        var d = Driver()
        d.send([.contentBlockStart(.toolUse(id: "w", name: "file_write"))])
        for i in 0..<12 {
            d.send([.toolInputDelta(name: "file_write", accumulated: "{\"path\":\"/a\(i)\"")], step: 0.3)
        }
        let previews = d.log.filter { $0.hasPrefix("preview(") }
        XCTAssertEqual(previews.count, 3, "file writes preview at most once a second")
        d.send([.toolCallComplete(id: "w", name: "file_write", args: ["path": "/a"], metadata: nil)])
        let ring = d.reducer.result.toolEntries.first?.inputChunkRing ?? []
        XCTAssertEqual(ring.count, StreamEventReducer.chunkRingLimit)
        XCTAssertEqual(ring.first, "{\"path\":\"/a2\"")
    }

    /// OpenAI Chat interleaves parallel calls' arguments. Each snapshot must
    /// land in its own call's ring, or the repair pass could run one call
    /// with another call's arguments.
    func testInterleavedCallsKeepSeparateChunkRings() {
        var d = Driver()
        d.send([.contentBlockStart(.toolUse(id: "a", name: "shell_execute")),
                .contentBlockStart(.toolUse(id: "b", name: "shell_execute")),
                .toolInputDelta(name: "shell_execute", accumulated: "{\"command\":\"echo A", id: "a"),
                .toolInputDelta(name: "shell_execute", accumulated: "{\"command\":\"echo B", id: "b"),
                .toolInputDelta(name: "shell_execute", accumulated: "{\"command\":\"echo A\"}", id: "a")], step: 0.3)
        d.send([.toolCallComplete(id: "a", name: "shell_execute", args: ["command": "echo A"], metadata: nil),
                .toolCallComplete(id: "b", name: "shell_execute", args: [:], metadata: nil)])
        let rings = Dictionary(uniqueKeysWithValues: d.reducer.result.toolEntries.map { ($0.id, $0.inputChunkRing) })
        XCTAssertEqual(rings["a"], ["{\"command\":\"echo A", "{\"command\":\"echo A\"}"])
        XCTAssertEqual(rings["b"], ["{\"command\":\"echo B"])
    }

    func testPreviewScrollStampOnlyAdvancesWhenABlockWasFound() {
        // File writes and other tools throttle separately but share the
        // scroll stamp, which only moves when the preview found a block.
        var shown = Driver()
        shown.send([.toolInputDelta(name: "x", accumulated: "{")], step: 0.3)
        shown.send([.toolInputDelta(name: "file_write", accumulated: "{\"p\"")], step: 0.05)
        XCTAssertEqual(shown.log, ["preview(nil,1,scroll)", "preview(nil,4)"])

        var missing = Driver()
        missing.previewFound = false
        missing.send([.toolInputDelta(name: "x", accumulated: "{")], step: 0.3)
        missing.send([.toolInputDelta(name: "file_write", accumulated: "{\"p\"")], step: 0.05)
        XCTAssertEqual(missing.log, ["preview(nil,1,scroll)", "preview(nil,4,scroll)"])
    }

    func testStreamingKindsFollowTheIdentifyingArgument() {
        let field = { (key: String) -> String? in ["path": "/p", "command": "ls", "action": "click"][key] }
        XCTAssertEqual(StreamEventReducer.streamingKind(for: "file_edit", field: field), .fileEditTool(path: "/p"))
        XCTAssertEqual(StreamEventReducer.streamingKind(for: "shell_execute", field: field), .shellTool(command: "ls"))
        XCTAssertEqual(StreamEventReducer.streamingKind(for: "browser_use", field: field), .browserTool(action: "click"))
        XCTAssertNil(StreamEventReducer.streamingKind(for: "memory_get", field: field))
        XCTAssertEqual(StreamEventReducer.placeholderKind(for: "memory_write"), .memoryTool(action: "memory_write"))
        XCTAssertEqual(StreamEventReducer.placeholderKind(for: "custom"), .shellTool(command: "custom"))
    }

    func testSpeechClearsOnceFeedsSentencesAndFlushesTheTail() {
        var d = Driver()
        d.speech = true
        d.leftover = "held"
        d.send(S.text("One. Two", " three. Tail"))
        XCTAssertEqual(d.log.filter { $0 == "clearSpeech" }.count, 1)
        XCTAssertTrue(d.log.contains { $0.hasPrefix("feed(") && !$0.hasSuffix(",force)") })
        XCTAssertEqual(d.reducer.result.pendingSpeakBuffer, "held")
        d.run(d.reducer.finishSpeech())
        XCTAssertTrue(d.log.last?.hasSuffix(",force)") ?? false)
        XCTAssertTrue(d.log.last?.contains("Tail") ?? false, "the unterminated tail is read at the end")
        XCTAssertEqual(d.reducer.result.pendingSpeakBuffer, "")
        XCTAssertEqual(d.reducer.result.spokenTextOffset, d.reducer.result.assistantText.count)
    }

    func testCancelFlushRendersTheOpenTextBlock() {
        var d = Driver()
        XCTAssertTrue(d.reducer.flushOnCancel().isEmpty)
        d.send(S.text("Partial ", "answer"))
        d.run(d.reducer.flushOnCancel())
        XCTAssertEqual(d.log.last, "final(0,Partial answer)")
    }

    func testReasoningEchoUsageAndLastDoneWin() {
        var d = Driver()
        d.send([.reasoningContent("a"), .reasoningContent("b"), S.usage(5, 1), S.usage(3, 4, create: 2),
                .done(stopReason: .toolUse), .done(stopReason: .maxTokens)])
        let r = d.reducer.result
        XCTAssertEqual(r.reasoningContent, "b")
        XCTAssertEqual(r.stopReason, .maxTokens)
        XCTAssertEqual(r.turnUsage.inputTokens, 5)
        XCTAssertEqual(r.turnUsage.outputTokens, 4)
        XCTAssertEqual(r.turnUsage.cacheCreationTokens, 2)
    }

    func testMismatchedAnswersAreIgnored() {
        var reducer = StreamEventReducer()
        XCTAssertTrue(reducer.answer(.block(3), now: Date()).isEmpty)
        XCTAssertFalse(reducer.hasOpenTextBlock)
        _ = reducer.reduce(.contentBlockStart(.text), now: Date())
        XCTAssertTrue(reducer.answer(.speechEnabled(true), now: Date()).isEmpty)
        _ = reducer.answer(.block(0), now: Date())
        XCTAssertTrue(reducer.hasOpenTextBlock)
    }
}
