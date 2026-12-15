import Foundation

// MARK: - Result of one streamed reply

/// Everything one provider stream produced, as the agent loop consumes it.
/// The view model exposes it as `AIChatViewModel.StreamResult`.
struct TurnStreamResult {
    /// One completed tool call, with the index of the block that shows it.
    struct ToolEntry {
        let id: String
        let name: String
        let args: [String: Any]
        let blockIdx: Int
        let metadata: ToolCallMetadata?
        /// The last few partial-argument snapshots seen while the call
        /// streamed (empty for providers without input deltas). The
        /// preflight/repair pass reads them when the final arguments look
        /// empty or truncated.
        let inputChunkRing: [String]
    }

    /// Text of the current text segment. Cleared after each tool call, so on
    /// return it holds only the text that followed the last tool call.
    var assistantText = ""
    /// Characters of `assistantText` already handed to read-aloud.
    var spokenTextOffset = 0
    /// Set once the first text of the reply has cleared the previous reply's
    /// read-aloud queue.
    var hasStoppedPreviousTTS = false
    /// Sentences extracted for read-aloud but not yet sent as a batch.
    var pendingSpeakBuffer = ""
    var toolEntries: [ToolEntry] = []
    var stopReason: AgentStopReason?
    var turnUsage = TokenUsage()
    /// Reasoning text that thinking models need echoed back.
    var reasoningContent: String?
    /// Native reasoning payload for in-memory replay (see `ReasoningEcho`).
    var reasoningEcho: ReasoningEcho?
    /// Text of the thinking segment being streamed.
    var thinkingText = ""
    #if DEBUG
    var iterationUsage = TokenUsage()
    #endif
}

// MARK: - Effects and answers

/// Where a streamed tool call starts on screen.
struct StreamToolStart {
    let id: String
    /// The id the provider sent; differs from `id` when it was a duplicate.
    let rawId: String
    /// 1 for the first use of `rawId` in this stream, 2 for the next, …
    let ordinal: Int
    let name: String
    let kind: AssistantBlockKind
}

/// A throttled preview of a tool call's partial arguments.
struct StreamToolPreview {
    /// The tool call being streamed, when one is open.
    let toolId: String?
    let name: String
    let kind: AssistantBlockKind?
    let preview: String?
    let summary: String?
    let byteCount: Int
    let partialURL: String?
    let streamingFileContent: String?
    let scroll: Bool
}

/// A tool call whose arguments are complete.
struct StreamToolCompletion {
    let id: String
    let name: String
    let args: [String: Any]
    /// What the tool block shows while the call runs.
    let preview: String
    /// Text that has not been read aloud yet; read before the tool cue.
    let unspokenText: String
    /// The open text block and its full text, rendered one last time.
    let textFlush: (block: Int, text: String)?
}

/// One change the view model makes for a stream event. Effects marked
/// "answers" need a `StreamAnswer` back before the reducer can go on.
enum StreamEffect {
    /// Clear the message's "waiting for the model" indicator.
    case dismissAwaitingIndicator
    /// Publish the buffered text of a finished thinking block.
    case sealThinkingBlock(Int)
    /// Append an empty text block. Answers `.block`.
    case openTextBlock
    /// Render the text block in full before a tool block is appended, even
    /// while streaming updates are suspended.
    case pushTextBeforeTool(block: Int, text: String)
    case openToolBlock(StreamToolStart)
    /// Answers `.speechEnabled` with the live read-aloud switch.
    case askSpeechEnabled
    /// Drop this session's previous reply from the read-aloud queue.
    case clearPreviousSpeech
    /// Hand sentences to read-aloud. Answers `.speechLeftover` unless forced.
    case feedSpeech(String, force: Bool)
    /// Throttled render of the streaming text block.
    case pushStreamingText(block: Int, text: String)
    /// Answers `.previewApplied`.
    case previewTool(StreamToolPreview)
    /// Mark the call's block as running. Answers `.block` with that block.
    case completeTool(StreamToolCompletion)
    case recordToolMetadata(id: String, metadata: ToolCallMetadata?)
    /// Append an empty thinking block. Answers `.block`.
    case openThinkingBlock
    case appendThinking(block: Int, text: String)
    /// Publish the thinking block's buffered text.
    case publishThinking(block: Int)
    case setThinkingContent(block: Int, text: String)
    /// Render the text block in full after the stream was cancelled.
    case pushFinalText(block: Int, text: String)
}

