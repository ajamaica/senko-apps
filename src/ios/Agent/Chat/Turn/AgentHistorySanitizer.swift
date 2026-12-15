import Foundation

/// Makes agent history safe to send: every tool result has its call and
/// every call its result, and a compact marker's summary takes the place of
/// the history it covers.
///
/// An unpaired call or result is a hard 400 on OpenAI-compatible APIs ("No
/// tool call found for function call output…"), and because the request is
/// rebuilt the same way each time it fails on every retry and every fallback
/// model. Two passes guard against it:
///
///   * `repairToolPairing` runs on the full history when the agent loop
///     starts, and fixes what a cancel or a restore left behind.
///   * `pairedForRequest` runs on the slice that becomes a request, after the
///     compact marker has cut it [T-ios-compact-orphan-toolcall].
///
/// Both answer a call that has no result with an error result rather than
/// deleting the call, which would throw away the assistant's turn.
enum AgentHistorySanitizer {

    /// The error result given to a call that never got one.
    static let interruptedToolResult = "Tool execution was interrupted by an unexpected error."

    /// Appended to the last tool result for the one retry after an empty
    /// response [T-ios-empty-after-toolresult-reminder].
    static let emptyResponseReminder = "\n\n<system-reminder>The previous response was empty. A tool result was just provided and you MUST continue: respond with the next tool call(s) if more work is needed, or a final text answer for the user. Do not return an empty response.</system-reminder>"

    /// Results bigger than this are dropped, with their call, from the turns
    /// kept ahead of a v2 summary. The summary already covers them.
    static let largeResultLimit = 1000

    /// The most messages kept ahead of a v2 summary.
    static let leadingContextCap = 100

    /// The token limit on the turns kept ahead of a v2 summary, and how a
    /// message is priced against it.
    struct LeadBudget {
        let tokens: Int
        let messageTokens: (AgentMessage) -> Int
    }

    // MARK: Outgoing request

    /// The slice with stray results removed and an error result added after
    /// each assistant message whose calls went unanswered. Messages left with
    /// no parts are removed, since several providers reject them.
    ///
    /// Calls in the last message are left alone when it is an assistant
    /// message: that is the loop mid-round, between the model asking for
    /// tools and their results being appended. A keep-alive snapshot taken
    /// then must not carry made-up failures.
    static func pairedForRequest(_ history: [AgentMessage], logger: AppLogger) -> [AgentMessage] {
        let ids = ToolIds(history)
        let strayResults = ids.results.subtracting(ids.uses)
        var unanswered = ids.uses.subtracting(ids.results)
        if let last = history.last, last.role == .assistant {
            unanswered.subtract(calls(in: last).map(\.id))
        }
        guard !strayResults.isEmpty || !unanswered.isEmpty else { return history }

        logger.warning("[CompactDiag] orphan tool parts in OUTGOING history — repairing. orphanedOutputs=\(strayResults.count) [\(strayResults.sorted().prefix(3).joined(separator: ","))] orphanedCalls=\(unanswered.count) [\(unanswered.sorted().prefix(3).joined(separator: ","))] historyCount=\(history.count)")

        var paired: [AgentMessage] = []
        paired.reserveCapacity(history.count)
        for var message in history {
            message.parts.removeAll { part in part.toolResultId.map(strayResults.contains) ?? false }
            guard !message.parts.isEmpty else { continue }
            paired.append(message)
            guard message.role == .assistant else { continue }
            if let answer = errorResults(for: calls(in: message).filter { unanswered.contains($0.id) }) {
                paired.append(answer)
            }
        }
        return paired
    }

    // MARK: Agent loop entry

    struct RepairReport {
        /// Tool results removed because no message has their call.
        var removedResults = 0
        /// Assistant messages that were given error results.
        var patchedAssistantMessages = 0
    }

