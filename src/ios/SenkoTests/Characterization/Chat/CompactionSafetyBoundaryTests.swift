import XCTest
@testable import Senko

private actor LateSummaryGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var entered = false
    func wait() async {
        entered = true
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { continuation?.resume(); continuation = nil }
}

private final class LateSummaryProvider: LLMProvider, @unchecked Sendable {
    let model: LLMModel
    let name = "LateSummaryFixture"
    let gate = LateSummaryGate()
    var probeProgress = false
    var pendingStream: AsyncThrowingStream<LLMStreamChunk, Error>.Continuation?
    init(model: LLMModel) { self.model = model }
    func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int, temperature: Double?) async throws -> LLMResponse {
        throw CancellationError()
    }
    func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int,
                       temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        // Deliberately return a buffered answer after cancellation, as an
        // uncooperative transport can. The caller must decide whether to commit it.
        if probeProgress {
            return AsyncThrowingStream { continuation in
                pendingStream = continuation
                continuation.yield(.text("A short summary."))
            }
        }
        await gate.wait()
        return AsyncThrowingStream { continuation in
            continuation.yield(.started)
            continuation.yield(.text("A late summary that must not replace the conversation."))
            continuation.yield(.finished(stopReason: "end_turn"))
            continuation.finish()
        }
    }
}

@MainActor final class CompactionSafetyBoundaryTests: XCTestCase {
    private let harness = AgentLoopHarness()
    private var summary: LateSummaryProvider!
    private var savedProvider: ((ModelEntry) async throws -> any LLMProvider)!

    override func setUp() async throws {
        await harness.start()
        harness.vm.kernelStatus = .booted
        summary = LateSummaryProvider(model: harness.entries[0].model)
        savedProvider = AIChatViewModel.summaryProvider
        let provider = summary!
        AIChatViewModel.summaryProvider = { _ in provider }
        for index in 0..<3 {
            harness.provider.script(.reply(AgentScript.text("answer \(index)") + [AgentScript.endTurn]))
            harness.vm.inputText = "question \(index)"
            harness.vm.send()
            let idle = await harness.waitUntil { !self.harness.vm.isProcessing }
            XCTAssertTrue(idle)
        }
    }

    override func tearDown() async throws {
        await summary.gate.release()
        if let task = harness.vm.compactTask { task.cancel(); await task.value }
        AIChatViewModel.summaryProvider = savedProvider
        await harness.stop()
    }

