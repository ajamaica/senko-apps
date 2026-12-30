import SwiftUI

/// The one way a language server starts on a build machine: a card the host builds from what the machine answered
/// (`SE_LSP_PLAN`) and the person's own tap on its button. The server sheet shows it, and a conversation's start card is
/// this same component (Phase 4's card contract, `CodeActionCards`):
/// - Host-minted id per card; the model never names one.
/// - Planned only when the person opens the card (`open`, once per card, single-flight): planning connects to the
///   machine with the device key and runs the person's login shell there.
/// - The button acts once (single-flight per card) and only when: the card is `ready`; the tap carries the version that
///   was drawn; the whole command has been on screen, top first (`commandSeen`); that version has been laid out for at
///   least `CodeActionCards.armDelay` (re-armed after every change of what it shows); the machine is exactly as it was.
/// - Bound by value: the plan the card showed is the plan `SE_LSP_START` gets. `stale` (the plan no longer matches what
///   would run) plans again and shows the card again with a "this changed" notice; it never starts on its own.
/// - A card from an earlier session (`restored`) is inert until Check again plans it anew (the person's tap).
/// The plan (machine address, mirror, program, command, `PATH`) is for the person only: shown here in the exact-text
/// view, never logged, never given to Senko. Android twin: code/ui/CodeServerStartCard.kt.
@MainActor @Observable
final class CodeServerStartCard: Identifiable {
    enum Purpose: Equatable, Sendable {
        case start
        case syncRestart(client: UInt64)
    }

    enum Phase: Equatable, Sendable {
        /// Made, not opened yet: nothing asked of the machine.
        case idle
        case planning
        /// The plan is shown; the button waits for its gates.
        case ready
        /// The person's tap is being carried out.
        case starting
        case started(UInt64)
        case refused(CodeServerRefusal)
        /// From an earlier session: nothing acts until Check again.
        case restored
        /// Cancel: nothing happens.
        case declined
    }

    /// Host-minted, never the model's.
    let id: String
    private(set) var purpose: Purpose
    let server: String
    /// The server's product name (not translated).
    let serverName: String
    /// The machine as it was when the card was made (or re-made after a stale Sync and restart): an edit to it stops
    /// the card.
    private(set) var machine: BuildMachine
    /// The language whose server this is (the machine chosen for it is used when the card becomes a plain start).
    let language: String?

    private(set) var phase: Phase
    private(set) var planned: CodeServerPlanned?
    /// Goes up with each plan shown: a tap carries the version it was drawn from.
    private(set) var version = 0
    /// What it shows changed under the person (a stale start, Check again): it says so, and is read again.
    private(set) var changed = false
    /// The command's top, then its end, have been on screen for this version.
    private(set) var readTop = false
    private(set) var readEnd = false

    @ObservationIgnored private weak var service: CodeLanguageService?
    @ObservationIgnored private var laid: (version: Int, at: Duration)?
    @ObservationIgnored private var busy = false
    /// The command's end marker is inside the visible part now (geometry, whatever the version).
    @ObservationIgnored private var endVisible = false
    @ObservationIgnored private var topVisible = false
    @ObservationIgnored private var planning = false
    @ObservationIgnored private(set) var keyEpoch = 0
    /// A monotonic clock, and the wait after layout (fixed outside tests: the arm gate's knobs).
    @ObservationIgnored private(set) var monotonic: () -> Duration = { ContinuousClock.now - CodeServerStartCard.base }
    @ObservationIgnored private(set) var armDelay: Duration = CodeActionCards.armDelay
    #if DEBUG
    /// Tests: their own clock and wait.
    func useClockForTests(_ clock: @escaping () -> Duration, armDelay: Duration? = nil) {
        monotonic = clock
        if let armDelay { self.armDelay = armDelay }
    }
    #endif
    private static let base = ContinuousClock.now

