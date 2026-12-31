// Independent implementation from the frozen public/native presentation contract.
import Combine
import Foundation

struct AttachmentMeta: Identifiable, Equatable {
    let id = UUID()
    let path: String
    let size: Int
    let modified: Date

    var fileName: String { (path as NSString).lastPathComponent }

    var isImage: Bool {
        switch (path as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "heic": return true
        default: return false
        }
    }

    var isVideo: Bool {
        switch (path as NSString).pathExtension.lowercased() {
        case "mp4", "mov", "m4v", "avi", "mkv": return true
        default: return false
        }
    }

    var senkoURL: String {
        if path == "/var/minis" { return "/var/senko" }
        for root in ["/var/senko/", "/var/minis/"] where path.hasPrefix(root) {
            return "senko://" + path.dropFirst(root.count)
        }
        return path
    }
}

enum ChatMessageRole {
    case user
    case assistant
    case compactDivider
    case systemInfo
}

final class ChatMessage: Identifiable, ObservableObject {
    let id = UUID()
    let role: ChatMessageRole
    let timestamp = Date()
    @Published var content: String
    @Published var blocks: [AssistantBlock]
    @Published var error: String? = nil
    @Published var streamInterruptCount = 0
    @Published var usage: TokenUsage? = nil
    @Published var attachments = [AttachmentMeta]()
    @Published var inputAttachments = [InputAttachment]()
    @Published var isAwaitingModelResponse = false
    @Published var isQueued: Bool
    @Published var isCompactedHistory = false
    @Published var isCompactLoading = false
    var systemIcon: String?
    var compactSummary: String?
    var sourceSortOrder: Int?
    var lastSourceSortOrder: Int?
    var queuedPromptId: UUID?

    init(role: ChatMessageRole, content: String, blocks: [AssistantBlock] = [], isQueued: Bool = false) {
        self.role = role
        self.content = content
        self.blocks = blocks
        self.isQueued = isQueued
    }

    var isInternalBridge: Bool {
        switch role {
        case .assistant:
            if RawMessage.isInternalBridgeText(content) { return true }
            // Stay hidden when the note is carried only by a lone text block.
            guard content.isEmpty, blocks.count == 1, case .text = blocks[0].kind else { return false }
            return RawMessage.isInternalBridgeText(blocks[0].content)
        default: return false
        }
    }

    var shouldShowTypingIndicator: Bool {
        if blocks.isEmpty { return true }
        if !isAwaitingModelResponse { return false }
        return !blocks.contains { block in
            switch block.toolStatus {
            case .streaming?, .running?: return true
            default: return false
            }
        }
    }
}

struct QueuedPrompt: Identifiable {
    let id = UUID()
    let text: String
    let attachments: [InputAttachment]
    var sourceNote: String? = nil
    /// `BrowserTabPool.checkoutTap` when the person sent it (`AIChatViewModel.endCheckoutHold`); nil when it is not theirs.
    var answersTap: Int? = nil
    let timestamp = Date()
}

struct TokenUsage {
    var inputTokens = 0
    var outputTokens = 0
    var cacheCreationTokens = 0
    var cacheReadTokens = 0
    var latestContextTokens = 0

    mutating func add(_ usage: LLMUsage) {
        inputTokens = max(inputTokens, usage.inputTokens)
        outputTokens = max(outputTokens, usage.outputTokens)
        cacheCreationTokens = usage.cacheCreationInputTokens ?? 0
        cacheReadTokens = usage.cacheReadInputTokens ?? 0
        latestContextTokens = Self.contextTotal(usage.inputTokens, cacheCreationTokens, cacheReadTokens)
    }

    // Reorder opposite signs before clamping, so cancellation survives an
    // intermediate overflow even when the final three-term total fits in Int.
    private static func contextTotal(_ first: Int, _ second: Int, _ third: Int) -> Int {
        let (subtotal, overflow) = first.addingReportingOverflow(second)
        if !overflow { return clampedSum(subtotal, third) }
        if first >= 0 && third >= 0 { return .max }
        if first < 0 && third <= 0 { return .min }
        return clampedSum(first + third, second)
    }

    private static func clampedSum(_ first: Int, _ second: Int) -> Int {
        let (total, overflow) = first.addingReportingOverflow(second)
        return overflow ? (first < 0 ? .min : .max) : total
    }
}

enum ToolBlockStatus: Equatable {
    case streaming(bytes: Int)
    case running
    case success
    case failed(message: String)
    case cancelled
}

