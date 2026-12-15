import Foundation

// MARK: - Items

/// One row of the chat transcript. User messages, compact dividers and system
/// info rows are a single row; an assistant turn is split into a header, one
/// row per block and an optional footer, so each block sizes on its own.
///
/// The case names are part of the cells' accessibility identifiers
/// (`messageCell.<item>`), which UI tests read.
enum MessageListItem: Hashable {
    case wholeMessage(UUID)
    case assistantHeader(UUID)
    case assistantBlock(UUID, UUID)
    case assistantFooter(UUID)

    /// The message this row belongs to.
    var messageId: UUID {
        switch self {
        case .wholeMessage(let id), .assistantHeader(let id), .assistantFooter(let id): return id
        case .assistantBlock(let id, _): return id
        }
    }

    /// True for the block and footer rows of `message` (the header opens a
    /// turn's span and is matched separately).
    func continuesTurn(of message: UUID) -> Bool {
        switch self {
        case .assistantBlock(let id, _), .assistantFooter(let id): return id == message
        case .wholeMessage, .assistantHeader: return false
        }
    }

    var isFooter: Bool {
        if case .assistantFooter = self { return true }
        return false
    }
}

// MARK: - Transcript lookup

/// The messages a snapshot was built from, with O(1) lookup by id. Cells and
/// estimates resolve rows against this, never against the live view-model
/// array, so a concurrent reload cannot make a row resolve to nothing.
struct MessageListTranscript {
    let messages: [ChatMessage]
    private(set) var positions: [UUID: Int]

    init(_ messages: [ChatMessage]) {
        self.messages = messages
        var positions: [UUID: Int] = [:]
        positions.reserveCapacity(messages.count)
        for (i, m) in messages.enumerated() { positions[m.id] = i }
        self.positions = positions
    }

    func message(_ id: UUID) -> ChatMessage? {
        guard let i = positions[id], i < messages.count else { return nil }
        return messages[i]
    }

    func block(_ blockId: UUID, of messageId: UUID) -> AssistantBlock? {
        message(messageId)?.blocks.first { $0.id == blockId }
    }
}

// MARK: - Planning

/// Pure decisions about what the transcript shows: which rows exist, which
/// messages are still growing, how rows map to stable height keys, and which
/// footers need re-measuring after an update.
enum MessageListPlan {

    /// Messages that may render. The internal role-alternation bridge is
    /// dropped here, at the one place every update path passes through. The
    /// input array is returned untouched when there is nothing to drop.
    static func visibleMessages(_ messages: [ChatMessage]) -> [ChatMessage] {
        guard messages.contains(where: \.isInternalBridge) else { return messages }
        return messages.filter { !$0.isInternalBridge }
    }

    /// A trailing user message that never got a reply still needs somewhere
    /// to draw the Resume banner; it borrows an assistant footer row.
    static func orphanedTailUser(in messages: [ChatMessage], canResume: Bool, isProcessing: Bool) -> UUID? {
        guard canResume, !isProcessing, let last = messages.last, last.role == .user else { return nil }
        return last.id
    }

    /// Rows for `messages`. Footers appear only where they can show
    /// something: on the latest assistant turn, on errored or retried turns,
    /// where the usage row was toggled on, and after an orphaned user tail.
    static func items(for messages: [ChatMessage], orphanedTailUser: UUID?,
                      usageShown: (UUID) -> Bool) -> [MessageListItem] {
        let latestAssistant = messages.last { $0.role == .assistant }?.id
        var rows: [MessageListItem] = []
        rows.reserveCapacity(messages.count * 3)
        for message in messages {
            switch message.role {
            case .user, .compactDivider, .systemInfo:
                rows.append(.wholeMessage(message.id))
                if message.id == orphanedTailUser { rows.append(.assistantFooter(message.id)) }
            case .assistant:
                rows.append(.assistantHeader(message.id))
                rows.append(contentsOf: message.blocks.map { .assistantBlock(message.id, $0.id) })
                let wantsFooter = message.id == latestAssistant
                    || message.error != nil
                    || message.streamInterruptCount > 0
                    || usageShown(message.id)
                if wantsFooter { rows.append(.assistantFooter(message.id)) }
            }
        }
        return rows
    }

    /// Assistant messages whose content can still grow: the last message
    /// while a turn runs, plus any earlier turn with a tool still running or
    /// streaming (queued-turn interrupts keep those alive).
    static func growingMessages(in messages: [ChatMessage], isProcessing: Bool) -> Set<UUID> {
        guard isProcessing else { return [] }
        let lastId = messages.last?.id
        var ids: Set<UUID> = []
        if let last = messages.last, last.role == .assistant { ids.insert(last.id) }
        for message in messages where message.role == .assistant && message.id != lastId {
            if message.blocks.contains(where: { isLive($0.toolStatus) }) { ids.insert(message.id) }
        }
        return ids
    }

