import Foundation
import SwiftUI

// The cards Senko's work shows in a Code chat, in place of the tool rows (`CodeEditorHost.card(toolUseID:name:)`). The
// host builds every card from its own record of what ran (the text before and after an edit, the command it ran and its
// output, the request it asked): nothing here is parsed from what the model wrote, and every field is drawn as plain
// text. Kept per project in `cards.json` (`CodeCardStore`). Android twin: code/senko/cards/CodeCards.kt.

/// One file Senko changed (or wants to change): the engine's line diff of the host's before and after text.
struct CodeDiffCard: Codable, Equatable {
    let path: String
    var hunks: [CodeHunk]
    var added: Int
    var removed: Int
    /// The diff is cut short (over 200 hunks, a text over 2 MiB, or too slow): Undo works only while the file is exactly
    /// as Senko left it.
    var truncated: Bool
    /// The buffer's revision just after Senko's edit (nil for a pending suggestion).
    var revisionAfter: UInt64?
    var state: State
    /// The pending suggestion this card shows (`CodePendingSuggestions.Pending.id`), while it waits.
    var pendingID: String?
    /// Why the last Undo wrote nothing (`undoRefused`).
    var refusal: CodeUndoRefusal?
    /// The changes' lines were dropped to keep the store small (`CodeCardStore.detailedDiffs`): the card says so.
    var detailsDropped: Bool?

    enum State: String, Codable {
        /// Senko's edit landed.
        case applied
        /// The person marked it reviewed (Keep); it changes nothing else.
        case kept
        case undone
        /// Undo found the file changed where Senko edited it; nothing was written.
        case undoRefused
        /// Waiting for the person (they were typing in that file).
        case pending
        case accepted
        case rejected
        /// Accept found the file changed where the suggestion applies; nothing was written.
        case outOfDate
    }

    init(path: String, hunks: [CodeHunk], added: Int, removed: Int, truncated: Bool, revisionAfter: UInt64?,
         state: State, pendingID: String? = nil) {
        self.path = path
        self.hunks = hunks
        self.added = added
        self.removed = removed
        self.truncated = truncated
        self.revisionAfter = revisionAfter
        self.state = state
        self.pendingID = pendingID
    }

    init(path: String, diff: CodeTextDiff, revisionAfter: UInt64?, state: State, pendingID: String? = nil) {
        self.init(path: path, hunks: diff.hunks, added: diff.added, removed: diff.removed, truncated: diff.truncated,
                  revisionAfter: revisionAfter, state: state, pendingID: pendingID)
    }

    /// Undo is offered on the card. A card with no changes to find (a cut-short diff, or one whose only change is a
    /// line ending) offers it only while its edit is exactly as Senko left it (`hasLiveUndo`).
    var undoable: Bool { state == .applied || state == .kept || state == .accepted }

    /// The diff has changes Undo can find by their lines.
    var hasHunks: Bool { !truncated && !hunks.isEmpty && added + removed > 0 }

    /// Where Open in Code puts the caret: the first changed line (0-based, in the text after the edit).
    var firstLine: UInt32 {
        guard let hunk = hunks.first else { return 0 }
        return UInt32(max(0, hunk.newStart))
    }
}

/// A shell command Senko ran in the project.
struct CodeCommandCard: Codable, Equatable {
    let command: String
    /// Where it ran: "device" (this device's runtime), or a build machine's id (its UUID string).
    let target: String
    /// The build machine's name and `user@host:port` when it ran, for the card (nil on this device).
    var machineName: String? = nil
    var machineAddress: String? = nil
    /// The process's exit status; nil when it never finished (stopped, or the shell failed to start).
    var exitCode: Int?
    /// The last lines of its output (at most `tailLines`), as plain text.
    var tail: [String]
    /// The whole output, kept in the project's app data (`CodeCardStore.transcript`).
    let transcriptID: String

    static let tailLines = 12
    static let deviceTarget = "device"
}

