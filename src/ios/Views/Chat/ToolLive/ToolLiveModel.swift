import SwiftUI
import UIKit

// The decisions behind the live tool sheet, kept apart from its views so they
// can be tested without hosting anything: what a tool call's arguments say,
// which content view a block gets, what the navigation bar offers, and the
// labels on every part.

/// The JSON arguments a tool call was made with (`AssistantBlock.toolInputArgs`).
struct ToolCallArguments {
    private let fields: [String: Any]

    init(json: String?) {
        let object = json.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        fields = object as? [String: Any] ?? [:]
    }

    init(_ block: AssistantBlock) { self.init(json: block.toolInputArgs) }

    /// file_edit's replaced and replacement text; nil unless both are strings.
    var edit: (old: String, new: String)? {
        guard let old = fields["old_string"] as? String, let new = fields["new_string"] as? String else { return nil }
        return (old, new)
    }

    /// file_write / memory_write body (may be empty).
    var content: String? { fields["content"] as? String }

    /// Browser target URL, when present and non-empty.
    var url: String? { nonEmpty("url") }

    /// execute_js source, when present and non-empty.
    var script: String? { nonEmpty("script") }

    private func nonEmpty(_ key: String) -> String? {
        guard let value = fields[key] as? String, !value.isEmpty else { return nil }
        return value
    }
}

extension AssistantBlock {
    /// Running or streaming its input.
    var isToolLive: Bool {
        switch toolStatus {
        case .streaming, .running: return true
        default: return false
        }
    }
}

/// Fixed per-kind text and symbols.
enum ToolKindLabels {
    static func sheetTitle(_ kind: AssistantBlockKind) -> String {
        switch kind {
        case .shellTool: return "Terminal"
        case .fileReadTool: return "Senko is reading File"
        case .fileWriteTool: return "Senko is using Editor"
        case .fileEditTool: return "Senko is editing File"
        case .browserTool: return "Browser"
        case .readImageTool: return "Senko is reading Image"
        case .memoryTool: return "Senko is using Memory"
        case .info, .text, .thinking: return "Senko"
        }
    }

    /// Caption above plain (non-shell) output.
    static func contentHeader(_ kind: AssistantBlockKind) -> String {
        switch kind {
        case .shellTool(let command): return command
        case .fileReadTool(let path), .fileWriteTool(let path), .fileEditTool(let path), .readImageTool(let path):
            return (path as NSString).lastPathComponent
        case .browserTool(let action), .memoryTool(let action): return action
        default: return ""
        }
    }

    /// The navigation bar's tool button glyph: an SF Symbol, or the thinking
    /// asset (`isAsset`).
    static func icon(_ kind: AssistantBlockKind) -> (name: String, isAsset: Bool) {
        switch kind {
        case .shellTool: return ("terminal", false)
        case .fileReadTool: return ("doc.text", false)
        case .fileWriteTool: return ("doc.text.fill", false)
        case .fileEditTool: return ("square.and.pencil", false)
        case .browserTool: return ("globe", false)
        case .readImageTool: return ("photo", false)
        case .memoryTool: return ("brain.head.profile", false)
        case .info: return ("arrow.triangle.2.circlepath", false)
        case .text: return ("text.alignleft", false)
        case .thinking: return ("ThinkingIcon", true)
        }
    }

    /// Summary when there is one, else the generated description, on one line.
    static func subtitle(_ block: AssistantBlock) -> String {
        let summary = block.toolSummary ?? ""
        return (summary.isEmpty ? block.toolDescription : summary).replacingOccurrences(of: "\n", with: " ")
    }

    /// The floating bar's title: summary, else description (newlines kept).
    static func barTitle(_ block: AssistantBlock) -> String {
        if let summary = block.toolSummary, !summary.isEmpty { return summary }
        return block.toolDescription
    }

