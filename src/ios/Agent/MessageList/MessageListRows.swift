import SwiftUI
import UIKit

// The SwiftUI content of each transcript row. Every row is hosted in its own
// UIHostingConfiguration, i.e. a fresh SwiftUI hierarchy: environment values
// set on AIChatView do not reach it, so callbacks arrive through the
// CellStateBridgeV2 or as parameters. Heights come only from UIKit
// self-sizing (no GeometryReader), so anything that could inflate a measure —
// sheets, context menus — lives on a zero-size overlay.

// MARK: - Shared pieces

/// The plain text of an assistant turn: its text blocks, paragraph-separated.
private func replyText(_ message: ChatMessage) -> String {
    message.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n\n")
}

/// The long-press menu shared by an assistant turn's block and footer rows,
/// on an invisible zero-size anchor (the opaque preview shows the reply text,
/// otherwise the transparent anchor would be the preview).
/// `previewText` is computed by the hosting row, so the preview follows
/// whatever that row observes (a block row re-renders as its text streams).
// style: exception (System alerts, menus and lists: the anchor of the reply's system context menu)
private struct ReplyMenuAnchor: View {
    @ObservedObject var message: ChatMessage
    @ObservedObject var bridge: CellStateBridgeV2
    let previewText: String

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .contextMenu {
                Button {
                    UIPasteboard.general.string = replyText(message)
                } label: {
                    Label(AppLocalized("Copy All"), systemImage: "doc.on.doc")
                }
                Button {
                    UIPasteboard.general.string = replyText(message)
                } label: {
                    Label(AppLocalized("Copy Markdown"), systemImage: "text.quote")
                }
                if let readAloud = bridge.onReadAloud {
                    Button(action: readAloud) {
                        Label(AppLocalized("Read from Start"), systemImage: "play.circle")
                    }
                    // Would clash with the live TTS of a reply still streaming.
                    .disabled(bridge.isStreaming)
                }
                if let screenshot = bridge.onCopyScreenshot {
                    Button(action: screenshot) {
                        Label(AppLocalized("Copy Screenshot"), systemImage: "camera.viewfinder")
                    }
                }
                if let forceSync = bridge.onForceSync {
                    Divider()
                    Button(action: forceSync) {
                        Label(AppLocalized("Force Sync"), systemImage: "arrow.triangle.2.circlepath.icloud")
                    }
                }
                if let compact = bridge.onCompact {
                    Divider()
                    Button(role: .destructive, action: compact) {
                        Label(AppLocalized("Compact Above"), systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                }
            } preview: {
                MessageContextMenuPreview(text: previewText)
            }
    }
}

// MARK: - Header

/// The identity row at the top of an assistant turn (name and icon from
/// SOUL.md). Tapping the name opens Soul settings; only the icon+name box is
/// tappable, not the full-width row, and the row stays at its measured 28pt.
struct BridgedAssistantHeaderV3: View {
    @ObservedObject var message: ChatMessage
    var maxWidth: CGFloat = 0
    @State private var soul: SoulMetadata = SoulStore.cachedMetadata
    var onOpenSoulSettings: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            if soul.icon.isEmpty {
                Image("SenkoMark")
                    .resizable()
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            } else {
                SoulIconView(icon: soul.icon, size: 18)
            }
            // The fallback is the catalogue's "Senko"; a name the user gave is shown as typed.
            (soul.name.isEmpty ? Text("Senko") : Text(verbatim: soul.name))
                // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                .font(.body.weight(.semibold))
                .foregroundStyle(ChatColors.primaryText)
        }
        // Tap target and accessibility element first, so both cover only the
        // icon-and-name box and not the padded, full-width row.
        .contentShape(Rectangle())
        .onTapGesture { onOpenSoulSettings?() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(AppLocalized("Open Soul settings"))
        .accessibilityHint(AppLocalized("Change the assistant's name, icon and personality"))
        .onReceive(NotificationCenter.default.publisher(for: .soulMdChanged)) { _ in
            soul = SoulStore.cachedMetadata
        }
        .padding(.top, 4)
        .padding(.bottom, 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxWidth: maxWidth > 0 ? maxWidth : .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .opacity(message.isCompactedHistory ? 0.5 : 1)
        .senkoMessageIdentifierWithTextTrait("assistantHeader.\(message.id.uuidString)")
    }
}

// MARK: - Block

/// One block of an assistant turn: text, thinking, a tool capsule or info.
struct BridgedAssistantBlockV3: View {
    @ObservedObject var block: AssistantBlock
    @ObservedObject var message: ChatMessage
    @ObservedObject var bridge: CellStateBridgeV2
    var maxWidth: CGFloat