enum StreamAnswer {
    /// Index of the block an open/complete effect landed on; nil when the
    /// message is gone.
    case block(Int?)
    case speechEnabled(Bool)
    case speechLeftover(String)
    case previewApplied(Bool)
}

// MARK: - Reducer

/// Turns provider stream events into `StreamEffect`s and accumulates the
/// `TurnStreamResult`. Pure: time comes in as `now`, and anything that needs
/// the view model (block indices, the read-aloud switch) comes back through
/// `answer(_:now:)` before the next event.
struct StreamEventReducer {
    static let chunkRingLimit = 10

    private(set) var result = TurnStreamResult()

    private var textBlock: Int?
    private var thinkingBlock: Int?
    private var streamingToolId: String?
    private var renderedTextLength = 0
    private var lastTextRender = Date.distantPast
    private var lastThinkingPublish = Date.distantPast
    private var lastFilePreview = Date.distantPast
    private var lastToolPreview = Date.distantPast
    private var lastPreviewScroll = Date.distantPast
    private var chunkRings: [String: [String]] = [:]
    private var startIds = ToolIdDeduper()
    /// Provider call id → the block id of its latest start, so a delta that
    /// names its call lands on that call even while another one streams.
    private var startedIdByRaw: [String: String] = [:]
    private var completeIds = ToolIdDeduper()
    private var awaiting: Awaiting?

    private enum Awaiting {
        case textBlock
        case thinkingBlock(delta: String)
        case speechSwitch(delta: String)
        case speechLeftover(delta: String)
        case toolBlock(id: String, name: String, args: [String: Any], metadata: ToolCallMetadata?)
        case preview(at: Date, scroll: Bool)
    }

    /// Whether a text block is open (text deltas are dropped otherwise).
    var hasOpenTextBlock: Bool { textBlock != nil }

    mutating func reduce(_ event: AgentStreamEvent, now: Date) -> [StreamEffect] {
        switch event {
        case .contentBlockStart(.text):
            return beginText()
        case .contentBlockStart(.toolUse(let id, let name)):
            return beginTool(rawId: id, name: name)
        case .textDelta(let delta):
            guard textBlock != nil else { return [] }
            result.assistantText += delta
            awaiting = .speechSwitch(delta: delta)
            return [.askSpeechEnabled]
        case .toolInputDelta(let name, let accumulated, let rawId):
            return previewTool(name: name, json: accumulated, rawId: rawId, now: now)
        case .toolCallComplete(let id, let name, let args, let metadata):
            return finishTool(rawId: id, name: name, args: args, metadata: metadata)
        case .thinkingDelta(let delta):
            guard thinkingBlock != nil else {
                awaiting = .thinkingBlock(delta: delta)
                return [.openThinkingBlock]
            }
            return appendThinking(delta, now: now)
        case .reasoningContent(let text):
            result.reasoningContent = text
            return []
        case .reasoningEcho(let echo):
            result.reasoningEcho = echo
            return []
        case .usage(let usage):
            result.turnUsage.add(usage)
            #if DEBUG
            result.iterationUsage.add(usage)
            #endif
            return []
        case .done(let reason):
            var effects: [StreamEffect] = []
            if let block = thinkingBlock, !result.thinkingText.isEmpty {
                effects.append(.setThinkingContent(block: block, text: result.thinkingText))
            }
            result.stopReason = reason
            return effects
        }
    }