    /// Repairs the full history in place before a run.
    ///
    /// Stray results are removed from user messages; a message that still
    /// has other parts is rebuilt from its role and parts alone. Then each
    /// assistant message with unanswered calls, the last one included, is
    /// followed by error results for them.
    @discardableResult
    static func repairToolPairing(_ history: inout [AgentMessage], logger: AppLogger) -> RepairReport {
        var report = RepairReport()

        let callIds = ToolIds(history).uses
        for index in history.indices.reversed() where history[index].role == .user {
            let parts = history[index].parts
            let kept = parts.filter { part in
                guard let id = part.toolResultId, !callIds.contains(id) else { return true }
                logger.warning("Removing orphaned tool_result id=\(id) at history[\(index)]")
                report.removedResults += 1
                return false
            }
            guard kept.count < parts.count else { continue }
            if kept.isEmpty {
                history.remove(at: index)
            } else {
                history[index] = AgentMessage(role: .user, parts: kept)
            }
        }
        if report.removedResults > 0 {
            logger.warning("Removed \(report.removedResults) orphaned tool_result(s) without matching tool_use")
        }

        let resultIds = ToolIds(history).results
        var repaired: [AgentMessage] = []
        repaired.reserveCapacity(history.count)
        for (index, message) in history.enumerated() {
            repaired.append(message)
            guard message.role == .assistant,
                  let answer = errorResults(for: calls(in: message).filter { !resultIds.contains($0.id) })
            else { continue }
            logger.warning("Found \(answer.parts.count) orphaned tool_use(s) in assistant message at index \(index)")
            repaired.append(answer)
            report.patchedAssistantMessages += 1
        }
        history = repaired
        if report.patchedAssistantMessages > 0 {
            logger.warning("Injected placeholder tool results for \(report.patchedAssistantMessages) assistant message(s) with orphaned tool_use(s)")
        }
        return report
    }

    private static func calls(in message: AgentMessage) -> [(id: String, name: String)] {
        message.parts.compactMap(\.toolUseCall)
    }

    /// A user message giving each call an error result; nil for no calls.
    private static func errorResults(for calls: [(id: String, name: String)]) -> AgentMessage? {
        guard !calls.isEmpty else { return nil }
        return AgentMessage(role: .user, parts: calls.map { call in
            .toolResult(id: call.id, name: call.name, content: interruptedToolResult, isError: true)
        })
    }

    // MARK: Empty-response retry

    /// Whether the history ends on a tool result, i.e. the model owes a
    /// follow-up.
    static func endsWithToolResult(_ history: [AgentMessage]) -> Bool {
        history.last?.parts.contains { $0.toolResultId != nil } ?? false
    }

    /// The history with `emptyResponseReminder` appended to the last tool
    /// result of the last message. Only ever sent, never stored.
    static func addingEmptyResponseReminder(to history: [AgentMessage]) -> [AgentMessage] {
        guard var last = history.last,
              let index = last.parts.lastIndex(where: { $0.toolResultId != nil }),
              case let .toolResult(id, name, content, isError, imageData, imageMimeType, pageURL, imageLinuxPath) = last.parts[index]
        else { return history }
        last.parts[index] = .toolResult(
            id: id, name: name, content: content + emptyResponseReminder, isError: isError,
            imageData: imageData, imageMimeType: imageMimeType, pageURL: pageURL, imageLinuxPath: imageLinuxPath
        )
        var reminded = history
        reminded[reminded.count - 1] = last
        return reminded
    }

    // MARK: Effective history

    /// What the model is sent for `history` under the session's latest
    /// compact marker. Without a marker that is the whole history.
    ///
    /// When the marker can't be resolved this falls back to more history,
    /// never less: an under-informed model loops on recovery calls.
    static func effectiveHistory(
        _ history: [AgentMessage],
        marker: CompactMarker?,
        keepRecentUserTurns: Int,
        leadBudget: LeadBudget? = nil,
        logger: AppLogger
    ) -> [AgentMessage] {
        guard let marker else { return history }
        if marker.version >= 2 {
            return summarizedV2(history, marker: marker, keepRecentUserTurns: keepRecentUserTurns, leadBudget: leadBudget, logger: logger)
        }
        return summarizedV1(history, marker: marker, keepRecentUserTurns: keepRecentUserTurns, logger: logger)
    }