/// A commit Senko made, and its push and pull request. Phase 3 shows it from DEBUG fixtures only; Push and Open PR
/// arrive with Git (Phase 4).
struct CodeCommitCard: Codable, Equatable {
    let message: String
    let branch: String
    var pushed: Bool
    var prURL: String?
}

/// The checks of a branch. With `repo` (`owner/name` on github.com) the card shows the live checks of `branch`
/// (`CodeChecksModel`); without, the checks it was made with.
struct CodeChecksCard: Codable, Equatable {
    let branch: String
    var checks: [Check]
    /// The GitHub repository the branch was pushed to, `owner/name`.
    var repo: String? = nil

    /// `repo` split, when both parts are names GitHub allows (`GitHubNames`); nil otherwise.
    var ownerAndRepo: (owner: String, repo: String)? {
        guard let repo else { return nil }
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, GitHubNames.isOwner(parts[0]), GitHubNames.isRepo(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    struct Check: Codable, Equatable {
        let name: String
        /// "passed", "failed", "running" or "pending".
        var status: String
        var url: String?
    }
}

/// Something Senko asked before doing it, and the answer: nil while it waits (or when the app ended before an answer,
/// which counted as a no).
struct CodeApprovalCard: Codable, Equatable {
    let request: CodeApprovalRequest
    var decision: Bool?
}

/// What one of Senko's language-server questions came to (Phase 5 Task 10): which tool, and Senko's own summary of the
/// answer (counts only). No text of the server's is kept here: the card shows the tool's title and these counts.
struct CodeLookupCard: Codable, Equatable {
    enum Tool: String, Codable {
        case diagnostics, definition, references
    }

    enum Outcome: Codable, Equatable {
        /// Locations found (`more`: some were left out of what Senko got).
        case found(count: Int, more: Bool)
        case nothing
        case problems(errors: Int, warnings: Int, others: Int, settled: Bool)
        /// The server isn't running (its start card is on an earlier row).
        case needsServer
        /// Code has no server for the file's language.
        case noServer
        case failed
    }

    let tool: Tool
    let outcome: Outcome
}

/// A language server Senko's question needed and found not running (Phase 5 Task 10): its start card on the call's row.
/// The card itself (`CodeServerStartCard`) lives in the host while the project is open; read back after a relaunch it
/// is made again `restored`, inert until the person's Check again. `machine` nil: no build machine was chosen for the
/// language, and the card says where to choose one (nothing to start).
struct CodeServerStartRecord: Codable, Equatable {
    let server: String
    let serverName: String
    let language: String
    let machine: UUID?
}

/// What one tool call left: the approval it asked for and the card of what it did. Kept under a key the host makes for
/// the call (`CodeCardStore.mint`), never under the provider's tool-use id, which some servers reuse across turns.
struct CodeCardRecord: Codable, Equatable {
    /// The chat session the call belongs to (entries of a deleted chat are dropped).
    var sessionID: String?
    /// The provider's tool-use id the call's row carries, its kind family (`EditorToolCardLookup.family`) and the order
    /// the host saw the call in: a row with a repeated id finds its own call by rank (`CodeCardStore.record(provider:)`).
    var providerID: String?
    var family: String?
    var seq: Int?
    var approval: CodeApprovalCard?
    var diff: CodeDiffCard?
    var command: CodeCommandCard?
    var commit: CodeCommitCard?
    var checks: CodeChecksCard?
    /// A commit, push, pull request or build-machine run Senko proposed: only the person's tap on it does it.
    var action: CodeActionCard?
    /// A language-server question Senko asked (Phase 5 Task 10).
    var lookup: CodeLookupCard? = nil
    /// The start card a question raised when its server wasn't running (Phase 5 Task 10).
    var serverStart: CodeServerStartRecord? = nil

    /// Nothing to draw: the row is today's tool row.
    var isEmpty: Bool {
        approval == nil && diff == nil && command == nil && commit == nil && checks == nil && action == nil && lookup == nil
            && serverStart == nil
    }
}

// MARK: - Drawing

/// Every button a card (or the editor's suggestion bar, or the approval banner) has: its icon, its label and its test
/// id, in one place, so none goes without an icon (Senko's own actions use the ember Senko mark).
enum CodeCardAction: String, CaseIterable {
    case diffOpen, diffKeep, diffUndo, diffEdit, diffAccept, diffReject, diffMore
    case commandRun
    case commitPush, commitOpenPR
    case commitConfirm, commitCancel, pushConfirm, pushCancel, prConfirm, prCancel, machineOnce, machineDeny
    case actionRefresh, actionDismiss, actionEdit
    case pushCheck, commitDiscardMerge
    case checksFix
    case approveAllow, approveDeny
    case pendingAccept, pendingReject, pendingShow
    case bannerShow
    case transcriptClose

    var id: String {
        switch self {
        case .diffOpen: "code.card.diff.open"
        case .diffKeep: "code.card.diff.keep"
        case .diffUndo: "code.card.diff.undo"
        case .diffEdit: "code.card.diff.edit"
        case .diffAccept: "code.card.diff.accept"
        case .diffReject: "code.card.diff.reject"
        case .diffMore: "code.card.diff.more"
        case .commandRun: "code.card.command.run"
        case .commitPush: "code.card.commit.push"
        case .commitOpenPR: "code.card.commit.pr"
        case .commitConfirm: "code.card.commit.confirm"
        case .commitCancel: "code.card.commit.cancel"
        case .pushConfirm: "code.card.push.confirm"
        case .pushCancel: "code.card.push.cancel"
        case .prConfirm: "code.card.pr.confirm"
        case .prCancel: "code.card.pr.cancel"
        case .machineOnce: "code.card.machine.once"
        case .machineDeny: "code.card.machine.deny"
        case .actionRefresh: "code.card.action.refresh"
        case .actionDismiss: "code.card.action.dismiss"
        case .actionEdit: "code.card.action.edit"
        case .pushCheck: "code.card.push.check"
        case .commitDiscardMerge: "code.card.commit.discardMerge"
        case .checksFix: "code.card.checks.fix"
        case .approveAllow: "code.approve.allow"
        case .approveDeny: "code.approve.deny"
        case .pendingAccept: "code.pending.accept"
        case .pendingReject: "code.pending.reject"
        case .pendingShow: "code.pending.show"
        case .bannerShow: "code.approve.banner.show"
        case .transcriptClose: "code.transcript.close"
        }
    }

    /// The SF Symbol; nil for the ember Senko mark.
    var symbol: String? {
        switch self {
        case .diffOpen: "arrow.up.forward.square"
        case .diffKeep: "checkmark"
        case .diffUndo: "arrow.uturn.backward"
        case .diffEdit: "pencil"
        case .diffAccept, .pendingAccept, .approveAllow: "checkmark"
        case .diffReject, .pendingReject, .approveDeny, .transcriptClose: "xmark"
        case .diffMore: "chevron.down"
        case .commandRun: "terminal"
        case .commitPush: "arrow.up.circle"
        case .commitOpenPR, .prConfirm: "arrow.triangle.pull"
        case .commitConfirm: "checkmark.seal"
        case .pushConfirm: "arrow.up.circle"
        case .commitCancel, .pushCancel, .prCancel, .machineDeny, .actionDismiss: "xmark"
        case .machineOnce: "play"
        case .actionRefresh: "arrow.clockwise"
        case .actionEdit: "pencil"
        case .pushCheck: "magnifyingglass"
        case .commitDiscardMerge: "trash"
        case .pendingShow: "eye"
        case .checksFix, .bannerShow: nil
        }
    }

    var title: String {
        switch self {
        case .diffOpen: AppLocalized("Open in Code")
        case .diffKeep: AppLocalized("Keep (Senko change)")
        case .diffUndo: AppLocalized("Undo")
        case .diffEdit: AppLocalized("Edit")
        case .diffAccept, .pendingAccept: AppLocalized("Accept (Senko suggestion)")
        case .diffReject, .pendingReject: AppLocalized("Reject (Senko suggestion)")
        case .diffMore: AppLocalized("Show all changes")
        case .commandRun: AppLocalized("Open in Run")
        case .commitPush: AppLocalized("Push (git)")
        case .commitOpenPR, .prConfirm: AppLocalized("Open pull request")
        case .commitConfirm: AppLocalized("Commit (git)")
        case .pushConfirm: AppLocalized("Push (git)")
        case .commitCancel, .pushCancel, .prCancel: AppLocalized("Cancel")
        case .machineOnce: AppLocalized("Run once")
        case .machineDeny: AppLocalized("Don’t run")
        case .actionRefresh: AppLocalized("Check again")
        case .actionDismiss: AppLocalized("Dismiss")
        case .actionEdit: AppLocalized("Edit")
        case .pushCheck: AppLocalized("Check what will be sent")
        case .commitDiscardMerge: AppLocalized("Discard outside merge state")
        case .checksFix: AppLocalized("Fix this")
        case .approveAllow: AppLocalized("Allow (approval)")
        case .approveDeny: AppLocalized("Deny")
        case .pendingShow: AppLocalized("Show (Senko suggestion)")
        case .bannerShow: AppLocalized("Review (Senko request)")
        case .transcriptClose: AppLocalized("Close")
        }
    }
}

/// A card button: the compact Style action (40 drawn in a 48 target), icon and one-line label, primary when it is the
/// card's main action; with no icon of its own, the Senko mark. Android twin: CodeCardButton (SenkoActionButton).
// style: exception (Style composition: one SenkoActionButtonStyle action with SenkoMark; draws no control look of its own)
struct CodeCardButton: View {
    let action: CodeCardAction
    var primary = false
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Label {
                Text(verbatim: action.title).lineLimit(1)
            } icon: {
                if let symbol = action.symbol {
                    Image(systemName: symbol)
                } else {
                    SenkoMark.image(size: .inline).foregroundStyle(primary ? SenkoColor.onEmber : SenkoColor.ember)
                }
            }
        }
        .buttonStyle(.senko(primary ? .primary : .secondary, size: .compact, fullWidth: false))
        .accessibilityIdentifier(action.id)
    }
}