    func testCompactionReliefDecisionMatrix() throws {
        let vm = harness.vm!
        vm.cachedLatestMarker = nil
        let threshold = ContextPolicy(contextWindow: vm.effectiveContextWindow(for: harness.entries[0].model)).compactThreshold
        XCTAssertGreaterThan(threshold, 0)
        func prose(_ characters: Int) -> String {
            String(String(repeating: "word ", count: (characters + 4) / 5).prefix(characters))
        }
        func user(_ text: String) -> AgentMessage { AgentMessage(role: .user, parts: [.text(text)]) }
        func assistant(_ text: String) -> AgentMessage { AgentMessage(role: .assistant, parts: [.text(text)]) }
        let long = prose(threshold * 7 / 2)
        let call = AgentMessage(role: .assistant, parts: [.toolUse(id: "matrix", name: "shell_execute", input: ["command": "read"])] )
        let result = AgentMessage(role: .user, parts: [.toolResult(id: "matrix", name: "shell_execute", content: long + long, isError: false)])
        var cases: [(String, [AgentMessage], Int)] = [
            ("empty", [], 0),
            ("one-small-user", [user("short")], 0),
            ("one-large-user", [user(long + long)], 0),
            ("three-large-users", [user(long), assistant("one"), user(long), assistant("two"), user(long)], 0),
            ("old-large-user", [user(long + long), assistant("one"), user("small2"), assistant("two"), user("small3"), assistant("three"), user("small4")], 0),
            ("large-assistant", [user("short"), assistant(long + long)], 0),
            ("large-tool-result", [user("short"), call, result], 0),
            ("large-current-tool-after-three-turns", [user("one"), assistant("a"), user("two"), assistant("b"), user("three"), call, result], 0),
            ("overhead-at-threshold", [user("short")], threshold),
            ("overhead-above-threshold-empty", [], threshold + 1)
        ]
        for difference in [-16385, -16384, -8193, -8192, -4097, -4096, -2049, -2048, -1025, -1024, -1, 0, 1] {
            cases.append(("user-threshold-\(difference)", [user(prose((threshold + difference) * 7 / 2))], 0))
        }
        var observations: [[String: Any]] = []
        for saved in [false, true] {
            for (label, history, overhead) in cases {
                vm.agentHistory = history.enumerated().map { index, entry in
                    var entry = entry
                    if saved { entry.dbMessageId = "matrix-\(index)" }
                    return entry
                }
                vm.requestOverheadTokens = overhead
                observations.append(["label": (saved ? "saved-" : "") + label, "canRelieve": vm.compactionCanRelieve(),
                                     "estimatedTokens": vm.estimateContextTokens(), "check": String(describing: vm.checkContextBeforeSend())])
                if let anchor = vm.agentHistory.last(where: { $0.dbMessageId != nil })?.dbMessageId {
                    vm.cachedLatestMarker = CompactMarker(id: "prospective", sessionId: harness.sid, summary: "", firstKeptSortOrder: 100, compactedCount: 1, createdAt: Date(), uiBoundarySortOrder: nil, boundaryMessageId: nil, firstKeptMessageId: nil, lastCompactedMessageId: anchor, version: 2)
                    observations[observations.count - 1]["prospectiveTokens"] = vm.estimateContextTokens()
                    vm.cachedLatestMarker = nil
                }
            }
        }
        let expected = try JSONSerialization.jsonObject(with: Data(#"[{"canRelieve":true,"check":"ok","estimatedTokens":0,"label":"empty"},{"canRelieve":true,"check":"ok","estimatedTokens":1,"label":"one-small-user"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216000,"label":"one-large-user"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":324001,"label":"three-large-users"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216008,"label":"old-large-user"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216001,"label":"large-assistant"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216006,"label":"large-tool-result"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216008,"label":"large-current-tool-after-three-turns"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":108001,"label":"overhead-at-threshold"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":108001,"label":"overhead-above-threshold-empty"},{"canRelieve":true,"check":"ok","estimatedTokens":91614,"label":"user-threshold--16385"},{"canRelieve":true,"check":"ok","estimatedTokens":91616,"label":"user-threshold--16384"},{"canRelieve":true,"check":"ok","estimatedTokens":99806,"label":"user-threshold--8193"},{"canRelieve":true,"check":"ok","estimatedTokens":99808,"label":"user-threshold--8192"},{"canRelieve":true,"check":"ok","estimatedTokens":103902,"label":"user-threshold--4097"},{"canRelieve":true,"check":"ok","estimatedTokens":103904,"label":"user-threshold--4096"},{"canRelieve":true,"check":"ok","estimatedTokens":105950,"label":"user-threshold--2049"},{"canRelieve":true,"check":"ok","estimatedTokens":105952,"label":"user-threshold--2048"},{"canRelieve":true,"check":"ok","estimatedTokens":106974,"label":"user-threshold--1025"},{"canRelieve":true,"check":"ok","estimatedTokens":106976,"label":"user-threshold--1024"},{"canRelieve":true,"check":"ok","estimatedTokens":107998,"label":"user-threshold--1"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":108000,"label":"user-threshold-0"},{"canRelieve":true,"check":"needsCompact","estimatedTokens":108000,"label":"user-threshold-1"},{"canRelieve":true,"check":"ok","estimatedTokens":0,"label":"saved-empty"},{"canRelieve":true,"check":"ok","estimatedTokens":1,"label":"saved-one-small-user","prospectiveTokens":210},{"canRelieve":false,"check":"needsCompact","estimatedTokens":216000,"label":"saved-one-large-user","prospectiveTokens":216209},{"canRelieve":false,"check":"needsCompact","estimatedTokens":324001,"label":"saved-three-large-users","prospectiveTokens":324210},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216008,"label":"saved-old-large-user","prospectiveTokens":216},{"canRelieve":false,"check":"needsCompact","estimatedTokens":216001,"label":"saved-large-assistant","prospectiveTokens":216210},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216006,"label":"saved-large-tool-result","prospectiveTokens":210},{"canRelieve":true,"check":"needsCompact","estimatedTokens":216008,"label":"saved-large-current-tool-after-three-turns","prospectiveTokens":212},{"canRelieve":false,"check":"needsCompact","estimatedTokens":108001,"label":"saved-overhead-at-threshold","prospectiveTokens":108210},{"canRelieve":true,"check":"needsCompact","estimatedTokens":108001,"label":"saved-overhead-above-threshold-empty"},{"canRelieve":true,"check":"ok","estimatedTokens":91614,"label":"saved-user-threshold--16385","prospectiveTokens":91824},{"canRelieve":true,"check":"ok","estimatedTokens":91616,"label":"saved-user-threshold--16384","prospectiveTokens":91825},{"canRelieve":true,"check":"ok","estimatedTokens":99806,"label":"saved-user-threshold--8193","prospectiveTokens":100016},{"canRelieve":true,"check":"ok","estimatedTokens":99808,"label":"saved-user-threshold--8192","prospectiveTokens":100017},{"canRelieve":true,"check":"ok","estimatedTokens":103902,"label":"saved-user-threshold--4097","prospectiveTokens":104112},{"canRelieve":true,"check":"ok","estimatedTokens":103904,"label":"saved-user-threshold--4096","prospectiveTokens":104113},{"canRelieve":true,"check":"ok","estimatedTokens":105950,"label":"saved-user-threshold--2049","prospectiveTokens":106160},{"canRelieve":true,"check":"ok","estimatedTokens":105952,"label":"saved-user-threshold--2048","prospectiveTokens":106161},{"canRelieve":true,"check":"ok","estimatedTokens":106974,"label":"saved-user-threshold--1025","prospectiveTokens":107184},{"canRelieve":true,"check":"ok","estimatedTokens":106976,"label":"saved-user-threshold--1024","prospectiveTokens":107185},{"canRelieve":false,"check":"ok","estimatedTokens":107998,"label":"saved-user-threshold--1","prospectiveTokens":108208},{"canRelieve":false,"check":"needsCompact","estimatedTokens":108000,"label":"saved-user-threshold-0","prospectiveTokens":108209},{"canRelieve":false,"check":"needsCompact","estimatedTokens":108000,"label":"saved-user-threshold-1","prospectiveTokens":108210}]"#.utf8)) as! NSArray
        // #1041 lowers the 128K threshold from 108,000 to 106,496; #1042
        // bounds the retained lead. Preserve the original matrix above and
        // apply only these reviewed integration deltas to its named fields.
        let adjustments = try JSONSerialization.jsonObject(with: Data(#"{"large-assistant":{"estimatedTokens":212993},"large-current-tool-after-three-turns":{"estimatedTokens":213000},"large-tool-result":{"estimatedTokens":212998},"old-large-user":{"estimatedTokens":213000},"one-large-user":{"estimatedTokens":212992},"overhead-above-threshold-empty":{"estimatedTokens":106497},"overhead-at-threshold":{"estimatedTokens":106497},"saved-large-assistant":{"canRelieve":true,"estimatedTokens":212993,"prospectiveTokens":210},"saved-large-current-tool-after-three-turns":{"estimatedTokens":213000},"saved-large-tool-result":{"estimatedTokens":212998},"saved-old-large-user":{"estimatedTokens":213000},"saved-one-large-user":{"canRelieve":true,"estimatedTokens":212992,"prospectiveTokens":8235},"saved-overhead-above-threshold-empty":{"estimatedTokens":106497},"saved-overhead-at-threshold":{"estimatedTokens":106497,"prospectiveTokens":106706},"saved-three-large-users":{"canRelieve":true,"estimatedTokens":319489,"prospectiveTokens":8235},"saved-user-threshold--1":{"canRelieve":true,"estimatedTokens":106494,"prospectiveTokens":8235},"saved-user-threshold--1024":{"estimatedTokens":105472,"prospectiveTokens":8235},"saved-user-threshold--1025":{"estimatedTokens":105470,"prospectiveTokens":8235},"saved-user-threshold--16384":{"estimatedTokens":90112,"prospectiveTokens":8235},"saved-user-threshold--16385":{"estimatedTokens":90110,"prospectiveTokens":8235},"saved-user-threshold--2048":{"estimatedTokens":104448,"prospectiveTokens":8235},"saved-user-threshold--2049":{"estimatedTokens":104446,"prospectiveTokens":8235},"saved-user-threshold--4096":{"estimatedTokens":102400,"prospectiveTokens":8235},"saved-user-threshold--4097":{"estimatedTokens":102398,"prospectiveTokens":8235},"saved-user-threshold--8192":{"estimatedTokens":98304,"prospectiveTokens":8235},"saved-user-threshold--8193":{"estimatedTokens":98302,"prospectiveTokens":8235},"saved-user-threshold-0":{"canRelieve":true,"estimatedTokens":106496,"prospectiveTokens":8235},"saved-user-threshold-1":{"canRelieve":true,"estimatedTokens":106496,"prospectiveTokens":8235},"three-large-users":{"estimatedTokens":319489},"user-threshold--1":{"estimatedTokens":106494},"user-threshold--1024":{"estimatedTokens":105472},"user-threshold--1025":{"estimatedTokens":105470},"user-threshold--16384":{"estimatedTokens":90112},"user-threshold--16385":{"estimatedTokens":90110},"user-threshold--2048":{"estimatedTokens":104448},"user-threshold--2049":{"estimatedTokens":104446},"user-threshold--4096":{"estimatedTokens":102400},"user-threshold--4097":{"estimatedTokens":102398},"user-threshold--8192":{"estimatedTokens":98304},"user-threshold--8193":{"estimatedTokens":98302},"user-threshold-0":{"estimatedTokens":106496},"user-threshold-1":{"estimatedTokens":106496}}"#.utf8)) as! [String: [String: Any]]
        let integrated = (expected as! [[String: Any]]).map { original -> [String: Any] in
            var result = original
            for (key, value) in adjustments[original["label"] as! String] ?? [:] { result[key] = value }
            return result
        }
        XCTAssertEqual(observations as NSArray, integrated as NSArray)
    }

    func testLateSummaryAfterCancelDoesNotCommitAMarker() async throws {
        let vm = harness.vm!
        let before = await harness.rows()
        vm.compactAll()
        let deadline = Date().addingTimeInterval(5)
        while !(await summary.gate.entered), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let entered = await summary.gate.entered
        XCTAssertTrue(entered)
        let task = try XCTUnwrap(vm.compactTask)
        let status = vm.messages.last { $0.systemIcon == "arrow.down.right.and.arrow.up.left" }
        XCTAssertEqual(status?.content, "Compacting conversation...")
        XCTAssertEqual(status?.isCompactLoading, true)
        XCTAssertTrue(vm.isProcessing)
        XCTAssertTrue(vm.isCompacting)
        vm.cancel()
        await summary.gate.release()
        await task.value
        XCTAssertFalse(vm.isCompacting)
        XCTAssertFalse(vm.isProcessing)
        XCTAssertNil(vm.cachedLatestMarker)
        let persisted = await ChatStore.shared.latestCompactMarker(sessionId: harness.sid)
        XCTAssertNil(persisted)
        let after = await harness.rows()
        XCTAssertEqual(after, before)
    }
    func testCompactionGuardMessages() async throws {
        var observations: [[String: Any]] = []
        func capture(_ label: String, _ vm: AIChatViewModel, result: Bool? = nil) {
            var row: [String: Any] = ["label": label, "text": vm.messages.last?.content ?? "", "icon": vm.messages.last?.systemIcon ?? "",
                                     "processing": vm.isProcessing, "compacting": vm.isCompacting]
            if let result { row["result"] = result }
            observations.append(row)
        }
        let empty = AIChatViewModel()
        empty.compactAll(); capture("too-few", empty)
        let busy = AIChatViewModel(); busy.isProcessing = true
        busy.compactAll(); capture("compact-busy", busy)
        await busy.revertCompact(); capture("revert-busy", busy)
        busy.isProcessing = false
        let none = AIChatViewModel()
        await none.revertCompact(); capture("no-marker", none)
        let activeBusy = AIChatViewModel(); activeBusy.sessionId = harness.sid; activeBusy.isProcessing = true
        await activeBusy.revertCompact(); capture("revert-busy-session", activeBusy)
        activeBusy.isProcessing = false
        let noMarker = AIChatViewModel(); noMarker.sessionId = harness.sid
        await noMarker.revertCompact(); capture("no-marker-session", noMarker)
        let rows = await harness.rows()
        let anchor = try XCTUnwrap(rows.last)
        func marker() -> CompactMarker {
            CompactMarker(id: UUID().uuidString, sessionId: harness.sid, summary: "prior", firstKeptSortOrder: 100,
                          compactedCount: 1, createdAt: Date(), uiBoundarySortOrder: 100, boundaryMessageId: nil,
                          firstKeptMessageId: nil, lastCompactedMessageId: anchor.id, version: 2)
        }
        let missing = AIChatViewModel(); missing.sessionId = harness.sid; missing.cachedLatestMarker = marker()
        await missing.revertCompact(); capture("missing-marker", missing)
        let covered = AIChatViewModel(); covered.sessionId = harness.sid
        covered.messages = harness.vm.messages; covered.agentHistory = harness.vm.agentHistory
        covered.cachedLatestMarker = marker()
        let boundary = try XCTUnwrap(covered.messages.last).id
        let folded = await covered.compactBefore(boundary, includesBoundary: true)
        capture("already-covered", covered, result: folded)
        let unmatched = AIChatViewModel(); unmatched.sessionId = harness.sid; unmatched.messages = harness.vm.messages
        let matched = await unmatched.compactBefore(boundary)
        capture("unmatched-boundary", unmatched, result: matched)
        let expected = try JSONSerialization.jsonObject(with: Data(#"[{"compacting":false,"icon":"arrow.down.right.and.arrow.up.left","label":"too-few","processing":false,"text":"Not enough messages to compact."},{"compacting":false,"icon":"arrow.down.right.and.arrow.up.left","label":"compact-busy","processing":true,"text":"Cannot compact while processing."},{"compacting":false,"icon":"arrow.down.right.and.arrow.up.left","label":"revert-busy","processing":true,"text":"Cannot compact while processing."},{"compacting":false,"icon":"","label":"no-marker","processing":false,"text":""},{"compacting":false,"icon":"arrow.uturn.backward","label":"revert-busy-session","processing":true,"text":"Cannot revert compact while a response is in progress."},{"compacting":false,"icon":"arrow.uturn.backward","label":"no-marker-session","processing":false,"text":"Nothing to revert — no compact marker on this session."},{"compacting":false,"icon":"arrow.uturn.backward","label":"missing-marker","processing":false,"text":"Revert failed: marker not found in DB."},{"compacting":false,"icon":"arrow.down.right.and.arrow.up.left","label":"already-covered","processing":false,"result":false,"text":"Already compacted up to this point."},{"compacting":false,"icon":"arrow.down.right.and.arrow.up.left","label":"unmatched-boundary","processing":false,"result":false,"text":"Cannot compact: boundary not in memory history."}]"#.utf8)) as! NSArray
        // #1041 lowers the 128K threshold from 108,000 to 106,496; #1042
        // bounds the retained lead. Preserve the original matrix above and
        // apply only these reviewed integration deltas to its named fields.
        let adjustments = try JSONSerialization.jsonObject(with: Data(#"{"large-assistant":{"estimatedTokens":212993},"large-current-tool-after-three-turns":{"estimatedTokens":213000},"large-tool-result":{"estimatedTokens":212998},"old-large-user":{"estimatedTokens":213000},"one-large-user":{"estimatedTokens":212992},"overhead-above-threshold-empty":{"estimatedTokens":106497},"overhead-at-threshold":{"estimatedTokens":106497},"saved-large-assistant":{"canRelieve":true,"estimatedTokens":212993,"prospectiveTokens":210},"saved-large-current-tool-after-three-turns":{"estimatedTokens":213000},"saved-large-tool-result":{"estimatedTokens":212998},"saved-old-large-user":{"estimatedTokens":213000},"saved-one-large-user":{"canRelieve":true,"estimatedTokens":212992,"prospectiveTokens":8235},"saved-overhead-above-threshold-empty":{"estimatedTokens":106497},"saved-overhead-at-threshold":{"estimatedTokens":106497,"prospectiveTokens":106706},"saved-three-large-users":{"canRelieve":true,"estimatedTokens":319489,"prospectiveTokens":8235},"saved-user-threshold--1":{"canRelieve":true,"estimatedTokens":106494,"prospectiveTokens":8235},"saved-user-threshold--1024":{"estimatedTokens":105472,"prospectiveTokens":8235},"saved-user-threshold--1025":{"estimatedTokens":105470,"prospectiveTokens":8235},"saved-user-threshold--16384":{"estimatedTokens":90112,"prospectiveTokens":8235},"saved-user-threshold--16385":{"estimatedTokens":90110,"prospectiveTokens":8235},"saved-user-threshold--2048":{"estimatedTokens":104448,"prospectiveTokens":8235},"saved-user-threshold--2049":{"estimatedTokens":104446,"prospectiveTokens":8235},"saved-user-threshold--4096":{"estimatedTokens":102400,"prospectiveTokens":8235},"saved-user-threshold--4097":{"estimatedTokens":102398,"prospectiveTokens":8235},"saved-user-threshold--8192":{"estimatedTokens":98304,"prospectiveTokens":8235},"saved-user-threshold--8193":{"estimatedTokens":98302,"prospectiveTokens":8235},"saved-user-threshold-0":{"canRelieve":true,"estimatedTokens":106496,"prospectiveTokens":8235},"saved-user-threshold-1":{"canRelieve":true,"estimatedTokens":106496,"prospectiveTokens":8235},"three-large-users":{"estimatedTokens":319489},"user-threshold--1":{"estimatedTokens":106494},"user-threshold--1024":{"estimatedTokens":105472},"user-threshold--1025":{"estimatedTokens":105470},"user-threshold--16384":{"estimatedTokens":90112},"user-threshold--16385":{"estimatedTokens":90110},"user-threshold--2048":{"estimatedTokens":104448},"user-threshold--2049":{"estimatedTokens":104446},"user-threshold--4096":{"estimatedTokens":102400},"user-threshold--4097":{"estimatedTokens":102398},"user-threshold--8192":{"estimatedTokens":98304},"user-threshold--8193":{"estimatedTokens":98302},"user-threshold-0":{"estimatedTokens":106496},"user-threshold-1":{"estimatedTokens":106496}}"#.utf8)) as! [String: [String: Any]]
        let integrated = (expected as! [[String: Any]]).map { original -> [String: Any] in
            var result = original
            for (key, value) in adjustments[original["label"] as! String] ?? [:] { result[key] = value }
            return result
        }
        XCTAssertEqual(observations as NSArray, integrated as NSArray)
    }


    func testSummaryProgressAndMissingAnchor() async throws {
        let vm = harness.vm!
        vm.agentHistory = vm.agentHistory.enumerated().map { index, entry in var copy = entry; copy.dbMessageId = "missing-row-\(index)"; return copy }
        summary.probeProgress = true
        let boundary = try XCTUnwrap(vm.messages.last).id
        let task = Task { await vm.compactBefore(boundary, includesBoundary: true) }
        let ready = await harness.waitUntil {
            self.summary.pendingStream != nil && vm.messages.last?.content != "Compacting conversation..."
        }
        XCTAssertTrue(ready)
        let progress = vm.messages.last?.content ?? ""
        summary.pendingStream?.finish()
        let folded = await task.value
        let observed: [String: Any] = ["progress": progress, "final": vm.messages.last?.content ?? "", "result": folded]
        XCTAssertEqual(observed as NSDictionary, ["final": "Compaction failed: could not anchor marker to a persisted message.", "progress": "Compacting conversation... (16 chars)", "result": false] as NSDictionary)
        XCTAssertNil(vm.cachedLatestMarker)
    }

    // The unchanged implementation crashes for this input (recorded before
    // replacement). No stored row or summary marker may be lost or invented.
    func testUnpersistedHistoryRefusesMarkerWithoutCrashing() async throws {
        let vm = harness.vm!
        let before = await harness.rows()
        vm.agentHistory = vm.agentHistory.map { entry in
            var copy = entry
            copy.dbMessageId = nil
            return copy
        }
        let provider = ScriptedSummaryProvider(model: harness.entries[0].model)
        provider.steps = [.summary("A summary without a stored anchor.")]
        AIChatViewModel.summaryProvider = { _ in provider }
        let id = try XCTUnwrap(vm.messages.last).id
        let folded = await vm.compactBefore(id, includesBoundary: true)
        XCTAssertFalse(folded)
        XCTAssertEqual(vm.messages.last?.content, "Compaction failed: could not anchor marker to a persisted message.")
        XCTAssertFalse(vm.isProcessing)
        XCTAssertFalse(vm.isCompacting)
        XCTAssertNil(vm.cachedLatestMarker)
        let marker = await ChatStore.shared.latestCompactMarker(sessionId: harness.sid)
        XCTAssertNil(marker)
        let after = await harness.rows()
        XCTAssertEqual(after, before)
    }

}