    /// Header line of a thumbnail preview.
    static func thumbnailHeader(_ kind: AssistantBlockKind) -> String {
        /// A path's file name, when it looks like one (has an extension).
        func fileName(_ path: String) -> String? {
            let name = (path as NSString).lastPathComponent
            return (!path.isEmpty && name != "/" && name.contains(".")) ? name : nil
        }
        switch kind {
        case .shellTool(let command): return command.isEmpty ? "$ shell" : "$ \(command)"
        case .fileReadTool(let path): return fileName(path) ?? AppLocalized("Read file")
        case .fileWriteTool(let path): return fileName(path) ?? AppLocalized("Write file")
        case .fileEditTool(let path): return fileName(path) ?? AppLocalized("Edit file")
        case .readImageTool(let path): return fileName(path) ?? AppLocalized("Read image")
        case .browserTool(let action), .memoryTool(let action): return action
        default: return ""
        }
    }

    /// Text colour of a thumbnail's preview lines.
    static func thumbnailAccent(_ kind: AssistantBlockKind) -> Color {
        switch kind {
        case .info: return .secondary
        case .text: return .primary
        case .thinking: return SenkoColor.ember
        default: return SenkoColor.secondary
        }
    }
}

/// What the sheet shows for the current block.
enum ToolLiveBody {
    /// The running browser: live screenshot or a loading placeholder.
    case liveBrowser
    /// Editor card over `text`.
    case editor(text: String, streaming: Bool)
    /// file_edit as a red/green diff (an editor when there is nothing to diff).
    case diff(streaming: Bool)
    case memory(text: String, action: String, streaming: Bool)
    /// The block's own output (shell card or plain card).
    case output
    /// Last lines persisted in a snapshot.
    case snapshotOutput(String)
    /// A screenshot (or read image) with the result text under it.
    case imageResult(UIImage, text: String)
    case browserText(String)
    /// A finished file read/write: the file itself, read from the session's
    /// files, falling back to the tool's output.
    case savedFile(path: String)
}

/// The body for a block plus the route that chose it.
///
/// The route names the decision path (live / snapshot / finished, then the
/// kind). The sheet keys its content view on it, so moving between steps that
/// take the same path keeps the content view (and its scroll position), and
/// any other move replaces it — what a nested `if`/`switch` would do.
struct ToolLiveSelection {
    let body: ToolLiveBody
    let route: String

    /// Live blocks by kind, then a persisted snapshot, then the block's own content.
    static func resolve(_ block: AssistantBlock, snapshot: ToolSnapshotItem?,
                        loadImage: (String) -> UIImage? = { UIImage(contentsOfFile: $0) }) -> ToolLiveSelection {
        let arguments = ToolCallArguments(block)
        if block.isToolLive { return live(block, arguments: arguments) }
        if let snapshot { return persisted(snapshot, block: block, arguments: arguments, loadImage: loadImage) }
        return finished(block, arguments: arguments, loadImage: loadImage)
    }

    private static func live(_ block: AssistantBlock, arguments: ToolCallArguments) -> Self {
        switch block.kind {
        case .browserTool:
            return Self(body: .liveBrowser, route: "live.browser")
        case .fileWriteTool:
            let streamed = block.streamingFileContent ?? ""
            return Self(body: .editor(text: streamed.isEmpty ? block.content : streamed, streaming: true), route: "live.write")
        case .fileEditTool:
            return Self(body: .diff(streaming: true), route: "live.edit")
        case .fileReadTool:
            return Self(body: .editor(text: block.content, streaming: false), route: "live.read")
        case .memoryTool(let action):
            return Self(body: .memory(text: arguments.content ?? block.content, action: action, streaming: true), route: "live.memory")
        default:
            return Self(body: .output, route: "live.output")
        }
    }

