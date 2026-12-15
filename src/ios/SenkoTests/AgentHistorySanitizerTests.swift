import XCTest
@testable import Senko

/// Characterisation tests for the history the model is sent: orphan
/// tool_use / tool_result repair, the compact-marker slice
/// (`effectiveAgentHistory`), and the empty-response reminder.
///
/// The effective-history and orphan-drop expectations were captured against
/// the view-model implementation before it moved into `AgentHistorySanitizer`.
/// The in-loop repair (`repairToolPairing`) was inline in runAgentLoop and had
/// no callable form, so its expectations are taken from reading that code.
@MainActor
final class AgentHistorySanitizerTests: XCTestCase {

    private let summary = "Earlier: the user set up a project."

    // MARK: Builders

    private func user(_ text: String, db: String? = nil) -> AgentMessage {
        AgentMessage(role: .user, parts: [.text(text)], dbMessageId: db)
    }

    private func assistant(_ text: String, db: String? = nil) -> AgentMessage {
        AgentMessage(role: .assistant, parts: [.text(text)], dbMessageId: db)
    }

    private func calls(_ ids: [String], text: String? = nil, db: String? = nil, interrupted: Bool = false) -> AgentMessage {
        var parts: [AgentContentPart] = text.map { [.text($0)] } ?? []
        parts += ids.map { .toolUse(id: $0, name: "tool_\($0)", input: [:]) }
        return AgentMessage(role: .assistant, parts: parts, isInterrupted: interrupted, dbMessageId: db)
    }

    private func results(_ ids: [String], content: String = "ok", db: String? = nil) -> AgentMessage {
        AgentMessage(
            role: .user,
            parts: ids.map { .toolResult(id: $0, name: "tool_\($0)", content: content, isError: false) },
            dbMessageId: db
        )
    }

    private func v2Marker(anchor: String?) -> CompactMarker {
        CompactMarker(
            id: "marker-v2", sessionId: "s", summary: summary, firstKeptSortOrder: 0,
            compactedCount: 3, createdAt: Date(timeIntervalSince1970: 0), uiBoundarySortOrder: nil,
            boundaryMessageId: nil, firstKeptMessageId: nil, lastCompactedMessageId: anchor, version: 2
        )
    }

    private func v1Marker(firstKept: String? = nil, boundary: String? = nil, lastCompacted: String? = nil) -> CompactMarker {
        CompactMarker(
            id: "marker-v1", sessionId: "s", summary: summary, firstKeptSortOrder: 0,
            compactedCount: 3, createdAt: Date(timeIntervalSince1970: 0), uiBoundarySortOrder: nil,
            boundaryMessageId: boundary, firstKeptMessageId: firstKept, lastCompactedMessageId: lastCompacted
        )
    }

    /// One line per message: role, db id, then each part. The wrapped summary
    /// prints as SUMMARY so slices stay readable.
    private func describe(_ history: [AgentMessage]) -> [String] {
        let wrapped = AIChatViewModel.compactSummaryWrappedText(summary)
        let continuing = CompactionMath.wrappedSummary(summary, continuing: true)
        return history.map { msg in
            let parts = msg.parts.map { part -> String in
                switch part {
                case .text(let t): return t == wrapped ? "SUMMARY" : t == continuing ? "SUMMARY+continue" : "text(\(t))"
                case .toolUse(let id, let name, _): return "use(\(id),\(name))"
                case .toolResult(let id, let name, let content, let isError, _, _, _, _):
                    let body = content.count > 40 ? "\(content.count)c" : content
                    return "result(\(id),\(name),\(isError ? "error" : "ok"),\(body))"
                case .imageData: return "image"
                }
            }
            let flags = msg.isInterrupted ? " interrupted" : ""
            return "\(msg.role.rawValue)[\(msg.dbMessageId ?? "-")\(flags)] " + parts.joined(separator: " ")
        }
    }

    private let placeholder = "Tool execution was interrupted by an unexpected error."

    // MARK: Seams

    private func dropOrphans(_ history: [AgentMessage]) -> [AgentMessage] {
        AgentHistorySanitizer.pairedForRequest(history, logger: Senko.AppLogger(category: "test"))
    }

