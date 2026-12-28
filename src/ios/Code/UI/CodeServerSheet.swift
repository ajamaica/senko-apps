import SwiftUI
import UIKit

/// The status line's language-server chip (`code.status.server`): the server, the machine and its state for the
/// active file's language, with an icon per state; "No language server" for a language without one. A tap opens the
/// server sheet; nothing else happens. Android twin: code/ui/CodeServerStatusChip.kt.
// style: exception (Style composition: one SenkoChip in its status form; draws no control look of its own)
struct CodeServerStatusChip: View {
    let status: CodeServerStatus
    let open: () -> Void
    /// Only the icon (a narrow status line); VoiceOver still reads the whole chip.
    var compact = false

    var body: some View {
        let shown = CodeServerMessages.chip(status)
        SenkoChip(status: Text(verbatim: shown.text), systemImage: shown.symbol, showsLabel: !compact, action: open)
            .accessibilityLabel(Text(verbatim: AppLocalized("Language server: \(shown.text)")))
            .accessibilityIdentifier("code.status.server")
    }
}

/// The language-server sheet (`code.server.*`), opened only by the person's tap on the chip or the palette row:
/// - which build machine runs this language's server (app data; choosing one starts nothing);
/// - the server's state, with Stop, Sync and restart… and Show log;
/// - Start on this machine… (or Start again…), which shows the start card (`CodeServerStartCard`): only then is the
///   machine asked how the server would start, and only the card's own button starts it;
/// - the log, on request, as the server's plain text with Copy;
/// - the device's fallback: word completion and the outline work without a server.
/// Its ✕ goes to iPhone Duo's side rail while that shows (`SenkoSheetScaffold`). Android twin: code/ui/CodeServerSheet.kt.
struct CodeServerSheet: View {
    let service: CodeLanguageService
    let language: String
    /// Opens the outline (the sheet closes first).
    let outline: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var card: CodeServerStartCard?
    @State private var log: String?
    @State private var logCopies = 0
    @State private var hostKey: CodeServerHostKeyItem?
    /// A new card comes to the top of the sheet.
    @State private var revealCard: String?

    private var row: CodeLspServerRow? { service.row(forLanguage: language) }
    private var languageName: String { CodeStatusLine.languageName(language) }