    private static func persisted(_ item: ToolSnapshotItem, block: AssistantBlock, arguments: ToolCallArguments,
                                  loadImage: (String) -> UIImage?) -> Self {
        let snapshot = item.snapshot
        if snapshot.type == .image {
            guard let ref = snapshot.mediaRef else { return Self(body: .output, route: "snapshot.image.none") }
            guard let image = loadImage(item.mediaResolver(ref).path) else {
                return Self(body: .output, route: "snapshot.image.unreadable")
            }
            return Self(body: .imageResult(image, text: block.content), route: "snapshot.image")
        }
        let text = snapshot.text ?? ""
        switch block.kind {
        case .fileWriteTool where !text.isEmpty:
            return Self(body: .editor(text: text, streaming: false), route: "snapshot.write")
        case .fileEditTool:
            return Self(body: .diff(streaming: false), route: "snapshot.edit")
        case .fileReadTool where !text.isEmpty:
            return Self(body: .editor(text: text, streaming: false), route: "snapshot.read")
        case .memoryTool(let action):
            let shown = arguments.content ?? snapshot.text ?? block.content
            return Self(body: .memory(text: shown, action: action, streaming: false), route: "snapshot.memory")
        case .browserTool where !text.isEmpty:
            return Self(body: .browserText(text), route: "snapshot.browser")
        default:
            return text.isEmpty
                ? Self(body: .output, route: "snapshot.empty")
                : Self(body: .snapshotOutput(text), route: "snapshot.text")
        }
    }

    private static func finished(_ block: AssistantBlock, arguments: ToolCallArguments,
                                 loadImage: (String) -> UIImage?) -> Self {
        func picture() -> UIImage? { block.imageFilePath.flatMap(loadImage) }
        switch block.kind {
        case .browserTool:
            if let image = picture() { return Self(body: .imageResult(image, text: block.content), route: "done.browser.image") }
            return Self(body: .browserText(block.content), route: "done.browser.text")
        case .readImageTool:
            if let image = picture() { return Self(body: .imageResult(image, text: block.content), route: "done.image") }
            return Self(body: .output, route: "done.image.missing")
        case .fileEditTool:
            return Self(body: .diff(streaming: false), route: "done.edit")
        case .fileWriteTool(let path), .fileReadTool(let path):
            return Self(body: .savedFile(path: path), route: "done.file")
        case .memoryTool(let action):
            return Self(body: .memory(text: arguments.content ?? block.content, action: action, streaming: false), route: "done.memory")
        default:
            return Self(body: .output, route: "done.output")
        }
    }
}

/// The button at the trailing end of the sheet's navigation bar. Each copy
/// case is its own button so stepping between kinds replaces it, as before.
enum ToolSheetAccessory: Equatable {
    /// Hand the live browser to the user.
    case takeOver
    /// Open the finished browser's tabs.
    case browser
    case copyWrite, copyRead, copyEdit, copyImage, copyMemory
    /// Open a terminal (the default).
    case terminal

    static func resolve(kind: AssistantBlockKind, isLive: Bool, canTakeOver: Bool, hasBrowser: Bool) -> Self {
        switch kind {
        case .browserTool where isLive && canTakeOver: return .takeOver
        case .browserTool where hasBrowser: return .browser
        case .fileWriteTool: return .copyWrite
        case .fileReadTool: return .copyRead
        case .fileEditTool: return .copyEdit
        case .readImageTool: return .copyImage
        case .memoryTool: return .copyMemory
        default: return .terminal
        }
    }
}

/// What the copy button puts on the pasteboard.
enum ToolCopyPayload: Equatable {
    case text(String)
    case imageFile(String?)
    case nothing

    static func resolve(_ block: AssistantBlock) -> Self {
        let arguments = ToolCallArguments(block)
        switch block.kind {
        case .fileWriteTool: return .text(block.streamingFileContent ?? arguments.content ?? block.content)
        case .fileReadTool: return .text(block.content)
        case .fileEditTool:
            guard let edit = arguments.edit else { return .text(block.content) }
            return .text("OLD:\n\(edit.old)\n\nNEW:\n\(edit.new)")
        case .readImageTool: return .imageFile(block.imageFilePath)
        case .memoryTool: return .text(arguments.content ?? block.content)
        default: return .nothing
        }
    }

