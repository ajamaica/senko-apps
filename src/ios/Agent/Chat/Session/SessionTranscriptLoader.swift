import Foundation

private let logger = AppLogger(category: "AIChatVM")

/// What opening a session derives from its stored rows. Built in one pass by
/// `SessionTranscriptLoader.build`; the view model only assigns it.
struct SessionTranscript {
    /// Bubbles in display order, compact divider included.
    var messages: [ChatMessage]
    /// One entry per stored row, each stamped with its row id so compaction
    /// can find boundaries by id. Bridges and tool-result rows included.
    var history: [AgentMessage]
    var snapshots: [ToolSnapshotItem]
    /// Gemini thought signatures by tool-use id.
    var thoughtSignatures: [String: ToolCallMetadata]
    var tokens: SessionTokenTotals
    /// Assistant entries in `history`; the unread badge's baseline.
    var assistantTurnCount: Int
    /// Where the compact divider went. Nil when the session has no marker.
    var divider: CompactDividerPlacement?
}

/// Token counts summed over every stored assistant row. One agent loop
/// stores a row per iteration and each iteration is billed, so the totals
/// come from rows rather than from the folded bubbles, which keep only the
/// last iteration's usage.
struct SessionTokenTotals: Equatable {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0

    init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    init(summing rows: [RawMessage]) {
        for usage in rows.lazy.filter({ $0.role == .assistant }).compactMap(\.tokenUsage) {
            input += usage.inputTokens
            output += usage.outputTokens
            cacheRead += usage.cacheReadTokens
            cacheWrite += usage.cacheCreationTokens
        }
    }
}

/// Turns a session's stored rows into a `SessionTranscript`.
///
/// Pure apart from the media resolver (and agent history reading media
/// bytes, see `MessagePresentationMapper`). Fetching rows and the marker,
/// writing a healed marker back and assigning the result are the view
/// model's job (`AIChatViewModel.loadSession`).
enum SessionTranscriptLoader {

    static func build(
        rows: [RawMessage],
        marker: CompactMarker?,
        mediaResolver: @escaping (MediaRef) -> URL,
        showThinking: Bool
    ) -> SessionTranscript {
        var fold = TranscriptFold(mediaResolver: mediaResolver, showThinking: showThinking)
        for row in rows { fold.add(row) }
        var messages = fold.finish()
        let history = fold.history

        let assistantBubbles = messages.filter { $0.role == .assistant }.count
        logger.info("[BlocksLost] MERGE totalUIMessages=\(messages.count) assistantMessages=\(assistantBubbles) sid=\(rows.first?.sessionId.prefix(8) ?? "-")")

        var divider: CompactDividerPlacement?
        if let marker {
            let placement = CompactDividerPlacement.resolve(
                marker, rows: rows, bubbles: messages,
                historyRowIds: Set(history.compactMap(\.dbMessageId)))
            placement.insert(summary: marker.summary, into: &messages)
            divider = placement
        }

        return SessionTranscript(
            messages: messages,
            history: history,
            snapshots: ToolSnapshotRestorer.snapshots(in: rows, mediaResolver: mediaResolver),
            thoughtSignatures: thoughtSignatures(in: rows),
            tokens: SessionTokenTotals(summing: rows),
            assistantTurnCount: history.filter { $0.role == .assistant }.count,
            divider: divider)
    }

    /// Every persisted signature, later calls winning on a repeated id.
    static func thoughtSignatures(in rows: [RawMessage]) -> [String: ToolCallMetadata] {
        var signatures: [String: ToolCallMetadata] = [:]
        for case .toolUse(let use) in rows.flatMap(\.parts) {
            guard let signature = use.thoughtSignature else { continue }
            signatures[use.toolUseId] = ToolCallMetadata(thoughtSignature: signature)
        }
        return signatures
    }
}

// MARK: - Folding rows into bubbles

/// One agent run is stored as several rows (assistant, tool results,
/// assistant, …) but shown as one bubble, the way it looked while it
/// streamed. The fold keeps the run's bubble open until a real user row.
private struct TranscriptFold {
    let mediaResolver: (MediaRef) -> URL
    let showThinking: Bool

    private(set) var history: [AgentMessage] = []
    private var bubbles: [ChatMessage] = []
    /// The assistant bubble still taking rows, if any.
    private var run: ChatMessage?

