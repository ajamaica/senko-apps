import Foundation

/// The cards of one project's chat that do something only on the person's tap: commit, push, open a pull request, run
/// a command on a build machine (Phase 4 Task 10). A tool call (`git_commit`, `git_push`, `github_pr_create`,
/// `build_machine_run`) makes its card here from what is true now and waits; it never does the action. The action runs
/// in `confirm`, which only the card's own button calls, on the main actor, and only when every one of these holds:
/// the card is `ready`; its version is the one drawn (a rebuilt card's old buttons do nothing); it was built in this
/// process (`live`: a card read back from an earlier launch is `restored`, inert until Check again builds it anew); the
/// whole card has been on screen (`CodeApprovalScreen.read`, the same gate as Phase 3's approvals); no tap on it is being
/// carried out (`CodeCardStore.begin`). It then does exactly what the card shows: the values are read from the store at
/// the tap, re-checked against what is true now, and bound to the engine call by value (`expectTree`, `expectParents`,
/// `expect`). The model never names a card: it only causes one to be made, under the key the host minted for its call.
///
/// While the tool call waits, the person's answer (or what came of the action) is its result. When the agent's run ends
/// first (Stop, the app going to the background, the message ending, the 10-minute wait), the call answers "waiting"
/// and the card stays: a later tap is the person's own action, still for exactly what the card shows, and the model
/// hears what came of it in the next message's note (`noteLines`). Android twin: code/senko/CodeActionCards.kt.
@MainActor
final class CodeActionCards {
    static let timeout: Duration = .seconds(600)

    private weak var host: CodeEditorHost?
    private let clock: any Clock<Duration>
    /// The GitHub client cards use (tests stub its transport).
    var github: () -> GitHubClient = { CodeGitHub.client() }
    /// The person's build machines (tests give their own).
    var machines: () -> [BuildMachine] = { BuildMachineStore.shared.machines }
    /// Starts a build machine's run: the Run tab's controller (`CodeRunController.start`) when nil. Tests record it.
    var startRun: ((CodeRunCommand, CodeRunCommand.Target, @escaping (CodeRunRecord?) -> Void) -> UUID?)?
    /// The last output of the run a card started (the Run tab's).
    var runOutput: () -> Data

    /// How long a card's button stays off after its current content was laid out (fix round 2): a tap meant for what
    /// was there a moment ago never lands on what replaced it.
    static var armDelay: Duration {
        #if DEBUG
        // UI tests (`-codeCardArmDelay <seconds>`): a longer wait, so a screenshot can catch the button still off.
        if let value = ScriptedEditorChatProvider.launchValue("-codeCardArmDelay"), let seconds = Double(value), seconds >= 1 {
            return .milliseconds(Int(seconds * 1000))
        }
        #endif
        return .seconds(1)
    }
    /// A monotonic clock (tests set their own).
    var monotonic: () -> Duration = { let base = CodeActionCards.base; return ContinuousClock.now - base }
    private static let base = ContinuousClock.now
    /// When each card's current version was first laid out on screen.
    private var laid: [String: (version: Int, at: Duration)] = [:]

    /// The card view laid out `version` of card `key` (the first report of a version starts its wait).
    func laidOut(_ key: String, version: Int) {
        if laid[key]?.version == version { return }
        laid[key] = (version, monotonic())
    }

    /// Card `key`'s `version` has been on screen for at least `armDelay`.
    func armed(_ key: String, version: Int) -> Bool {
        guard let entry = laid[key], entry.version == version else { return false }
        return monotonic() - entry.at >= Self.armDelay
    }

    /// The tool calls waiting for their card, by card key.
    private var waiters: [String: CheckedContinuation<String, Never>] = [:]
    private var timers: [String: Task<Void, Never>] = [:]
    /// The version of each card built in this process.
    private(set) var live: [String: Int] = [:]
    /// What the person did with cards after their run ended, for the next message's note.
    private var later: [String] = []
    /// The lines the current message's note carries (moved from `later` when it began).
    private(set) var noteLines: [String] = []

    init(host: CodeEditorHost, clock: any Clock<Duration> = ContinuousClock()) {
        self.host = host
        self.clock = clock
        runOutput = { [weak host] in host?.workspace?.run?.outputTail ?? Data() }
    }

    // MARK: Making a card (the tool call)

