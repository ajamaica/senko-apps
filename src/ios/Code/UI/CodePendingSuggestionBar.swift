import SwiftUI

/// Above the editor while Senko's change to this file waits (the person was typing in it): what waits, with Show (scrolls
/// to the outlined lines), Reject and Accept, the same choice as the diff card. Android twin:
/// code/ui/CodePendingSuggestionBar.kt.
struct CodePendingSuggestionBar: View {
    let host: CodeEditorHost
    let model: CodeWorkspaceModel
    let path: String

    var body: some View {
        let waiting = host.pending.pending(path: path)
        if let first = waiting.first {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SenkoMark.image(size: .inline).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text(verbatim: waiting.count == 1 ? AppLocalized("Senko has a change for this file. It waits for you.")
                         : AppLocalized("Senko’s changes waiting for this file: \(waiting.count)"))
                        .senkoType(.body, emphasis: true)
                        .foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.pending.title")
                }
                CodeCardFlow {
                    CodeCardButton(action: .pendingShow) { show(first) }
                    CodeCardButton(action: .pendingReject) { host.pending.reject(first.id) }
                        .disabled(host.cards.busy.contains(first.cardID))
                    CodeCardButton(action: .pendingAccept, primary: true) { Task { _ = await host.pending.accept(first.id) } }
                        .disabled(host.cards.busy.contains(first.cardID))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SenkoColor.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 0.5) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("code.pending")
        }
    }

    /// Scrolls the editor to the first outlined line.
    private func show(_ pending: CodePendingSuggestions.Pending) {
        guard let line = model.pendingOutline.first?.lowerBound else { return }
        Task { await model.show(path, selection: CodeSel(caret: CodePos(line: UInt32(line), col: 0))) }
    }
}
