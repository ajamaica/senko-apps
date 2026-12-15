import Combine
import SwiftUI
import UIKit
import WebKit

/// "Senko Computer": a turn's tool calls one step at a time — arguments,
/// streaming shell output, file writes and edits, browser screenshots, memory
/// and images — with stepping between them. Presented as a sheet, or docked
/// beside the chat on wide windows (`isDocked`).
///
/// The view only lays things out; what to show for a block is decided by
/// `ToolLiveSelection` and friends in ToolLiveModel.swift.
struct ToolLiveSheet: View {
    let toolBlocks: [AssistantBlock]
    var toolSnapshots: [ToolSnapshotItem] = []
    var browserPool: BrowserTabPool?
    var onBrowserTakeover: (() -> Void)?
    var onTakeoverDone: (() -> Void)?
    var onClose: (() -> Void)?
    var isDocked: Bool = false

    @State private var stepIndex: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.chatSessionId) private var sessionId
    @Environment(\.openSenkoURL) private var openSenkoURL

    @State private var liveScreenshot: UIImage?
    @State private var screenshotTimer: Timer?
    @State private var showTerminal = false
    @State private var copied = false
    /// Bumped whenever the shown block publishes a change. The block is not
    /// observed directly, so reading this in `body` is what re-renders the
    /// sheet as output streams in.
    @State private var blockRevision = 0
    @State private var activeSheet: ActiveSecondarySheet?
    @StateObject private var resourceMonitor = SystemResourceMonitor()
    /// Slices revealed in a finished output, and the block that count belongs to.
    @State private var revealed = 0
    @State private var revealedBlock: UUID?

    /// The one sheet this sheet presents over itself. SwiftUI only presents one
    /// `.sheet` per view reliably (and this view is usually inside a sheet), so
    /// the browser takeover and a tapped link share a single `.sheet(item:)`;
    /// they can't both be wanted at once.
    enum ActiveSecondarySheet: Identifiable {
        case takeoverBrowser
        /// `recordScope`: a guest record offered it (from that chat or terminal), so it loads apart from the browser's data.
        case linkPreview(URL, recordScope: String? = nil)

        var id: String {
            switch self {
            case .takeoverBrowser: return "browser-takeover"
            case .linkPreview(let url, let scope): return (scope != nil ? "record-preview:" : "link-preview:") + url.absoluteString
            }
        }

        /// The sheet for an offer while this sheet is up: web addresses only.
        static func forOffer(_ offer: SenkoOpenURLBroker.Offer) -> Self? {
            SenkoOpenURLBroker.isWebScheme(offer.url.scheme) ? .linkPreview(offer.url, recordScope: offer.recordScope) : nil
        }

        /// The preview a link sheet shows: the record's origin goes with it.
        @MainActor func previewView(browserPool: BrowserTabPool?) -> SenkoLinkPreviewView? {
            guard case .linkPreview(let url, let scope) = self else { return nil }
            return SenkoLinkPreviewView(url: url, browserPool: browserPool, privateData: scope != nil, recordScope: scope)
        }
    }

    init(toolBlocks: [AssistantBlock], initialIdx: Int, toolSnapshots: [ToolSnapshotItem] = [], browserPool: BrowserTabPool?,
         onBrowserTakeover: (() -> Void)? = nil, onTakeoverDone: (() -> Void)? = nil, onClose: (() -> Void)? = nil,
         isDocked: Bool = false) {
        self.toolBlocks = toolBlocks
        self.toolSnapshots = toolSnapshots
        self.browserPool = browserPool
        self.onBrowserTakeover = onBrowserTakeover
        self.onTakeoverDone = onTakeoverDone
        self.onClose = onClose
        self.isDocked = isDocked
        _stepIndex = State(initialValue: initialIdx)
    }

    // MARK: Current step

    /// The step shown; an empty list shows an empty text block.
    private var block: AssistantBlock {
        guard let index = ToolStepPosition.clampedIndex(stepIndex, count: toolBlocks.count) else {
            return AssistantBlock(kind: .text, content: "")
        }
        return toolBlocks[index]
    }

    private var isLive: Bool { !toolBlocks.isEmpty && block.isToolLive }

    private var isShell: Bool {
        if case .shellTool = block.kind { return true }
        return false
    }

    private var snapshot: ToolSnapshotItem? {
        guard let id = block.toolUseId else { return nil }
        return toolSnapshots.first { $0.id == id }
    }

    private var position: ToolStepPosition { ToolStepPosition(index: stepIndex, count: toolBlocks.count) }

    private var browserAction: String {
        if case .browserTool(let action) = block.kind { return action }
        return ""
    }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            // Above the panes: on iPhone Duo its ✕ and tool action hang down the side rail, past the bar.
            header.zIndex(1)
            Divider().foregroundStyle(SenkoColor.line)
            let _ = blockRevision
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        // A form sheet on iPad sizes itself to its content's ideal size, and
        // the content here is all flexible; pin to the full bounds so the bars
        // keep their room. On iPhone this just fills the detent.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SenkoColor.paper)
        .onAppear {
            startScreenshots()
            if isLive && isShell { resourceMonitor.start() }
            SenkoOpenURLBroker.shared.toolSheetVisible = true
        }
        .onDisappear {
            stopScreenshots()
            resourceMonitor.stop()
            SenkoOpenURLBroker.shared.toolSheetVisible = false
        }
        // A shell tool printing a SenkoOpenURL marker while this sheet is up
        // opens web pages here; senko:// previews stay with the chat, which
        // can host them. dropFirst skips the value @Published replays on
        // subscribe, so an old capture doesn't reopen.
        .onReceive(SenkoOpenURLBroker.shared.$pendingOffer.dropFirst().compactMap { $0 }) { offer in
            guard let sheet = ActiveSecondarySheet.forOffer(offer) else { return }
            activeSheet = sheet
            SenkoOpenURLBroker.shared.consume()
        }
        .onChange(of: isLive) { live in
            if live && isShell { resourceMonitor.start() } else { resourceMonitor.stop() }
        }
        .onReceive(block.objectWillChange) { _ in blockRevision += 1 }
        .presentationDragIndicator(.hidden)
        // Links in shell output open in the preview sheet.
        .environment(\.openURL, OpenURLAction { url in
            guard ChatLinkEntry.isPlainWeb(url) else {
                // Every other link passes the chat's link gate (ChatLinkEntry) by this chat's stored kind: inert in a
                // Code conversation, to the system as before in another chat.
                guard let session = sessionId else { return openSenkoURL(url) }
                return ChatLinkEntry.open(url, isCodeConversation: { await ShellScopeRegistry.owns(session) },
                                          deliver: { _ in false }).taken ? .handled : .systemAction
            }
            activeSheet = .linkPreview(url)
            return .handled
        })
        .sheet(item: $activeSheet, onDismiss: { onTakeoverDone?() }) { sheet in
            switch sheet {
            case .takeoverBrowser:
                // Watching a run: no Ask Senko panel (spec 2026-11-25 §4.2).
                if let browserPool { BrowserSheetView(pool: browserPool, isAgentBusy: false, askTarget: nil) }
            case .linkPreview:
                sheet.previewView(browserPool: browserPool)
            }
        }
    }

    // MARK: Bars

    private var header: some View {
        ToolSheetHeader(
            docked: isDocked,
            kind: block.kind,
            accessory: ToolSheetAccessory.resolve(kind: block.kind, isLive: isLive,
                                                  canTakeOver: onBrowserTakeover != nil, hasBrowser: browserPool != nil),
            copied: copied,
            dockedOpensBrowser: dockedOpensBrowser,
            showTerminal: $showTerminal,
            sessionId: sessionId,
            terminalCommand: terminalCommand,
            onClose: { if let onClose { onClose() } else { dismiss() } },
            onDockedClose: { onClose?() },
            onTakeOver: {
                onBrowserTakeover?()
                activeSheet = .takeoverBrowser
            },
            onBrowser: { activeSheet = .takeoverBrowser },
            onCopy: copyCurrent,
            onDockedOpen: {
                if dockedOpensBrowser {
                    if isLive { onBrowserTakeover?() }
                    activeSheet = .takeoverBrowser
                } else {
                    showTerminal = true
                }
            }
        )
    }

    private var dockedOpensBrowser: Bool {
        if case .browserTool = block.kind { return browserPool != nil }
        return false
    }

    /// The running shell command, typed into the terminal without Enter so
    /// the user can review it; other tools open a fresh prompt.
    private var terminalCommand: String? {
        if case .shellTool(let command) = block.kind, !command.isEmpty { return command }
        return nil
    }

    private func copyCurrent() {
        ToolCopyPayload.resolve(block).copy()
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }

    private var footer: some View {
        ToolSheetFooter(
            status: block.toolStatus,
            title: ToolKindLabels.sheetTitle(block.kind),
            subtitle: ToolKindLabels.subtitle(block),
            duration: (block.toolDuration ?? snapshot?.snapshot.duration).map(ToolOutputText.duration),
            startedAt: block.toolStartTime.map(SenkoStepTimestampFormatter.string(from:)),
            position: position,
            isLive: isLive,
            onBack: { if position.canGoBack { withSenkoAnimation { stepIndex -= 1 } } },
            onForward: { if position.canGoForward { withSenkoAnimation { stepIndex += 1 } } }
        )
    }

    // MARK: Content

    private var content: some View {
        let selection = ToolLiveSelection.resolve(block, snapshot: snapshot)
        return paneView(selection.body)
            .id(selection.route)
    }

    @ViewBuilder
    private func paneView(_ body: ToolLiveBody) -> some View {
        switch body {
        case .liveBrowser:
            ToolLiveBrowserPane(action: browserAction, url: address, script: ToolCallArguments(block).script,
                                image: liveScreenshot ?? block.imageFilePath.flatMap { UIImage(contentsOfFile: $0) })
                .onChange(of: block.imageFilePath) { path in
                    if let path, let image = UIImage(contentsOfFile: path) { liveScreenshot = image }
                }
        case .editor(let text, let streaming):
            editor(text, streaming: streaming)
        case .diff(let streaming):
            let model = ToolDiffModel(block, streaming: streaming)
            if model.hasEdit {
                ToolDiffPane(model: model, streaming: streaming, docked: isDocked)
            } else {
                editor(block.content, streaming: false)
            }
        case .memory(let text, let action, let streaming):
            ToolMemoryPane(action: action, sizeLabel: ToolSizeCaption.make(text, streaming: streaming),
                           streaming: streaming, text: text)
        case .output:
            outputPane
        case .snapshotOutput(let text):
            ToolSnapshotPane(command: shellCommand, caption: ToolKindLabels.contentHeader(block.kind), text: text, docked: isDocked)
        case .imageResult(let image, let text):
            ToolBrowserResultPane(action: browserAction, url: address, script: ToolCallArguments(block).script,
                                  image: image, result: text)
        case .browserText(let text):
            ToolBrowserResultPane(action: browserAction, url: address, script: ToolCallArguments(block).script,
                                  image: nil, result: ToolOutputText.sanitize(text))
        case .savedFile(let path):
            RuntimeFileText(path: path, sessionID: sessionId) { text in
                editor(text ?? block.content, streaming: false)
            }
        }
    }

    private var address: String { ToolBrowserAddress.resolve(toolBlocks, current: stepIndex, block: block) }

    private var shellCommand: String? {
        if case .shellTool(let command) = block.kind { return command }
        return nil
    }

    private func editor(_ text: String, streaming: Bool) -> some View {
        let source = text.isEmpty ? " " : text
        let isRead: Bool
        let name: String
        switch block.kind {
        case .fileReadTool(let path):
            (isRead, name) = (true, (path as NSString).lastPathComponent)
        case .fileWriteTool(let path), .fileEditTool(let path):
            (isRead, name) = (false, (path as NSString).lastPathComponent)
        default:
            (isRead, name) = (false, "file")
        }
        var footerPath: String?
        if !streaming {
            switch block.kind {
            case .fileWriteTool(let path), .fileReadTool(let path): footerPath = path
            default: footerPath = nil
            }
        }
        return ToolEditorPane(fileName: name, symbol: isRead ? "doc.text" : "doc.text.fill",
                              sizeLabel: ToolSizeCaption.make(text, streaming: streaming), streaming: streaming,
                              chunks: streaming ? ToolOutputText.liveChunks(source) : ToolOutputText.chunks(source),
                              footerPath: footerPath)
    }

    private var outputPane: some View {
        ToolOutputPane(
            command: shellCommand,
            caption: ToolKindLabels.contentHeader(block.kind),
            output: block.content,
            isLive: isLive,
            docked: isDocked,
            blockID: block.id,
            meter: (resourceMonitor.formattedCPU, resourceMonitor.formattedMem()),
            revealed: $revealed,
            onReveal: { chunks in
                // Only the first appearance for a block sets the window up.
                guard revealedBlock != block.id else { return }
                revealedBlock = block.id
                revealed = ToolTextReveal.initialCount(chunks)
            },
            onBlockChange: {
                revealedBlock = block.id
                revealed = ToolTextReveal.initialCount(ToolOutputText.chunks(block.content.isEmpty ? " " : block.content))
            }
        )
    }

    // MARK: Live browser screenshots

    private func startScreenshots() {
        guard case .browserTool = block.kind else { return }
        captureScreenshot()
        screenshotTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in captureScreenshot() }
    }

    private func stopScreenshots() {
        screenshotTimer?.invalidate()
        screenshotTimer = nil
    }

    private func captureScreenshot() {
        guard let manager = browserPool?.activeManager else { return }
        Task { @MainActor in
            if let image = try? await manager.webView.takeSnapshot(configuration: WKSnapshotConfiguration()) {
                liveScreenshot = image
            }
        }
    }
}