/// A left-to-right flow that wraps to the next line when a child doesn't fit: the cards' buttons in one row when they
/// fit, else on as many rows as they need.
struct CodeCardFlow: Layout {
    var spacing: CGFloat = SenkoSpace.s8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let itemWidth = min(size.width, width)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + itemWidth > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.items.isEmpty ? 0 : spacing) + itemWidth
            row.height = max(row.height, size.height)
            row.items.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

extension View {
    /// A card's surface: `senkoCard` with 12 padding, its border ember (`accent`) while the card waits on the person.
    func codeCardSurface(accent: Bool = false) -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .senkoCard(accent: accent)
    }

    /// The card's state changed its height: its row is measured again.
    func codeCardResizes(_ toolUseID: String, on value: some Equatable) -> some View {
        onChange(of: value) { _, _ in NotificationCenter.default.post(name: .editorToolCardChanged, object: toolUseID) }
    }
}

/// A tool row's cards: the approval it asked for, then what it did. Drawn from the host's store only.
struct CodeCardsView: View {
    let host: CodeEditorHost
    /// The call's card key.
    let cardID: String
    /// DEBUG fixtures (`-codeCardFixtures YES`): a record shown in place of the store's.
    var fixture: CodeCardRecord?

    var body: some View {
        let record = fixture ?? host.cards.record(cardID) ?? CodeCardRecord()
        let busy = host.cards.busy.contains(cardID)
        VStack(alignment: .leading, spacing: 8) {
            if let approval = record.approval {
                let key = approval.request.cardID ?? cardID
                let waiting = host.agentTools.broker.current == approval.request
                let live = waiting && approval.decision == nil
                let hasCommand = if case .shell = approval.request.kind { true } else { false }
                CodeApprovalCardView(card: approval, waiting: waiting,
                                     commandRead: !hasCommand || host.approvalScreen.read.contains(key),
                                     commandOnScreen: live && hasCommand ? { host.approvalCommand(key, at: $0) } : nil) { allow in
                    host.answer(approval.request, allow: allow)
                }
                // On screen means inside the transcript's visible bounds (not a prefetched row); a new waiting card
                // brings its top into view once, and again when the banner asks.
                .background {
                    if live {
                        CodeScreenProbe(card: true, reveal: !host.approvalScreen.revealed.contains(key),
                                        report: { host.approvalCard(key, onScreen: $0.any) },
                                        revealed: { _ = host.approvalScreen.revealed.insert(key) })
                    }
                }
            }
            if let diff = record.diff {
                CodeDiffCardView(card: diff, cardID: cardID, actions: CodeDiffCardActions(host: host, cardID: cardID),
                                 undoOffered: diff.hasHunks || host.cards.live[cardID] != nil, rowID: record.providerID)
                    .disabled(busy)
            }
            if let action = record.action {
                CodeActionCardView(host: host, cardID: cardID, card: action, inert: fixture != nil, rowID: record.providerID)
            }
            if let command = record.command {
                CodeCommandCardView(card: command, transcript: { host.cards.transcript(command.transcriptID) },
                                    openInRun: fixture == nil ? { host.openInRun(command) } : nil)
            }
            if let start = record.serverStart {
                CodeServerCardRow(host: host, cardID: cardID, record: start, rowID: record.providerID ?? cardID, inert: fixture != nil)
            }
            if let lookup = record.lookup { CodeLookupCardView(card: lookup) }
            if let commit = record.commit { CodeCommitCardView(card: commit) }
            if let checks = record.checks {
                CodeChecksCardView(card: checks, live: host.checksModel(cardID, card: checks), fix: { run in
                    await host.fixCheck(run, card: checks)
                }, rowID: record.providerID ?? cardID)
            }
        }
        .padding(.vertical, 4)
    }
}