    init(service: CodeLanguageService, purpose: Purpose, server: String, serverName: String, machine: BuildMachine,
         language: String? = nil, id: String = UUID().uuidString.lowercased(), restored: Bool = false) {
        self.language = language
        self.service = service
        self.purpose = purpose
        self.server = server
        self.serverName = serverName
        self.machine = machine
        self.id = id
        phase = restored ? .restored : .idle
    }

    // MARK: Opening (plans once)

    /// The person opened the card: the machine is asked how the server would start (`SE_LSP_PLAN`), once per card.
    func open() async {
        guard phase == .idle else { return }
        await plan(again: false)
    }

    /// Check again (the person's tap) on a restored or refused card: planned anew, shown as a new version.
    func checkAgain() async {
        switch phase {
        case .restored, .refused: await plan(again: version > 0)
        default: return
        }
    }

    private func plan(again: Bool) async {
        guard !planning, let service else { return }
        planning = true
        defer { planning = false }
        phase = .planning
        forgetMarkers()
        keyEpoch = BuildMachineStore.keyEpoch
        let outcome = await service.plan(server: server, machine: machine)
        // Cancel while the machine was asked sticks (final review M3).
        guard phase == .planning else { return }
        switch outcome {
        case .planned(let planned): show(planned, changed: again)
        case .refused(let refusal): phase = .refused(refusal)
        case .closed: phase = .declined
        }
    }

    private func show(_ planned: CodeServerPlanned, changed: Bool) {
        self.planned = planned
        version += 1
        self.changed = changed
        // Read again: only what is on screen from here on counts (a command wholly on screen now counts at once; the
        // one-second wait after layout still applies).
        readTop = topVisible
        readEnd = topVisible && endVisible
        phase = .ready
    }

    // MARK: The gates

    /// What the last plan's markers reported says nothing about the next plan's command: its own markers report anew.
    private func forgetMarkers() {
        topVisible = false
        endVisible = false
    }

    /// The card view laid out `version` (the first report of a version starts its wait).
    func laidOut(version: Int) {
        if laid?.version == version { return }
        laid = (version, monotonic())
    }

    /// `version` has been on screen for at least `armDelay`.
    func armed(version: Int) -> Bool {
        guard let laid, laid.version == version else { return false }
        return monotonic() - laid.at >= armDelay
    }

    /// The command's top or end came on screen while `version` showed: top first, then the end, counts as read.
    func commandSeen(top: Bool, end: Bool, version: Int) {
        guard version == self.version, phase == .ready else { return }
        if top, !readTop { readTop = true }
        if end, readTop, !readEnd { readEnd = true }
    }

    /// A marker's visibility changed (nil: no change for it). The end counts once it is on screen at or after the
    /// moment the top has been: so a command that fits counts whichever marker reports first, and an end seen only
    /// before the top ever was does not.
    func commandVisibility(top: Bool? = nil, end: Bool? = nil, version: Int) {
        if let end { endVisible = end }
        if let top { topVisible = top }
        guard version == self.version, phase == .ready else { return }
        if top == true, !readTop { readTop = true }
        if readTop, endVisible, !readEnd { readEnd = true }
    }

    /// The button would act for `version` now.
    func canStart(version: Int) -> Bool {
        phase == .ready && version == self.version && readEnd && armed(version: version) && !busy && service?.closed == false
    }

    // MARK: The person's taps