    /// Continues the event that asked for `answer`. Answers that don't match
    /// what the reducer is waiting for are ignored.
    mutating func answer(_ answer: StreamAnswer, now: Date) -> [StreamEffect] {
        switch (awaiting, answer) {
        case (.textBlock?, .block(let index)):
            awaiting = nil
            if let index { textBlock = index }
            return []
        case (.thinkingBlock(let delta)?, .block(let index)):
            awaiting = nil
            guard let index else { return [] }
            thinkingBlock = index
            result.thinkingText = ""
            return appendThinking(delta, now: now)
        case (.speechSwitch(let delta)?, .speechEnabled(let enabled)):
            awaiting = nil
            return enabled ? speak(after: delta, now: now) : renderText(after: delta, now: now)
        case (.speechLeftover(let delta)?, .speechLeftover(let leftover)):
            awaiting = nil
            result.pendingSpeakBuffer = leftover
            return renderText(after: delta, now: now)
        case (.toolBlock(let id, let name, let args, let metadata)?, .block(let index)):
            awaiting = nil
            streamingToolId = nil
            guard let index else { return [] }
            let ring = chunkRings.removeValue(forKey: id) ?? []
            result.toolEntries.append(.init(id: id, name: name, args: args, blockIdx: index,
                                            metadata: metadata, inputChunkRing: ring))
            textBlock = nil
            result.assistantText = ""
            result.spokenTextOffset = 0
            return [.recordToolMetadata(id: id, metadata: metadata)]
        case (.preview(let at, let scroll)?, .previewApplied(let applied)):
            awaiting = nil
            if applied && scroll { lastPreviewScroll = at }
            return []
        default:
            return []
        }
    }

    /// After a cancellation: the open text block's full text, so the stop
    /// cleanup sees everything that streamed.
    func flushOnCancel() -> [StreamEffect] {
        guard let block = textBlock, !result.assistantText.isEmpty else { return [] }
        return [.pushFinalText(block: block, text: result.assistantText)]
    }

    /// After a clean end: read the reply's tail aloud. The sentence splitter
    /// holds back a trailing "100." while more text might follow, so the
    /// remainder is extracted again and then swept up raw.
    mutating func finishSpeech() -> [StreamEffect] {
        let text = result.assistantText
        if result.spokenTextOffset < text.count {
            let (tail, offset) = SpeechSegmenter.extractSentences(from: text, spokenOffset: result.spokenTextOffset)
            result.spokenTextOffset = offset
            bufferSpeech(tail.joined(separator: "\n"))
            if result.spokenTextOffset < text.count {
                let rest = Self.unspoken(text, from: result.spokenTextOffset)
                result.spokenTextOffset = text.count
                bufferSpeech(rest)
            }
        }
        guard !result.pendingSpeakBuffer.isEmpty else { return [] }
        let batch = result.pendingSpeakBuffer
        result.pendingSpeakBuffer = ""
        return [.feedSpeech(batch, force: true)]
    }

    // MARK: Text

    private mutating func beginText() -> [StreamEffect] {
        var effects: [StreamEffect] = [.dismissAwaitingIndicator]
        effects += sealThinking()
        if textBlock == nil {
            awaiting = .textBlock
            effects.append(.openTextBlock)
        }
        return effects
    }

    private mutating func speak(after delta: String, now: Date) -> [StreamEffect] {
        var effects: [StreamEffect] = []
        if !result.hasStoppedPreviousTTS {
            result.hasStoppedPreviousTTS = true
            effects.append(.clearPreviousSpeech)
        }
        let (sentences, offset) = SpeechSegmenter.extractSentences(from: result.assistantText,
                                                                  spokenOffset: result.spokenTextOffset)
        guard !sentences.isEmpty else { return effects + renderText(after: delta, now: now) }
        result.spokenTextOffset = offset
        bufferSpeech(sentences.joined(separator: "\n"), keepEmpty: true)
        awaiting = .speechLeftover(delta: delta)
        effects.append(.feedSpeech(result.pendingSpeakBuffer, force: false))
        return effects
    }

    /// The throttled render of the streaming text. The interval grows with
    /// the text (re-parsing long markdown on every delta starves the main
    /// thread); short replies also render on a new line once ≥50 characters
    /// are pending.
    private mutating func renderText(after delta: String, now: Date) -> [StreamEffect] {
        guard let block = textBlock else { return [] }
        let length = result.assistantText.count
        let pending = length - renderedTextLength
        let byNewline = length < 5000 && delta.contains("\n") && pending >= 50
        guard now.timeIntervalSince(lastTextRender) >= Self.textRenderInterval(forLength: length) || byNewline else {
            return []
        }
        lastTextRender = now
        renderedTextLength = length
        return [.pushStreamingText(block: block, text: result.assistantText)]
    }

