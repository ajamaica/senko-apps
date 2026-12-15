import SwiftUI

/// One of Senko's language-server questions on its row (Phase 5 Task 10): the ember Senko mark, the tool's title and
/// Senko's own summary (counts). Nothing the server sent is drawn here (the answer went to Senko, fenced as data); the
/// person reads the code's problems in Problems and follows definitions in the editor. Android twin:
/// code/senko/cards/CodeLookupCard.kt.
struct CodeLookupCardView: View {
    let card: CodeLookupCard

    static func title(_ tool: CodeLookupCard.Tool) -> String {
        switch tool {
        case .diagnostics: AppLocalized("Check Problems")
        case .definition: AppLocalized("Find Definition")
        case .references: AppLocalized("Find References")
        }
    }

    /// Senko's summary of the answer, one or two lines.
    static func summary(_ outcome: CodeLookupCard.Outcome) -> [String] {
        switch outcome {
        case .found(let count, let more):
            return [AppLocalized("\(count) results")] + (more ? [AppLocalized("More not shown.")] : [])
        case .nothing:
            return [AppLocalized("Nothing found.")]
        case .problems(let errors, let warnings, let others, let settled):
            let counts = CodeDiagnosticsModel.Counts(errors: errors, warnings: warnings, others: others)
            return [CodeDiagnosticsModel.label(counts) ?? AppLocalized("No problems.")]
                + (settled ? [] : [AppLocalized("The language server hadn’t reported on Senko’s change yet.")])
        case .needsServer:
            return [AppLocalized("The language server isn’t running. Only you can start it, from Language server.")]
        case .noServer:
            return [AppLocalized("Code has no language server for this language.")]
        case .failed:
            return [AppLocalized("The language server didn’t answer. Try again.")]
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SenkoMark.image(size: .inline).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: Self.title(card.tool))
                    .senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(Self.summary(card.outcome).enumerated()), id: \.offset) { index, line in
                    Text(verbatim: line)
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.card.lookup.line.\(index)")
                }
            }
        }
        .codeCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.lookup.\(card.tool.rawValue)")
    }
}

/// The start card a question of Senko's raised when its server wasn't running, on that call's row: Senko's line saying
/// why it is there, then the server's own start card (`CodeServerStartCardView`, transcript mode: nothing is asked of
/// the machine until the person opens it; Start only after the whole command has been on screen and the 1 s wait).
/// With no build machine chosen for the language it only says where to choose one.
struct CodeServerCardRow: View {
    let host: CodeEditorHost
    let cardID: String
    let record: CodeServerStartRecord
    let rowID: String
    var inert = false
    /// Check the key on the card (the person's tap): the host-key sheet.
    @State private var hostKey: CodeServerHostKeyItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !inert, record.machine != nil, let card = host.serverStartCard(cardID) {
                line(AppLocalized("Senko asked for this language server. Nothing starts until you review how it would start and tap Start."))
                CodeServerStartCardView(card: card, transcript: true) { question in
                    hostKey = CodeServerHostKeyItem(question: question, card: card)
                }
                .codeServerHostKeySheet($hostKey)
                    .codeCardResizes(rowID, on: Shape(phase: card.phase, version: card.version, read: card.readEnd))
            } else if record.machine == nil {
                line(AppLocalized("Senko asked for \(CodeVisibleText.plain(record.serverName)), which isn’t set up for this project. Choose a build machine for it in Language server, then start it there."))
                    .codeCardSurface()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.serverStart")
    }

    private struct Shape: Equatable {
        let phase: CodeServerStartCard.Phase
        let version: Int
        let read: Bool
    }

    private func line(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SenkoMark.image(size: .inline).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            Text(verbatim: text)
                .senkoType(.footnote)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.card.serverStart.why")
    }
}