    var body: some View {
        SenkoSheetScaffold(title: "Language server", closeID: "code.server.close", close: { dismiss() }, reveal: revealCard) {
            if let row {
                header(row)
                machines(row)
                status(row)
                if let card {
                    CodeServerStartCardView(card: card) { question in hostKey = CodeServerHostKeyItem(question: question, card: card) }
                        .id(card.id)
                }
                if let log { logView(log) }
            } else {
                Text(verbatim: AppLocalized("No language server for \(languageName)"))
                    .senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .accessibilityIdentifier("code.server.none")
            }
            fallback
        } footer: {
            Button { dismiss() } label: {
                Label(CodeServerAction.done.title, systemImage: CodeServerAction.done.symbol).frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.secondary))
            .accessibilityIdentifier(CodeServerAction.done.id)
        }
        .onChange(of: card?.id) { _, id in revealCard = id }
        .onChange(of: card?.phase) { _, phase in
            // A started card's work is done (the state line follows the server); a declined one just goes.
            switch phase {
            case .declined?, .started?: card = nil
            default: break
            }
        }
        .codeServerHostKeySheet($hostKey)
        .accessibilityIdentifier("code.server.sheet")
    }

    // MARK: Parts

    private func header(_ row: CodeLspServerRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: row.displayName)
                .senkoType(.headline).foregroundStyle(SenkoColor.ink)
                .accessibilityIdentifier("code.server.name")
            Text(verbatim: AppLocalized("For \(languageName) files in this project."))
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        }
    }

    @ViewBuilder private func machines(_ row: CodeLspServerRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: AppLocalized("Runs on"))
                .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
            let list = service.machines
            if list.isEmpty {
                Text(verbatim: AppLocalized("Add a build machine in Settings › Build machines to use \(row.displayName)."))
                    .senkoType(.body).foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.server.noMachines")
            } else {
                let chosen = service.machine(forLanguage: language)?.id
                ForEach(Array(list.enumerated()), id: \.element.id) { index, machine in
                    choice(title: CodeVisibleText.plain(machine.name), detail: machine.address, chosen: chosen == machine.id,
                           id: "code.server.machine.\(index)") { pick(machine.id) }
                }
                choice(title: AppLocalized("None: suggested words only"), detail: nil, chosen: chosen == nil,
                       id: "code.server.machine.none") { pick(nil) }
                Text(verbatim: AppLocalized("Choosing a machine starts nothing. You start the server here, each time you open the project."))
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choice(title: String, detail: String?, chosen: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(chosen ? SenkoColor.ember : SenkoColor.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    if let detail {
                        Text(verbatim: CodeVisibleText.plain(detail)).senkoMono(.footnote)
                            .foregroundStyle(SenkoColor.secondary).codeVisibleLTR()
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(chosen ? SenkoColor.ember : SenkoColor.line, lineWidth: SenkoBorder.regular))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func pick(_ machine: UUID?) {
        guard service.machine(forLanguage: language)?.id != machine || (machine == nil && service.hosts[language] != nil) else { return }
        // A card for the old machine goes; the new choice starts nothing.
        if card?.phase != .starting { card = nil }
        service.choose(machine, forLanguage: language)
    }

    @ViewBuilder private func status(_ row: CodeLspServerRow) -> some View {
        let status = service.status(forLanguage: language)
        let shown = CodeServerMessages.chip(status)
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: shown.text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: shown.symbol) }
                .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                .accessibilityIdentifier("code.server.state")
            if case .stopped(_, let machine, let stop, let host) = status {
                Text(verbatim: CodeServerMessages.stopped(stop, host: host, machine: machine))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.server.stopReason")
            }
            if case .running(_, _, .indexing(let title, _)) = status, !title.isEmpty {
                // The server's own words: plain, hidden characters shown.
                Text(verbatim: CodeVisibleText.plain(title)).senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary).lineLimit(2)
            }
            Text(verbatim: AppLocalized("Senko’s and your saved changes reach the machine only when you start the server or tap Sync and restart."))
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            CodeCardFlow { buttons(row, status: status) }
        }
    }

    @ViewBuilder private func buttons(_ row: CodeLspServerRow, status: CodeServerStatus) -> some View {
        let client = service.client(ofServer: row.server)
        switch status {
        case .running:
            if let client {
                CodeServerButton(action: .stop) { service.stop(client: client.id); card = nil }
                if card == nil {
                    CodeServerButton(action: .restart) { card = service.restartCard(forLanguage: language) }
                }
                CodeServerButton(action: .showLog) { Task { log = await service.log(client: client.id) ?? "" } }
            }
        case .stopped:
            if card == nil, service.machine(forLanguage: language) != nil {
                CodeServerButton(action: .startAgain, primary: true) { card = service.startCard(forLanguage: language) }
            }
            if let client { CodeServerButton(action: .showLog) { Task { log = await service.log(client: client.id) ?? "" } } }
        case .notStarted:
            if card == nil {
                CodeServerButton(action: .setUp, primary: true) { card = service.startCard(forLanguage: language) }
            }
        case .notSetUp, .noServer:
            EmptyView()
        }
    }

    private func logView(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: AppLocalized("Log (language server)"))
                .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
            Text(verbatim: AppLocalized("The server’s own text, shown as it is."))
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            if text.isEmpty {
                Text(verbatim: AppLocalized("The log is empty.")).senkoType(.footnote)
                    .foregroundStyle(SenkoColor.ink).accessibilityIdentifier("code.server.log.empty")
            } else {
                CodeExactText(text, textStyle: .caption2, accessibilityID: "code.server.log.text")
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            }
            CodeCardFlow {
                // Copy only: the text is never opened, followed or handed on.
                CodeServerButton(action: .copyLog) {
                    UIPasteboard.general.string = text
                    logCopies += 1
                }
                .disabled(text.isEmpty)
                .senkoConfirms("Copied", count: logCopies)
            }
        }
    }

    private var fallback: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: AppLocalized("Suggested words and the outline work on this device, without a server."))
                .fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "iphone") }
                .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                .accessibilityIdentifier("code.server.fallback")
            CodeCardFlow {
                CodeServerButton(action: .outline) {
                    dismiss()
                    outline()
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }
}
