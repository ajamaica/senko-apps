import SwiftUI
import UIKit

/// The message list's callbacks, as the chat wires them. The optional ones are actions a host may not have (an
/// editor's Ask Senko panel): nil hides their buttons rather than offering one that does nothing.
struct ChatTranscriptActions {
    let retryMessage: (UUID) -> Void
    let retryLast: () -> Void
    let openSoulSettings: (() -> Void)?
    let edit: (UUID) -> Void
    let deleteFrom: ((UUID) -> Void)?
    let withdraw: (UUID) -> Void
    let resume: () -> Void
    let stop: () -> Void
    let compact: (UUID) -> Void
    let revertCompact: () -> Void
    let forceSync: (() -> Void)?
    let screenshot: ((UIImage) -> Void)?
}

extension ChatTranscriptActions {
    /// The actions an editor's Ask Senko panel offers on its transcript: retry, retry last, withdraw, resume, stop,
    /// compact and revert compact go to the VM as in the chat; edit puts the message back in the VM's composer text
    /// (without its "About:" line) and hands it to `onEdit` (the panel focuses its composer). Delete-from-here, Soul
    /// settings, force sync and screenshot have no home in an editor, so they are nil and their buttons are hidden.
    /// Compact runs straight away: the panel has no confirmation sheet.
    @MainActor
    static func embedded(vm: AIChatViewModel, onEdit: @escaping (String) -> Void) -> ChatTranscriptActions {
        ChatTranscriptActions(
            retryMessage: { [weak vm] in vm?.retryFromMessage($0); vm?.forceScrollToBottom.send() },
            retryLast: { [weak vm] in vm?.retry(); vm?.forceScrollToBottom.send() },
            openSoulSettings: nil,
            edit: { [weak vm] id in
                // editMessage does nothing mid-run, so neither does the panel.
                guard let vm, !vm.isProcessing else { return }
                vm.editMessage(id)
                // The panel adds the chip's "About:" line at send, so the edited text goes back without it.
                vm.inputText = EditorChatSend.strippingAboutLine(vm.inputText)
                onEdit(vm.inputText)
            },
            deleteFrom: nil,
            withdraw: { [weak vm] in vm?.withdrawQueuedMessage($0) },
            resume: { [weak vm] in vm?.resume(); vm?.forceScrollToBottom.send() },
            stop: { [weak vm] in vm?.stopCurrentCommand() },
            compact: { [weak vm] id in Task { _ = await vm?.compactBefore(id) } },
            revertCompact: { [weak vm] in Task { await vm?.revertCompact() } },
            forceSync: nil,
            screenshot: nil
        )
    }
}

/// The transcript with its floating controls: tap-to-dismiss-keyboard while
/// empty or loading, the jump-to-earlier-turn / jump-to-bottom buttons, and
/// the browser-downloads button above them.
struct ChatMessagesArea: View {
    let vm: AIChatViewModel
    let inputFocused: Bool
    let actions: ChatTranscriptActions
    let maxContentWidth: CGFloat?
    let floatingBarHeight: CGFloat
    let composerHeight: CGFloat
    let toolBarShown: Bool
    let messagesEmpty: Bool
    let loading: Bool
    let nearBottom: Bool
    let atFirstTurn: Bool
    let sessionId: String?
    let dismissKeyboard: () -> Void
    let showDownloads: () -> Void

    private var buttonsInset: CGFloat {
        ChatLayoutRules.floatingButtonsInset(composerHeight: composerHeight, toolBarShown: toolBarShown)
    }

    var body: some View {
        ZStack {
            CollectionViewMessageListV3(
                vm: vm,
                inputFocused: inputFocused,
                actions: actions,
                maxContentWidth: maxContentWidth ?? 0,
                floatingBarHeight: floatingBarHeight,
                inputBarHeight: composerHeight
            )
            if messagesEmpty || loading {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismissKeyboard)
            }
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if !messagesEmpty && !nearBottom {
                    jumpButtons.transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .senkoAnimation(.standard, value: !messagesEmpty && !nearBottom)
        }
        .overlay(alignment: .bottom) {
            BrowserDownloadFloatingButton(sessionId: sessionId ?? "", action: showDownloads)
                .padding(.trailing, 4)
                .frame(maxWidth: maxContentWidth ?? .infinity, alignment: .trailing)
                .padding(.horizontal, 12)
                .padding(.bottom, buttonsInset + ChatLayoutRules.downloadButtonLift)
                .senkoAnimation(.standard, value: toolBarShown)
                .capsuleProtectedFrame("downloadButton")
        }
    }

    /// Up walks back one user turn at a time (hidden at the first); down
    /// returns to the bottom, shown whenever the list has left it.
    private var jumpButtons: some View {
        VStack(spacing: 10) {
            if !atFirstTurn {
                Button { vm.forceScrollToTop.send() } label: { ChatJumpButtonLabel(symbol: "arrow.up.to.line") }
                    .transition(.opacity)
            }
            Button { vm.forceScrollToBottom.send() } label: { ChatJumpButtonLabel(symbol: "chevron.down") }
                .transition(.opacity)
        }
        .padding(.trailing, 4)
        .frame(maxWidth: maxContentWidth ?? .infinity, alignment: .trailing)
        .padding(.horizontal, 12)
        .padding(.bottom, buttonsInset)
        .senkoAnimation(.standard, value: atFirstTurn)
        .senkoAnimation(.standard, value: toolBarShown)
        .capsuleProtectedFrame("scrollButtons")
    }
}

/// A 36pt jump button: near-opaque disc with an outline and shadow, so it
/// reads over plain reply text in light mode too.
// style: exception (Chat content: the transcript's jump to top / bottom discs, drawn over the reply text with a legibility shadow; as Android's ChatMessageList)
private struct ChatJumpButtonLabel: View {
    let symbol: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: symbol)
            .senkoIcon(SenkoIconSize.small, weight: .semibold)
            .foregroundStyle(SenkoColor.secondary)
            .frame(width: 36, height: 36)
            .background { SenkoColor.surface.opacity(colorScheme == .dark ? 0.8 : 0.92).clipShape(Circle()) }
            .overlay(Circle().stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            .shadow(color: SenkoColor.shadow, radius: SenkoElevation.raised, y: 2)
    }
}

/// The floating tool bar over the composer while a turn has tool steps,
/// reporting its height for the transcript's bottom inset.
struct ChatFloatingToolPreview: View {
    let steps: [AssistantBlock]
    let shown: Bool
    let snapshots: [ToolSnapshotItem]
    let browserPool: BrowserTabPool
    let maxContentWidth: CGFloat?
    let onTakeover: () -> Void
    let onTakeoverDone: () -> Void
    let onHeight: (CGFloat) -> Void

    var body: some View {
        if shown && !steps.isEmpty {
            FloatingToolBar(toolBlocks: steps, toolSnapshots: snapshots, browserPool: browserPool,
                            onBrowserTakeover: onTakeover, onTakeoverDone: onTakeoverDone)
                .frame(maxWidth: maxContentWidth)
                .padding(.horizontal, 12)
                // Reports the initial height too (and never re-drives layout
                // from a GeometryReader's onChange, which the iOS 18 async
                // renderer traps on).
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
                .onDisappear { onHeight(0) }
        }
    }
}