    /// v2 markers name only their anchor, the last message they summarize.
    /// Sent, in order:
    ///
    ///   1. the lead: the last few user-text turns up to and including the
    ///      anchor, as warm-up context, without large tool results and within
    ///      `leadBudget` (`CompactionMath.planLead`; no token limit when nil);
    ///   2. everything after the anchor, with the wrapped summary inserted as
    ///      the first part of its first user message. That keeps strict
    ///      user/assistant alternation without a synthetic turn. With no user
    ///      message after the anchor, the summary is appended as its own.
    private static func summarizedV2(
        _ history: [AgentMessage],
        marker: CompactMarker,
        keepRecentUserTurns: Int,
        leadBudget: LeadBudget?,
        logger: AppLogger
    ) -> [AgentMessage] {
        guard let anchorId = marker.lastCompactedMessageId,
              let anchorIdx = history.lastIndex(where: { $0.dbMessageId == anchorId }) else {
            // A lone summary with hot tools sends the model into a recovery
            // loop, so send it all. `revertCompact` clears a corrupt marker.
            logger.warning("[Compact] effectiveAgentHistory v2: anchorId=\(marker.lastCompactedMessageId?.prefix(8) ?? "nil") not in agentHistory(count=\(history.count)) — degrading to full history (no summary)")
            return history
        }

        let lead = leadMessages(history, anchorIdx: anchorIdx, keepRecentUserTurns: keepRecentUserTurns, leadBudget: leadBudget, logger: logger)
        let after = Array(history[(anchorIdx + 1)...])

        logger.info("[CompactDiag] eAH v2 slice: anchorIdx=\(anchorIdx) agentHistory.count=\(history.count) → preAnchorSent=\(lead.count) postAnchor=\(after.count) summaryChars=\(marker.summary.count) markerId=\(marker.id.prefix(8))")
        let leadTags = lead.map { "\($0.role.rawValue)/db=\($0.dbMessageId?.prefix(8) ?? "----")" }
        let afterTags = after.indices.map { "\(anchorIdx + 1 + $0):\(after[$0].role.rawValue)" }
        logger.info("[CompactDiag] eAH v2 layout: preAnchorSent=[\(leadTags.joined(separator: ","))] | SUMMARY injected into first postAnchor user | postAnchorAbsIdx=[\(afterTags.joined(separator: ","))]")

        return lead + inserting(summary: marker.summary, into: after)
    }

    /// The lead as it is sent: the planned messages without large tool
    /// results, opening on a user turn.
    private static func leadMessages(
        _ history: [AgentMessage],
        anchorIdx: Int,
        keepRecentUserTurns: Int,
        leadBudget: LeadBudget?,
        logger: AppLogger
    ) -> [AgentMessage] {
        let (plan, _) = leadPlan(history, anchorIdx: anchorIdx, keepRecentUserTurns: keepRecentUserTurns, leadBudget: leadBudget)
        if plan.stopReason != "userTextTargetMet" {
            logger.info("[CompactDiag] eAH v2 lead stopped: reason=\(plan.stopReason) pinned=\(plan.pinned.map(String.init) ?? "nil") cutTo=\(plan.pinnedCharacterLimit.map(String.init) ?? "nil") start=\(plan.start) anchorIdx=\(anchorIdx) budget=\(leadBudget.map { String($0.tokens) } ?? "none")")
        }

        var raw: [AgentMessage] = []
        if let pinned = plan.pinned {
            raw.append(plan.pinnedCharacterLimit.map { CompactionMath.cuttingText(of: history[pinned], to: $0) } ?? history[pinned])
        }
        if plan.start <= anchorIdx { raw += history[plan.start...anchorIdx] }
        // The request must open on a user turn; pruning can leave assistant
        // rows at the front.
        return Array(withoutLargeToolResults(raw, logger: logger).drop(while: { $0.role != .user }))
    }

    /// The lead's plan, and the ids of the large tool results up to the
    /// anchor, which the lead leaves out together with their calls.
    private static func leadPlan(
        _ history: [AgentMessage],
        anchorIdx: Int,
        keepRecentUserTurns: Int,
        leadBudget: LeadBudget?
    ) -> (plan: CompactionMath.Lead, largeIds: Set<String>) {
        // Priced as sent: a large result and its call cost nothing. Pairs
        // sit in neighbouring messages, so the ids found up to the anchor
        // are the ones any range of it drops.
        let largeIds = largeResultIds(in: history[...anchorIdx])
        let plan = CompactionMath.planLead(
            in: history, anchorIdx: anchorIdx, maxUserTextTurns: keepRecentUserTurns,
            maxMessages: leadingContextCap, tokenBudget: leadBudget?.tokens ?? .max
        ) { index in
            guard let leadBudget else { return 0 }
            var message = history[index]
            message.parts.removeAll { part in (part.toolUseCall?.id ?? part.toolResultId).map(largeIds.contains) ?? false }
            return leadBudget.messageTokens(message)
        }
        return (plan, largeIds)
    }

