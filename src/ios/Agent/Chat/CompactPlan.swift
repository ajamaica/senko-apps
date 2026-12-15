import Foundation

/// Where a compaction cuts. A marker's anchor is the last message it folds:
/// everything from the previous marker's anchor (exclusive) up to and
/// including the anchor goes into one summary. The model history itself is
/// never shortened; the summary replaces the folded part when requests are built.
enum CompactPlan {
    /// Messages a compaction counts: not dividers, notices or already
    /// compacted history — nor, for compact-and-send, the queued message itself.
    static func counts(_ message: ChatMessage, queuedToo: Bool = true) -> Bool {
        message.role != .compactDivider && message.role != .systemInfo && !message.isCompactedHistory && (queuedToo || !message.isQueued)
    }

    /// The stored row the chosen message corresponds to: by its stored sort
    /// order when it was loaded from the database, otherwise (the normal case
    /// for messages of this run, including in-loop compaction) the last
    /// history entry that has been stored.
    static func boundaryRow(sortOrder: Int?, rows: [RawMessage], history: [AgentMessage]) -> (id: String?, fromSortOrder: Bool) {
        if let sortOrder, let row = rows.first(where: { $0.sortOrder == sortOrder }) { return (row.id, true) }
        return (history.last(where: { $0.dbMessageId != nil })?.dbMessageId, false)
    }

    /// The last history entry a message of this session stands for, when it
    /// has no stored sort order to go by (only loaded messages carry one).
    /// User bubbles on screen line up with the history's bubble entries
    /// (`HistoryCut`): a user message is its own entry, a reply runs to the
    /// entry before the next bubble, or to the end of the history.
    ///
    /// Without this, "Compact Above" on a message sent since the chat was
    /// opened folded the whole history while the divider went after the
    /// chosen message: what showed as active below it was already summarised.
    /// Nil when the bubbles don't line up (several queued prompts answered as
    /// one entry); the caller then falls back to the last stored entry.
    static func liveBoundary(chosenIndex: Int, messages: [ChatMessage], history: [AgentMessage],
                             isBubble: (AgentMessage) -> Bool) -> Int? {
        guard messages.indices.contains(chosenIndex) else { return nil }
        let bubbles = messages[...chosenIndex].filter { $0.role == .user && !$0.isQueued }.count
        if messages[chosenIndex].role == .user {
            return HistoryCut.throughBubble(bubbles, in: history, isBubble: isBubble)
        }
        guard bubbles > 0, HistoryCut.throughBubble(bubbles, in: history, isBubble: isBubble) != nil else { return nil }
        return HistoryCut.beforeBubble(bubbles + 1, in: history, isBubble: isBubble) ?? history.count - 1
    }

    enum Start: Equatable {
        /// Fold from this index; `previous` is the previous marker's index and id when found.
        case from(Int, previous: (index: Int, id: String)?)
        /// The previous marker already reaches past this point.
        case alreadyCovered(previousIndex: Int, previousId: String, proposed: Int)

        static func == (a: Start, b: Start) -> Bool {
            switch (a, b) {
            case let (.from(x, p), .from(y, q)): return x == y && p?.index == q?.index && p?.id == q?.id
            case let (.alreadyCovered(a1, a2, a3), .alreadyCovered(b1, b2, b3)): return a1 == b1 && a2 == b2 && a3 == b3
            default: return false
            }
        }
    }

    /// Where folding starts, given the previous marker: after its anchor
    /// (version 2), or at its first-kept message (version 1). From the start
    /// when there is no previous marker or its message isn't in the history.
    static func start(after marker: CompactMarker?, history: [AgentMessage], endExclusive: Int) -> Start {
        guard let marker else { return .from(0, previous: nil) }
        let v2 = marker.version >= 2 && marker.lastCompactedMessageId != nil
        guard let id = v2 ? marker.lastCompactedMessageId : marker.firstKeptMessageId ?? marker.boundaryMessageId,
              let index = history.firstIndex(where: { $0.dbMessageId == id }) else { return .from(0, previous: nil) }
        let proposed = v2 ? index + 1 : index
        return proposed < endExclusive ? .from(proposed, previous: (index, id))
            : .alreadyCovered(previousIndex: index, previousId: id, proposed: proposed)
    }