    private func repair(_ history: [AgentMessage]) -> [AgentMessage] {
        var copy = history
        _ = AgentHistorySanitizer.repairToolPairing(&copy, logger: Senko.AppLogger(category: "test"))
        return copy
    }

    private func effective(_ history: [AgentMessage], marker: CompactMarker?) -> [AgentMessage] {
        let vm = AIChatViewModel()
        vm.agentHistory = history
        vm.cachedLatestMarker = marker
        return vm.effectiveAgentHistory()
    }

    private func effectiveUncounted(_ history: [AgentMessage], marker: CompactMarker?) -> [AgentMessage] {
        let vm = AIChatViewModel()
        vm.agentHistory = history
        vm.cachedLatestMarker = marker
        return vm.effectiveAgentHistoryUncounted()
    }

    /// Ten messages; one round has a tool call, the anchor is a4.
    private func standardHistory(resultContent: String = "ok", toolText: String? = nil) -> [AgentMessage] {
        [
            user("q1", db: "u1"),
            assistant("r1", db: "a1"),
            user("q2", db: "u2"),
            calls(["t1"], text: toolText, db: "a2"),
            results(["t1"], content: resultContent, db: "r1"),
            assistant("r2", db: "a3"),
            user("q3", db: "u3"),
            assistant("r3", db: "a4"),
            user("q4", db: "u4"),
            assistant("r4", db: "a5"),
        ]
    }

    // MARK: pairedForRequest

    func testPairedHistoryIsUnchanged() {
        let history = [user("q"), calls(["t1"]), results(["t1"]), calls(["t2"]), results(["t2"]), assistant("done")]
        XCTAssertEqual(describe(dropOrphans(history)), describe(history))
    }

    func testOrphanResultIsDroppedAndEmptiedMessageRemoved() {
        let history = [user("q", db: "u1"), results(["gone"], db: "r1"), assistant("a", db: "a1")]
        XCTAssertEqual(describe(dropOrphans(history)), ["user[u1] text(q)", "assistant[a1] text(a)"])
    }

    func testOrphanResultLeavesSiblingParts() {
        let mixed = AgentMessage(role: .user, parts: [
            .toolResult(id: "gone", name: "x", content: "c", isError: false),
            .text("still here"),
        ], dbMessageId: "m")
        XCTAssertEqual(describe(dropOrphans([user("q"), mixed])), ["user[-] text(q)", "user[m] text(still here)"])
    }

    func testOrphanCallGetsPlaceholderResultRightAfterIt() {
        let history = [user("q"), calls(["t1"], db: "a1"), assistant("next", db: "a2")]
        XCTAssertEqual(describe(dropOrphans(history)), [
            "user[-] text(q)",
            "assistant[a1] use(t1,tool_t1)",
            "user[-] result(t1,tool_t1,error,\(placeholder.count)c)",
            "assistant[a2] text(next)",
        ])
    }

    func testTrailingCallsAreInFlightNotOrphans() {
        let history = [user("q"), calls(["t1", "t2"])]
        XCTAssertEqual(describe(dropOrphans(history)), describe(history))
    }

    func testParallelCallsWithOneMissingResult() {
        let history = [user("q"), calls(["t1", "t2"], db: "a1"), results(["t1"], db: "r1"), assistant("done")]
        XCTAssertEqual(describe(dropOrphans(history)), [
            "user[-] text(q)",
            "assistant[a1] use(t1,tool_t1) use(t2,tool_t2)",
            "user[-] result(t2,tool_t2,error,\(placeholder.count)c)",
            "user[r1] result(t1,tool_t1,ok,ok)",
            "assistant[-] text(done)",
        ])
    }

    func testInterleavedCallsWithBothKindsOfOrphan() {
        let history = [
            user("q"),
            calls(["t1"]), results(["t1"]),
            calls(["t2"]),
            results(["t9"]),
            calls(["t3"]), results(["t3"]),
            assistant("done"),
        ]
        XCTAssertEqual(describe(dropOrphans(history)), [
            "user[-] text(q)",
            "assistant[-] use(t1,tool_t1)", "user[-] result(t1,tool_t1,ok,ok)",
            "assistant[-] use(t2,tool_t2)", "user[-] result(t2,tool_t2,error,\(placeholder.count)c)",
            "assistant[-] use(t3,tool_t3)", "user[-] result(t3,tool_t3,ok,ok)",
            "assistant[-] text(done)",
        ])
    }