    /// UI tests find blocks by these.
    static func accessibilityId(for kind: AssistantBlockKind) -> String {
        switch kind {
        case .text: return "assistantTextBlock"
        case .thinking: return "assistantThinkingBlock"
        case .shellTool: return "assistantShellBlock"
        case .fileReadTool: return "assistantFileReadBlock"
        case .fileWriteTool: return "assistantFileWriteBlock"
        case .fileEditTool: return "assistantFileEditBlock"
        case .browserTool: return "assistantBrowserBlock"
        case .readImageTool: return "assistantReadImageBlock"
        case .memoryTool: return "assistantMemoryBlock"
        case .info: return "assistantInfoBlock"
        }
    }

    var body: some View {
        let active = bridge.isActiveMessage
        AssistantBlockView(
            block: block,
            message: message,
            isActiveMessage: active,
            onStop: active ? bridge.onStop : nil,
            onTapBlank: { _ in toggleUsage() },
            // Resolved at call time: the bridge's action may arrive later.
            onCopyScreenshot: { bridge.onCopyScreenshot?() },
            // Replaying the whole reply would talk over one still streaming.
            onReadAloud: bridge.isStreaming ? nil : bridge.onReadAloud,
            onSpeakText: bridge.onSpeakText,
            detailBlock: $bridge.detailBlock
        )
        .frame(maxWidth: maxWidth > 0 ? maxWidth : nil, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .opacity(message.isCompactedHistory ? 0.5 : 1)
        .senkoMessageIdentifierWithTextTrait(Self.accessibilityId(for: block.kind))
        .overlay {
            ReplyMenuAnchor(message: message, bridge: bridge, previewText: replyText(message))
        }
    }

    /// Double-tap shows or hides the usage row in the footer. The footer row
    /// may not exist (or may have to go), so the list re-snapshots; the row's
    /// content fades in after it appears and out before it is removed.
    private func toggleUsage() {
        guard message.usage != nil else { return }
        // The delayed work below keeps the bridge alive until it has run.
        let bridge = self.bridge
        if bridge.showUsage {
            // Hide: fade the content out, then take the row away.
            withSenkoAnimation(.quick) { bridge.usageContentVisible = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                bridge.showUsage = false
                NotificationCenter.default.post(name: .messageListNeedsResnapshot, object: nil)
            }
        } else {
            // Show: ask for the row first, then fade its content in.
            bridge.showUsage = true
            NotificationCenter.default.post(name: .messageListNeedsResnapshot, object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                withSenkoAnimation(.standard) { bridge.usageContentVisible = true }
            }
        }
    }
}

// MARK: - Footer

/// Below an assistant turn: typing indicator, inline error with retry,
/// resume banner, and the interrupt badge / token usage row. With none of
/// those it collapses to zero (no padding) so it leaves no gap.
struct BridgedAssistantFooterV3: View {
    @ObservedObject var message: ChatMessage
    @ObservedObject var bridge: CellStateBridgeV2
    var maxWidth: CGFloat