    /// Makes the card `key` from `card` and waits for what the person does with it: the tool's answer.
    func propose(_ key: String, _ card: CodeActionCard) async -> String {
        guard let host else { return Self.unavailable }
        var card = card
        card.version = (host.cards.record(key)?.action?.version ?? 0) + 1
        card.state = card.state == .blocked ? .blocked : .ready
        host.cards.update(key, sessionID: host.chatSessionID) { $0.action = card }
        live[key] = card.version
        guard card.state == .ready else {
            // Nothing to wait for: the card offers only Dismiss.
            return Self.answer(["status": "blocked", "reason": Self.blockedReason(card)])
        }
        guard !Task.isCancelled else { return Self.waitingAnswer }
        let clock = clock
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters[key] = continuation
                let wait = clock.codeDeadline(after: Self.timeout)
                timers[key] = Task { [weak self] in
                    do { try await wait() } catch { return }
                    self?.answerTool(key, Self.waitingAnswer)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.answerTool(key, Self.waitingAnswer) }
        }
    }

    /// The agent's run ended (Stop, the chat letting go, the message ending): every waiting call answers "waiting"; the
    /// cards stay for the person.
    func runEnded() {
        for key in Array(waiters.keys) { answerTool(key, Self.waitingAnswer) }
    }

    /// A new message begins: what the person did with cards since the last one goes in its note.
    func beginMessage() {
        noteLines = later
        later = []
    }

    /// Whether a tool call waits for card `key`.
    func isWaiting(_ key: String) -> Bool { waiters[key] != nil }

    // MARK: The person's taps

    /// The card's main button (Commit, Push, Open pull request, Run once). Does nothing unless every gate in the type's
    /// note holds.
    func confirm(_ key: String, version: Int) async {
        guard let host, !host.isClosed, host.session.isOpen, let card = host.cards.record(key)?.action,
              card.state == .ready, card.version == version, live[key] == version,
              host.approvalScreen.read.contains(CodeActionCard.readKey(key, version: version)),
              armed(key, version: version), host.cards.begin(key) else { return }
        defer { host.cards.end(key) }
        let afterRun = waiters[key] == nil
        set(key) { $0.state = .working; $0.note = nil; $0.afterRun = afterRun }
        switch card.kind {
        case .commit: await CodeGitTools(host: host).commit(key, card)
        case .push: await CodeGitTools(host: host).push(key, card)
        case .pullRequest: await CodeGitHubTools(host: host).open(key, card)
        case .machineRun: CodeRunTools(host: host).run(key, card)
        }
    }

    /// Cancel or Don't run: the person said no. Single-shot like `confirm` (a stale or restored card does nothing).
    func decline(_ key: String, version: Int) {
        guard let host, let card = host.cards.record(key)?.action, card.state == .ready || card.state == .restored,
              card.version == version, !host.cards.busy.contains(key) else { return }
        set(key) { $0.state = .declined; $0.note = nil }
        finished(key, kind: card.kind, Self.answer(["status": "declined", "message": Self.declinedText]),
                 later: "The person declined your \(Self.noun(card.kind)) card.")
    }

    /// Check what will be sent on a push card (the person's tap): asks the remote (`CodeGitTools.checkPush`). The same
    /// gates as `confirm` but the read-to-end one (the card shows nothing of what goes yet).
    func checkPush(_ key: String, version: Int) async {
        guard let host, !host.isClosed, host.session.isOpen, let card = host.cards.record(key)?.action, card.kind == .push,
              card.state == .ready, card.version == version, live[key] == version, armed(key, version: version),
              host.cards.begin(key) else { return }
        defer { host.cards.end(key) }
        await CodeGitTools(host: host).checkPush(key, card)
    }

    /// Discard outside merge state on a commit card over a merge started outside Senko (the person's tap; no tool
    /// reaches it): the engine clears that state, and the card is built again as an ordinary commit.
    func discardOutsideMerge(_ key: String, version: Int) async {
        guard let host, !host.isClosed, host.session.isOpen, let card = host.cards.record(key)?.action, card.kind == .commit,
              card.state == .blocked, card.outsideMerge == true, card.version == version, live[key] == version,
              armed(key, version: version), host.cards.begin(key) else { return }
        defer { host.cards.end(key) }
        await CodeGitTools(host: host).discardOutsideMerge(key, card)
    }

    /// Changes card `key` and gives it a new version (what it shows grew: it is read again before its button acts).
    func advance(_ key: String, _ change: (inout CodeActionCard) -> Void) {
        guard let version = host?.cards.record(key)?.action?.version else { return }
        set(key) {
            change(&$0)
            $0.version = version + 1
            if $0.kind == .push { $0.changed = .commits }
        }
        live[key] = version + 1
    }

    /// Dismiss on a blocked card: it closes; nothing else happens.
    func dismiss(_ key: String, version: Int) {
        guard let host, let card = host.cards.record(key)?.action, card.state == .blocked, card.version == version else { return }
        set(key) { $0.state = .declined; $0.note = nil }
    }

    /// Check again on a card from an earlier launch, or one whose shown values changed: built anew from what is true
    /// now (a new version, to be read whole again). A card that can't be built again becomes blocked.
    func refresh(_ key: String, version: Int) async {
        guard let host, let card = host.cards.record(key)?.action, card.version == version,
              card.state == .restored || card.state == .ready, host.cards.begin(key) else { return }
        defer { host.cards.end(key) }
        await rebuild(key, card, note: nil)
    }

    // MARK: For the tools

    /// Changes card `key` in the store.
    func set(_ key: String, _ change: (inout CodeActionCard) -> Void) {
        host?.cards.update(key, sessionID: nil) { record in
            guard var card = record.action else { return }
            change(&card)
            record.action = card
        }
    }

    /// The card is built again from what is true now (the values it showed changed under it): a new version, read again.
    func rebuild(_ key: String, _ card: CodeActionCard, note: String?) async {
        guard let host else { return }
        let built: CodeActionCard
        switch card.kind {
        case .commit: built = await CodeGitTools(host: host).rebuildCommit(card)
        case .push: built = await CodeGitTools(host: host).rebuildPush(card)
        case .pullRequest: built = await CodeGitHubTools(host: host).rebuildPullRequest(card)
        case .machineRun: built = CodeRunTools(host: host).rebuildRun(card)
        }
        let version = (host.cards.record(key)?.action?.version ?? card.version) + 1
        set(key) { current in
            current = built
            current.version = version
            current.changed = .of(built.kind)
            if current.state != .blocked { current.state = .ready }
            if let note, current.note == nil { current.note = note }
        }
        live[key] = version
        // Built again as blocked (nothing it could do now): the call that waits for it hears so at once, as when a card
        // is proposed blocked, instead of waiting for a tap that can't come.
        if built.state == .blocked, waiters[key] != nil {
            answerTool(key, Self.answer(["status": "blocked", "reason": Self.blockedReason(built)]))
        }
    }

    /// The tapped action ended: the card shows `state`, and the call (or the next message) hears `answer`.
    func ended(_ key: String, state: CodeActionCard.State, note: String? = nil, result: String? = nil, answer: String,
               later line: String) {
        guard let card = host?.cards.record(key)?.action else { return }
        set(key) {
            $0.state = state
            $0.note = note
            if let result { $0.result = result }
        }
        finished(key, kind: card.kind, answer, later: line)
    }

    private func finished(_ key: String, kind: CodeActionCard.Kind, _ answer: String, later line: String) {
        if waiters[key] != nil { answerTool(key, answer) } else { later.append(line) }
    }

    private func answerTool(_ key: String, _ text: String) {
        timers.removeValue(forKey: key)?.cancel()
        waiters.removeValue(forKey: key)?.resume(returning: text)
    }

    // MARK: Model-only text (English: only the model reads it)

    // l10n-ok: everything below is model-only text.
    static let unavailable = "{\"status\":\"unavailable\",\"message\":\"The project isn't open. Ask the user to open it.\"}"
    static let declinedText = "The person declined. Don't try another way."
    static let waitingAnswer = answer(["status": "waiting", "message":
        "The person hasn't answered yet. The card stays on screen for them; don't propose it again. A later message says what they chose."])

    static func noun(_ kind: CodeActionCard.Kind) -> String {
        switch kind {
        case .commit: "commit"
        case .push: "push"
        case .pullRequest: "pull request"
        case .machineRun: "build machine"
        }
    }

    static func blockedReason(_ card: CodeActionCard) -> String {
        switch card.kind {
        case .pullRequest: "the branch isn't on GitHub at its local commit; push it first (git_push), then try again"
        case .commit where card.outsideMerge == true:
            "a merge was started outside Senko (.git/MERGE_HEAD without Senko's own pull); its parents are never used. The person can discard that state on the card, which then commits normally"
        case .machineRun: "the build machine changed or was removed"
        default: "it can't be done as things are now"
        }
    }

    /// `values` as one line of JSON, keys sorted.
    static func answer(_ values: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "{\"status\":\"failed\"}" }
        return text
    }
}