    func testResultBeforeItsCallStillCountsAsPaired() {
        // Pairing is by id across the whole slice, not by position.
        let history = [user("q"), results(["t1"]), calls(["t1"]), assistant("done")]
        XCTAssertEqual(describe(dropOrphans(history)), describe(history))
    }

    // MARK: repairToolPairing (runAgentLoop entry pass)

    func testRepairRemovesOrphanResultsAndRebuildsTheMessage() {
        let mixed = AgentMessage(role: .user, parts: [
            .toolResult(id: "gone", name: "x", content: "c", isError: false),
            .text("kept"),
        ], dbMessageId: "m")
        // The rebuilt message keeps only role and parts (db id is dropped).
        XCTAssertEqual(describe(repair([user("q", db: "u"), results(["gone"], db: "r"), mixed])), [
            "user[u] text(q)",
            "user[-] text(kept)",
        ])
    }

    func testRepairLeavesOrphanResultsInAssistantMessages() {
        let odd = AgentMessage(role: .assistant, parts: [.toolResult(id: "gone", name: "x", content: "c", isError: false)])
        XCTAssertEqual(describe(repair([user("q"), odd])), describe([user("q"), odd]))
    }

    func testRepairInjectsPlaceholdersIncludingForTheLastAssistant() {
        let history = [user("q"), calls(["t1"], db: "a1"), results(["t1"]), calls(["t2", "t3"], db: "a2")]
        XCTAssertEqual(describe(repair(history)), [
            "user[-] text(q)",
            "assistant[a1] use(t1,tool_t1)",
            "user[-] result(t1,tool_t1,ok,ok)",
            "assistant[a2] use(t2,tool_t2) use(t3,tool_t3)",
            "user[-] result(t2,tool_t2,error,\(placeholder.count)c) result(t3,tool_t3,error,\(placeholder.count)c)",
        ])
    }

    func testRepairHandlesBothOrphanKindsAndReportsCounts() {
        var history = [user("q"), calls(["t1"]), results(["t9"]), calls(["t2"]), results(["t2"]), calls(["t3"])]
        let report = AgentHistorySanitizer.repairToolPairing(&history, logger: Senko.AppLogger(category: "test"))
        XCTAssertEqual(report.removedResults, 1)
        XCTAssertEqual(report.patchedAssistantMessages, 2)
        XCTAssertEqual(describe(history), [
            "user[-] text(q)",
            "assistant[-] use(t1,tool_t1)",
            "user[-] result(t1,tool_t1,error,\(placeholder.count)c)",
            "assistant[-] use(t2,tool_t2)",
            "user[-] result(t2,tool_t2,ok,ok)",
            "assistant[-] use(t3,tool_t3)",
            "user[-] result(t3,tool_t3,error,\(placeholder.count)c)",
        ])
    }

    func testRepairOnCleanHistoryIsANoOp() {
        var history = [user("q", db: "u"), calls(["t1"], db: "a"), results(["t1"], db: "r"), assistant("done", db: "d")]
        let before = describe(history)
        let report = AgentHistorySanitizer.repairToolPairing(&history, logger: Senko.AppLogger(category: "test"))
        XCTAssertEqual(report.removedResults, 0)
        XCTAssertEqual(report.patchedAssistantMessages, 0)
        XCTAssertEqual(describe(history), before)
    }

    // MARK: effectiveAgentHistory without a marker

    func testNoMarkerReturnsHistory() {
        let history = standardHistory()
        XCTAssertEqual(describe(effective(history, marker: nil)), describe(history))
    }

    func testNoMarkerStillRepairsOrphans() {
        let history = [user("q"), results(["gone"]), assistant("a")]
        XCTAssertEqual(describe(effective(history, marker: nil)), ["user[-] text(q)", "assistant[-] text(a)"])
        XCTAssertEqual(describe(effectiveUncounted(history, marker: nil)), describe(history))
    }

