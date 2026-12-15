import SwiftUI
import UIKit

/// The share sheet's "Ask Senko" row: a question about the shared item, then a new chat that starts with
/// both. The Senko icon leaves the item in a composer; this row sends it.
final class AskSenkoViewController: ShareViewController {
    override var shareAction: PendingShare.Action? { .ask }
    override var handsOffOnLoad: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        showShareAction(AskSenkoView(
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            },
            onAsk: { [weak self] question in
                guard let self else { return }
                showShareAction(ShareActionStatusView(phase: .working, message: String(localized: "Opening in Senko…")))
                Task { @MainActor in await self.handOff(leading: [.init(kind: .inlineText, value: question)]) }
            }))
    }
}

private struct AskSenkoView: View {
    let onCancel: () -> Void
    let onAsk: (String) -> Void
    @State private var question = ""
    @FocusState private var focused: Bool

    private var trimmed: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button(action: onCancel) { Label("Cancel", systemImage: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundStyle(ShareActionStyle.secondary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("share.ask.cancel")
                Spacer()
                Button { onAsk(trimmed) } label: { Label("Ask", systemImage: "arrow.up") }
                    .buttonStyle(.plain)
                    .font(.headline)
                    .foregroundStyle(ShareActionStyle.onEmber)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(ShareActionStyle.ember.opacity(trimmed.isEmpty ? 0.4 : 1), in: Capsule())
                    .disabled(trimmed.isEmpty)
                    .accessibilityIdentifier("share.ask.send")
            }
            Text("Ask Senko")
                .font(.title2.weight(.semibold))
                .foregroundStyle(ShareActionStyle.ink)
            TextField("What do you want to know about this?", text: $question, axis: .vertical)
                .lineLimit(3...8)
                .focused($focused)
                .foregroundStyle(ShareActionStyle.ink)
                .tint(ShareActionStyle.ember)
                .padding(14)
                .background(ShareActionStyle.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ShareActionStyle.line, lineWidth: 0.5) }
                .accessibilityIdentifier("share.ask.question")
            Text("Senko starts a new chat with your question and what you shared.")
                .font(.footnote)
                .foregroundStyle(ShareActionStyle.secondary)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ShareActionStyle.paper)
        .onAppear { focused = true }
    }
}