enum AssistantBlockKind: Equatable {
    case text
    case thinking
    case info
    case shellTool(command: String)
    case browserTool(action: String)
    case memoryTool(action: String)
    case fileReadTool(path: String)
    case fileWriteTool(path: String)
    case fileEditTool(path: String)
    case readImageTool(path: String)
}

final class AssistantBlock: Identifiable, ObservableObject {
    let id = UUID()
    @Published var kind: AssistantBlockKind
    @Published var content: String
    @Published var toolStatus: ToolBlockStatus?
    @Published var imageFilePath: String? = nil
    @Published var browserURL: String? = nil
    @Published var toolSummary: String? = nil
    @Published var toolDuration: TimeInterval? = nil
    @Published var wasBackgroundSuspended = false
    @Published var cachedMarkdown: MarkdownContent? = nil
    @Published var cachedAttributedString: NSAttributedString? = nil
    @Published var streamingFileContent: String? = nil
    @Published var isThinkingExpanded = false
    @Published var thinkingUserToggled = false
    var toolStartTime: Date?
    var toolUseId: String?
    var toolInputArgs: String?
    var contentUpdateSeq = 0
    var thinkingContentBuffer = ""

    init(kind: AssistantBlockKind, content: String, toolStatus: ToolBlockStatus? = nil, toolUseId: String? = nil) {
        self.kind = kind
        self.content = content
        self.toolStatus = toolStatus
        self.toolUseId = toolUseId
    }

    /// A text block with nothing to read, such as the "\n\n" some models send
    /// before a tool call. It draws no row, so it leaves no gap.
    var isBlankText: Bool {
        kind == .text && content.allSatisfy(\.isWhitespace)
    }

    func appendThinkingDelta(_ delta: String) {
        thinkingContentBuffer.append(contentsOf: delta)
        contentUpdateSeq &+= 1
    }

    static let thinkingFlushTiers: [(maxLength: Int, interval: TimeInterval)] = [
        (1000, 0.3), (3000, 0.6), (Int.max, 1.0),
    ]

    static func thinkingFlushInterval(forLength length: Int) -> TimeInterval {
        thinkingFlushTiers.first(where: { length < $0.maxLength })?.interval ?? 1.0
    }

    func flushThinkingBuffer() {
        if kind == .thinking && thinkingContentBuffer.count > content.count {
            content = thinkingContentBuffer
        }
    }

    var toolDescription: String {
        switch kind {
        case .text, .thinking, .info: return ""
        case .shellTool(let command):
            if !command.isEmpty { return command }
            return contentLabel(after: "$ ") ?? AppLocalized("Shell command")
        case .browserTool(let action):
            if !action.isEmpty { return action }
            return contentLabel(after: "Browser: ") ?? AppLocalized("Browser action")
        case .memoryTool(let action):
            return action.isEmpty ? AppLocalized("Memory") : action
        case .fileReadTool(let path): return fileLabel(path, fallback: "Read file")
        case .fileWriteTool(let path): return fileLabel(path, fallback: "Write file")
        case .fileEditTool(let path): return fileLabel(path, fallback: "Edit file")
        case .readImageTool(let path): return fileLabel(path, fallback: "Read image")
        }
    }

    private func contentLabel(after prefix: String) -> String? {
        guard content.hasPrefix(prefix) else { return nil }
        // A CRLF pair is a single Character; only a lone LF ends this label.
        return String(content.dropFirst(prefix.count).prefix { $0 != "\n" })
    }

    private func fileLabel(_ path: String, fallback: String.LocalizationValue) -> String {
        let name = (path as NSString).lastPathComponent
        return name.contains(".") ? name : AppLocalized(fallback)
    }
}

enum KernelStatus: Equatable {
    case notBooted
    case booting
    case booted
    case failed(String)
}

struct ToolSnapshotItem: Identifiable {
    let id: String
    let toolName: String
    let snapshot: ToolSnapshot
    let mediaResolver: (MediaRef) -> URL
}

struct InputAttachment: Identifiable {
    enum Kind {
        case image
        case video
        case document
    }
    enum LoadState: Equatable {
        case ready
        case loading
        case failed
    }
    let id: UUID
    var fileName: String
    var cacheURL: URL
    var kind: Kind
    var loadState: LoadState

    init(id: UUID = UUID(), fileName: String, cacheURL: URL, kind: Kind, loadState: LoadState = .ready) {
        self.id = id
        self.fileName = fileName
        self.cacheURL = cacheURL
        self.kind = kind
        self.loadState = loadState
    }

    static func loadingPlaceholder(id: UUID, kind: Kind) -> InputAttachment {
        InputAttachment(id: id, fileName: "", cacheURL: URL(fileURLWithPath: "/dev/null"), kind: kind, loadState: .loading)
    }
}