    /// Start, or Sync and restart: does exactly what the card shows, once.
    func start(version: Int) async {
        guard canStart(version: version), let service, let planned else { return }
        busy = true
        defer { busy = false }
        phase = .starting
        // The machine changed since the card was made: nothing starts.
        guard service.unchanged(machine) else { phase = .refused(.machineChanged); return }
        // A host key trusted or forgotten since the plan: what the card showed may no longer be what connects.
        if BuildMachineStore.keyEpoch != keyEpoch { return await replanAfterStale(service) }
        let outcome: CodeServerStartOutcome
        switch purpose {
        case .start: outcome = await service.start(server: server, machine: machine, plan: planned.plan, keyEpoch: keyEpoch)
        case .syncRestart(let client):
            outcome = await service.syncRestart(client: client, server: server, machine: machine, plan: planned.plan, keyEpoch: keyEpoch)
        }
        switch outcome {
        case .started(let client): phase = .started(client)
        case .stale:
            // After a stale Sync and restart its old server has stopped: what is left to offer is a plain start, on
            // the machine chosen for the language now.
            if case .syncRestart = purpose {
                purpose = .start
                if let language, let chosen = service.machine(forLanguage: language) { machine = chosen }
            }
            await replanAfterStale(service)
        case .refused(let refusal): phase = .refused(refusal)
        case .closed: phase = .declined
        }
    }

    /// The plan no longer matched: asked again, shown again (a new version, read again, re-armed); nothing starts.
    private func replanAfterStale(_ service: CodeLanguageService) async {
        phase = .planning
        forgetMarkers()
        keyEpoch = BuildMachineStore.keyEpoch
        let outcome = await service.plan(server: server, machine: machine)
        guard phase == .planning else { return }
        switch outcome {
        case .planned(let planned): show(planned, changed: true)
        case .refused(let refusal): phase = .refused(refusal)
        case .closed: phase = .declined
        }
    }

    /// Whether `question` is the key question this card is refused with now: the host-key sheet's Trust or Forget acts
    /// only on the key shown, and only while it is still the card's current answer (passed by value, compared here).
    func hostKeyQuestionIsCurrent(_ question: GitHostKeyQuestion) -> Bool {
        switch phase {
        case .refused(.hostKeyUnknown(let current?)), .refused(.hostKeyChanged(let current?)): current == question
        default: false
        }
    }

    /// Cancel: nothing happens (a working tap finishes first).
    func decline() {
        guard phase != .starting else { return }
        phase = .declined
    }
}