    @MainActor
    func copy() {
        switch self {
        case .text(let text): UIPasteboard.general.string = text
        case .imageFile(let path):
            if let path, let image = UIImage(contentsOfFile: path) { UIPasteboard.general.image = image }
        case .nothing: break
        }
    }
}

/// Stepping between the turn's tool calls.
struct ToolStepPosition: Equatable {
    let index: Int
    let count: Int

    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index < count - 1 }

    /// The previous/next row only appears when there is somewhere to go or
    /// the step is still running.
    func showsStepper(isLive: Bool) -> Bool { count > 1 || isLive }

    /// The block shown for a (possibly stale) index: clamped to the last one.
    static func clampedIndex(_ index: Int, count: Int) -> Int? {
        let clamped = min(index, count - 1)
        return clamped >= 0 ? clamped : nil
    }
}

/// Which page URL a browser step shows: its own, else its arguments', else
/// the nearest earlier step's (any kind). Non-browser steps show none.
enum ToolBrowserAddress {
    static func resolve(_ blocks: [AssistantBlock], current index: Int, block: AssistantBlock) -> String {
        guard case .browserTool = block.kind else { return "" }
        if let own = address(of: block) { return own }
        let last = min(index, blocks.count - 1)
        guard last > 0 else { return "" }
        for earlier in blocks[..<last].reversed() {
            if let found = address(of: earlier) { return found }
        }
        return ""
    }

    private static func address(of block: AssistantBlock) -> String? {
        if let url = block.browserURL, !url.isEmpty { return url }
        return ToolCallArguments(block).url
    }
}

/// file_edit's diff card, computed from the block.
struct ToolDiffModel {
    let path: String
    let fileName: String
    let removed: String
    let added: String
    /// False when there is nothing to diff: the card falls back to the editor.
    let hasEdit: Bool
    let sizeLabel: String
    let resultDetail: String?
    let outcome: Outcome
    let errorText: String?

    enum Outcome: Equatable {
        case edited, failed, cancelled

        var title: String {
            switch self {
            case .edited: return AppLocalized("Edited")
            case .failed: return AppLocalized("Failed to edit")
            case .cancelled: return AppLocalized("Cancelled")
            }
        }
    }

    init(_ block: AssistantBlock, streaming: Bool) {
        if case .fileEditTool(let editedPath) = block.kind { path = editedPath } else { path = "file" }
        fileName = (path as NSString).lastPathComponent
        let edit = ToolCallArguments(block).edit
        let streamed = block.streamingFileContent
        removed = edit?.old ?? streamed ?? ""
        added = edit?.new ?? ""
        hasEdit = edit != nil || !(streamed ?? "").isEmpty
        sizeLabel = streaming ? "streaming…" : ToolOutputText.byteCount(removed.utf8.count + added.utf8.count)
        let result = streaming ? nil : block.content
        resultDetail = ToolOutputText.parenthesisedDetail(result)
        switch block.toolStatus {
        case .failed: outcome = .failed
        case .cancelled: outcome = .cancelled
        default: outcome = .edited
        }
        if outcome != .edited, let result, !result.isEmpty {
            errorText = ToolOutputText.errorMessage(result)
        } else {
            errorText = nil
        }
    }
}

/// Size caption on the editor and memory cards.
enum ToolSizeCaption {
    static func make(_ text: String, streaming: Bool) -> String {
        let size = ToolOutputText.byteCount(text.utf8.count)
        return streaming ? "\(size) received" : size
    }
}

/// The floating bar shows the chosen step, else the newest running one, else the last.
enum ToolBarSelection {
    static func displayedIndex(selected: Int?, blocks: [AssistantBlock]) -> Int {
        if let selected, selected < blocks.count { return selected }
        return blocks.lastIndex(where: \.isToolLive) ?? blocks.count - 1
    }
}
