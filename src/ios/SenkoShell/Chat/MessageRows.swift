import SwiftUI
import UIKit

/// A user message, a compaction divider or a system info row. Assistant turns
/// have their own header, block and footer rows in the list.
struct ChatMessageRow: View {
    @ObservedObject var message: ChatMessage
    /// Part of how hosts build the row; these roles are never the active reply.
    let isActiveMessage: Bool
    var onRetry: (() -> Void)?
    var onEdit: (() -> Void)?
    var onDeleteFrom: (() -> Void)?
    var onWithdraw: (() -> Void)?
    var onCompact: (() -> Void)?
    var onCopyScreenshot: (() -> Void)?
    var onShowCompactSummary: ((String) -> Void)?

    var body: some View {
        Group {
            switch message.role {
            case .user:
                // A reused cell keeps this view's identity. The id gives each
                // message its own alert state.
                UserMessageRow(message: message, onRetry: onRetry, onEdit: onEdit, onDeleteFrom: onDeleteFrom,
                               onWithdraw: onWithdraw, onCompact: onCompact, onCopyScreenshot: onCopyScreenshot)
                    .id(message.id)
            case .compactDivider:
                CompactDividerRow(message: message, onShowSummary: onShowCompactSummary)
            case .systemInfo:
                SystemInfoRow(message: message)
            case .assistant:
                EmptyView()
            }
        }
        .opacity(message.isCompactedHistory ? 0.5 : 1)
    }
}

// MARK: - User

/// `MessageListHeightEstimator.userBubbleHeight` hard-codes this geometry and
/// the text rule. Change them together.
private struct UserMessageRow: View {
    @ObservedObject var message: ChatMessage
    let onRetry: (() -> Void)?
    let onEdit: (() -> Void)?
    let onDeleteFrom: (() -> Void)?
    let onWithdraw: (() -> Void)?
    let onCompact: (() -> Void)?
    let onCopyScreenshot: (() -> Void)?

    @ObservedObject private var fontSettings = FontSettings.shared
    @State private var confirmingDelete = false

    // style: exception (Chat content: message rows)
    private static let bubbleShape = RoundedRectangle(cornerRadius: 18, style: .circular)

    private var displayText: String { MessageListHeightEstimator.bubbleText(message.content) }
    private var withdraw: (() -> Void)? { message.isQueued ? onWithdraw : nil }