    /// Which entries of `history` a request under `marker` carries, and the
    /// ids of the tool calls and results it leaves out of those. Nil when it
    /// carries them all (no marker, or one that cannot be resolved).
    ///
    /// The offloader works on these alone: moving a result the summary
    /// already stands in for frees nothing, and counting it as freed made
    /// the offloader stop with the request as large as before.
    static func sentParts(
        of history: [AgentMessage],
        marker: CompactMarker?,
        keepRecentUserTurns: Int,
        leadBudget: LeadBudget? = nil
    ) -> (indices: IndexSet, leftOut: Set<String>)? {
        guard let marker else { return nil }
        if marker.version >= 2 {
            guard let anchorId = marker.lastCompactedMessageId,
                  let anchorIdx = history.lastIndex(where: { $0.dbMessageId == anchorId }) else { return nil }
            let (plan, largeIds) = leadPlan(history, anchorIdx: anchorIdx, keepRecentUserTurns: keepRecentUserTurns, leadBudget: leadBudget)
            var indices = IndexSet(integersIn: min(plan.start, history.count)..<history.count)
            if let pinned = plan.pinned { indices.insert(pinned) }
            return (indices, largeIds)
        }
        if let firstKept = marker.firstKeptMessageId ?? marker.boundaryMessageId {
            guard let start = history.firstIndex(where: { $0.dbMessageId == firstKept }) else { return nil }
            return (IndexSet(integersIn: start..<history.count), [])
        }
        guard let lastId = marker.lastCompactedMessageId,
              let last = history.lastIndex(where: { $0.dbMessageId == lastId }) else { return nil }
        return (IndexSet(integersIn: (last + 1)..<history.count), [])
    }

    /// Ids of the tool results over `largeResultLimit` characters.
    private static func largeResultIds<S: Sequence>(in messages: S) -> Set<String> where S.Element == AgentMessage {
        var ids: Set<String> = []
        for message in messages {
            for case .toolResult(let id, _, let content, _, _, _, _, _) in message.parts where content.count > largeResultLimit {
                ids.insert(id)
            }
        }
        return ids
    }

    /// `messages` with the wrapped summary as the first part of its first
    /// user message, or appended as a user message when there is none. A
    /// trailing summary turn and the caller's new input are merged downstream.
    ///
    /// No user message after the anchor means the run that compacted is
    /// still going: a send appends its message before any request, so only
    /// the loop's own compaction (or a resume) leaves the summary last. That
    /// summary is framed as work in progress, not as background for a next
    /// message — read as background, the model would stop mid-task and wait.
    ///
    /// The run is also still going while the only user messages after the
    /// anchor are its own tool results (or a resume reminder): the summary
    /// then rides in the first of them, still framed as work in progress.
    /// Framed as background there, the request after a compaction's first
    /// tool round told the model not to resume the old plan and not to
    /// re-read files, one round after telling it to carry on.
    private static func inserting(summary: String, into messages: [AgentMessage]) -> [AgentMessage] {
        var messages = messages
        let continuing = !messages.contains(where: CompactionMath.isNewUserRequest)
        guard let firstUser = messages.firstIndex(where: { $0.role == .user }) else {
            return messages + [AgentMessage(role: .user, parts: [.text(CompactionMath.wrappedSummary(summary, continuing: true))])]
        }
        messages[firstUser].parts.insert(.text(CompactionMath.wrappedSummary(summary, continuing: continuing)), at: 0)
        return messages
    }

    /// Drops results over `largeResultLimit` characters together with their
    /// calls, so the slice never holds half a pair, and any message left
    /// empty.
    private static func withoutLargeToolResults(_ messages: [AgentMessage], logger: AppLogger) -> [AgentMessage] {
        let largeIds = largeResultIds(in: messages)
        let largeCount = largeIds.count
        let pruned = messages.compactMap { message -> AgentMessage? in
            var message = message
            message.parts.removeAll { part in
                guard let id = part.toolUseCall?.id ?? part.toolResultId else { return false }
                return largeIds.contains(id)
            }
            return message.parts.isEmpty ? nil : message
        }
        if largeCount > 0 {
            logger.info("[CompactDiag] eAH v2 preAnchor prune: dropped \(largeCount) toolResult(>1kc) + paired toolUse, \(messages.count - pruned.count) messages emptied; pruned slice=\(pruned.count)")
        }
        return pruned
    }