    /// The marker's anchor: the last folded entry that is actually stored
    /// (walking back past entries never written, so the anchor always exists).
    static func anchor(in history: [AgentMessage], before endExclusive: Int, stored: Set<String>) -> (id: String, index: Int)? {
        for index in stride(from: endExclusive - 1, through: 0, by: -1) {
            if let id = history[index].dbMessageId, stored.contains(id) { return (id, index) }
        }
        return nil
    }

    /// The divider goes right after the anchor's row on screen; for rows of
    /// this run (no stored sort order yet), after the chosen message.
    static func dividerIndex(anchorSortOrder: Int?, messages: [ChatMessage], chosen: UUID) -> Int {
        if let sortOrder = anchorSortOrder, let row = messages.firstIndex(where: { $0.sourceSortOrder == sortOrder }) { return row + 1 }
        if let row = messages.firstIndex(where: { $0.id == chosen }) { return row + 1 }
        return messages.count
    }
}

/// What the summary model reads.
enum SummaryTranscript {
    /// One line per part: "[User] …", "[Assistant] …", "[Tool] name: <path, command…>"
    /// and "[Result] name: <first 500 characters>".
    ///
    /// The newest `detailedRecentResults` results are given at more length
    /// (`resultPreview`). A compaction in the middle of a run asks for the
    /// identifiers the work goes on with, and those — a document's block ids,
    /// the end of a command's output — sit past a result's first 500 characters.
    static func text(_ history: [AgentMessage], detailedRecentResults: Int = 0) -> String {
        let results = history.reduce(0) { count, entry in
            count + entry.parts.filter { if case .toolResult = $0 { return true } else { return false } }.count
        }
        var seen = 0
        return history.flatMap { entry -> [String] in
            let role = entry.role == .user ? "User" : "Assistant"
            return entry.parts.compactMap { part -> String? in
                switch part {
                case .text(let text):
                    return text.isEmpty ? nil : "[\(role)] \(text)"
                case .toolUse(_, let name, let input):
                    return "[Tool] \(name): \(toolDetails(input).joined(separator: " | "))"
                case .toolResult(_, let name, let content, let isError, _, _, _, _):
                    seen += 1
                    return "[Result\(isError ? " ERROR" : "")] \(name): \(resultPreview(content, detailed: seen > results - detailedRecentResults))"
                case .imageData:
                    return "[\(role)] [Image attached]"
                }
            }
        }.joined(separator: "\n")
    }

    /// Results a mid-run compaction gives at length: the last few rounds are
    /// where the work stood.
    static let midRunDetailedResults = 3

    /// A result as the summarizer reads it: its first 500 characters, or for
    /// a `detailed` one up to 3,000 — the first 2,000 and the last 1,000 of a
    /// longer result, with a note of what is missing between.
    static func resultPreview(_ content: String, detailed: Bool) -> String {
        guard detailed else { return String(content.prefix(500)) }
        guard content.count > 3_000 else { return content }
        return String(content.prefix(2_000)) + "\n[… \(content.count - 3_000) characters left out …]\n" + String(content.suffix(1_000))
    }

    /// The previous summary first, so the model folds old and new into one.
    static func merging(previous: String?, into text: String) -> String {
        guard let previous else { return text }
        return "Previous context summary:\n\(previous)\n\nNew conversation to merge:\n\(text)"
    }

    /// The most telling inputs of a call: its path and command, else its
    /// directory, else the start of what it writes.
    private static func toolDetails(_ input: [String: Any]) -> [String] {
        var details: [String] = []
        if let path = (input["path"] as? String).map(GuestPaths.normalize) ?? input["file_path"] as? String { details.append(path) }
        if let command = input["command"] as? String { details.append(command) }
        if details.isEmpty, let directory = input["directory"] as? String { details.append(directory) }
        if details.isEmpty, let content = input["content"] as? String { details.append(String(content.prefix(200))) }
        return details
    }
}