    private var showsTyping: Bool { bridge.isActiveMessage && message.shouldShowTypingIndicator }
    private var showsResume: Bool { bridge.canResume && message.error == nil }
    private var showsUsageRow: Bool { message.streamInterruptCount > 0 || bridge.showUsage }
    private var hasContent: Bool { showsTyping || message.error != nil || showsResume || showsUsageRow }
    /// Which rows are drawn. The list re-measures this row when it changes:
    /// by then the new rows are rendered, so the measure cannot miss them.
    private var drawnShape: [Bool] {
        [showsTyping, message.error != nil, showsResume, showsUsageRow, message.streamInterruptCount > 0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsTyping {
                TypingIndicator()
            }
            if let error = message.error {
                errorBanner(error)
            }
            if showsResume {
                resumeBanner
            }
            if showsUsageRow {
                HStack(spacing: 6) {
                    if message.streamInterruptCount > 0 {
                        interruptBadge(message.streamInterruptCount)
                    }
                    if bridge.showUsage, let usage = message.usage {
                        // Hidden by opacity only, so the capsule holds its room.
                        usageCapsule(usage).opacity(bridge.usageContentVisible ? 1 : 0)
                    }
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxWidth: maxWidth > 0 ? maxWidth : nil, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, hasContent ? 16 : 0)
        .padding(.vertical, hasContent ? 2 : 0)
        .opacity(message.isCompactedHistory ? 0.5 : 1)
        .senkoMessageIdentifierWithTextTrait("assistantFooter")
        .onChange(of: drawnShape) { _ in
            bridge.onFooterDrawnShapeChange?()
        }
        .overlay {
            ReplyMenuAnchor(message: message, bridge: bridge, previewText: replyText(message))
        }
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                bridge.onShowFullError?(error)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                        .font(.caption)
                        .foregroundStyle(SenkoColor.ember)
                        .accessibilityHidden(true)
                    Text(error)
                        // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                        .font(.caption)
                        .foregroundStyle(SenkoColor.ember)
                        .lineLimit(2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(AppLocalized("Shows the whole error"))
            .contextMenu {
                Button {
                    UIPasteboard.general.string = error
                } label: {
                    Label(AppLocalized("Copy Error"), systemImage: "doc.on.doc")
                }
            }
            Spacer()
            if bridge.autoRetryAttempt > 0 {
                Text("Retry in \(bridge.autoRetryCountdown)s (\(bridge.autoRetryAttempt)/\(AIChatViewModel.retryDelays.count))")
                    // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                    .font(.caption.weight(.semibold))
                    // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                    .background(Color.secondary.opacity(0.12)).clipShape(Capsule())
            } else if let retry = bridge.onRetry {
                Button(action: retry) {
                    capsuleLabel(AppLocalized("Retry"), icon: "arrow.clockwise")
                        .foregroundStyle(ChatColors.primaryText)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(ChatColors.primaryText.opacity(0.15)).clipShape(Capsule())
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        // style: exception (Chat content: message list rows, the reply header, resume row and footer)
        .background(SenkoColor.ember.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var resumeBanner: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 6) {
                // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                Image(systemName: "pause.circle.fill").font(.caption).foregroundStyle(SenkoColor.ember)
                // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                Text(AppLocalized("Interrupted — tap Resume to continue")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let resume = bridge.onResume {
                Button(action: resume) {
                    capsuleLabel(AppLocalized("Resume"), icon: "play.fill")
                        // style: exception (Chat content: message list rows, the reply header, resume row and footer)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(SenkoColor.ember).clipShape(Capsule())
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        // style: exception (Chat content: message list rows, the reply header, resume row and footer)
        .background(SenkoColor.ember.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func capsuleLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            // style: exception (Chat content: message list rows, the reply header, resume row and footer)
            Image(systemName: icon).font(.caption.weight(.semibold))
            // style: exception (Chat content: message list rows, the reply header, resume row and footer)
            Text(title).font(.caption.weight(.semibold))
        }
    }

    private func usageCapsule(_ usage: TokenUsage) -> some View {
        HStack(spacing: 4) {
            // style: exception (Chat content: message list rows, the reply header, resume row and footer)
            Image(systemName: "speedometer").font(.system(.caption2))
            // style: exception (Chat content: message list rows, the reply header, resume row and footer)
            Text(Self.usageSummary(usage)).font(.system(.caption2, design: .monospaced))
        }
        .foregroundStyle(ChatColors.tertiaryText)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(ChatColors.userBubble.opacity(0.6)).clipShape(Capsule())
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
    }

    private func interruptBadge(_ count: Int) -> some View {
        HStack(spacing: 3) {
            // style: exception (Chat content: message list rows, the reply header, resume row and footer)
            Image(systemName: "arrow.clockwise").font(.system(.caption2, weight: .semibold))
            // style: exception (Chat content: message list rows, the reply header, resume row and footer)
            Text("\(count)").font(.system(.caption2, design: .monospaced))
        }
        .foregroundStyle(SenkoColor.ember.opacity(0.8))
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(SenkoColor.ember.opacity(0.12)).clipShape(Capsule())
    }

    /// "ctx:… in:… out:… cache:… +cache:…", zero optional parts omitted.
    static func usageSummary(_ u: TokenUsage) -> String {
        var parts: [String] = []
        if u.latestContextTokens > 0 { parts.append("ctx:\(tokens(u.latestContextTokens))") }
        parts.append("in:\(tokens(u.inputTokens))")
        parts.append("out:\(tokens(u.outputTokens))")
        if u.cacheReadTokens > 0 { parts.append("cache:\(tokens(u.cacheReadTokens))") }
        if u.cacheCreationTokens > 0 { parts.append("+cache:\(tokens(u.cacheCreationTokens))") }
        return parts.joined(separator: " ")
    }

    /// 999 → "999", 1234 → "1.2k", 12345 → "12k".
    static func tokens(_ n: Int) -> String {
        if n < 1000 { return "\(n)" }
        return n >= 10_000 ? "\(n / 1000)k" : String(format: "%.1fk", Double(n) / 1000)
    }
}

// MARK: - Whole message

/// User messages, compact dividers and system info rows, via ChatMessageRow.
struct BridgedWholeMessageV3: View {
    @ObservedObject var message: ChatMessage
    @ObservedObject var bridge: CellStateBridgeV2
    var maxWidth: CGFloat

    var body: some View {
        ChatMessageRow(
            message: message,
            isActiveMessage: false,
            onRetry: bridge.onRetry,
            onEdit: bridge.onEdit,
            onDeleteFrom: bridge.onDeleteFrom,
            onWithdraw: bridge.onWithdraw,
            onCompact: bridge.onCompact,
            onCopyScreenshot: bridge.onCopyScreenshot,
            onShowCompactSummary: bridge.onShowCompactSummary
        )
        .frame(maxWidth: maxWidth > 0 ? maxWidth : nil)
        .frame(maxWidth: .infinity)
        .senkoMessageIdentifierWithTextTrait(message.role == .user ? "userMessage" : "wholeMessage")
    }
}

// MARK: - Cells

// One subclass per row kind so reuse never swaps a row between kinds.
final class WholeMessageCellV3: SelfSizingCell {}
final class AssistantHeaderCellV3: SelfSizingCell {}
final class AssistantBlockCellV3: SelfSizingCell {}
final class AssistantFooterCellV3: SelfSizingCell {}

// MARK: - Sheets

/// The tool detail sheet's data. Presented from an overlay outside the cell
/// tree: inside a cell the `disablesAnimations` transaction would kill the
/// slide-up, and several rows re-evaluating shared state double-presented it.
final class ToolSheetPresenter: ObservableObject {
    struct SheetData: Identifiable {
        let id: UUID
        let block: AssistantBlock
        let toolBlocks: [AssistantBlock]
        let toolSnapshots: [ToolSnapshotItem]
        let browserPool: BrowserTabPool?
    }

    @Published var sheetData: SheetData?
    var onDismiss: (() -> Void)?
}

/// Text a sheet shows. The sheet keeps its item while it animates away, so
/// clearing the presenter never blanks it.
struct PresentedText: Identifiable {
    let id = UUID()
    let text: String
}

/// The compact-summary sheet, presented the same way.
final class CompactSummaryPresenter: ObservableObject {
    @Published var shown: PresentedText?
    var summary: String? {
        get { shown?.text }
        set { shown = newValue.map(PresentedText.init) }
    }
    /// Lets the sheet's "Revert Compact" reach the view model.
    var onRevert: (() -> Void)?
}

/// The full-error sheet, presented the same way.
final class FullErrorPresenter: ObservableObject {
    @Published var shown: PresentedText?
    var text: String? {
        get { shown?.text }
        set { shown = newValue.map(PresentedText.init) }
    }
}

/// A transparent overlay owning the sheets, hosted as a child controller of
/// the list's view controller.
struct SheetOverlayView: View {
    @ObservedObject var toolPresenter: ToolSheetPresenter
    @ObservedObject var compactPresenter: CompactSummaryPresenter
    @ObservedObject var errorPresenter: FullErrorPresenter
    /// The overlay is its own hosting controller, so it inherits nothing from
    /// the chat view; sheet content (ToolLiveSheet) reads the chat's session id.
    weak var vm: AIChatViewModel?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .environment(\.chatSessionId, vm?.sessionId)
            .sheet(item: $toolPresenter.sheetData) { data in
                ToolLiveSheet(
                    toolBlocks: data.toolBlocks,
                    initialIdx: data.toolBlocks.firstIndex { $0.id == data.block.id } ?? 0,
                    toolSnapshots: data.toolSnapshots,
                    browserPool: data.browserPool
                )
            }
            .onChange(of: toolPresenter.sheetData?.id) { id in
                if id == nil { toolPresenter.onDismiss?() }
            }
            .sheet(item: $compactPresenter.shown) { shown in
                CompactSummarySheet(summary: shown.text, onRevert: compactPresenter.onRevert)
            }
            .sheet(item: $errorPresenter.shown) { shown in
                FullErrorSheet(text: shown.text)
            }
    }
}

private extension View {
    func senkoMessageIdentifierWithTextTrait(_ identifier: String) -> some View {
        accessibilityIdentifier(identifier)
            .accessibilityAddTraits(identifier == "userMessage" ? .isStaticText : [])
    }
}
