import SwiftUI
import UIKit

/// Fixed layout of a choices card; the height is computed from the block, never re-measured.
enum ChoicesLayout {
    static let padding: CGFloat = 12, spacing: CGFloat = 6, rowHeight: CGFloat = 44
    /// Send is the 48 Style compact button.
    static let sendHeight: CGFloat = 48, errorHeight: CGFloat = 18, promptLineHeight: CGFloat = 20
    static let promptCharsPerLine = 36, maxPromptLines = 3

    static func promptHeight(_ prompt: String?) -> CGFloat {
        guard let prompt else { return 0 }
        let lines = min(maxPromptLines, max(1, Int((Double(prompt.count) / Double(promptCharsPerLine)).rounded(.up))))
        return CGFloat(lines) * promptLineHeight
    }

    static func cardHeight(for block: ChoicesBlock) -> CGFloat {
        let items = (block.prompt == nil ? 0 : 1) + block.options.count + (block.multi ? 1 : 0) + 1
        return padding * 2 + promptHeight(block.prompt) + CGFloat(block.options.count) * rowHeight
            + (block.multi ? sendHeight : 0) + errorHeight + spacing * CGFloat(items - 1)
    }
}

/// Selection and lock state of one choices card. `send` returns true when the prompt was sent.
@MainActor
final class ChoicesModel: ObservableObject {
    let block: ChoicesBlock
    private let storeKey: String
    private let send: @MainActor (String) async -> Bool
    @Published private(set) var selected: Set<Int>
    @Published private(set) var locked: Bool
    /// Options being sent right now (progress indicator); empty when idle.
    @Published private(set) var pending: Set<Int> = []
    var sending: Bool { !pending.isEmpty }

    init(block: ChoicesBlock, storeKey: String, send: @escaping @MainActor (String) async -> Bool) {
        self.block = block
        self.storeKey = storeKey
        self.send = send
        let saved = ChoicesLockStore.selection(for: storeKey)
        selected = saved ?? []
        locked = saved != nil
    }

    /// Single select: sends the option. Multi select: toggles it.
    func tap(_ index: Int) async {
        guard !locked, !sending, block.options.indices.contains(index) else { return }
        if block.multi {
            if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
        } else {
            await submit([index])
        }
    }

    func sendSelected() async {
        guard block.multi, !selected.isEmpty else { return }
        await submit(selected)
    }

    private func submit(_ indices: Set<Int>) async {
        guard !locked, !sending else { return }
        pending = indices
        let ok = await send(block.text(for: indices))
        pending = []
        guard ok else { return }
        selected = indices
        locked = true
        ChoicesLockStore.lock(storeKey, selection: indices)
    }
}

struct ChoicesCardView: View {
    @ObservedObject var model: ChoicesModel
    @ObservedObject var actions: RichCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: ChoicesLayout.spacing) {
            if let prompt = model.block.prompt {
                Text(prompt)
                    .senkoType(.body, emphasis: true)
                    .lineLimit(ChoicesLayout.maxPromptLines)
                    .frame(maxWidth: .infinity, minHeight: ChoicesLayout.promptHeight(prompt),
                           maxHeight: ChoicesLayout.promptHeight(prompt), alignment: .topLeading)
            }
            ForEach(Array(model.block.options.enumerated()), id: \.offset) { index, option in
                optionButton(index: index, option: option)
            }
            if model.block.multi { sendButton }
            CardErrorLine(text: actions.lastError)
                .frame(maxWidth: .infinity, minHeight: ChoicesLayout.errorHeight,
                       maxHeight: ChoicesLayout.errorHeight, alignment: .topLeading)
        }
        .padding(ChoicesLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }

    private func optionButton(index: Int, option: ChoiceOption) -> some View {
        let chosen = model.selected.contains(index)
        return Button {
            Task { await model.tap(index) }
        } label: {
            HStack(spacing: 8) {
                if model.block.multi {
                    Image(systemName: chosen ? "checkmark.square.fill" : "square").foregroundStyle(SenkoColor.ember)
                } else if model.locked && chosen {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SenkoColor.ember)
                }
                Text(option.label).lineLimit(1).senkoFit(.moderate)
                Spacer(minLength: 0)
                if !model.block.multi && model.pending.contains(index) { SenkoSpinner(.small) }
            }
            .senkoType(.body)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: ChoicesLayout.rowHeight, maxHeight: ChoicesLayout.rowHeight)
            .background(RoundedRectangle(cornerRadius: SenkoRadius.md)
                .fill(chosen ? SenkoColor.ember.opacity(0.18) : SenkoColor.raised))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md)
                .stroke(chosen ? SenkoColor.ember : Color.clear, lineWidth: SenkoBorder.strong))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.locked || model.sending)
        .opacity(model.locked && !chosen ? 0.5 : 1)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var sendButton: some View {
        let enabled = !model.locked && !model.sending && !model.selected.isEmpty
        return Button {
            Task { await model.sendSelected() }
        } label: {
            Label(model.locked ? AppLocalized("Sent") : AppLocalized("Send"), systemImage: model.locked ? "checkmark" : "paperplane.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.senko(.primary, size: .compact))
        .senkoLoading(model.sending)
        .disabled(!enabled)
        .frame(height: ChoicesLayout.sendHeight)
    }
}

/// Inline card for ```choices fences.
final class ChoicesAttachment: HostedCardAttachment {
    let block: ChoicesBlock
    /// The fence body; with the message id it identifies this card instance for the lock store.
    let source: String

    init(block: ChoicesBlock, source: String) {
        self.block = block
        self.source = source
        super.init(language: ChoicesBlockRenderer.language, cardHeight: ChoicesLayout.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let actions = cardActions()
        let model = ChoicesModel(block: block,
                                 storeKey: ChoicesLockStore.key(messageId: context.messageId, body: source)) { text in
            await actions.send(text)
        }
        return AnyView(ChoicesCardView(model: model, actions: actions))
    }
}

enum ChoicesBlockRenderer: RichBlockRenderer {
    static let language = "choices"
    static let maxBytes = ChoicesBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ChoicesBlock.parse(body).map { ChoicesAttachment(block: $0, source: body) }
    }
}
