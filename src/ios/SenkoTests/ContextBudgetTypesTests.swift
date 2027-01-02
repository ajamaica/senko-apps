import XCTest
@testable import Senko

/// The context budget types (view-model PR 3).
final class ContextBudgetTypesTests: XCTestCase {
    private let mb = 1024 * 1024

    func testRequestBudgetKeepsTheNewestImages() {
        let limit = 25 * mb, per = 5 * mb
        XCTAssertEqual(RequestImageBudget.dropped([4, 2, 6, 8, 3, 7, 4].map { $0 * mb }, limit: limit, perImage: per).positions, [0])
        XCTAssertEqual(RequestImageBudget.dropped([4, 2, 6, 8, 3, 7, 4].map { $0 * mb }, limit: limit, perImage: per).kept, 24 * mb)
        // An older image that still fits after a newer one was dropped is kept.
        XCTAssertEqual(RequestImageBudget.dropped([1, 5, 5, 5, 5, 5, 3].map { $0 * mb }, limit: limit, perImage: per).positions, [1])
        XCTAssertEqual(RequestImageBudget.dropped([], limit: limit, perImage: per).positions, [])
        XCTAssertEqual(RequestImageBudget.dropped([30 * mb], limit: limit, perImage: per).positions, [])
        XCTAssertEqual(RequestImageBudget.spillFileName(Data("abc".utf8), mimeType: "IMAGE/JPG"), "a9993e364706816aba3e25717850c26c9cd0d89d.jpg")
        XCTAssertEqual(RequestImageBudget.spillFileName(Data("abc".utf8), mimeType: "image/tiff"), "a9993e364706816aba3e25717850c26c9cd0d89d.bin")
    }

    func testPersistentPathsAndOriginals() {
        for path in ["/var/senko/workspace/a.png", "/var/senko/browser/b", "senko://offloads/x", "/var/senko/attachments/u/1.jpg"] {
            XCTAssertTrue(HistoryImageTrim.isPersistent(path), path)
        }
        for path in ["/tmp/a.png", "/var/senko/shared/a.png", "senko://shared/x", "/var/senko/workspace", "relative.png"] {
            XCTAssertFalse(HistoryImageTrim.isPersistent(path), path)
        }
        XCTAssertEqual(HistoryImageTrim.originalPath(tool: "read_image", input: ["path": "/var/senko/workspace/a.png"], content: ""), "/var/senko/workspace/a.png")
        XCTAssertNil(HistoryImageTrim.originalPath(tool: "read_image", input: ["path": ""], content: "senko://x/y"))
        XCTAssertEqual(HistoryImageTrim.originalPath(tool: "", input: nil, content: "saved senko://browser/s.jpg ok"), "senko://browser/s.jpg")
        XCTAssertNil(HistoryImageTrim.originalPath(tool: "shell_execute", input: nil, content: "senko://browser/s.jpg"))
    }

    /// The request a 32K-window provider refused with "prompt (17227 tokens) +
    /// max tokens (16384) exceeds the context (32768)": the budget must fit the
    /// window with a margin for the prompt count being an estimate.
    func testOutputBudgetLeavesRoomForThePrompt() {
        let fitted = OutputTokenBudget.maxTokens(modelCap: 16_384, providerDefault: 4096, window: 32_768, input: { 17_227 })
        XCTAssertLessThanOrEqual(fitted + 17_227, 32_768)
        XCTAssertEqual(fitted, 32_768 - 17_227 - 17_227 / 8)
        // Far from the window the cap stands.
        XCTAssertEqual(OutputTokenBudget.maxTokens(modelCap: 16_384, providerDefault: 4096, window: 200_000, input: { 17_227 }), 16_384)
        XCTAssertEqual(OutputTokenBudget.maxTokens(modelCap: nil, providerDefault: 4096, window: 128_000, input: { 10 }), 4096)
        XCTAssertEqual(OutputTokenBudget.maxTokens(modelCap: 200_000, providerDefault: 4096, window: 1_000_000, input: { 0 }), 128_000)
        // A full window still asks for the floor; a cap under the floor wins.
        XCTAssertEqual(OutputTokenBudget.maxTokens(modelCap: 8_000, providerDefault: 4096, window: 9_000, input: { 8_500 }), 1024)
        XCTAssertEqual(OutputTokenBudget.maxTokens(modelCap: 32, providerDefault: 4096, window: 50_000, input: { 300_000 }), 32)
        // No window: the cap, without asking for the prompt.
        for window in [-5, 0] {
            var asked = false
            XCTAssertEqual(OutputTokenBudget.maxTokens(modelCap: 1024, providerDefault: 4096, window: window, input: { asked = true; return 0 }), 1024)
            XCTAssertFalse(asked)
        }
    }

