import Foundation

/// Turns stored `RawMessage` rows into what the app works with on session
/// load: a `ChatMessage` for the transcript and an `AgentMessage` for the
/// model's history.
///
/// Pure. Apart from `mediaResolver`, and reading media bytes from disk for
/// agent history, it touches nothing. Rows are mapped one at a time:
/// pairing a tool call with a result that arrives in a later row, and
/// finalising calls that never got one, happen in loadSession.
enum MessagePresentationMapper {

    // MARK: Transcript

    static func chatMessage(
        from message: RawMessage,
        mediaResolver: (MediaRef) -> URL,
        showThinking: Bool = true
    ) -> ChatMessage {
        var bubble = BubbleBuilder(message: message)
        for part in message.parts {
            switch part {
            case .text(let text): bubble.addText(text)
            case .mediaRef(let ref): bubble.addMedia(ref, at: mediaResolver(ref))
            case .toolUse(let use): bubble.addToolCall(use)
            case .toolResult(let result): bubble.addToolResult(result, mediaResolver: mediaResolver)
            }
        }
        return bubble.build(showThinking: showThinking)
    }

    // MARK: Agent history

    static func agentMessage(from message: RawMessage, mediaResolver: (MediaRef) -> URL) -> AgentMessage {
        let parts = message.parts.compactMap { agentPart($0, mediaResolver: mediaResolver) }
        var agent = AgentMessage(role: message.role == .user ? .user : .assistant, parts: parts)
        agent.reasoningContent = message.reasoningContent
        return agent
    }

    /// Text goes through untouched (reminders included: the model should see
    /// them on resume). Media whose file is gone is dropped.
    private static func agentPart(_ part: ContentPart, mediaResolver: (MediaRef) -> URL) -> AgentContentPart? {
        switch part {
        case .text(let text):
            return .text(text)
        case .mediaRef(let ref):
            guard let data = try? Data(contentsOf: mediaResolver(ref)) else { return nil }
            return .imageData(data: data, mimeType: ref.mimeType, linuxPath: ref.linuxPath)
        case .toolUse(let use):
            return .toolUse(id: use.toolUseId, name: use.name, input: ToolInput.object(use.input))
        case .toolResult(let result):
            // Only the result's own media is replayed, not the snapshot's. The
            // stored MIME type can be wrong (PNG recorded for JPEG bytes), so
            // the bytes decide when they're recognisable.
            var image: Data?
            var mimeType: String?
            if let ref = result.mediaRef, let data = try? Data(contentsOf: mediaResolver(ref)) {
                image = data
                mimeType = ImageSignature.mimeType(of: data) ?? ref.mimeType
            }
            return .toolResult(
                id: result.toolUseId, name: "", content: result.output, isError: !result.success,
                imageData: image, imageMimeType: mimeType, imageLinuxPath: result.mediaRef?.linuxPath)
        }
    }

    // MARK: Display text cleanup

    /// Removes `<system-reminder>…</system-reminder>` spans. They stay in agent
    /// history so the model sees them on resume, but never reach a bubble.
    /// Nothing else (whitespace included) changes.
    static func removingSystemReminders(_ text: String) -> String {
        guard text.contains("<system-reminder>") else { return text }
        return Pattern.systemReminder.removingMatches(in: text)
    }

