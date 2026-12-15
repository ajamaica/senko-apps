import Combine
import SwiftUI
import UIKit

/// One tool call in a turn. Its alert state is per block, so
/// `AssistantBlockView` gives this view the block's identity.
struct ToolActivityCapsule: View {
    @ObservedObject var block: AssistantBlock
    /// Only the turn in progress animates; a capsule left running in history
    /// stays still, and its status still reads from the value.
    let isActive: Bool
    let onStop: (() -> Void)?
    @Binding var detailBlock: AssistantBlock?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.chatMotionOverride) private var motionOverride
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var glyphWidth = 18.0
    @State private var explainingPause = false
    @State private var confirmingRevoke = false
    @State private var revokeResult: String?
    /// Follows the two settings, so a settled capsule drops or regains the hint.
    @State private var keepsWorkingInBackground = BackgroundKeepAliveManager.shared.enhancedBackgroundEffective

    private var isStreaming: Bool {
        if case .streaming = block.toolStatus { return true }
        return false
    }

    private var isRunning: Bool { block.toolStatus == .running }

    private var isFailed: Bool {
        if case .failed = block.toolStatus { return true }
        return false
    }

    private var title: String {
        if let summary = block.toolSummary, !summary.isEmpty { return summary }
        return block.toolDescription
    }

    private var spokenStatus: String {
        switch block.toolStatus {
        case .success: return AppLocalized("Completed")
        case .failed: return AppLocalized("Failed")
        case .cancelled: return AppLocalized("Cancelled")
        case .running: return AppLocalized("Running")
        case .streaming, nil: return ""
        }
    }

    private var symbol: String {
        if isFailed { return "exclamationmark.circle" }
        switch block.kind {
        case .shellTool: return "terminal"
        case .fileReadTool: return "doc.text"
        case .fileWriteTool: return "doc.text.fill"
        case .fileEditTool: return "square.and.pencil"
        case .browserTool: return "globe"
        case .readImageTool: return "photo"
        case .memoryTool: return "brain.head.profile"
        case .text, .thinking, .info: return "doc.text"
        }
    }

    private var showsPauseHint: Bool {
        block.wasBackgroundSuspended && !keepsWorkingInBackground
    }

    /// Only the two inputs of `enhancedBackgroundEffective`, so the manager's
    /// other state doesn't redraw every capsule.
    static var keepsWorkingInBackgroundChanges: AnyPublisher<Bool, Never> {
        let manager = BackgroundKeepAliveManager.shared
        return Publishers.CombineLatest(manager.$enhancedBackgroundEnabled, manager.$backgroundSpeakEnabled)
            .map { $0 && $1 }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var body: some View {
        // At accessibility sizes the hint takes its own line, so the capsule
        // keeps room for its title.
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                capsule
                    .modifier(ToolActionsMenu(block: block, onRevoke: { confirmingRevoke = true }))
                if showsPauseHint, !dynamicTypeSize.isAccessibilitySize { pauseHint }
                Spacer(minLength: 0)
            }
            if showsPauseHint, dynamicTypeSize.isAccessibilitySize { pauseHint }
        }
        .onReceive(Self.keepsWorkingInBackgroundChanges) { keepsWorkingInBackground = $0 }
        .alert(AppLocalized("This step may have paused"), isPresented: $explainingPause) {
            Button(AppLocalized("Not Now"), role: .cancel) {}
            Button(AppLocalized("Open Settings"), action: openBackgroundSettings)
        } message: {
            Text(AppLocalized("iOS can pause long work in the background. Enhanced background keeps it going."))
        }
        .alert(AppLocalized("Remove this memory?"), isPresented: $confirmingRevoke) {
            Button(AppLocalized("Cancel"), role: .cancel) {}
            Button(AppLocalized("Remove"), role: .destructive, action: revoke)
        } message: {
            Text(AppLocalized("This entry leaves the daily log. You can't undo this."))
        }
        .alert(revokeResult ?? "", isPresented: Binding(
            get: { revokeResult != nil },
            set: { if !$0 { revokeResult = nil } }
        )) {
            Button(AppLocalized("OK"), role: .cancel) {}
        }
    }

    private var capsule: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                // style: exception (Chat content: the tool activity pill in a reply)
                .font(.footnote)
                .foregroundStyle(isFailed ? SenkoColor.ember : SenkoColor.secondary)
                .frame(width: glyphWidth)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(verbatim: title)
                    // style: exception (Chat content: the tool activity pill in a reply)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(ChatColors.primaryText)
                    .lineLimit(1)
                if isStreaming {
                    BobbingDots(duration: 0.35, stagger: 0.12, animated: isActive, color: SenkoColor.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(spokenStatus)
            .accessibilityAction { detailBlock = block }
            if let duration = block.toolDuration, let text = ToolDurationText.text(duration) {
                Text(verbatim: text)
                    // style: exception (Chat content: the tool activity pill in a reply)
                    .font(.caption.monospaced())
                    .foregroundStyle(ChatColors.tertiaryText)
            }
            if isRunning, let onStop { stopButton(onStop) }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(ChatColors.toolBg, in: Capsule())
        .overlay {
            if isActive, isStreaming || isRunning, !(motionOverride ?? systemReduceMotion) {
                CapsuleShimmer().clipShape(Capsule())
            }
        }
        // style: exception (Chat content: the tool activity pill in a reply)
        .overlay(Capsule().strokeBorder(ChatColors.toolBorder, lineWidth: 1).allowsHitTesting(false))
        .contentShape(Capsule())
        .onTapGesture { detailBlock = block }
    }

    private func stopButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                // style: exception (Chat content: the tool activity pill in a reply)
                RoundedRectangle(cornerRadius: 2)
                    .fill(SenkoColor.ember)
                    .frame(width: 10, height: 10)
                Text(AppLocalized("Stop"))
                    // style: exception (Chat content: the tool activity pill in a reply)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(SenkoColor.ember)
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var pauseHint: some View {
        Button { explainingPause = true } label: {
            Label(AppLocalized("Paused"), systemImage: "info.circle")
                .labelStyle(.titleAndIcon)
                // style: exception (Chat content: the tool activity pill in a reply)
                .font(.caption.weight(.medium))
                .foregroundStyle(SenkoColor.ember)
                .fixedSize()
                .frame(minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(AppLocalized("Explains why this step stopped"))
    }

    /// The focus string is a contract with the settings deep-link parser.
    private func openBackgroundSettings() {
        let links = DeepLinkCoordinator.shared
        links.setFocus(rawQueryValue: "enhancedBackgroundExecution:true,backgroundSpeakEnabled:true,locationTrackingEnabled:true")
        links.pendingSettingsTarget = .background
    }

    /// The search leaves the main thread; the write is serialized with the
    /// log's other writers (`MemoryWriteRevoker`). The block's row may be gone
    /// by the time it ends; then the result has nowhere to show, and the write
    /// is still revoked.
    private func revoke() {
        guard let content = MemoryWriteRevoker.writtenContent(fromToolInputArgs: block.toolInputArgs) else {
            revokeResult = AppLocalized("There's nothing to remove.")
            return
        }
        Task { revokeResult = await MemoryWriteRevoker.revoke(writtenContent: content) }
    }
}

/// The capsule's long-press menu. A modifier of its own so the view model's
/// frequent changes re-evaluate this and not the capsule. The gate rebuilds
/// the items only when the key changes, so everything else is read at tap time.
private struct ToolActionsMenu: ViewModifier {
    @ObservedObject var block: AssistantBlock
    let onRevoke: () -> Void
    @EnvironmentObject private var vm: AIChatViewModel

    private var canRevoke: Bool {
        block.kind == .memoryTool(action: "memory_write") && !(block.toolInputArgs ?? "").isEmpty
    }

    func body(content: Content) -> some View {
        let key = ToolMenuKey(blockId: block.id, isProcessing: vm.isProcessing, canRevokeMemoryWrite: canRevoke)
        content.contextMenu {
            EquatableMenuGate(key: key) { items(key) }.equatable()
        }
    }

    @ViewBuilder
    private func items(_ key: ToolMenuKey) -> some View {
        Button {
            UIPasteboard.general.string = ToolDetailsReport.text(for: block, snapshots: vm.toolSnapshots)
        } label: {
            Label(AppLocalized("Copy Details"), systemImage: "doc.on.doc")
        }
        if !key.isProcessing {
            Divider()
            Button(role: .destructive, action: rerun) {
                Label(AppLocalized("Run Again From Here"), systemImage: "arrow.clockwise")
            }
        }
        if key.canRevokeMemoryWrite {
            Divider()
            Button(role: .destructive, action: onRevoke) {
                Label(AppLocalized("Undo Memory Write"), systemImage: "trash.slash")
            }
        }
    }

    /// An open menu outlives the key: a turn can start while it is up.
    private func rerun() {
        guard !vm.isProcessing else { return }
        NotificationCenter.default.post(name: .rerunFromToolBlock, object: nil, userInfo: ["blockId": block.id])
    }
}
