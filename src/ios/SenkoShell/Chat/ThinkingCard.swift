import SwiftUI

/// What the expanded card shows of a long reasoning: its tail. While streaming
/// the window is small, because layout runs on every flush.
struct ThinkingTail: Equatable {
    static let streamingWindow = 2000
    static let settledWindow = 8000

    let text: String
    /// Set when the text is a tail of something longer: (shown, total) in characters.
    let clipped: (shown: Int, total: Int)?

    init(content: String, streaming: Bool) {
        let window = streaming ? Self.streamingWindow : Self.settledWindow
        let total = content.count
        guard total > window else {
            text = content
            clipped = nil
            return
        }
        let tail = content.suffix(window)
        // Start at a line when one begins early enough; a newline that would
        // leave little or nothing falls back to the plain cut.
        let lineStart = tail.firstIndex(where: \.isNewline).map { tail.index(after: $0) }
        let start = lineStart.flatMap { tail.distance(from: $0, to: tail.endIndex) >= window / 2 ? $0 : nil }
            ?? tail.startIndex
        text = String(tail[start...])
        clipped = (text.count, total)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.clipped?.shown == rhs.clipped?.shown && lhs.clipped?.total == rhs.clipped?.total
    }
}

/// Offers a child its ideal height, up to a limit.
private struct CappedHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: min(ideal.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A reasoning block. Expansion lives on the model so it survives cell reuse;
/// this view's identity must be the block's (`AssistantBlockView` sets it), or
/// a reused cell would see another block's streaming end as a transition.
struct ThinkingBlockView: View {
    @ObservedObject var block: AssistantBlock
    let isStreaming: Bool

    /// Follows the stream until the user drags up to read.
    @State private var following = true
    /// What stays on screen while the user reads earlier text.
    @State private var frozenContent: String?
    /// Once per block: scrolling back to a block never re-expands it.
    @State private var didAutoExpand = false

    private static let autoExpandKey = "chat.autoExpandThinking"
    private static let tailAnchor = "thinking.tail"
    private static let bodyHeightLimit: CGFloat = 300
    private static let dragThreshold: CGFloat = 12
    private static let animatedScrollLimit = 3000
    // style: exception (Chat content: the thinking row)
    private static let shape = RoundedRectangle(cornerRadius: 12)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if block.isThinkingExpanded, !block.content.isEmpty { expandedBody }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.ember.opacity(0.06), in: Self.shape)
        // style: exception (Chat content: the thinking row)
        .overlay(Self.shape.strokeBorder(SenkoColor.ember.opacity(0.15), lineWidth: 0.5).allowsHitTesting(false))
        .padding(.vertical, 2)
        .onAppear(perform: appeared)
        .onChange(of: isStreaming) { wasStreaming, streaming in
            if streaming {
                autoExpandIfNeeded()
            } else if wasStreaming {
                streamEnded()
            }
        }
        .onChange(of: block.isThinkingExpanded) { _, _ in postHeightChange() }
    }

    // MARK: Header

    private var header: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                SenkoMark.scaledImage(base: .small, relativeTo: .footnote)
                    .foregroundStyle(SenkoColor.ember)
                    .accessibilityHidden(true)
                Text(AppLocalized("Thinking"))
                    // style: exception (Chat content: the thinking row)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(ChatColors.secondaryText)
                if isStreaming {
                    // style: exception (Chat content: the thinking row)
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                }
                Spacer(minLength: 4)
                characterCount
                Image(systemName: block.isThinkingExpanded ? "chevron.up" : "chevron.down")
                    // style: exception (Chat content: the thinking row)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(ChatColors.tertiaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(block.isThinkingExpanded ? AppLocalized("Expanded") : AppLocalized("Collapsed"))
    }

    /// The buffer runs ahead of `content` between flushes.
    @ViewBuilder
    private var characterCount: some View {
        let count = max(block.content.count, block.thinkingContentBuffer.count)
        if count > 0 {
            Group {
                if count > 1000 {
                    Text("\(count / 1000)K")
                } else {
                    Text("\(count)")
                }
            }
            // style: exception (Chat content: the thinking row)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(ChatColors.tertiaryText)
        }
    }

    // MARK: Body

    private var expandedBody: some View {
        let tail = ThinkingTail(content: frozenContent ?? block.content, streaming: isStreaming)
        return VStack(alignment: .leading, spacing: 4) {
            if let clipped = tail.clipped {
                Text(AppLocalized("Latest \(clipped.shown / 1000)K of \(clipped.total / 1000)K characters"))
                    // style: exception (Chat content: the thinking row)
                    .font(.caption2)
                    .foregroundStyle(ChatColors.tertiaryText)
            }
            ScrollViewReader { reader in
                CappedHeight(limit: Self.bodyHeightLimit) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            bodyText(tail.text)
                            Color.clear.frame(height: 0).id(Self.tailAnchor)
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .simultaneousGesture(followGesture)
                .onAppear { if isStreaming { reader.scrollTo(Self.tailAnchor, anchor: .bottom) } }
                // Content length changes at flush pace, never per token.
                .onChange(of: block.content.count) { _, length in
                    guard isStreaming, following else { return }
                    if length <= Self.animatedScrollLimit {
                        withSenkoAnimation(.quick) { reader.scrollTo(Self.tailAnchor, anchor: .bottom) }
                    } else {
                        reader.scrollTo(Self.tailAnchor, anchor: .bottom)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    /// Selection makes each flush's layout far more expensive, so it waits
    /// for the stream to end.
    @ViewBuilder
    private func bodyText(_ text: String) -> some View {
        let label = Text(verbatim: text)
            // style: exception (Chat content: the thinking row)
            .font(.footnote)
            .foregroundStyle(ChatColors.tertiaryText)
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
        if isStreaming {
            label
        } else {
            label.textSelection(.enabled)
        }
    }

    private var followGesture: some Gesture {
        DragGesture(minimumDistance: 6).onChanged { value in
            guard isStreaming else { return }
            if value.translation.height > Self.dragThreshold, following {
                following = false
                frozenContent = block.content
            } else if value.translation.height < -Self.dragThreshold, !following {
                following = true
                frozenContent = nil
            }
        }
    }

    // MARK: State

    private func toggle() {
        block.thinkingUserToggled = true
        if !block.isThinkingExpanded { block.flushThinkingBuffer() }
        block.isThinkingExpanded.toggle()
    }

    /// A block whose stream ended while its cell was off screen saw no
    /// transition; it settles when it comes back.
    private func appeared() {
        if isStreaming {
            autoExpandIfNeeded()
        } else if !block.thinkingUserToggled, block.isThinkingExpanded {
            block.isThinkingExpanded = false
            postHeightChange()
        }
    }

    private func autoExpandIfNeeded() {
        guard isStreaming, !didAutoExpand else { return }
        didAutoExpand = true
        let enabled = UserDefaults.standard.object(forKey: Self.autoExpandKey) as? Bool ?? true
        guard enabled, !block.thinkingUserToggled, !block.isThinkingExpanded else { return }
        block.isThinkingExpanded = true
    }

    private func streamEnded() {
        following = true
        frozenContent = nil
        guard !block.thinkingUserToggled, block.isThinkingExpanded else { return }
        block.isThinkingExpanded = false
        // A change made inside another change handler is not observed as one.
        postHeightChange()
    }

    /// Without this the list keeps the old height, leaving a gap.
    private func postHeightChange() {
        NotificationCenter.default.post(name: .thinkingBlockToggled, object: block.id)
    }
}