    init(mediaResolver: @escaping (MediaRef) -> URL, showThinking: Bool) {
        self.mediaResolver = mediaResolver
        self.showThinking = showThinking
    }

    mutating func add(_ row: RawMessage) {
        var entry = row.toAgentMessage(mediaResolver: mediaResolver)
        entry.dbMessageId = row.id
        history.append(entry)

        // The #579 role-alternation bridge is model context only. Skipping it
        // leaves `run` untouched: an invisible row mustn't split a run.
        if row.isInternalBridge { return }
        if row.isToolResultOnly {
            if let run { ToolResultPairing.apply(row, to: run, mediaResolver: mediaResolver) }
            return
        }
        switch row.role {
        case .assistant: addAssistant(row)
        case .user: addUser(row)
        }
    }

    /// The bubbles, with tool calls whose result never got stored (the app
    /// died or the run was cancelled mid-call) marked cancelled instead of
    /// spinning forever.
    mutating func finish() -> [ChatMessage] {
        for block in bubbles.flatMap(\.blocks) {
            switch block.toolStatus {
            case .running?, .streaming?: block.toolStatus = .cancelled
            default: break
            }
        }
        return bubbles
    }

    private func bubble(for row: RawMessage) -> ChatMessage {
        row.toChatMessage(mediaResolver: mediaResolver, showThinking: showThinking)
    }

    private mutating func addAssistant(_ row: RawMessage) {
        let next = bubble(for: row)
        guard let run else {
            next.sourceSortOrder = row.sortOrder
            next.lastSourceSortOrder = row.sortOrder
            self.run = next
            bubbles.append(next)
            return
        }
        logger.debug("[BlocksLost] RAW-MERGE so=\(row.sortOrder) id=\(row.id.prefix(8)) parts=\(row.parts.count) blocks=\(next.blocks.count)")
        run.blocks.append(contentsOf: next.blocks)
        if let usage = next.usage { run.usage = usage }
        // A stored error sits on whichever row was last when the run stalled.
        // A later row means a retry carried on past it, so the old error is
        // stale; an error on the later row is the one that ended the run.
        if let error = next.error {
            logger.info("[ErrorPersist] reload: carrying error from so=\(row.sortOrder) onto merged message")
            run.error = error
        } else if run.error != nil {
            logger.info("[ErrorPersist] reload: clearing stale mid-run error at so=\(row.sortOrder) — later assistant rows exist")
            run.error = nil
        }
        // The bubble spans first...last row so a marker anchored on any of
        // them maps back to it.
        run.lastSourceSortOrder = row.sortOrder
    }

    private mutating func addUser(_ row: RawMessage) {
        if let run {
            logger.info("[BlocksLost] MERGE-CHAIN-BREAK at so=\(row.sortOrder) prevAssistantBlocks=\(run.blocks.count)")
        }
        run = nil
        let next = bubble(for: row)
        let isBlank = next.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && next.attachments.isEmpty && next.blocks.isEmpty
        guard !isBlank else { return }
        next.sourceSortOrder = row.sortOrder
        next.lastSourceSortOrder = row.sortOrder
        bubbles.append(next)
    }
}

// MARK: - Results stored in a later row

/// Fills in a run's tool blocks from a tool-result row.
///
/// Results are handed out in order to the blocks still waiting for one; the
/// tool-use id is not consulted. A stored result row lists results in call
/// order, so this normally lines up, but out-of-order or missing results
/// shift onto the wrong blocks (pinned by
/// `SessionLoadCharacterisationTests.testParallelResultsArePairedByPositionNotById`).
enum ToolResultPairing {
    static func apply(_ row: RawMessage, to bubble: ChatMessage, mediaResolver: (MediaRef) -> URL) {
        var results = row.parts.compactMap { part -> ToolResult? in
            if case .toolResult(let result) = part { return result }
            return nil
        }[...]
        for block in bubble.blocks where isAwaitingResult(block) {
            guard let result = results.popFirst() else { return }
            fill(block, with: result, mediaResolver: mediaResolver)
        }
    }

