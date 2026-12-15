import SwiftUI
import UIKit

/// One block of an assistant turn.
struct AssistantBlockView: View {
    @ObservedObject var block: AssistantBlock
    @ObservedObject var message: ChatMessage
    let isActiveMessage: Bool
    var onStop: (() -> Void)?
    var onTapBlank: ((CGPoint) -> Void)?
    var onCopyScreenshot: (() -> Void)?
    var onReadAloud: (() -> Void)?
    var onSpeakText: ((String) -> Void)?
    @Binding var detailBlock: AssistantBlock?
    /// The attached editor host's cards (Code), asked before today's tool row. Nil: today's row.
    @Environment(\.editorToolCards) private var toolCards

    var body: some View {
        switch block.kind {
        case .text:
            if !block.content.isEmpty {
                SelectableMarkdownView(markdown: block.content, cachedContent: block.cachedMarkdown,
                                       cachedAttributedString: block.cachedAttributedString, messageId: message.id,
                                       blockId: block.id, onTapBlank: onTapBlank, onCopyScreenshot: onCopyScreenshot,
                                       onReadAloud: onReadAloud, onSpeakText: onSpeakText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 2)
                    .modifier(SenkoOpenURLHandler())
            }
        case .thinking:
            ThinkingBlockView(block: block, isStreaming: isActiveMessage && message.blocks.last?.id == block.id)
                .id(block.id)
        case .info:
            FallbackNoticeCard(content: block.content)
        case .shellTool, .fileReadTool, .fileWriteTool, .fileEditTool, .browserTool, .readImageTool, .memoryTool:
            Group {
                if let card = toolCards?.find(block) {
                    card
                } else {
                    ToolActivityCapsule(block: block, isActive: isActiveMessage, onStop: onStop, detailBlock: $detailBlock)
                }
            }
            .id(block.id)
            // A host card appeared or changed what it draws (also in place of the capsule): the hosted row is measured
            // again, after this render. Only rows of a chat whose host draws cards ever get the notification.
            .onReceive(NotificationCenter.default.publisher(for: .editorToolCardChanged)) { note in
                guard toolCards != nil, let id = block.toolUseId, note.object as? String == id else { return }
                let blockID = block.id
                let info = note.userInfo
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .messageListBlockResized, object: blockID, userInfo: info)
                }
            }
        }
    }
}

// MARK: - Fallback notice

/// The lines of a fallback or model-switch notice. `⚠️` marks a reason: that
/// prefix is the contract with the code that writes the notice.
struct FallbackNotice: Equatable {
    enum Line: Equatable {
        case reason(String)
        case omitted(Int)
    }

    private static let reasonPrefix = "⚠️"
    private static let foldAbove = 9
    private static let keptAtEachEnd = 4

    let lines: [Line]
    let switched: String?

    init(content: String) {
        let all = content.components(separatedBy: "\n").filter { !$0.isEmpty }
        let reasons = all.filter { $0.hasPrefix(Self.reasonPrefix) }
        switched = all.first { !$0.hasPrefix(Self.reasonPrefix) }
        if reasons.count > Self.foldAbove {
            let omitted = reasons.count - Self.keptAtEachEnd * 2
            lines = reasons.prefix(Self.keptAtEachEnd).map(Line.reason) + [.omitted(omitted)]
                + reasons.suffix(Self.keptAtEachEnd).map(Line.reason)
        } else {
            lines = reasons.map(Line.reason)
        }
    }
}

private struct FallbackNoticeCard: View {
    let content: String

    // style: exception (Chat content: a reply's block rows)
    private static let shape = RoundedRectangle(cornerRadius: 8)

    var body: some View {
        let notice = FallbackNotice(content: content)
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(notice.lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: text(line))
                    // style: exception (Chat content: a reply's block rows)
                    .font(.caption)
                    .foregroundStyle(ChatColors.primaryText.opacity(0.45))
                    .lineLimit(2)
            }
            if let switched = notice.switched {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        // style: exception (Chat content: a reply's block rows)
                        .font(.caption)
                        .foregroundStyle(SenkoColor.ember)
                        .accessibilityHidden(true)
                    Text(verbatim: switched)
                        // style: exception (Chat content: a reply's block rows)
                        .font(.caption)
                        .foregroundStyle(ChatColors.primaryText.opacity(0.75))
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.ember.opacity(0.08), in: Self.shape)
        // style: exception (Chat content: a reply's block rows)
        .overlay(Self.shape.strokeBorder(SenkoColor.ember.opacity(0.16), lineWidth: 0.5).allowsHitTesting(false))
        .contentShape(Self.shape)
        .contextMenu {
            Button {
                UIPasteboard.general.string = content
            } label: {
                Label(AppLocalized("Copy Error"), systemImage: "doc.on.doc")
            }
        }
    }

    private func text(_ line: FallbackNotice.Line) -> String {
        switch line {
        case .reason(let text): return text
        case .omitted(let count): return AppLocalized("⋯ \(count) more")
        }
    }
}
