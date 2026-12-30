import SwiftUI

/// A card for something only the person's tap does (`CodeActionCard`): what it will do, whole, then Cancel (or Don't
/// run) and the action. Every value from the model, the repository, GitHub or a machine (message, title, body, branch,
/// paths, URL, command, names) is drawn as plain text with hidden characters escaped, left to right, never as markdown
/// or a link; ids, the URL, branches and the command wrap by character (`CodeExactText`) and are never cut short. The
/// title, labels and buttons are the host's own words, so nothing in the content can make the card look approved or
/// hide what it does. Its main button stays off until the whole card has been on screen, top first (as Phase 3's
/// approval card); Cancel is always on. Android twin: code/senko/cards/CodeActionCard.kt.
struct CodeActionCardView: View {
    let host: CodeEditorHost
    let cardID: String
    let card: CodeActionCard
    /// A DEBUG fixture: drawn as it is, nothing acts.
    var inert = false
    /// The tool row the card is drawn in (measured again when the card's height changes).
    var rowID: String? = nil
    @State private var editing = false
    /// Bumped when the wait after layout ends, so the buttons are drawn on again.
    @State private var armTick = 0
    @State private var pullRequest = false

    private var readKey: String { CodeActionCard.readKey(cardID, version: card.version) }
    private var live: Bool { !inert && card.state == .ready }
    private var wholeRead: Bool { host.approvalScreen.read.contains(readKey) }
    /// This version has been laid out for `CodeActionCards.armDelay` (fix round 2).
    private var armed: Bool { _ = armTick; return !inert && host.actionCards.armed(cardID, version: card.version) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if live, !wholeRead {
                Label(AppLocalized("Scroll to read all of it."), systemImage: "arrow.down")
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.card.action.more")
            }
            if let changed = card.changed, card.state == .ready || card.state == .blocked {
                Label { Text(verbatim: changed.text) } icon: { Image(systemName: "exclamationmark.arrow.triangle.2.circlepath") }
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SenkoColor.ember.opacity(0.12), in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                    .accessibilityIdentifier("code.card.action.changed")
            }
            details
                .background {
                    // A new one per version, so what it measured of the last version never counts for this one.
                    if live { CodeScreenProbe(report: { host.approvalCommand(readKey, at: $0) }).id(readKey) }
                }
            if let note = card.note {
                Label { Text(verbatim: note) } icon: { Image(systemName: "info.circle") }
                    .senkoType(.footnote)
                    .foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.card.action.note")
            }
            footer
        }
        .codeCardSurface(accent: live)
        // Each version's layout starts its wait; the buttons come on when it ends (a tap meant for what was there a
        // moment ago never lands on what replaced it).
        .task(id: card.version) {
            guard !inert, card.state == .ready || card.state == .blocked else { return }
            host.actionCards.laidOut(cardID, version: card.version)
            try? await Task.sleep(for: CodeActionCards.armDelay + .milliseconds(50))
            armTick += 1
        }
        .background {
            if live {
                CodeScreenProbe(card: true, reveal: !host.approvalScreen.revealed.contains(readKey), report: { _ in },
                                revealed: { _ = host.approvalScreen.revealed.insert(readKey) })
            }
        }
        .codeCardResizes(rowID ?? cardID, on: CardShape(card: card, editing: editing, read: wholeRead))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.\(Self.family(card.kind))")
        .background {
            Color.clear.frame(width: 0, height: 0)
                .sheet(isPresented: $pullRequest) {
                    if let model = host.pullRequestModel() { CodePullRequestSheet(model: model) }
                }
        }
    }

    static func family(_ kind: CodeActionCard.Kind) -> String {
        switch kind {
        case .commit: "commit"
        case .push: "push"
        case .pullRequest: "pr"
        case .machineRun: "machine"
        }
    }

    // MARK: Header

    private var title: String {
        switch (card.kind, card.state) {
        case (.commit, .done): AppLocalized("Committed (git)")
        case (.push, .done): AppLocalized("Pushed (git)")
        case (.pullRequest, .done): AppLocalized("Pull request opened")
        case (.machineRun, .done), (.machineRun, .working): AppLocalized("Running on the build machine")
        case (.commit, _): card.commit?.isMerge == true ? AppLocalized("Senko wants to make this merge commit") : AppLocalized("Senko wants to make this commit")
        case (.push, _): AppLocalized("Senko wants to push")
        case (.pullRequest, _): AppLocalized("Senko wants to open a pull request")
        case (.machineRun, _): AppLocalized("Senko wants to run this on a build machine")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            Text(verbatim: title)
                .senkoType(.body, emphasis: true)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("code.card.action.title")
        }
    }

    // MARK: What it does

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch card.kind {
            case .commit: if let plan = card.commit { commitDetails(plan) }
            case .push: if let plan = card.push { pushDetails(plan) }
            case .pullRequest: if let plan = card.pullRequest { pullRequestDetails(plan) }
            case .machineRun: if let plan = card.machineRun { machineDetails(plan) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .codeVisibleLTR()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.action.detail")
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text)
            .senkoType(.caption, emphasis: true)
            .foregroundStyle(SenkoColor.secondary)
    }

    /// A value compared glyph by glyph: an id, a branch, a URL, a command.
    private func exact(_ value: String, id: String) -> some View {
        CodeExactText(value, textStyle: .footnote, accessibilityID: id)
    }

    /// Free text (a message, a body): every hidden character escaped, line breaks shown, whole.
    private func prose(_ value: String, id: String) -> some View {
        Text(CodeVisibleText.attributed(value))
            .senkoMono(.footnote)
            .foregroundStyle(SenkoColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(Text(verbatim: CodeVisibleText.plain(value)))
            .accessibilityIdentifier(id)
    }

    @ViewBuilder private func commitDetails(_ plan: CodeActionCard.Commit) -> some View {
        label(AppLocalized("Message (commit)"))
        if editing, live {
            TextField(AppLocalized("Message (commit)"), text: Binding(get: { host.cards.record(cardID)?.action?.commit?.message ?? plan.message },
                                                                      set: { text in host.actionCards.set(cardID) { $0.commit?.message = text } }),
                      axis: .vertical)
                .senkoMono(.footnote)
                .lineLimit(2...10)
                .accessibilityIdentifier("code.card.commit.messageField")
        } else {
            prose(plan.message, id: "code.card.commit.message")
        }
        label(AppLocalized("Branch (git)"))
        exact(plan.branch ?? AppLocalized("Detached HEAD"), id: "code.card.commit.branch")
        label(AppLocalized("Author (commit)"))
        Text(verbatim: CodeVisibleText.plain("\(plan.author.name) <\(plan.author.email)>"))
            .senkoMono(.footnote).foregroundStyle(SenkoColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("code.card.commit.author")
        if card.outsideMerge != true { commitShape(plan) }
    }

    /// The commit's parents, tree and files (never shown over a merge started outside Senko: none of it would be true).
    @ViewBuilder private func commitShape(_ plan: CodeActionCard.Commit) -> some View {
        label(plan.isMerge ? AppLocalized("Parents (merge commit)") : AppLocalized("Parent (commit)"))
        if plan.parents.isEmpty {
            Text(verbatim: AppLocalized("None: the first commit")).senkoType(.footnote).foregroundStyle(SenkoColor.ink)
        }
        ForEach(Array(plan.parents.enumerated()), id: \.offset) { index, parent in
            exact(parent, id: "code.card.commit.parent.\(index)")
        }
        label(AppLocalized("Tree (git)"))
        exact(plan.tree, id: "code.card.commit.tree")
        label(AppLocalized("Files: \(plan.files.count)"))
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(plan.files.enumerated()), id: \.offset) { _, file in
                Text(verbatim: Self.changeLetter(file.change) + "  " + CodeVisibleText.plain(file.path))
                    .senkoMono(.footnote).foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if plan.filesTruncated {
                Text(verbatim: AppLocalized("And more files")).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.card.commit.files")
    }

    static func changeLetter(_ change: GitChange) -> String {
        switch change {
        case .added, .untracked: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .typechange: "T"
        case .modified, .none: "M"
        }
    }

    @ViewBuilder private func pushDetails(_ plan: CodeActionCard.Push) -> some View {
        label(AppLocalized("Remote (git)"))
        exact(plan.remoteName, id: "code.card.push.remote")
        exact(Self.shownURL(plan.url), id: "code.card.push.url")
        label(AppLocalized("Branch (git)"))
        exact(plan.branch, id: "code.card.push.branch")
        label(AppLocalized("Commit to push (git)"))
        exact(plan.head, id: "code.card.push.head")
        if let check = card.pushCheck {
            checkDetails(check)
        } else {
            Text(verbatim: AppLocalized("Senko asks the remote what it has before anything is pushed."))
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("code.card.push.unchecked")
        }
    }

    /// What the remote answered: the commits that go (from the remote's branch to the head), or why none can.
    @ViewBuilder private func checkDetails(_ check: CodeActionCard.PushCheck) -> some View {
        label(AppLocalized("Remote’s branch (git)"))
        exact(check.remoteOid ?? AppLocalized("New branch on the remote"), id: "code.card.push.remoteOid")
        switch check.state {
        case "new", "ahead":
            Text(verbatim: check.state == "new" ? AppLocalized("A new branch on the remote: all of these commits are sent.")
                 : AppLocalized("These commits are sent."))
                .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            label(AppLocalized("Commits: \(check.count)"))
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(check.commits.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: String(line.oid.prefix(12)) + "  " + CodeVisibleText.plain(line.summary))
                        .senkoMono(.footnote).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let more = check.count - check.commits.count
                if more > 0 || !check.countExact {
                    Text(verbatim: check.countExact ? AppLocalized("More commits not listed: \(max(more, 1))")
                         : AppLocalized("More commits not listed: at least \(max(more, 1))"))
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        .accessibilityIdentifier("code.card.push.more")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("code.card.push.commits")
        case "upToDate":
            Text(verbatim: AppLocalized("Nothing to push.")).senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                .accessibilityIdentifier("code.card.push.upToDate")
        default:
            Text(verbatim: CodeGitMessages.message(CodeGitError(code: "rejected")))
                .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("code.card.push.diverged")
        }
    }

    /// The stored URL as the card shows it: whole, with any user part left out (the engine refuses one anyway).
    static func shownURL(_ url: String) -> String {
        guard var components = URLComponents(string: url), components.scheme != nil, url.contains("://") else { return url }
        components.user = nil
        components.password = nil
        return components.string ?? url
    }

    @ViewBuilder private func pullRequestDetails(_ plan: CodeActionCard.PullRequest) -> some View {
        label(AppLocalized("Repository"))
        exact("github.com/\(plan.owner)/\(plan.repo)", id: "code.card.pr.repo")
        label(AppLocalized("From (branch)"))
        exact(plan.head, id: "code.card.pr.head")
        exact(plan.headOid, id: "code.card.pr.headOid")
        label(AppLocalized("Into (branch)"))
        if editing, live, plan.bases.count > 1 {
            Picker(selection: Binding(get: { host.cards.record(cardID)?.action?.pullRequest?.base ?? plan.base },
                                      set: { base in host.actionCards.set(cardID) { $0.pullRequest?.base = base } })) {
                ForEach(plan.bases, id: \.self) { Text(verbatim: CodeVisibleText.plain($0)).tag($0) }
            } label: { Text(verbatim: AppLocalized("Into (branch)")) }
                .pickerStyle(.menu)
                .accessibilityIdentifier("code.card.pr.basePicker")
        } else {
            exact(plan.base, id: "code.card.pr.base")
        }
        label(AppLocalized("Title (pull request)"))
        if editing, live {
            TextField(AppLocalized("Title (pull request)"), text: Binding(get: { host.cards.record(cardID)?.action?.pullRequest?.title ?? plan.title },
                                                                          set: { text in host.actionCards.set(cardID) { $0.pullRequest?.title = text } }))
                .senkoMono(.footnote)
                .accessibilityIdentifier("code.card.pr.titleField")
        } else {
            prose(plan.title, id: "code.card.pr.title")
        }
        label(AppLocalized("Description (pull request)"))
        if editing, live {
            TextField(AppLocalized("Description (pull request)"), text: Binding(get: { host.cards.record(cardID)?.action?.pullRequest?.body ?? plan.body },
                                                                                set: { text in host.actionCards.set(cardID) { $0.pullRequest?.body = text } }),
                      axis: .vertical)
                .senkoMono(.footnote)
                .lineLimit(3...12)
                .accessibilityIdentifier("code.card.pr.bodyField")
        } else {
            prose(plan.body.isEmpty ? " " : plan.body, id: "code.card.pr.body")
        }
    }

    @ViewBuilder private func machineDetails(_ plan: CodeActionCard.MachineRun) -> some View {
        label(AppLocalized("Machine"))
        Text(verbatim: CodeVisibleText.plain(plan.name))
            .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("code.card.machine.name")
        exact(plan.address, id: "code.card.machine.address")
        label(AppLocalized("Work folder"))
        exact(plan.workFolder, id: "code.card.machine.folder")
        label(AppLocalized("Command"))
        exact(plan.command, id: "code.card.machine.command")
        Text(verbatim: AppLocalized("It runs the project’s code with your account on that machine."))
            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Buttons and state

    @ViewBuilder private var footer: some View {
        switch card.state {
        case .ready:
            CodeCardFlow {
                CodeCardButton(action: declineAction) { host.actionCards.decline(cardID, version: card.version) }
                    .disabled(inert)
                if card.kind == .commit || card.kind == .pullRequest {
                    CodeCardButton(action: .actionEdit) { editing.toggle() }.disabled(inert)
                }
                if card.kind == .push, card.pushCheck == nil {
                    // First step: nothing of what goes is known yet; the person asks the remote.
                    CodeCardButton(action: .pushCheck, primary: true) {
                        let (key, version) = (cardID, card.version)
                        Task { await host.actionCards.checkPush(key, version: version) }
                    }
                    .disabled(inert || !armed)
                } else if card.kind != .push || card.pushCheck?.allowsPush == true {
                    CodeCardButton(action: confirmAction, primary: true) {
                        let (key, version) = (cardID, card.version)
                        editing = false
                        Task { await host.actionCards.confirm(key, version: version) }
                    }
                    .disabled(inert || !wholeRead || !canConfirm || !armed)
                }
            }
        case .restored:
            stateLine(AppLocalized("This card is from an earlier session. Check again to see it as things are now."), symbol: "clock.arrow.circlepath")
            CodeCardFlow {
                CodeCardButton(action: .actionDismiss) { host.actionCards.decline(cardID, version: card.version) }.disabled(inert)
                CodeCardButton(action: .actionRefresh, primary: true) {
                    let (key, version) = (cardID, card.version)
                    Task { await host.actionCards.refresh(key, version: version) }
                }
                .disabled(inert)
            }
        case .blocked:
            CodeCardFlow {
                CodeCardButton(action: .actionDismiss) { host.actionCards.dismiss(cardID, version: card.version) }.disabled(inert)
                if card.outsideMerge == true {
                    CodeCardButton(action: .commitDiscardMerge, primary: true) {
                        let (key, version) = (cardID, card.version)
                        Task { await host.actionCards.discardOutsideMerge(key, version: version) }
                    }
                    // Only a card built in this process acts (one from an earlier launch shows the button off).
                    .disabled(inert || !armed || host.actionCards.live[cardID] != card.version)
                }
            }
        case .working:
            HStack(spacing: 8) {
                SenkoSpinner()
                Text(verbatim: AppLocalized("Working…")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
            .accessibilityIdentifier("code.card.action.working")
        case .done:
            if let result = card.result { stateLine(doneText(result), symbol: "checkmark.circle") }
            if card.kind == .commit, !inert {
                CodeCardFlow {
                    CodeCardButton(action: .commitPush) { host.showGit() }
                    if host.pullRequestModel() != nil { CodeCardButton(action: .commitOpenPR) { pullRequest = true } }
                }
            }
        case .declined:
            stateLine(AppLocalized("Declined (card)"), symbol: "xmark.circle")
        case .failed:
            stateLine(AppLocalized("Didn’t go through (card)"), symbol: "exclamationmark.triangle")
        }
    }

    private func stateLine(_ text: String, symbol: String) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: symbol) }
            .senkoType(.footnote, emphasis: true)
            .foregroundStyle(SenkoColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("code.card.action.state")
    }

    private func doneText(_ result: String) -> String {
        switch card.kind {
        case .commit: AppLocalized("Commit \(String(result.prefix(12))) made")
        case .push: AppLocalized("Pushed \(String(result.prefix(12)))")
        case .pullRequest: AppLocalized("Pull request \(result) opened")
        case .machineRun: result
        }
    }

    private var declineAction: CodeCardAction {
        switch card.kind {
        case .commit: .commitCancel
        case .push: .pushCancel
        case .pullRequest: .prCancel
        case .machineRun: .machineDeny
        }
    }

    private var confirmAction: CodeCardAction {
        switch card.kind {
        case .commit: .commitConfirm
        case .push: .pushConfirm
        case .pullRequest: .prConfirm
        case .machineRun: .machineOnce
        }
    }

    /// The editable values can go as they are: a message, a title, a base that isn't the head.
    private var canConfirm: Bool {
        switch card.kind {
        case .commit: return !(card.commit?.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        case .pullRequest:
            guard let plan = card.pullRequest else { return false }
            return !plan.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && plan.base != plan.head
                && GitHubNames.isBranch(plan.base)
        default: return true
        }
    }

    /// What changes the card's height.
    private struct CardShape: Equatable {
        let card: CodeActionCard
        let editing: Bool
        let read: Bool
    }
}