    // MARK: effectiveAgentHistory with a v2 marker

    func testV2InjectsSummaryIntoFirstUserAfterAnchor() {
        XCTAssertEqual(describe(effective(standardHistory(), marker: v2Marker(anchor: "a4"))), [
            "user[u1] text(q1)",
            "assistant[a1] text(r1)",
            "user[u2] text(q2)",
            "assistant[a2] use(t1,tool_t1)",
            "user[r1] result(t1,tool_t1,ok,ok)",
            "assistant[a3] text(r2)",
            "user[u3] text(q3)",
            "assistant[a4] text(r3)",
            "user[u4] SUMMARY text(q4)",
            "assistant[a5] text(r4)",
        ])
    }

    func testV2WalkBackStopsAtThreeUserTextTurns() {
        let history = [user("q0", db: "u0"), assistant("r0", db: "a0")] + standardHistory()
        let sent = describe(effective(history, marker: v2Marker(anchor: "a4")))
        XCTAssertEqual(sent.first, "user[u1] text(q1)")
        XCTAssertEqual(sent.count, 10)
    }

    func testV2PrunesLargePreAnchorResultsWithTheirCalls() {
        let big = String(repeating: "x", count: 1001)
        XCTAssertEqual(describe(effective(standardHistory(resultContent: big, toolText: "calling"), marker: v2Marker(anchor: "a4"))), [
            "user[u1] text(q1)",
            "assistant[a1] text(r1)",
            "user[u2] text(q2)",
            "assistant[a2] text(calling)",
            "assistant[a3] text(r2)",
            "user[u3] text(q3)",
            "assistant[a4] text(r3)",
            "user[u4] SUMMARY text(q4)",
            "assistant[a5] text(r4)",
        ])
    }

    func testV2KeepsResultsAtTheThousandCharLimit() {
        let atLimit = String(repeating: "x", count: 1000)
        let sent = describe(effective(standardHistory(resultContent: atLimit), marker: v2Marker(anchor: "a4")))
        XCTAssertTrue(sent.contains("user[r1] result(t1,tool_t1,ok,1000c)"), "\(sent)")
    }

    func testV2DoesNotPrunePostAnchorResults() {
        let big = String(repeating: "x", count: 5000)
        let history = [user("q1", db: "u1"), assistant("r1", db: "a1"), user("q2", db: "u2"), calls(["t1"], db: "a2"), results(["t1"], content: big, db: "r1"), assistant("done", db: "a3")]
        XCTAssertEqual(describe(effective(history, marker: v2Marker(anchor: "a1"))), [
            "user[u1] text(q1)",
            "assistant[a1] text(r1)",
            "user[u2] SUMMARY text(q2)",
            "assistant[a2] use(t1,tool_t1)",
            "user[r1] result(t1,tool_t1,ok,5000c)",
            "assistant[a3] text(done)",
        ])
    }

    func testV2ToolResultUserIsNotARoundBoundary() {
        // Anchor is the tool-result row. Walking back must not start the slice
        // on it, or its call would be cut off.
        let history = [user("q1", db: "u1"), calls(["t1"], db: "a1"), results(["t1"], db: "r1"), user("q2", db: "u2")]
        XCTAssertEqual(describe(effective(history, marker: v2Marker(anchor: "r1"))), [
            "user[u1] text(q1)",
            "assistant[a1] use(t1,tool_t1)",
            "user[r1] result(t1,tool_t1,ok,ok)",
            "user[u2] SUMMARY text(q2)",
        ])
    }

    /// No user message after the anchor means the run that compacted is
    /// still going (a send always appends its message first), so the bare
    /// summary is framed as work in progress rather than as background.
    func testV2AppendsStandaloneSummaryWhenNoUserFollowsTheAnchor() {
        let history = [user("q1", db: "u1"), assistant("r1", db: "a1"), assistant("r2", db: "a2")]
        XCTAssertEqual(describe(effective(history, marker: v2Marker(anchor: "a1"))), [
            "user[u1] text(q1)",
            "assistant[a1] text(r1)",
            "assistant[a2] text(r2)",
            "user[-] SUMMARY+continue",
        ])
    }

