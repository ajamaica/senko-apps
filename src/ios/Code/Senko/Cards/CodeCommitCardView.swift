import SwiftUI

/// A commit Senko made: its message and branch, with Push and Open PR, both off (Phase 4's commit, push and pull
/// request cards do those). Drawn from DEBUG fixtures only. Android twin: code/senko/cards/CodeCommitCard.kt.
struct CodeCommitCardView: View {
    let card: CodeCommitCard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark.seal").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                Text(verbatim: card.message)
                    .senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Label { Text(verbatim: AppLocalized("Branch \(card.branch)")) } icon: { Image(systemName: "arrow.triangle.branch") }
                .senkoType(.caption, emphasis: true)
                .foregroundStyle(SenkoColor.secondary)
            CodeCardFlow {
                CodeCardButton(action: .commitPush) {}.disabled(true)
                CodeCardButton(action: .commitOpenPR) {}.disabled(true)
            }
        }
        .codeCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.commit")
    }
}