enum CompactionPrompt {
    /// Up to 8,192 tokens, within the model's own output cap and what the
    /// window leaves after the transcript (about 3.5 characters a token, as
    /// the context estimate counts, plus the prompt). At least 1,024, or the
    /// cap when that is lower; 4,096 when the window is unknown.
    ///
    /// The cap matters at the Senko gateway, which refuses any `max_tokens`
    /// above the model limit outright — a failure that splitting the
    /// transcript then repeated on every segment.
    ///
    /// A summary retried in halves is the halves' summaries joined, so each
    /// level of splitting (`depth`) halves the cap, down to 1,024: the joined
    /// summary then stays near what one call may write, instead of several
    /// times that riding in every later request.
    ///
    /// Under 64K the summary may take an eighth of the window at most (512
    /// at least): the 4,096 an on-device model may write is a quarter of its
    /// 16K window, and with the prompt and the kept turns beside it the
    /// compacted request was back at the compact line.
    static func maxOutputTokens(window: Int, transcriptCharacters: Int, modelCap: Int? = nil, depth: Int = 0) -> Int {
        let share = window > 0 && window < 64_000 ? max(512, window / 8) : 8192
        let whole = min(8192, share, modelCap ?? 8192)
        let cap = depth > 0 ? max(min(1024, whole), whole >> min(depth, 8)) : whole
        guard window > 0 else { return min(4096, cap) }
        return max(min(1024, cap), min(cap, window - (Int(Double(transcriptCharacters) / 3.5) + 600)))
    }

    static var system: String { system(midRun: false) }

    /// `midRun`: the agent loop is compacting between its own tool rounds
    /// and goes on straight after. The summary is then where the work picks
    /// up from, not background for a next message, and says where it stood;
    /// told otherwise here, the summarizer was asked for both at once.
    /// Same text on Android.
    static func system(midRun: Bool) -> String {
        let reader = midRun
            ? "The agent is in the middle of the user's latest request and carries on with it straight after reading your summary, "
                + "without the original messages — the summary must hold what that takes."
            : "The agent will read your summary as past context, then proceed based on the user's NEXT message — "
                + "your summary is background, not a standing work order."
        let requested = midRun
            ? "- What was requested and what was done (earlier requests as past events; the latest one is still in progress)"
            : "- What was requested and what was done (record as past events, not as ongoing goals)"
        let ending = midRun
            ? "3. End with two sections. \"Where the work stood\": what the latest request still needed, and the exact identifiers "
                + "needed to pick it up (file paths, document names, block ids, revisions), copied verbatim. Then \"What had been done so far\", "
                + "listing completed work. Carry nothing over from older requests that were finished or dropped."
            // The runs of four spaces are the prompt's own, from when it was one wrapped literal; tests count its characters.
            : "3. End with a \"What had been done so far\" section listing completed work — NOT a \"todo\"    or \"pending\" list. "
                + "Do not invent ongoing objectives or carry-over tasks from old turns;    if the user wants to continue, they will say so in their next message."
        return """
        You are a context compaction engine. Your summary will REPLACE the original messages in the \
        conversation context window. \(reader) \
        Write the summary in the language the user used in the conversation.

        Keep all of the following in full; never leave any of it out or shorten it:
        - Every file path, directory name, URL, UUID and identifier, copied exactly
        - Commands that were run and how each turned out (success, failure, output)
        \(requested)
        - The main decisions and the reasons for them
        - Errors that came up and how each was resolved
        - Constraints, rules and user preferences that were stated
        - Tool calls and results that affect the current state

        Structure the summary like this:
        1. One opening line on what the conversation was about, in the past tense and told as events \
        ("the user asked for X, the agent did Y"), not as a goal.
        2. A short account of what happened that keeps the technical details.
        \(ending)

        Give recent context priority over older history: recent decisions and recently mentioned files and paths \
        matter most for carrying on.
        Never translate or change code, file paths, identifiers or error messages.
        Be brief, but lose nothing the agent needs.

        \(CompactionMath.sourceRule)
        """
    }
}