    /// The provider's last reported context predates this turn's new messages,
    /// so the history being sent counts when it is larger.
    @MainActor
    func testDynamicMaxTokensCountsTheHistoryWhenTheReportIsStale() {
        let vm = AIChatViewModel()
        vm.agentHistory = [AgentMessage(role: .user, parts: [.text(String(repeating: "x", count: 35_000))])] // ~10,000 tokens
        let provider = ScriptedAgentProvider(model: LLMModel(id: "m", displayName: "m", provider: "p"))
        var model = LLMModel(id: "m", displayName: "m", provider: "p", contextWindow: 24_000)
        model.maxOutputTokens = 16_384
        XCTAssertEqual(vm.dynamicMaxTokens(provider: provider, model: model, lastContextTokens: 9_000), 24_000 - 10_000 - 1_250)
        // A report above the estimate still counts.
        XCTAssertEqual(vm.dynamicMaxTokens(provider: provider, model: model, lastContextTokens: 20_000), 24_000 - 20_000 - 2_500)
    }

    func testOffloadCandidatesSkipTheLastFourAndSortBySize() {
        let big = String(repeating: "x", count: 600)
        var history = (0..<3).map { AgentMessage(role: .user, parts: [.toolResult(id: "r\($0)", name: "t", content: String(repeating: big, count: $0 + 1), isError: false)]) }
        history.append(AgentMessage(role: .user, parts: [.toolResult(id: "done", name: "t", content: ContextOffload.marker + " x", isError: false)]))
        history += (0..<4).map { _ in AgentMessage(role: .user, parts: [.toolResult(id: "late", name: "t", content: big, isError: false)]) }
        let found = ContextOffload.candidates(in: history) { part in
            if case .toolResult(_, _, let content, _, _, _, _, _) = part { return content.count }
            return 0
        }
        XCTAssertEqual(found.list.map(\.toolId), ["r2", "r1", "r0"])
        XCTAssertEqual(found.alreadyOffloaded, 1)
        XCTAssertEqual(found.tooSmall, 0)
    }

    /// The estimate corrected by what the provider counted for the last request.
    func testMeasuredContextAddsTheProvidersShortfall() {
        typealias Reading = ContextTokenEstimate.Reading
        XCTAssertEqual(ContextTokenEstimate.measured(estimate: 50_000, reading: nil), 50_000)
        // The provider counted 30K more than the estimate did; the request has grown by 10K since.
        XCTAssertEqual(ContextTokenEstimate.measured(estimate: 60_000, reading: Reading(reported: 80_000, estimated: 50_000)), 90_000)
        // The same request: exactly the provider's count.
        XCTAssertEqual(ContextTokenEstimate.measured(estimate: 50_000, reading: Reading(reported: 80_000, estimated: 50_000)), 80_000)
        // Shrunk to a fifth by a compaction: the shortfall shrinks with it.
        XCTAssertEqual(ContextTokenEstimate.measured(estimate: 10_000, reading: Reading(reported: 80_000, estimated: 50_000)), 16_000)
        // An estimate that ran high is left alone: the check never reads lower than the estimate.
        XCTAssertEqual(ContextTokenEstimate.measured(estimate: 60_000, reading: Reading(reported: 40_000, estimated: 50_000)), 60_000)
        // A nonsense report counts for three times its estimate at most.
        XCTAssertEqual(ContextTokenEstimate.measured(estimate: 1_000, reading: Reading(reported: 9_000_000, estimated: 1_000)), 4_000)
        XCTAssertEqual(ContextTokenEstimate.measured(estimate: 500, reading: Reading(reported: 900, estimated: 0)), 500)
    }

    /// The estimate a request is checked against adds up what each message keeps for itself, and has to say what
    /// the full walk says, also after a message changes.
    func testTheKeptShareOfEachMessageAddsUpToTheFullEstimate() {
        let count: (Data) -> Int = { BPETokenizer.shared.countImageTokens($0) }
        var history = [
            AgentMessage(role: .user, parts: [.text("日本語のテキスト and some English 👩‍👩‍👧"), .imageData(data: Data([1, 2, 3]), mimeType: "image/png")]),
            AgentMessage(role: .assistant, parts: [.text("ok"), .toolUse(id: "c1", name: "shell_execute", input: ["command": "ls -la", "n": 3])],
                         reasoningContent: String(repeating: "think it over ", count: 40)),
            AgentMessage(role: .user, parts: [.toolResult(id: "c1", name: "shell_execute", content: String(repeating: "line\n", count: 500),
                                                          isError: false, imageData: Data([9]))]),
        ]
        XCTAssertEqual(ContextTokenEstimate.tokens(of: history), ContextTokenEstimate.of(history, imageTokens: count).tokens)
        // A copy shares what was worked out; a change to either is counted again, for that one alone.
        var copy = history
        copy[2].parts[0] = .toolResult(id: "c1", name: "shell_execute", content: "moved to a file", isError: false)
        copy[1].reasoningContent = nil
        XCTAssertEqual(ContextTokenEstimate.tokens(of: copy), ContextTokenEstimate.of(copy, imageTokens: count).tokens)
        XCTAssertEqual(ContextTokenEstimate.tokens(of: history), ContextTokenEstimate.of(history, imageTokens: count).tokens)
        history[0].parts.append(.text("more"))
        XCTAssertEqual(ContextTokenEstimate.tokens(of: history), ContextTokenEstimate.of(history, imageTokens: count).tokens)
        XCTAssertLessThan(ContextTokenEstimate.tokens(of: copy), ContextTokenEstimate.tokens(of: history))
    }