    /// Removes the model-facing attachment tokens from user text:
    /// `[attached <kind>: <path>]` beside inline media and
    /// `[image omitted to save context — …]` left by eviction. The bubble shows
    /// the real files from `<user-attached-files>`, so the tokens only
    /// duplicated them as raw paths after a reload. Runs of blank lines left
    /// behind collapse to one and the result is trimmed.
    static func removingAttachmentMarkers(_ text: String) -> String {
        let stripped = Pattern.attachmentMarkers.reduce(text) { $1.removingMatches(in: $0) }
        var kept: [String] = []
        var previousWasBlank = false
        for line in stripped.components(separatedBy: "\n") {
            let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            if isBlank && previousWasBlank { continue }
            kept.append(line)
            previousWasBlank = isBlank
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits a long finished assistant reply into paragraph-aligned pieces,
    /// one transcript cell each [T-ios-longmsg-cell-split]. Every character is
    /// kept. Only the number of cells carrying them changes.
    ///
    /// Why: the list gives each block its own cell, and one 9,156-character
    /// reply became a single ~20,600pt cell over one UITextView. The field
    /// log showed 288 markdown blocks in one AssistantBlock and one visible
    /// cell for a 50,559pt list. Pieces of about 4,000 characters (about 5–7K
    /// pt each) keep every layer small and let the collection view recycle
    /// again.
    ///
    /// The splitter is `PaginatedMarkdownView`'s (T-markdown-preview-paginate):
    /// it breaks only at blank lines outside code fences, so each piece parses
    /// on its own. A table longer than the threshold has no blank lines and
    /// stays whole, as before. Only load-time rows go through here; streaming
    /// builds its blocks separately, so split points never move under a
    /// growing reply.
    static func displaySegments(ofAssistantText text: String) -> [String] {
        guard text.count > LongText.splitThreshold else { return [text] }
        let segments = splitMarkdownIntoSegments(text, targetSize: LongText.segmentTarget)
        // Never let a split lose the reply: if the splitter returns nothing or
        // under half the text, keep one tall cell instead.
        let keptCharacters = segments.reduce(0) { $0 + $1.count }
        guard !segments.isEmpty, keptCharacters >= text.count / 2 else { return [text] }
        return segments
    }

    private enum LongText {
        /// Replies at or under this length stay a single block.
        static let splitThreshold = 4000
        /// Target piece size. The splitter runs on to the next paragraph break.
        static let segmentTarget = 4000
    }

    private enum Pattern {
        static let systemReminder = try! NSRegularExpression(pattern: "<system-reminder>[\\s\\S]*?</system-reminder>")
        static let attachmentMarkers = [
            try! NSRegularExpression(pattern: #"\[attached [A-Za-z]+:[^\]]*\]"#),
            try! NSRegularExpression(pattern: #"\[image omitted to save context[^\]]*\]"#),
        ]
    }
}

// MARK: - Bubble assembly

/// Accumulates one row's parts into a `ChatMessage`.
private struct BubbleBuilder {
    let message: RawMessage
    private var text = ""
    private var blocks: [AssistantBlock] = []
    private var attachments: [AttachmentMeta] = []
    /// The newest known browser URL, inherited by browser calls that carry
    /// none (e.g. `get_readable`).
    private var browserURL: String?

    init(message: RawMessage) {
        self.message = message
    }

    private var isAssistant: Bool { message.role == .assistant }

    mutating func addText(_ raw: String) {
        if isAssistant {
            let visible = MessagePresentationMapper.removingSystemReminders(raw)
            if !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                for segment in MessagePresentationMapper.displaySegments(ofAssistantText: visible) {
                    blocks.append(AssistantBlock(kind: .text, content: segment))
                }
            }
            // The assistant's `content` keeps the raw text.
            appendLine(raw)
        } else {
            appendLine(userDisplayText(raw))
        }
    }

    /// User text minus the attached-files block (collected into
    /// `attachments`), system reminders and attachment tokens.
    private mutating func userDisplayText(_ raw: String) -> String {
        var display = raw
        if let extracted = AttachedFilesBlock.extract(from: raw, defaultModified: message.createdAt) {
            attachments += extracted.files
            display = extracted.remainingText
        }
        display = MessagePresentationMapper.removingSystemReminders(display)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return MessagePresentationMapper.removingAttachmentMarkers(display)
    }

    /// User rows ignore media: their attachments come from the attached-files
    /// block, which has the right guest paths. Old sessions stored both, under
    /// different file names, and showed every file twice.
    mutating func addMedia(_ ref: MediaRef, at fileURL: URL) {
        guard isAssistant else { return }
        let image = AssistantBlock(kind: .text, content: "")
        image.imageFilePath = fileURL.path
        blocks.append(image)
    }

    /// Calls start out `.running`. A result in this row or a later one
    /// finalises them; loadSession marks any still running at the end as
    /// cancelled (the app died before the result was saved).
    mutating func addToolCall(_ use: ToolUse) {
        let placeholder = ToolCallPlaceholder(use)
        if let url = placeholder.browserURL, !url.isEmpty {
            browserURL = url
        }
        let block = AssistantBlock(kind: placeholder.kind, content: placeholder.content,
                                   toolStatus: .running, toolUseId: use.toolUseId)
        block.toolSummary = use.description
        block.toolInputArgs = use.input
        if case .browserTool = placeholder.kind {
            block.browserURL = browserURL
        }
        blocks.append(block)
    }

    /// Fills in the latest call with the same id. With no such call in this
    /// row, the output becomes plain text.
    mutating func addToolResult(_ result: ToolResult, mediaResolver: (MediaRef) -> URL) {
        guard let block = blocks.last(where: { $0.toolUseId == result.toolUseId }) else {
            appendLine(result.output, skippingEmpty: false)
            return
        }
        block.content = result.output
        block.toolStatus = Self.status(of: result)
        if let ref = result.mediaRef ?? result.snapshot?.mediaRef {
            block.imageFilePath = mediaResolver(ref).path
        }
        if let pageURL = result.pageURL, !pageURL.isEmpty {
            block.browserURL = pageURL
            browserURL = pageURL
        }
    }

    /// The persisted status wins, since only it tells cancelled from failed.
    /// Rows older than the field fall back to `success`.
    private static func status(of result: ToolResult) -> ToolBlockStatus {
        switch result.status {
        case "cancelled": return .cancelled
        case "failed": return .failed(message: "")
        case "success": return .success
        default: return result.success ? .success : .failed(message: "")
        }
    }

    /// Joins lines with "\n". Empty text parts are skipped. Tool output is
    /// appended even when empty, as it always has been.
    private mutating func appendLine(_ line: String, skippingEmpty: Bool = true) {
        if skippingEmpty && line.isEmpty { return }
        if !text.isEmpty { text += "\n" }
        text += line
    }

    func build(showThinking: Bool) -> ChatMessage {
        var blocks = blocks
        if showThinking, isAssistant, let reasoning = message.reasoningContent, !reasoning.isEmpty {
            blocks.insert(AssistantBlock(kind: .thinking, content: reasoning), at: 0)
        }
        let bubble = ChatMessage(role: isAssistant ? .assistant : .user, content: text, blocks: blocks)
        var seenPaths = Set<String>()
        bubble.attachments = attachments.filter { seenPaths.insert($0.path).inserted }
        if let usage = message.tokenUsage {
            bubble.usage = TokenUsage(
                inputTokens: usage.inputTokens,
                outputTokens: usage.outputTokens,
                cacheCreationTokens: usage.cacheCreationTokens,
                cacheReadTokens: usage.cacheReadTokens,
                latestContextTokens: usage.latestContextTokens ?? 0)
        }
        bubble.streamInterruptCount = message.streamInterruptCount
        // Restore a failed turn's error after reload [T-error-persist-ios].
        // Whitespace counts as none, or the UI would show an empty banner.
        if let error = message.errorInfo, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            bubble.error = error
        }
        return bubble
    }
}

// MARK: - Tool call placeholders

/// What a tool call shows before its result arrives.
private struct ToolCallPlaceholder {
    let kind: AssistantBlockKind
    let content: String
    /// The `url` argument of a browser call, when it has one.
    var browserURL: String?

    init(_ use: ToolUse) {
        let argument = { (key: String) in ToolInput.string(key, in: use.input) }
        switch use.name {
        case "shell_execute":
            let command = argument("command")
            (kind, content) = (.shellTool(command: command), "$ \(command)")
        case "file_read":
            let path = argument("path")
            (kind, content) = (.fileReadTool(path: path), "Reading \(path)...")
        case "file_write":
            let path = argument("path")
            (kind, content) = (.fileWriteTool(path: path), "Writing \(path)...")
        case "file_edit":
            let path = argument("path")
            (kind, content) = (.fileEditTool(path: path), "Editing \(path)...")
        case "browser_use":
            let action = argument("action")
            (kind, content) = (.browserTool(action: action), "Browser: \(action)")
            browserURL = argument("url")
        case "read_image":
            let path = argument("path")
            (kind, content) = (.readImageTool(path: path), "Reading image \(path)...")
        case "file_search":
            (kind, content) = (.fileReadTool(path: ""), "Searching for \(argument("pattern"))...")
        case "file_delete":
            let path = argument("path")
            (kind, content) = (.fileEditTool(path: path), "Deleting \(path)...")
        case "memory_write":
            (kind, content) = (.memoryTool(action: use.name), "Writing memory...")
        case "memory_get":
            (kind, content) = (.memoryTool(action: use.name), "Reading memory...")
        default:
            (kind, content) = (.shellTool(command: use.name), use.name)
        }
    }
}

/// Reads a tool call's JSON `input`. Malformed input reads as empty.
private enum ToolInput {
    static func object(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    /// The string value at `key`; "" when it's missing or not a string.
    static func string(_ key: String, in json: String) -> String {
        object(json)[key] as? String ?? ""
    }
}

// MARK: - Attached files

/// The `<user-attached-files>` block the composer appends to user text,
/// listing the files the user attached.
private enum AttachedFilesBlock {
    static let openTag = "<user-attached-files>"
    static let closeTag = "</user-attached-files>"

    struct Extraction {
        /// The text with the block removed, trimmed.
        let remainingText: String
        let files: [AttachmentMeta]
    }

    /// Nil when `text` has no block. Without a closing tag, everything from
    /// the opening tag on is removed and no files are read.
    static func extract(from text: String, defaultModified: Date) -> Extraction? {
        guard let open = text.range(of: openTag) else { return nil }
        // The closing tag is looked up from the start of the text, as it always
        // has been. A closing tag placed before the opening one would make the
        // body range invalid; the composer never writes that.
        let close = text.range(of: closeTag)
        var files: [AttachmentMeta] = []
        if let close {
            let body = String(text[open.upperBound..<close.lowerBound])
            let dates = ISO8601DateFormatter()
            dates.formatOptions = [.withInternetDateTime]
            files = body.contains("<file ")
                ? xmlFiles(in: body, dates: dates, defaultModified: defaultModified)
                : yamlFiles(in: body, dates: dates, defaultModified: defaultModified)
        }
        let remaining = String(text[..<open.lowerBound] + text[(close?.upperBound ?? text.endIndex)...])
        return Extraction(remainingText: remaining.trimmingCharacters(in: .whitespacesAndNewlines), files: files)
    }

    private static let fileElement = try! NSRegularExpression(
        pattern: #"<file\s+path="([^"]*)"(?:\s+url="([^"]*)")?(?:\s+size="([^"]*)")?(?:\s+modified="([^"]*)")?\s*/>"#)

    /// Current format: `<file path="…" url="…" size="…" modified="…" />`,
    /// attributes after `path` optional. Entries with an empty path are skipped.
    private static func xmlFiles(in body: String, dates: ISO8601DateFormatter, defaultModified: Date) -> [AttachmentMeta] {
        let ns = body as NSString
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        return fileElement.matches(in: body, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let path = group(match, 1) ?? ""
            guard !path.isEmpty else { return nil }
            return AttachmentMeta(
                path: path,
                size: Int(group(match, 3) ?? "0") ?? 0,
                modified: dates.date(from: group(match, 4) ?? "") ?? defaultModified)
        }
    }

    /// Legacy format, one entry per `- path:` line with optional `size:` and
    /// `modified:` lines after it.
    private static func yamlFiles(in body: String, dates: ISO8601DateFormatter, defaultModified: Date) -> [AttachmentMeta] {
        var files: [AttachmentMeta] = []
        var entry: (path: String, size: Int?, modified: Date?)?
        func flush() {
            guard let entry else { return }
            files.append(AttachmentMeta(path: entry.path, size: entry.size ?? 0, modified: entry.modified ?? defaultModified))
        }
        for line in body.components(separatedBy: "\n") {
            let field = line.trimmingCharacters(in: .whitespaces)
            if let path = field.value(after: "- path: ") {
                flush()
                entry = (path, nil, nil)
            } else if let size = field.value(after: "size: ") {
                entry?.size = Int(size)
            } else if let modified = field.value(after: "modified: ") {
                entry?.modified = dates.date(from: modified)
            }
        }
        flush()
        return files
    }
}

private extension String {
    /// The rest of the string after `prefix`, or nil if it doesn't start with it.
    func value(after prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}

private extension NSRegularExpression {
    func removingMatches(in text: String) -> String {
        stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }
}

// MARK: - Image signatures

/// Picks an image MIME type from its leading bytes.
private enum ImageSignature {
    private static let known: [(magic: [UInt8], mimeType: String)] = [
        ([0xFF, 0xD8, 0xFF], "image/jpeg"),
        ([0x89, 0x50, 0x4E, 0x47], "image/png"),
        ([0x47, 0x49, 0x46, 0x38], "image/gif"),
        ([0x52, 0x49, 0x46, 0x46], "image/webp"),
    ]

    static func mimeType(of data: Data) -> String? {
        known.first { data.starts(with: $0.magic) }?.mimeType
    }
}

// MARK: - RawMessage entry points

extension RawMessage {
    /// The transcript bubble for this row. Images render from their file URL
    /// and are never loaded into memory here.
    func toChatMessage(mediaResolver: (MediaRef) -> URL, showThinking: Bool = true) -> ChatMessage {
        MessagePresentationMapper.chatMessage(from: self, mediaResolver: mediaResolver, showThinking: showThinking)
    }

    /// This row as agent history, for rebuilding the conversation on load.
    func toAgentMessage(mediaResolver: (MediaRef) -> URL) -> AgentMessage {
        MessagePresentationMapper.agentMessage(from: self, mediaResolver: mediaResolver)
    }

    static func stripSystemReminders(_ text: String) -> String {
        MessagePresentationMapper.removingSystemReminders(text)
    }

    static func stripAttachmentMarkers(_ text: String) -> String {
        MessagePresentationMapper.removingAttachmentMarkers(text)
    }

    static func splitLongAssistantText(_ text: String) -> [String] {
        MessagePresentationMapper.displaySegments(ofAssistantText: text)
    }
}