    /// v1 markers carry a first-kept id (or the older boundary id) and send
    /// the summary as a standalone first message. A marker with neither is a
    /// compact-all marker, whose kept tail follows its last compacted id.
    private static func summarizedV1(
        _ history: [AgentMessage],
        marker: CompactMarker,
        keepRecentUserTurns: Int,
        logger: AppLogger
    ) -> [AgentMessage] {
        let summary = CompactionMath.summaryMessage(marker.summary)

        let firstKeptId = marker.firstKeptMessageId ?? marker.boundaryMessageId
        if let firstKeptId {
            if let start = history.firstIndex(where: { $0.dbMessageId == firstKeptId }) {
                return [summary] + history[start...]
            }
            // Only sort-order information left, which history doesn't carry.
            logger.warning("[Compact] effectiveAgentHistory: marker id=\(marker.id.prefix(8)) unresolvable in agentHistory — returning full history")
            return history
        }

        if let lastId = marker.lastCompactedMessageId,
           let lastIdx = history.lastIndex(where: { $0.dbMessageId == lastId }) {
            return [summary] + history[(lastIdx + 1)...]
        }

        // The last compacted id can be nil (written before the row's id came
        // back) or gone (a restore rebuilt history). Sending the summary alone
        // made the model loop on memory_get, so keep the last few user turns,
        // the same tail compaction itself keeps.
        let withDbId = history.filter { $0.dbMessageId != nil }.count
        let tail = history.indices.suffix(5).map { "[\($0)] \(diagnosticLine(history[$0]))" }.joined(separator: " | ")
        logger.warning("[Compact] effectiveAgentHistory DIAG: marker.id=\(marker.id.prefix(8)) marker.lcmId=\(marker.lastCompactedMessageId?.prefix(8) ?? "nil") agentHistory.count=\(history.count) entriesWithDbId=\(withDbId) tail5=\(tail)")

        if let keepStart = CompactionMath.indexOfNthFromLastUserText(keepRecentUserTurns, in: history) {
            logger.warning("[Compact] effectiveAgentHistory: lcmId=\(marker.lastCompactedMessageId?.prefix(8) ?? "nil") not in agentHistory(count=\(history.count)); falling back to last \(keepRecentUserTurns) user turns (anchorIdx=\(keepStart), kept=\(history.count - keepStart))")
            return [summary] + history[keepStart...]
        }
        logger.warning("[Compact] effectiveAgentHistory: lcmId unresolved AND <\(keepRecentUserTurns) user turns in agentHistory(count=\(history.count)); falling back to full history")
        return [summary] + history
    }

    private static func diagnosticLine(_ message: AgentMessage) -> String {
        let first: String
        switch message.parts.first {
        case .text(let text)?: first = "text(\(text.prefix(40)))"
        case .toolUse(_, let name, _)?: first = "tool_use(\(name))"
        case .toolResult(let id, _, _, _, _, _, _, _)?: first = "tool_result(id=\(id.prefix(8)))"
        case .imageData?: first = "imageData"
        case nil: first = "(empty)"
        }
        return "role=\(message.role) dbId=\(message.dbMessageId?.prefix(8) ?? "nil") \(first)"
    }
}

/// The call and result ids present anywhere in a history.
private struct ToolIds {
    var uses: Set<String> = []
    var results: Set<String> = []

    init(_ history: [AgentMessage]) {
        for part in history.lazy.flatMap(\.parts) {
            if let call = part.toolUseCall { uses.insert(call.id) }
            if let id = part.toolResultId { results.insert(id) }
        }
    }
}

private extension AgentContentPart {
    var toolUseCall: (id: String, name: String)? {
        if case .toolUse(let id, let name, _) = self { return (id, name) }
        return nil
    }

    var toolResultId: String? {
        if case .toolResult(let id, _, _, _, _, _, _, _) = self { return id }
        return nil
    }
}
