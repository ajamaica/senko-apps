import SwiftUI

/// A command Senko ran: the command as it ran (monospaced, 3 lines at most), where ("This device", or the build machine
/// by name and `user@host:port`), its exit status and the last 12 lines of its output. A tap shows the whole output
/// (`CodeTranscriptSheet`); Open in Run brings the Run tab with that command and target on screen (nothing runs until
/// the person taps Run there). All of it is plain text. Android twin: code/senko/cards/CodeCommandCard.kt.
struct CodeCommandCardView: View {
    let card: CodeCommandCard
    let transcript: () -> String?
    /// Open in Run; nil shows the transcript instead (no Run tab to go to).
    var openInRun: (() -> Void)? = nil
    @State private var showing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "terminal").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                Text(CodeVisibleText.attributed(card.command))
                    // style: exception (Markdown and code: the shell command as it ran, in a fixed-width face)
                    .font(.system(.footnote, design: .monospaced).weight(.medium))
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .codeVisibleLTR()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("code.card.command.text")
            }
            HStack(spacing: 12) {
                if card.target == CodeCommandCard.deviceTarget {
                    Label(AppLocalized("This device (run target)"), systemImage: "iphone")
                        .accessibilityIdentifier("code.card.command.target")
                } else {
                    Label { Text(verbatim: CodeVisibleText.plain(card.machineName ?? "") + " · " + CodeVisibleText.plain(card.machineAddress ?? "")) }
                        icon: { Image(systemName: "server.rack") }
                        .codeVisibleLTR()
                        .accessibilityIdentifier("code.card.command.target")
                }
                Label { Text(verbatim: exitText) } icon: { Image(systemName: exitSymbol) }
                    .accessibilityIdentifier("code.card.command.exit")
            }
            .senkoType(.caption, emphasis: true)
            .foregroundStyle(SenkoColor.secondary)
            if !card.tail.isEmpty { CodeCommandTail(lines: card.tail) }
            CodeCardFlow {
                CodeCardButton(action: .commandRun) { if let openInRun { openInRun() } else { showing = true } }
            }
        }
        .codeCardSurface()
        .contentShape(Rectangle())
        .onTapGesture { showing = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.command")
        // On a zero-size anchor, so the sheet never takes part in the row's measure.
        .background {
            Color.clear.frame(width: 0, height: 0)
                .sheet(isPresented: $showing) {
                    CodeTranscriptSheet(command: card.command, text: transcript() ?? card.tail.joined(separator: "\n"))
                }
        }
    }

    private var exitText: String {
        guard let code = card.exitCode else { return AppLocalized("Stopped (command)") }
        return AppLocalized("Exit code \(code)")
    }

    private var exitSymbol: String {
        guard let code = card.exitCode else { return "stop.circle" }
        return code == 0 ? "checkmark.circle" : "xmark.circle"
    }
}

/// A command's last lines on its card, plain text, left to right.
struct CodeCommandTail: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line.isEmpty ? " " : line)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        // style: exception (Terminal: the command's output, in a fixed-width face)
        .font(.system(.caption, design: .monospaced))
        .foregroundStyle(SenkoColor.ink)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .codeVisibleLTR()
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.card.command.tail")
    }
}

/// The transcript's command and its whole output, selectable, left to right.
struct CodeTranscriptBody: View {
    let command: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: "$ " + CodeVisibleText.plain(command))
                // style: exception (Markdown and code: the shell command as it ran, in a fixed-width face)
                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                .foregroundStyle(SenkoColor.ink)
                .textSelection(.enabled)
            Text(verbatim: text.isEmpty ? AppLocalized("No output (command)") : text)
                // style: exception (Terminal: the command's output, in a fixed-width face)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(text.isEmpty ? SenkoColor.secondary : SenkoColor.ink)
                .textSelection(.enabled)
                .accessibilityIdentifier("code.transcript.text")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .codeVisibleLTR()
    }
}

/// A command's whole output (Phase 4's Run tab replaces this), selectable, plain text.
struct CodeTranscriptSheet: View {
    let command: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { CodeTranscriptBody(command: command, text: text) }
            .background(SenkoColor.paper)
            .navigationTitle(Text(verbatim: AppLocalized("Output")))
            .navigationBarTitleDisplayMode(.inline)
            .senkoSheetClose(accessibilityID: CodeCardAction.transcriptClose.id) { dismiss() }
        }
        .accessibilityIdentifier("code.transcript")
    }
}
