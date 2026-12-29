import SwiftUI

/// What Senko asks before doing it, on the tool row that wants it: what (the command exactly as it will run, or the file
/// it would delete) and why (one line per thing the check found, `CodeRisk.explanation`), then Deny and Allow. Once
/// answered (or ended by the timeout, a Stop, the app going to the background) it shows the answer and no buttons. The
/// check guards against mistakes; nothing here calls a command safe. Android twin: code/senko/cards/CodeApprovalCard.kt.
///
/// The command is never in a scroll box of its own: its lines wrap and the transcript is the only scroll. When the card
/// appears the transcript brings its top into view (`CodeScreenProbe`), and Allow stays off until the whole command has
/// been on screen, read from its top down (`commandRead`); meanwhile a line under the title says to scroll. Deny is
/// always on.
struct CodeApprovalCardView: View {
    let card: CodeApprovalCard
    /// This is the request waiting for an answer now (only then do the buttons show).
    let waiting: Bool
    /// The whole command has been on screen (always true for a request with no command).
    var commandRead = true
    /// Where the command block sits against the transcript's visible bounds, as it scrolls.
    var commandOnScreen: ((CodeOnScreen) -> Void)?
    let answer: (Bool) -> Void

    init(card: CodeApprovalCard, waiting: Bool, commandRead: Bool = true,
         commandOnScreen: ((CodeOnScreen) -> Void)? = nil, answer: @escaping (Bool) -> Void) {
        self.card = card
        self.waiting = waiting
        self.commandRead = commandRead
        self.commandOnScreen = commandOnScreen
        self.answer = answer
    }

    /// Whether Allow is on: the request waits, and its whole command has been on screen.
    var allowEnabled: Bool { waiting && card.decision == nil && commandRead }

    var title: String {
        switch card.request.kind {
        case .shell: AppLocalized("Allow Senko to run this command?")
        case .deleteFile(let path): AppLocalized("Allow Senko to delete \(CodeVisibleText.plain(path))?")
        case .buildMachine(_, let label): AppLocalized("Allow Senko to use \(CodeVisibleText.plain(label))?")
        }
    }

    /// The command as the card shows it: what runs, every hidden character escaped (`CodeVisibleText`).
    static func shown(_ request: CodeApprovalRequest) -> String { CodeVisibleText.plain(request.detail) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                Text(verbatim: title)
                    .codeVisibleLTR()
                    .senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if waiting, card.decision == nil, !commandRead {
                Label(AppLocalized("Scroll to read the whole command."), systemImage: "arrow.down")
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.approve.more")
            }
            if case .shell(let risks) = card.request.kind {
                command
                ForEach(Array(risks.enumerated()), id: \.offset) { index, risk in
                    Text(verbatim: risk.explanation)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.approve.risk.\(index)")
                }
            }
            if let decision = card.decision {
                Label { Text(verbatim: decision ? AppLocalized("Allowed (approval)") : AppLocalized("Denied")) }
                    icon: { Image(systemName: decision ? "checkmark.circle" : "xmark.circle") }
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.secondary)
                    .accessibilityIdentifier("code.approve.decision")
            } else if waiting {
                CodeCardFlow {
                    CodeCardButton(action: .approveDeny) { answer(false) }
                    CodeCardButton(action: .approveAllow, primary: true) { answer(true) }
                        .disabled(!commandRead)
                }
            } else {
                Text(verbatim: AppLocalized("Waiting for an earlier request"))
                    .senkoType(.footnote)
                    .foregroundStyle(SenkoColor.secondary)
            }
        }
        .codeCardSurface(accent: waiting && card.decision == nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.approval")
    }

    /// The command exactly as it will run, whole and left to right, hidden characters escaped; long lines wrap (a line
    /// break shows as `↵`, so a wrap never reads as one).
    private var command: some View {
        Text(CodeVisibleText.attributed(card.request.detail))
            // style: exception (Markdown and code: the command exactly as it will run, in a fixed-width face)
            .font(.system(.footnote, design: .monospaced))
            .foregroundStyle(SenkoColor.ink)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .background {
                if let commandOnScreen { CodeScreenProbe(report: commandOnScreen) }
            }
            .accessibilityLabel(Text(verbatim: Self.shown(card.request)))
            .codeVisibleLTR()
            .accessibilityIdentifier("code.approve.detail")
    }
}

/// On the phone, while Senko waits for an answer and another tab (Code, Files, Search, Git, Run) is on screen: a bar
/// over the tool strip that says so and takes the person to the request's card in Senko's panel. Android twin:
/// code/senko/cards/CodeApprovalBanner.kt.
// style: exception (Style composition: senkoCard(accent:) with SenkoMark, Style type and a CodeCardButton; its spacing is on SenkoSpace)
struct CodeApprovalBanner: View {
    let request: CodeApprovalRequest
    let show: () -> Void

    var body: some View {
        HStack(spacing: SenkoSpace.s10) {
            SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(verbatim: AppLocalized("Senko is waiting for your answer"))
                    .senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                // Its start and its end, hidden characters escaped (the card shows all of it).
                Text(CodeVisibleText.attributed(request.detail))
                    .senkoMono(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .codeVisibleLTR()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CodeCardButton(action: .bannerShow, primary: true, perform: show)
        }
        .padding(.horizontal, SenkoSpace.s14).padding(.vertical, SenkoSpace.s8)
        .senkoCard(accent: true)
        .padding(.horizontal, SenkoSpace.s12).padding(.top, SenkoSpace.s6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.approve.banner")
    }
}