    static func textRenderInterval(forLength length: Int) -> TimeInterval {
        switch length {
        case ..<500: return 0.20
        case ..<2000: return 0.30
        case ..<32_000: return 0.50
        case ..<64_000: return 1.00
        case ..<128_000: return 1.50
        default: return 2.00
        }
    }

    private mutating func bufferSpeech(_ text: String, keepEmpty: Bool = false) {
        guard keepEmpty || !text.isEmpty else { return }
        if !result.pendingSpeakBuffer.isEmpty { result.pendingSpeakBuffer += "\n" }
        result.pendingSpeakBuffer += text
    }

    private static func unspoken(_ text: String, from offset: Int) -> String {
        String(text[text.index(text.startIndex, offsetBy: offset)...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Thinking

    /// Ends the open thinking segment so the next one gets its own block. A
    /// thinking block with no text yet stays open.
    private mutating func sealThinking() -> [StreamEffect] {
        guard let block = thinkingBlock, !result.thinkingText.isEmpty else { return [] }
        thinkingBlock = nil
        result.thinkingText = ""
        return [.sealThinkingBlock(block)]
    }

    private mutating func appendThinking(_ delta: String, now: Date) -> [StreamEffect] {
        guard let block = thinkingBlock else { return [] }
        result.thinkingText += delta
        var effects: [StreamEffect] = [.appendThinking(block: block, text: delta)]
        if now.timeIntervalSince(lastThinkingPublish) >= AssistantBlock.thinkingFlushInterval(forLength: result.thinkingText.count) {
            lastThinkingPublish = now
            effects.append(.publishThinking(block: block))
        }
        return effects
    }

    // MARK: Tools

    private mutating func beginTool(rawId: String, name: String) -> [StreamEffect] {
        var effects: [StreamEffect] = [.dismissAwaitingIndicator]
        let (id, ordinal) = startIds.claim(rawId)
        effects += sealThinking()
        if Self.isFileWrite(name) { lastFilePreview = .distantPast }
        lastToolPreview = .distantPast
        if let block = textBlock, !result.assistantText.isEmpty {
            renderedTextLength = result.assistantText.count
            effects.append(.pushTextBeforeTool(block: block, text: result.assistantText))
        }
        effects.append(.openToolBlock(StreamToolStart(id: id, rawId: rawId, ordinal: ordinal, name: name,
                                                      kind: Self.placeholderKind(for: name))))
        streamingToolId = id
        startedIdByRaw[rawId] = id
        return effects
    }

    /// Partial-argument previews are throttled (1 s for file writes, whose
    /// arguments are large; 0.2 s otherwise). The chunk ring is kept for every
    /// delta, throttled or not.
    private mutating func previewTool(name: String, json: String, rawId: String?, now: Date) -> [StreamEffect] {
        // OpenAI Chat can interleave several calls' arguments. Keying the ring
        // by "latest started call" would file call A's snapshot under call B,
        // and the repair pass would then run B with A's arguments.
        let toolId = rawId.flatMap { startedIdByRaw[$0] } ?? streamingToolId
        if let id = toolId {
            var ring = chunkRings[id] ?? []
            ring.append(json)
            if ring.count > Self.chunkRingLimit { ring.removeFirst(ring.count - Self.chunkRingLimit) }
            chunkRings[id] = ring
        }
        let isFile = Self.isFileWrite(name)
        let last = isFile ? lastFilePreview : lastToolPreview
        guard now.timeIntervalSince(last) >= (isFile ? 1.0 : 0.20) else { return [] }
        if isFile { lastFilePreview = now } else { lastToolPreview = now }
        let scroll = now.timeIntervalSince(lastPreviewScroll) >= 0.10
        awaiting = .preview(at: now, scroll: scroll)
        let (preview, summary) = ToolInputPreviewParser.streamingPreview(tool: name, json: json)
        let field = { (key: String) in ToolInputPreviewParser.stringValue(forKey: key, in: json) }
        return [.previewTool(StreamToolPreview(
            toolId: toolId,
            name: name,
            kind: Self.streamingKind(for: name, field: field),
            preview: preview,
            summary: summary,
            byteCount: json.utf8.count,
            partialURL: name == "browser_use" ? field("url") : nil,
            streamingFileContent: isFile ? (field("old_string") ?? field("content")) : nil,
            scroll: scroll
        ))]
    }

    private mutating func finishTool(rawId: String, name: String, args: [String: Any],
                                     metadata: ToolCallMetadata?) -> [StreamEffect] {
        let id = completeIds.claim(rawId).id
        var effects: [StreamEffect] = []
        if !result.pendingSpeakBuffer.isEmpty {
            effects.append(.feedSpeech(result.pendingSpeakBuffer, force: true))
            result.pendingSpeakBuffer = ""
        }
        var unspokenText = ""
        if result.spokenTextOffset < result.assistantText.count {
            unspokenText = Self.unspoken(result.assistantText, from: result.spokenTextOffset)
            result.spokenTextOffset = result.assistantText.count
        }
        let flush = textBlock.flatMap { block in
            result.assistantText.isEmpty ? nil : (block: block, text: result.assistantText)
        }
        awaiting = .toolBlock(id: id, name: name, args: args, metadata: metadata)
        effects.append(.completeTool(StreamToolCompletion(
            id: id, name: name, args: args,
            preview: ToolInputPreviewParser.completedPreview(tool: name, args: args),
            unspokenText: unspokenText, textFlush: flush
        )))
        return effects
    }

    static func isFileWrite(_ name: String) -> Bool { name == "file_write" || name == "file_edit" }

    /// The block kind a tool starts with, before any argument is known.
    static func placeholderKind(for name: String) -> AssistantBlockKind {
        switch name {
        case "shell_execute": return .shellTool(command: "")
        case "file_read": return .fileReadTool(path: "")
        case "file_write": return .fileWriteTool(path: "")
        case "file_edit": return .fileEditTool(path: "")
        case "browser_use": return .browserTool(action: "")
        case "read_image": return .readImageTool(path: "")
        case "memory_write", "memory_get": return .memoryTool(action: name)
        // Code's project tools: a search reads, a delete changes the project.
        case "file_search": return .fileReadTool(path: "")
        case "file_delete": return .fileEditTool(path: "")
        default: return .shellTool(command: name)
        }
    }

    /// The block kind once the identifying argument is known. `field` reads
    /// a string argument (from partial JSON while streaming, or from the
    /// final arguments). Memory and unknown tools keep their kind.
    static func streamingKind(for name: String, field: (String) -> String?) -> AssistantBlockKind? {
        switch name {
        case "file_write": return field("path").map { .fileWriteTool(path: $0) }
        case "file_edit": return field("path").map { .fileEditTool(path: $0) }
        case "file_read": return field("path").map { .fileReadTool(path: $0) }
        case "shell_execute": return field("command").map { .shellTool(command: $0) }
        case "browser_use": return field("action").map { .browserTool(action: $0) }
        case "read_image": return field("path").map { .readImageTool(path: $0) }
        case "file_delete": return field("path").map { .fileEditTool(path: $0) }
        default: return nil
        }
    }
}

/// Renames repeated tool-call ids within one stream: some OpenAI-compatible
/// gateways send parallel calls that share an id, and a duplicate id fails the
/// next request. The first use keeps the id; later ones become `<id>-2`, `-3`…
/// Starts and completions are counted separately, so they get the same names
/// as long as the provider sends them in the same order.
struct ToolIdDeduper {
    private var seen: [String: Int] = [:]

    mutating func claim(_ raw: String) -> (id: String, ordinal: Int) {
        let ordinal = (seen[raw] ?? 0) + 1
        seen[raw] = ordinal
        return (ordinal == 1 ? raw : "\(raw)-\(ordinal)", ordinal)
    }
}