    /// The run goes on past its compaction: after its next tool round the
    /// summary rides in that round's results, still framed as work in
    /// progress. Only a new message from the user makes it background.
    func testV2SummaryStaysWorkInProgressUntilTheUserSpeaks() {
        let run = [user("q1", db: "u1"), calls(["t1"], db: "a1"), results(["t1"], db: "r1"),
                   calls(["t2"], db: "a2"), results(["t2"], db: "r2")]
        XCTAssertEqual(describe(effective(run, marker: v2Marker(anchor: "r1"))), [
            "user[u1] text(q1)",
            "assistant[a1] use(t1,tool_t1)",
            "user[r1] result(t1,tool_t1,ok,ok)",
            "assistant[a2] use(t2,tool_t2)",
            "user[r2] SUMMARY+continue result(t2,tool_t2,ok,ok)",
        ])
        let resumed = run + [assistant("partial", db: "a3"), user(AIChatViewModel.resumeReminder, db: "u3")]
        XCTAssertEqual(Array(describe(effective(resumed, marker: v2Marker(anchor: "r1"))).suffix(3)), [
            "user[r2] SUMMARY+continue result(t2,tool_t2,ok,ok)",
            "assistant[a3] text(partial)",
            "user[u3] text(\(AIChatViewModel.resumeReminder))",
        ])
        let asked = run + [assistant("done", db: "a3"), user("q2", db: "u2")]
        XCTAssertEqual(Array(describe(effective(asked, marker: v2Marker(anchor: "r1"))).suffix(3)), [
            "user[r2] SUMMARY result(t2,tool_t2,ok,ok)",
            "assistant[a3] text(done)",
            "user[u2] text(q2)",
        ])
    }

    func testV2CopiesAssistantRowsBeforeTheFirstPostAnchorUser() {
        let history = [user("q1", db: "u1"), assistant("r1", db: "a1"), assistant("r1b", db: "a1b"), user("q2", db: "u2")]
        XCTAssertEqual(describe(effective(history, marker: v2Marker(anchor: "u1"))), [
            "user[u1] text(q1)",
            "assistant[a1] text(r1)",
            "assistant[a1b] text(r1b)",
            "user[u2] SUMMARY text(q2)",
        ])
    }

    func testV2UnresolvableAnchorFallsBackToFullHistory() {
        let history = standardHistory()
        XCTAssertEqual(describe(effective(history, marker: v2Marker(anchor: "missing"))), describe(history))
        XCTAssertEqual(describe(effective(history, marker: v2Marker(anchor: nil))), describe(history))
    }

    /// A turn longer than the message cap keeps its request and its newest
    /// messages (it used to leave nothing ahead of the summary).
    func testV2MessageCapKeepsTheRequestAndTheNewestMessages() {
        var history = [user("q0", db: "u0")]
        history += (0..<110).map { assistant("r\($0)", db: "a\($0)") }
        history.append(user("next", db: "un"))
        let sent = describe(effective(history, marker: v2Marker(anchor: "a109")))
        XCTAssertEqual(sent.count, 101, "the request, 99 messages up to the anchor, the next turn")
        XCTAssertEqual(sent.first, "user[u0] text(q0)")
        XCTAssertEqual(sent[1], "assistant[a11] text(r11)")
        XCTAssertEqual(sent[99], "assistant[a109] text(r109)")
        XCTAssertEqual(sent.last, "user[un] SUMMARY text(next)")
    }

    /// The lead is priced as it is sent and kept within the budget: older
    /// turns go first, and a turn too big on its own keeps its request and
    /// newest rounds.
    func testV2LeadStaysWithinTheTokenBudget() {
        let sanitize = { (history: [AgentMessage], budget: Int) in
            AgentHistorySanitizer.effectiveHistory(
                history, marker: self.v2Marker(anchor: "a4"), keepRecentUserTurns: 3,
                leadBudget: AgentHistorySanitizer.LeadBudget(tokens: budget) { $0.parts.count * 10 },
                logger: Senko.AppLogger(category: "test"))
        }
        // Eight single-part messages up to the anchor: 80 fits whole.
        XCTAssertEqual(describe(sanitize(standardHistory(), 80)).count, 10)
        // 25: only the newest turn (u3, a4).
        XCTAssertEqual(describe(sanitize(standardHistory(), 25)), [
            "user[u3] text(q3)",
            "assistant[a4] text(r3)",
            "user[u4] SUMMARY text(q4)",
            "assistant[a5] text(r4)",
        ])
        // A large result and its call cost nothing, as they are not sent: the u2 turn is then three parts (30), not five.
        let big = String(repeating: "x", count: 1001)
        XCTAssertEqual(describe(sanitize(standardHistory(resultContent: big, toolText: "calling"), 50)).first, "user[u2] text(q2)")
    }