/// What a diff card's buttons do, on the host (never through a link).
@MainActor
struct CodeDiffCardActions {
    let open: (_ edit: Bool) -> Void
    let keep: () -> Void
    let undo: () -> Void
    let accept: () -> Void
    let reject: () -> Void

    init(open: @escaping (Bool) -> Void = { _ in }, keep: @escaping () -> Void = {}, undo: @escaping () -> Void = {},
         accept: @escaping () -> Void = {}, reject: @escaping () -> Void = {}) {
        self.open = open; self.keep = keep; self.undo = undo; self.accept = accept; self.reject = reject
    }

    init(host: CodeEditorHost, cardID: String) {
        self.init(
            open: { edit in Task { await host.openCard(cardID, edit: edit) } },
            keep: { host.keepCard(cardID) },
            undo: { Task { await host.undoCard(cardID) } },
            accept: {
                guard let id = host.cards.record(cardID)?.diff?.pendingID else { return }
                Task { _ = await host.pending.accept(id) }
            },
            reject: {
                guard let id = host.cards.record(cardID)?.diff?.pendingID else { return }
                host.pending.reject(id)
            })
    }
}

#if DEBUG
/// `-codeCardFixtures YES`: rows whose tool-use id starts `code-fixture-commit` or `code-fixture-checks` (the scripted
/// chat's) show the commit and checks cards Phase 4 fills in. Debug builds only.
enum CodeCardFixtures {
    static var isOn: Bool { ScriptedEditorChatProvider.launchValue("-codeCardFixtures") == "YES" }