    var body: some View {
        let text = displayText
        HStack(spacing: 0) {
            Spacer(minLength: 60)
            VStack(alignment: .trailing, spacing: UserAttachmentTileMetrics.vStackSpacing) {
                if !message.attachments.isEmpty {
                    UserAttachmentList(attachments: message.attachments)
                } else if !message.inputAttachments.isEmpty {
                    QueuedAttachmentPreview(attachments: message.inputAttachments)
                }
                if !text.isEmpty || withdraw != nil {
                    HStack(spacing: 6) {
                        if let withdraw { withdrawButton(withdraw) }
                        if !text.isEmpty { bubble(text) }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .contentShape(.contextMenuPreview, Self.bubbleShape)
        .contextMenu {
            menu(hasText: !text.isEmpty)
        } preview: {
            MessageContextMenuPreview(text: text)
        }
        .alert(AppLocalized("Delete from this message?"), isPresented: $confirmingDelete) {
            Button(AppLocalized("Cancel"), role: .cancel) {}
            Button(AppLocalized("Delete"), role: .destructive) { onDeleteFrom?() }
        } message: {
            Text(AppLocalized("This message and everything after it will go. You can't undo this."))
        }
        // A turn started while the alert was up: deleting is no longer on offer.
        .onChange(of: onDeleteFrom == nil) { _, unavailable in
            if unavailable { confirmingDelete = false }
        }
        .modifier(SenkoOpenURLHandler())
    }

    private func bubble(_ text: String) -> some View {
        // The bubble stays on the app's trailing side; each of its paragraphs reads in its own direction.
        OwnDirectionParagraphs(text: text)
            // style: exception (Chat content: message rows)
            .font(.system(size: fontSettings.scaledMessage(16.5)))
            .foregroundStyle(message.isQueued ? ChatColors.secondaryText : ChatColors.primaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            // The dashed outline is the only other sign that it hasn't been sent.
            .accessibilityValue(message.isQueued ? AppLocalized("Queued") : "")
            .background {
                if message.isQueued {
                    Self.bubbleShape.strokeBorder(ChatColors.secondaryText.opacity(0.5),
                                                  // style: exception (Chat content: message rows)
                                                  style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                } else {
                    Self.bubbleShape.fill(ChatColors.userBubble)
                    // style: exception (Chat content: message rows)
                    Self.bubbleShape.strokeBorder(ChatColors.toolBorder, lineWidth: 1).allowsHitTesting(false)
                }
            }
    }

    /// 22 pt wide, as the estimator counts it. Tall enough to hit beside a
    /// one-line bubble, and on its own under attachment tiles.
    private func withdrawButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                // style: exception (Chat content: message rows)
                .font(.system(size: 18))
                .foregroundStyle(SenkoColor.error)
                .frame(width: 22, height: MessageListHeightEstimator.withdrawColumnHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLocalized("Withdraw message"))
    }

    @ViewBuilder
    private func menu(hasText: Bool) -> some View {
        if hasText {
            Button {
                UIPasteboard.general.string = displayText
            } label: {
                Label(AppLocalized("Copy"), systemImage: "doc.on.doc")
            }
        }
        if let onCopyScreenshot {
            Button(action: onCopyScreenshot) {
                Label(AppLocalized("Copy Screenshot"), systemImage: "camera.viewfinder")
            }
        }
        if let onEdit {
            Button(action: onEdit) { Label(AppLocalized("Edit"), systemImage: "pencil") }
        }
        if let onRetry {
            Button(action: onRetry) { Label(AppLocalized("Retry"), systemImage: "arrow.clockwise") }
        }
        if onDeleteFrom != nil || onCompact != nil { Divider() }
        if onDeleteFrom != nil {
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Label(AppLocalized("Delete From Here"), systemImage: "trash")
            }
        }
        if let onCompact {
            Button(role: .destructive, action: onCompact) {
                Label(AppLocalized("Compact Above"), systemImage: "arrow.down.right.and.arrow.up.left")
            }
        }
    }
}

// MARK: - Dividers

/// A label between two rules. The label wraps; the rules give way to it.
private struct RuledRow<Label: View>: View {
    let verticalPadding: CGFloat
    @ViewBuilder let label: () -> Label

    private var rule: some View {
        Rectangle().fill(SenkoColor.line).frame(minWidth: 12, maxWidth: .infinity).frame(height: 1)
            .accessibilityHidden(true)
    }

    var body: some View {
        HStack(spacing: 8) {
            rule
            label().layoutPriority(1)
            rule
        }
        .padding(.horizontal, 24)
        .padding(.vertical, verticalPadding)
    }
}

private struct CompactDividerRow: View {
    @ObservedObject var message: ChatMessage
    let onShowSummary: ((String) -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var finishedSummary: String? {
        guard !message.isCompactLoading, let summary = message.compactSummary, !summary.isEmpty else { return nil }
        return summary
    }

    var body: some View {
        // Side by side, large text would break words to fit between the rules.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        RuledRow(verticalPadding: 16) {
            layout {
                if message.isCompactLoading {
                    // style: exception (Chat content: message rows)
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(SenkoType.caption.font())
                        .accessibilityHidden(true)
                }
                Text(verbatim: message.content)
                    .font(SenkoType.caption.font(emphasis: true))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let summary = finishedSummary, let onShowSummary {
                    Button { onShowSummary(summary) } label: {
                        Label(AppLocalized("Summary"), systemImage: "info.circle")
                            .labelStyle(.titleAndIcon)
                            .font(SenkoType.caption.font(emphasis: true))
                            .foregroundStyle(SenkoColor.ember)
                            .fixedSize()
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .foregroundStyle(ChatColors.tertiaryText)
        }
    }
}

private struct SystemInfoRow: View {
    @ObservedObject var message: ChatMessage

    var body: some View {
        RuledRow(verticalPadding: 6) {
            // Centered, not baseline: a spinner has no text baseline and would sink below the line.
            HStack(alignment: .center, spacing: 6) {
                if message.isCompactLoading {
                    // style: exception (Chat content: message rows)
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: message.systemIcon ?? "info.circle")
                        .font(SenkoType.caption.font())
                        .accessibilityHidden(true)
                }
                Text(verbatim: message.content)
                    .font(SenkoType.caption.font())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(ChatColors.tertiaryText)
            .accessibilityElement(children: .combine)
        }
    }
}