    /// Reasoning a provider wants back rides in every later request. The
    /// Senko model's is an opaque blob far larger than the visible turn, and
    /// leaving it out of the count let a chat reach the gateway's limit with
    /// the estimate at a third of it.
    func testEstimateCountsTheReasoningARequestSendsBack() {
        let blob = "fugu-r1:" + String(repeating: "Ci4DeqPfJOjJfgqc6JS3", count: 1_000)
        let call = AgentMessage(role: .assistant, parts: [.toolUse(id: "c1", name: "t", input: [:])], reasoningContent: blob)
        let bare = AgentMessage(role: .assistant, parts: [.toolUse(id: "c1", name: "t", input: [:])])
        let base = ContextTokenEstimate.of([bare]) { _ in 0 }.tokens
        // Text without word breaks takes about three tokens for four characters.
        XCTAssertEqual(ContextTokenEstimate.of([call]) { _ in 0 }.tokens - base, blob.count * 3 / 4)

        // Readable reasoning is priced like any other text.
        let prose = String(repeating: "weigh the two options ", count: 100)
        let thought = AgentMessage(role: .assistant, parts: [.toolUse(id: "c1", name: "t", input: [:])], reasoningContent: prose)
        XCTAssertEqual(ContextTokenEstimate.of([thought]) { _ in 0 }.tokens - base, Int(Double(prose.count) / 3.5))

        // Reasoning kept only for display is sent back as an empty field.
        let shown = AgentMessage(role: .assistant, parts: [.toolUse(id: "c1", name: "t", input: [:])],
                                 reasoningContent: ContextTokenEstimate.unsentReasoningMarker + blob)
        XCTAssertEqual(ContextTokenEstimate.of([shown]) { _ in 0 }.tokens, base)
        // A user message never carries reasoning.
        let user = AgentMessage(role: .user, parts: [.text("hi")], reasoningContent: blob)
        XCTAssertEqual(ContextTokenEstimate.of([user]) { _ in 0 }.tokens, ContextTokenEstimate.of([AgentMessage(role: .user, parts: [.text("hi")])]) { _ in 0 }.tokens)
    }

    /// With the reasoning priced, a latest turn too heavy for the lead is cut
    /// to its newest rounds instead of going out whole after a compaction.
    func testLeadDropsOlderRoundsOfATurnHeavyWithReasoning() {
        let blob = String(repeating: "Ci4DeqPfJOjJfgqc6JS3", count: 400)   // 6,000 tokens a round
        var history = [AgentMessage(role: .user, parts: [.text("make a model")])]
        for round in 0..<6 {
            history.append(AgentMessage(role: .assistant, parts: [.toolUse(id: "c\(round)", name: "t", input: [:])], reasoningContent: blob))
            history.append(AgentMessage(role: .user, parts: [.toolResult(id: "c\(round)", name: "t", content: "ok", isError: false)]))
        }
        let lead = CompactionMath.planLead(in: history, anchorIdx: history.count - 1, maxUserTextTurns: 3, maxMessages: 100, tokenBudget: 8_000) {
            ContextTokenEstimate.of([history[$0]]) { _ in 0 }.tokens
        }
        XCTAssertEqual(lead.pinned, 0)
        XCTAssertEqual(lead.start, history.count - 2, "only the newest round fits beside the request")
    }

    /// Under a compact marker only what the request carries is a candidate:
    /// offloading a result the summary stands in for frees nothing.
    func testOffloadCandidatesAreOnlyWhatTheRequestCarries() {
        let big = String(repeating: "x", count: 600)
        var history = (0..<5).map { AgentMessage(role: .user, parts: [.toolResult(id: "r\($0)", name: "t", content: big, isError: false)]) }
        history += (0..<4).map { _ in AgentMessage(role: .user, parts: [.text("tail")]) }
        let found = ContextOffload.candidates(in: history, sent: IndexSet([1, 3, 4]), leftOut: ["r3"]) { _ in 1 }
        XCTAssertEqual(Set(found.list.map(\.toolId)), ["r1", "r4"], "r0 and r2 are folded away, r3 is dropped from the lead")
    }
}