    static func record(for toolUseID: String) -> CodeCardRecord? {
        guard isOn else { return nil }
        if toolUseID.hasPrefix("code-fixture-commit") {
            return CodeCardRecord(commit: CodeCommitCard(message: "Add a line under the README title", branch: "main", // l10n-ok: a test fixture
                                                         pushed: false, prURL: nil))
        }
        if let action = actionFixture(toolUseID) { return CodeCardRecord(action: action) }
        if toolUseID.hasPrefix("code-fixture-checks") {
            // With GitHub's fixtures (`-codeGitHubFixtures`) the card is live on a fixture repository.
            return CodeCardRecord(checks: CodeChecksCard(branch: "main", checks: [
                .init(name: "build", status: "passed", url: nil), .init(name: "tests", status: "failed", url: nil), // l10n-ok: fixture
                .init(name: "lint", status: "running", url: nil), // l10n-ok: fixture
            ], repo: CodeGitHubFixtures.launchFolder == nil ? nil : "octo-org/octo-repo"))
        }
        return nil
    }

    // l10n-ok: the fixtures below are test data.
    private static let oid1 = "3f2a9c1e7b6d4a5f8e0c2b1a9d8e7f6a5b4c3d2e"
    private static let oid2 = "9e8d7c6b5a4f3e2d1c0b9a8f7e6d5c4b3a2f1e0d"
    private static let oid3 = "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d"