    /// What the offloader may touch under a marker.
    func testSentPartsNameWhatTheRequestCarries() {
        let big = String(repeating: "x", count: 1001)
        let history = [user("q0", db: "u0"), assistant("r0", db: "a0")] + standardHistory(resultContent: big)
        XCTAssertNil(AgentHistorySanitizer.sentParts(of: history, marker: nil, keepRecentUserTurns: 3))
        XCTAssertNil(AgentHistorySanitizer.sentParts(of: history, marker: v2Marker(anchor: "missing"), keepRecentUserTurns: 3))
        let v2 = AgentHistorySanitizer.sentParts(of: history, marker: v2Marker(anchor: "a4"), keepRecentUserTurns: 3)
        XCTAssertEqual(v2?.indices, IndexSet(integersIn: 2..<12), "from the third-last user turn on; q0 and r0 are folded")
        XCTAssertEqual(v2?.leftOut, ["t1"], "the large result and its call are not sent")
        let v1 = AgentHistorySanitizer.sentParts(of: history, marker: v1Marker(firstKept: "u3"), keepRecentUserTurns: 3)
        XCTAssertEqual(v1?.indices, IndexSet(integersIn: 8..<12))
        XCTAssertEqual(v1?.leftOut, [])
        let all = AgentHistorySanitizer.sentParts(of: history, marker: v1Marker(lastCompacted: "a4"), keepRecentUserTurns: 3)
        XCTAssertEqual(all?.indices, IndexSet(integersIn: 10..<12))
    }

    func testV2OrphanAcrossTheSliceIsRepairedOnTheWayOut() {
        // The call sits before the kept messages (more than 100 back), its
        // result after the anchor. The summary goes into the first
        // post-anchor user row even though that row is a tool result, and the
        // outgoing pass then strips the orphaned result from beside it.
        var history = [user("q0", db: "u0"), calls(["t1"], db: "c0")]
        history += (0..<105).map { assistant("r\($0)", db: "a\($0)") }
        history += [results(["t1"], db: "r1"), user("next", db: "un")]
        let uncounted = describe(effectiveUncounted(history, marker: v2Marker(anchor: "a104")))
        XCTAssertEqual(uncounted.count, 102)
        XCTAssertEqual(Array(uncounted.prefix(2)), ["user[u0] text(q0)", "assistant[a6] text(r6)"])
        XCTAssertEqual(Array(uncounted.suffix(2)), ["user[r1] SUMMARY result(t1,tool_t1,ok,ok)", "user[un] text(next)"])
        XCTAssertEqual(Array(describe(effective(history, marker: v2Marker(anchor: "a104"))).suffix(2)), [
            "user[r1] SUMMARY",
            "user[un] text(next)",
        ])
    }

    // MARK: effectiveAgentHistory with a v1 marker

    func testV1FirstKeptPrependsStandaloneSummary() {
        XCTAssertEqual(describe(effective(standardHistory(), marker: v1Marker(firstKept: "u4"))), [
            "user[-] SUMMARY",
            "user[u4] text(q4)",
            "assistant[a5] text(r4)",
        ])
    }

    func testV1BoundaryIdIsTheFallbackForFirstKept() {
        XCTAssertEqual(describe(effective(standardHistory(), marker: v1Marker(boundary: "u4"))).count, 3)
    }

    func testV1FirstKeptOnAToolResultDropsTheOrphan() {
        let sent = describe(effective(standardHistory(), marker: v1Marker(firstKept: "r1")))
        XCTAssertEqual(sent.first, "user[-] SUMMARY")
        XCTAssertEqual(sent[1], "assistant[a3] text(r2)")
        XCTAssertEqual(sent.count, 6)
    }