    static func isLive(_ status: ToolBlockStatus?) -> Bool {
        switch status {
        case .running, .streaming: return true
        default: return false
        }
    }

    /// Row spans (header through last block/footer) of each growing message,
    /// ascending. Messages without a header row are skipped.
    static func streamingSpans(in rows: [MessageListItem], growing: Set<UUID>) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        for id in growing {
            guard let start = rows.firstIndex(of: .assistantHeader(id)) else { continue }
            var end = start + 1
            while end < rows.count, rows[end].continuesTurn(of: id) { end += 1 }
            spans.append(start..<end)
        }
        return spans.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Height-memo key for a row: its identity plus a cheap content
    /// fingerprint, so growth under an unchanged identity misses old entries.
    /// Footer keys ("f:") carry no fingerprint; the layout never memoizes them.
    static func heightKey(for item: MessageListItem, in transcript: MessageListTranscript) -> String {
        switch item {
        case .wholeMessage(let id):
            let message = transcript.message(id)
            return "w:\(id.uuidString):\(message?.content.count ?? 0):\(message?.attachments.count ?? 0)"
        case .assistantHeader(let id):
            return "h:\(id.uuidString)"
        case .assistantFooter(let id):
            return "f:\(id.uuidString)"
        case .assistantBlock(let mid, let bid):
            let length = transcript.block(bid, of: mid)?.content.count ?? 0
            return "b:\(mid.uuidString):\(bid.uuidString):\(length)"
        }
    }

    /// Whether a footer shows a banner (error, resume, typing indicator) and so
    /// keeps the normal gap above it, rather than hugging the block above.
    static func footerIsProminent(_ footer: ChatMessage?, isLastMessage: Bool,
                                  canResume: Bool, isProcessing: Bool) -> Bool {
        let hasError = footer?.error != nil
        let showsResume = isLastMessage && !hasError && canResume && !isProcessing
        let showsTyping = isLastMessage && isProcessing && (footer?.shouldShowTypingIndicator ?? false)
        return hasError || showsResume || showsTyping
    }

    /// Rows present in `new` but not in `old`, in `new` order.
    static func inserted(from old: [MessageListItem], to new: [MessageListItem]) -> [MessageListItem] {
        let before = Set(old)
        return new.filter { !before.contains($0) }
    }

    /// Messages that gained a block row in `inserted`; their footers may have
    /// just lost the typing indicator.
    static func messagesGainingBlocks(_ inserted: [MessageListItem]) -> Set<UUID> {
        var ids: Set<UUID> = []
        for case .assistantBlock(let mid, _) in inserted { ids.insert(mid) }
        return ids
    }

    /// Updates the per-message block counts and returns, in message order, the
    /// assistant messages whose block count just went from 0 to at least 1.
    /// Counts of messages no longer present are dropped.
    static func firstBlockArrivals(in messages: [ChatMessage],
                                   counts: inout [UUID: Int]) -> [UUID] {
        var arrivals: [UUID] = []
        for message in messages where message.role == .assistant {
            let count = message.blocks.count
            let previous = counts[message.id]
            counts[message.id] = count
            if previous == 0, count >= 1 { arrivals.append(message.id) }
        }
        let present = Set(messages.map(\.id))
        counts = counts.filter { present.contains($0.key) }
        return arrivals
    }

    /// Tool name used by the RENDERED_CHATUI lifecycle log.
    static func toolLogName(_ kind: AssistantBlockKind) -> String {
        switch kind {
        case .shellTool: return "shell_execute"
        case .fileReadTool: return "file_read"
        case .fileWriteTool: return "file_write"
        case .fileEditTool: return "file_edit"
        case .browserTool: return "browser_use"
        case .readImageTool: return "read_image"
        case .memoryTool: return "memory"
        default: return "unknown"
        }
    }

    // MARK: Jump-to-previous-turn

    /// The user turn containing the row at the top of the viewport: the
    /// nearest user message at or above that row's message (the first user
    /// message when the row cannot be resolved).
    static func turnAnchor(topMessage: UUID?, messages: [ChatMessage], userIds: [UUID]) -> UUID? {
        guard let first = userIds.first else { return nil }
        let index = topMessage.flatMap { id in messages.firstIndex { $0.id == id } } ?? 0
        return messages[...index].reversed().first { $0.role == .user }?.id ?? first
    }

    /// Where the up button goes: the current turn's user message, or — when
    /// the last tap already landed there — the turn before it (staying put at
    /// the first turn).
    static func upButtonTarget(anchor: UUID, lastJumped: UUID?, userIds: [UUID]) -> UUID {
        if lastJumped == anchor, let pos = userIds.firstIndex(of: anchor), pos > 0 {
            return userIds[pos - 1]
        }
        return anchor
    }
}