    /// Task 10's cards in states a UI test can't easily reach live: drawn as they are, nothing on them acts.
    static func actionFixture(_ id: String) -> CodeActionCard? {
        let author = CodeCommitIdentity(name: "Test Person", email: "test@example.com")
        if id.hasPrefix("code-fixture-merge-") {
            return CodeActionCard(kind: .commit, state: .ready, version: 1, commit: .init(
                message: "Merge origin/main into main", author: author, branch: "main", tree: oid3, parents: [oid1, oid2],
                files: [.init(path: "a.txt", change: .modified)], filesTruncated: false))
        }
        if id.hasPrefix("code-fixture-pushstale") || id.hasPrefix("code-fixture-push") {
            // "push": checked (the remote's answer listed); "pushstale": back to the first step after the branch moved.
            let stale = id.hasPrefix("code-fixture-pushstale")
            let check = CodeActionCard.PushCheck(remoteOid: oid2, state: "ahead",
                                                 commits: [.init(oid: oid1, summary: "Add the settings screen")],
                                                 count: 1, countExact: true, checkedHead: oid1)
            return CodeActionCard(kind: .push, state: .ready, version: stale ? 2 : 1, push: .init(
                remoteName: "origin", url: "https://github.com/octo-org/octo-repo.git", branch: "feature/settings-screen",
                head: oid1, setUpstream: false),
                note: stale ? CodeGitMessages.message(CodeGitError(code: "stale")) : nil, pushCheck: stale ? nil : check)
        }
        if id.hasPrefix("code-fixture-mergeoutside") {
            return CodeActionCard(kind: .commit, state: .blocked, version: 1, commit: .init(
                message: "Merge origin/main into main", author: author, branch: "main", tree: "", parents: [], files: [],
                filesTruncated: false), note: CodeGitMessages.outsideMerge, outsideMerge: true)
        }
        if id.hasPrefix("code-fixture-prblocked") || id.hasPrefix("code-fixture-pr") {
            let blocked = id.hasPrefix("code-fixture-prblocked")
            return CodeActionCard(kind: .pullRequest, state: blocked ? .blocked : .ready, version: 1, pullRequest: .init(
                owner: "octo-org", repo: "octo-repo", remoteName: "origin", head: "feature/settings-screen", headOid: oid1,
                base: "main", title: "Add the settings screen", body: "Adds the settings screen and its tests.\n\nCloses #12.",
                bases: ["main"]), note: blocked ? AppLocalized("This branch isn’t on GitHub at this commit. Push it first, then ask again.") : nil)
        }
        return nil
    }
}
#endif

/// Which approval cards are on screen (`CodeEditorHost.approvalCard(_:onScreen:)`), for the banner in Senko's panel, and how
/// far each waiting card's command has been read (Allow waits for the whole of it).
@MainActor @Observable
final class CodeApprovalScreen {
    var shown: Set<String> = []
    /// Cards whose command's top edge has been inside the visible bounds.
    var readTop: Set<String> = []
    /// Cards whose command's bottom edge has been inside the visible bounds after its top was: read whole.
    var read: Set<String> = []
    /// Waiting cards already brought into view (the banner's Review takes a card out to bring it again).
    var revealed: Set<String> = []

    /// The command block of card `key` sits at `place`: top first, then its end, counts as read.
    func command(_ key: String, at place: CodeOnScreen) {
        if place.top, !readTop.contains(key) { readTop.insert(key) }
        if place.bottom, readTop.contains(key), !read.contains(key) { read.insert(key) }
    }
}