    func testV1UnresolvableFirstKeptReturnsFullHistory() {
        let history = standardHistory()
        XCTAssertEqual(describe(effective(history, marker: v1Marker(firstKept: "missing"))), describe(history))
    }

    func testV1CompactAllKeepsEverythingAfterLastCompacted() {
        XCTAssertEqual(describe(effective(standardHistory(), marker: v1Marker(lastCompacted: "a4"))), [
            "user[-] SUMMARY",
            "user[u4] text(q4)",
            "assistant[a5] text(r4)",
        ])
        XCTAssertEqual(describe(effective(standardHistory(), marker: v1Marker(lastCompacted: "a5"))), ["user[-] SUMMARY"])
    }

    func testV1CompactAllUnresolvedKeepsLastThreeUserTurns() {
        XCTAssertEqual(describe(effective(standardHistory(), marker: v1Marker(lastCompacted: "missing"))), [
            "user[-] SUMMARY",
            "user[u2] text(q2)",
            "assistant[a2] use(t1,tool_t1)",
            "user[r1] result(t1,tool_t1,ok,ok)",
            "assistant[a3] text(r2)",
            "user[u3] text(q3)",
            "assistant[a4] text(r3)",
            "user[u4] text(q4)",
            "assistant[a5] text(r4)",
        ])
    }

    func testV1CompactAllWithTooFewTurnsKeepsFullHistory() {
        let history = [user("q1", db: "u1"), assistant("r1", db: "a1")]
        XCTAssertEqual(describe(effective(history, marker: v1Marker())), [
            "user[-] SUMMARY",
            "user[u1] text(q1)",
            "assistant[a1] text(r1)",
        ])
    }

    // MARK: Empty-response reminder

    func testLastEffectiveMessageIsToolResult() {
        let vm = AIChatViewModel()
        vm.agentHistory = [user("q"), calls(["t1"]), results(["t1"])]
        XCTAssertTrue(vm.lastEffectiveMessageIsToolResult())
        vm.agentHistory = [user("q"), assistant("a")]
        XCTAssertFalse(vm.lastEffectiveMessageIsToolResult())
        vm.agentHistory = []
        XCTAssertFalse(vm.lastEffectiveMessageIsToolResult())
    }

    func testReminderIsAppendedToTheLastToolResult() {
        let vm = AIChatViewModel()
        let last = AgentMessage(role: .user, parts: [
            .toolResult(id: "t1", name: "a", content: "first", isError: false),
            .toolResult(id: "t2", name: "b", content: "second", isError: true, pageURL: "https://p"),
            .text("tail"),
        ], dbMessageId: "r")
        vm.agentHistory = [user("q"), calls(["t1", "t2"]), last]
        let out = vm.historyWithEmptyToolResultReminder()
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[2].dbMessageId, "r")
        guard case let .toolResult(id, _, content, isError, _, _, pageURL, _) = out[2].parts[1] else {
            return XCTFail("expected a tool result")
        }
        XCTAssertEqual(id, "t2")
        XCTAssertTrue(isError)
        XCTAssertEqual(pageURL, "https://p")
        XCTAssertTrue(content.hasPrefix("second\n\n<system-reminder>The previous response was empty."), content)
        XCTAssertTrue(content.hasSuffix("Do not return an empty response.</system-reminder>"), content)
        guard case let .toolResult(_, _, firstContent, _, _, _, _, _) = out[2].parts[0] else {
            return XCTFail("expected a tool result")
        }
        XCTAssertEqual(firstContent, "first")
        // The stored history itself is untouched.
        XCTAssertEqual(describe(vm.agentHistory)[2], "user[r] result(t1,a,ok,first) result(t2,b,error,second) text(tail)")
    }

    func testReminderSkipsAMessageWithoutToolResults() {
        let vm = AIChatViewModel()
        vm.agentHistory = [user("q"), assistant("a")]
        XCTAssertEqual(describe(vm.historyWithEmptyToolResultReminder()), describe(vm.agentHistory))
    }
}