/// The start card as drawn: who and where, the whole command (exact text, never cut), a plain warning, What can run,
/// then Cancel and the action. The plan's text is the machine's: drawn through `CodeExactText` (hidden characters as
/// escapes, left to right), never as markdown or a link.
struct CodeServerStartCardView: View {
    let card: CodeServerStartCard
    /// In a conversation (Phase 5 Task 10, raised by a tool's `needsServer`): the card is not planned when it appears,
    /// only when the person taps Show how it would start; the command's read-to-end gate uses the transcript's visible
    /// bounds (`CodeScreenProbe`), since there is no scroll view of its own. A key refusal offers Check the key here
    /// too, through the same sheet as the server sheet's (`codeServerHostKeySheet`).
    var transcript = false
    /// Check the key (the host-key sheet), for a refusal about the machine's key.
    var checkKey: (GitHostKeyQuestion) -> Void = { _ in }
    /// Bumped when the wait after layout ends, so the button is drawn on again.
    @State private var armTick = 0
    @State private var showPath = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
        }
        .padding(SenkoSpace.s14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .senkoCard(accent: card.phase == .ready)
        .background { if transcript, card.phase == .ready { CodeScreenProbe(card: true, report: { _ in }) } }
        .task { if !transcript { await card.open() } }
        .task(id: card.version) {
            guard card.phase == .ready else { return }
            card.laidOut(version: card.version)
            try? await Task.sleep(for: card.armDelay + .milliseconds(50))
            armTick += 1
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.server.card")
    }

    private var title: String {
        let machine = CodeVisibleText.plain(card.machine.name)
        switch card.purpose {
        case .start: return AppLocalized("Start \(card.serverName) on \(machine)?")
        case .syncRestart: return AppLocalized("Sync and restart \(card.serverName) on \(machine)?")
        }
    }

    private var header: some View {
        Label {
            Text(verbatim: title)
                .senkoType(.body, emphasis: true)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "server.rack").foregroundStyle(SenkoColor.ember)
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("code.server.card.title")
    }

    @ViewBuilder private var content: some View {
        switch card.phase {
        case .idle where transcript:
            CodeCardFlow {
                CodeServerButton(action: .cancel) { card.decline() }
                CodeServerButton(action: .review, primary: true) { Task { await card.open() } }
            }
        case .idle, .planning:
            HStack(spacing: 8) {
                SenkoSpinner()
                Text(verbatim: AppLocalized("Asking \(CodeVisibleText.plain(card.machine.name)) how the server would start…"))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("code.server.card.planning")
            CodeCardFlow { CodeServerButton(action: .cancel) { card.decline() } }
        case .ready:
            if let planned = card.planned { ready(planned) }
        case .starting:
            HStack(spacing: 8) {
                SenkoSpinner()
                Text(verbatim: AppLocalized("Copying the project and starting the server…"))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
            .accessibilityIdentifier("code.server.card.starting")
        case .started:
            stateLine(AppLocalized("Started. The status line shows how it’s going."), symbol: "checkmark.circle", id: "code.server.card.started")
        case .refused(let refusal):
            refused(refusal)
        case .restored:
            stateLine(AppLocalized("This card is from an earlier session. Check again to see it as things are now."),
                      symbol: "clock.arrow.circlepath", id: "code.server.card.restored")
            CodeCardFlow {
                CodeServerButton(action: .cancel) { card.decline() }
                CodeServerButton(action: .checkAgain, primary: true) { Task { await card.checkAgain() } }
            }
        case .declined:
            EmptyView()
        }
    }

    // MARK: Ready

    @ViewBuilder private func ready(_ planned: CodeServerPlanned) -> some View {
        let version = card.version
        if card.changed {
            Label { Text(verbatim: AppLocalized("This changed: the machine answered differently. Review it again before you start.")) }
                icon: { Image(systemName: "exclamationmark.arrow.triangle.2.circlepath") }
                .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(SenkoColor.ember.opacity(0.12), in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                .accessibilityIdentifier("code.server.card.changed")
        }
        // The command first: it is what runs, and what must be read to the end.
        VStack(alignment: .leading, spacing: 8) {
            label(AppLocalized("Command"))
            if transcript {
                // The transcript's visible bounds: its top edge, then its bottom edge, inside counts as read. A new
                // probe per version, so a new plan's command is read anew.
                CodeExactText(planned.plan.command, textStyle: .footnote, accessibilityID: "code.server.card.command")
                    .background {
                        CodeScreenProbe(report: { card.commandVisibility(top: $0.top, end: $0.bottom, version: version) })
                            .id(version)
                    }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    CodeServerSeenMarker { card.commandVisibility(top: $0, version: version) }
                    CodeExactText(planned.plan.command, textStyle: .footnote, accessibilityID: "code.server.card.command")
                    CodeServerSeenMarker { card.commandVisibility(end: $0, version: version) }
                }
            }
            label(AppLocalized("Machine"))
            Text(verbatim: CodeVisibleText.plain(planned.plan.machineName))
                .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("code.server.card.machine")
            CodeExactText(planned.plan.destination, textStyle: .footnote, accessibilityID: "code.server.card.destination")
            label(AppLocalized("Folder on the machine"))
            CodeExactText(planned.plan.mirror, textStyle: .footnote, accessibilityID: "code.server.card.mirror")
            label(AppLocalized("Program"))
            CodeExactText(planned.plan.program, textStyle: .footnote, accessibilityID: "code.server.card.program")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .codeVisibleLTR()
        Text(verbatim: CodeServerMessages.warning(server: card.serverName, machine: card.machine.name, purpose: card.purpose))
            .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("code.server.card.warning")
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(CodeServerMessages.facts(planned.facts, restartLimit: planned.restartLimit), id: \.self) { line in
                    Label { Text(verbatim: line).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "circle.fill").senkoIcon(SenkoIconSize.small) }
                        .senkoType(.caption).foregroundStyle(SenkoColor.ink)
                }
                Button { showPath.toggle() } label: {
                    Label(showPath ? AppLocalized("Hide PATH") : AppLocalized("Show PATH"), systemImage: showPath ? "eye.slash" : "eye")
                }
                .senkoType(.caption, emphasis: true)
                .accessibilityIdentifier("code.server.card.showPath")
                if showPath {
                    CodeExactText(planned.plan.searchPath, textStyle: .caption1, accessibilityID: "code.server.card.path")
                }
            }
            .padding(.top, 6)
            .accessibilityIdentifier("code.server.card.whatCanRun.list")
        } label: {
            Label(AppLocalized("What can run"), systemImage: "info.circle")
                .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ink)
        }
        .tint(SenkoColor.ink)
        .accessibilityIdentifier("code.server.card.whatCanRun")
        if !card.readEnd {
            Label(AppLocalized("Scroll to read all of it."), systemImage: "arrow.down")
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                .accessibilityIdentifier("code.server.card.more")
        }
        CodeCardFlow {
            CodeServerButton(action: .cancel) { card.decline() }
            CodeServerButton(action: card.purpose == .start ? .start : .syncRestart, primary: true) {
                Task { await card.start(version: version) }
            }
            .disabled(!canStart)
        }
    }

    private var canStart: Bool { _ = armTick; return card.canStart(version: card.version) }

    // MARK: Refused

    @ViewBuilder private func refused(_ refusal: CodeServerRefusal) -> some View {
        Label {
            Text(verbatim: CodeServerMessages.refusal(refusal, server: card.server, serverName: card.serverName, machine: card.machine.name))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(SenkoColor.ember)
        }
        .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
        .accessibilityIdentifier("code.server.card.refused.\(refusal.code)")
        CodeCardFlow {
            CodeServerButton(action: .cancel) { card.decline() }
            switch refusal {
            case .hostKeyUnknown(let question?), .hostKeyChanged(let question?):
                // Check the key first; once the person has trusted (or forgotten) it, Check again asks the machine anew.
                CodeServerButton(action: .checkAgain) { Task { await card.checkAgain() } }
                CodeServerButton(action: .checkKey, primary: true) { checkKey(question) }
            case .machineChanged:
                EmptyView()
            default:
                CodeServerButton(action: .checkAgain, primary: true) { Task { await card.checkAgain() } }
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text)
            .senkoType(.caption, emphasis: true)
            .foregroundStyle(SenkoColor.secondary)
    }

    private func stateLine(_ text: String, symbol: String, id: String) -> some View {
        Label { Text(verbatim: text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }
            .senkoType(.footnote, emphasis: true)
            .foregroundStyle(SenkoColor.secondary)
            .accessibilityIdentifier(id)
    }
}

/// A start card's Check the key, the person's tap only: the card and the question it showed.
struct CodeServerHostKeyItem: Identifiable {
    let id = UUID()
    let question: GitHostKeyQuestion
    weak var card: CodeServerStartCard?
}

extension View {
    /// The machine's host-key sheet (Phase 4's `CodeHostKeySheet`: the fingerprint in the exact-text view, Trust or
    /// Forget saved key) for a start card's Check the key, in the server sheet and in the conversation alike. Trust pins
    /// exactly the key shown, for exactly its host and port, and only while the card is still refused with that same
    /// question (`hostKeyQuestionIsCurrent`); Forget likewise. Nothing plans or starts afterwards: the card's Check again
    /// is the person's next tap. Only a button the person tapped sets `item`; no tool reaches it.
    func codeServerHostKeySheet(_ item: Binding<CodeServerHostKeyItem?>) -> some View {
        sheet(item: item) { shown in
            CodeHostKeySheet(question: shown.question, subject: .machine, trust: { question in
                item.wrappedValue = nil
                guard case .unknown(let key) = question, question == shown.question,
                      shown.card?.hostKeyQuestionIsCurrent(question) == true else { return }
                BuildMachineStore.hostKeysChanged()
                try? await CodeBuildMachineEngine().trust(key)
            }, forget: { question in
                item.wrappedValue = nil
                guard case .changed(let host, let port, _, _) = question, question == shown.question,
                      shown.card?.hostKeyQuestionIsCurrent(question) == true else { return }
                BuildMachineStore.hostKeysChanged()
                try? await CodeBuildMachineEngine().forget(host: host, port: port)
            }, dismiss: { item.wrappedValue = nil })
        }
    }
}

/// A 1-point mark at the top or the end of the command: reports each time it comes into or goes out of the visible part
/// of the scroll view it is in (the sheet). It reports NOTHING outside a scroll view (`onScrollVisibilityChange` never
/// fires there), so a card shown elsewhere (a conversation's) must use `CodeScreenProbe` instead, or its Start never
/// comes on. The start card's read-to-end gate.
struct CodeServerSeenMarker: View {
    let visible: (Bool) -> Void

    var body: some View {
        Color.clear.frame(height: 1)
            .onScrollVisibilityChange(threshold: 0.5) { shown in visible(shown) }
            .accessibilityHidden(true)
    }
}

/// The language-server screens' buttons: icon, label and test id in one place (no text-only button).
enum CodeServerAction {
    case start, syncRestart, cancel, checkAgain, checkKey, stop, restart, showLog, copyLog, setUp, startAgain, outline, done
    /// A conversation's start card (Phase 5 Task 10): the person asks the machine how the server would start.
    case review

    var id: String {
        switch self {
        case .start: "code.server.card.start"
        case .syncRestart: "code.server.card.syncRestart"
        case .cancel: "code.server.card.cancel"
        case .checkAgain: "code.server.card.checkAgain"
        case .checkKey: "code.server.card.checkKey"
        case .stop: "code.server.stop"
        case .restart: "code.server.restart"
        case .showLog: "code.server.log"
        case .copyLog: "code.server.log.copy"
        case .setUp: "code.server.setUp"
        case .startAgain: "code.server.startAgain"
        case .outline: "code.server.outline"
        case .done: "code.server.done"
        case .review: "code.server.card.review"
        }
    }

    var symbol: String {
        switch self {
        case .start, .startAgain, .setUp: "play"
        case .syncRestart, .restart: "arrow.triangle.2.circlepath"
        case .cancel: "xmark"
        case .checkAgain: "arrow.clockwise"
        case .checkKey: "key"
        case .stop: "stop.circle"
        case .showLog: "doc.plaintext"
        case .copyLog: "doc.on.doc"
        case .outline: "list.bullet.indent"
        case .done: "checkmark"
        case .review: "eye"
        }
    }

    var title: String {
        switch self {
        case .start: AppLocalized("Start (language server)")
        case .syncRestart: AppLocalized("Sync and restart")
        case .cancel: AppLocalized("Cancel")
        case .checkAgain: AppLocalized("Check again")
        case .checkKey: AppLocalized("Check the key")
        case .stop: AppLocalized("Stop (language server)")
        case .restart: AppLocalized("Sync and restart…")
        case .showLog: AppLocalized("Show log")
        case .copyLog: AppLocalized("Copy log")
        case .setUp: AppLocalized("Start on this machine…")
        case .startAgain: AppLocalized("Start again…")
        case .outline: AppLocalized("Outline")
        case .done: AppLocalized("Done")
        case .review: AppLocalized("Show how it would start")
        }
    }
}

/// A language-server button: the compact Style action, as the cards'.
// style: exception (Style composition: one SenkoActionButtonStyle action; draws no control look of its own)
struct CodeServerButton: View {
    let action: CodeServerAction
    var primary = false
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Label { Text(verbatim: action.title).lineLimit(1) } icon: { Image(systemName: action.symbol) }
        }
        .buttonStyle(.senko(primary ? .primary : .secondary, size: .compact, fullWidth: false))
        .accessibilityIdentifier(action.id)
    }
}