    /// A tool block whose status is still the seed a call gets before its
    /// result. Finished blocks (success / failed / cancelled) are left alone.
    static func isAwaitingResult(_ block: AssistantBlock) -> Bool {
        switch block.kind {
        case .text, .thinking, .info: return false
        case .shellTool, .fileReadTool, .fileWriteTool, .fileEditTool, .browserTool, .readImageTool, .memoryTool:
            switch block.toolStatus {
            case .running?, .streaming?: return true
            default: return false
            }
        }
    }

    static func fill(_ block: AssistantBlock, with result: ToolResult, mediaResolver: (MediaRef) -> URL) {
        block.content = result.output
        switch block.kind {
        case .browserTool, .readImageTool:
            if let media = result.mediaRef { block.imageFilePath = mediaResolver(media).path }
        default:
            break
        }
        block.toolStatus = status(of: result)
        // The run time lives on the snapshot; without it the capsule lost
        // its duration on every reload.
        if let duration = result.snapshot?.duration { block.toolDuration = duration }
    }

    /// The stored status when there is one (only it tells cancelled from
    /// failed), else the legacy success flag. A failure shows the output's
    /// first line.
    static func status(of result: ToolResult) -> ToolBlockStatus {
        let failure = ToolBlockStatus.failed(message: result.output.components(separatedBy: "\n").first ?? "Failed")
        switch result.status {
        case "cancelled": return .cancelled
        case "failed": return failure
        case "success": return .success
        default: return result.success ? .success : failure
        }
    }
}

// MARK: - Resume eligibility

/// Whether a session's last history entry describes a turn that never
/// finished, i.e. the session should offer Resume.
enum InterruptedTail {
    /// Any user tail counts: tool results the model never answered, the
    /// "continue after stop" prompt, or a plain message whose reply never
    /// landed (the process died after the user row was written; GH#262/#263).
    /// An assistant tail counts while it still holds tool calls.
    ///
    /// Callers must also rule out a live run (`isProcessing`,
    /// `SessionActivityTracker`), because a running loop's tail looks the same.
    static func isInterrupted(_ last: AgentMessage) -> Bool {
        switch last.role {
        case .user:
            return true
        case .assistant:
            return last.parts.contains { part in
                if case .toolUse = part { return true }
                return false
            }
        }
    }
}

// MARK: - Reload decision

/// When a sync-driven reload has to rebuild the transcript, judged from the
/// stored rows against the baseline the view model last saw.
enum TranscriptReloadCheck {
    /// Hash of the (id, sort order) sequence. Send/drain paths refresh the
    /// baseline with this same function, so they and the reorder detector
    /// can never disagree.
    static func orderHash(of rows: [RawMessage]) -> Int {
        var hasher = Hasher()
        for row in rows {
            hasher.combine(row.id)
            hasher.combine(row.sortOrder)
        }
        return hasher.finalize()
    }

    struct Baseline: Equatable {
        var lastSortOrder: Int
        var count: Int
        var orderHash: Int
    }

    enum Trigger: String {
        case removed = "hasRemovedMessages"
        case reordered = "hasReorderedMessages"
        case firstRowsArrived = "wasEmptyNowHasMessages"
        case newRows = "hasNewMessages"
    }

    /// The reason to reload, or nil to keep the transcript. `visibleCount`
    /// is how many bubbles are on screen.
    static func trigger(rows: [RawMessage], baseline: Baseline, visibleCount: Int) -> Trigger? {
        let lastSortOrder = rows.last?.sortOrder ?? 0
        // Rows deleted elsewhere (e.g. a retry on another device).
        if rows.count < baseline.count { return .removed }
        // Same tail, different order: a sync heal rewrote sort orders.
        if baseline.orderHash != 0, orderHash(of: rows) != baseline.orderHash { return .reordered }
        // A synced session that was empty here when it opened.
        if baseline.lastSortOrder == 0, !rows.isEmpty, visibleCount <= 1 { return .firstRowsArrived }
        if lastSortOrder > baseline.lastSortOrder { return .newRows }
        return nil
    }

    /// The baseline after looking at `rows`. A reload adopts the rows' tail
    /// outright; a skip never moves the known tail backwards.
    static func baseline(after rows: [RawMessage], previous: Baseline, reloaded: Bool) -> Baseline {
        let tail = rows.last?.sortOrder ?? 0
        return Baseline(lastSortOrder: reloaded ? tail : max(previous.lastSortOrder, tail),
                        count: rows.count, orderHash: orderHash(of: rows))
    }
}
