import SwiftUI

/// The Git tab (phone tab and the wide middle column's Git): the branch with what is to push and pull, Pull, Push and
/// Open pull request, then notices, the changes, the commit form, stashes, history and remotes. Everything from the
/// repository is drawn through `CodeVisibleText` as plain text (never markdown, never a link). On iPhone Duo's folded
/// display the top actions go to the side rail, under the workspace's own. Android twin: code/git/CodeGitTab.kt.
struct CodeGitTab: View {
    let git: CodeGitModel
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var branchPicker = false
    @State private var pullRequest = false

    /// Below the workspace's three rail actions (✕, Go to file, ⋯): 48 pt circles 12 pt apart.
    static let railInset: CGFloat = 3 * (SenkoControl.hitArea + SenkoSpace.s12)

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SenkoColor.paper)
            // Leaving the tab never stops a tapped fetch, pull or push (only closing the project does); on return the tab
            // shows it running, or how it ended.
            .task { await git.refresh() }
            .sideRailActions(sideRail && git.phase == .ready, topInset: Self.railInset) { railActions }
            .tracksSideRail($sideRail)
            .sheet(item: Binding(get: { git.diffTarget }, set: { git.diffTarget = $0 })) { _ in CodeDiffView(git: git) }
            .sheet(isPresented: $branchPicker) { CodeBranchPicker(git: git) }
            .sheet(isPresented: Binding(get: { git.showConflicts }, set: { git.showConflicts = $0 })) { CodeConflictView(git: git) }
            .sheet(item: Binding(get: { git.askRemote }, set: { if $0 == nil { git.cancelRemote() } })) { remote in
                CodeRemoteAsk(remote: remote, use: { git.useRemote($0) }, cancel: { git.cancelRemote() })
            }
            .sheet(item: Binding(get: { git.hostKey.map(GitHostKeySheetItem.init) }, set: { if $0 == nil { git.dismissHostKey() } })) { item in
                CodeHostKeySheet(question: item.question, subject: .server,
                                 trust: { await git.trustHostKey($0) }, forget: { await git.forgetHostKey($0) },
                                 dismiss: { git.dismissHostKey() })
            }
            .sheet(isPresented: $pullRequest) { pullRequestSheet }
    }

    @ViewBuilder private var content: some View {
        switch git.phase {
        case .loading:
            SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("code.git.tab")
        case .failed:
            // The first read failed: why, and Retry (never a spinner that waits forever).
            VStack(spacing: 14) {
                CodeGitNotices(git: git)
                Button { Task { await git.refresh() } } label: { Label("Retry (Git status)", systemImage: "arrow.clockwise") }
                    .buttonStyle(.senko(.primary))
                    .accessibilityIdentifier("code.git.retry")
            }
            .frame(maxWidth: OfficeLayout.listMaxWidth)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("code.git.tab")
        case .notRepo:
            SenkoEmptyState(title: "Not a Git repository", message: "This folder has no Git repository of its own.",
                            symbol: "arrow.triangle.branch") {
                Button { Task { await git.createRepository() } } label: {
                    Label("Create repository", systemImage: "plus")
                }
                .buttonStyle(.senko(.primary))
                .disabled(git.busy)
                .accessibilityIdentifier("code.git.create")
            }
            .accessibilityIdentifier("code.git.tab")
        case .unsafe(let paths):
            SenkoEmptyState(title: "Code won’t use this repository",
                            message: "Code won’t work on this repository: something in its .git folder isn’t safe to use.",
                            symbol: "exclamationmark.shield") {
                CodeGitPaths(paths: paths)
            }
            .accessibilityIdentifier("code.git.tab")
        case .ready:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    CodeGitNotices(git: git)
                    CodeChangesList(git: git)
                    CodeCommitForm(git: git)
                    CodeStashList(git: git)
                    CodeHistoryView(git: git)
                    CodeRemotesList(git: git)
                }
                .frame(maxWidth: OfficeLayout.listMaxWidth, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await git.refresh() }
            .accessibilityIdentifier("code.git.tab")
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if sideRail {
                    // The picker is in the rail: the branch shows as text here.
                    Label { branchText } icon: { Image(systemName: "arrow.triangle.branch") }
                        .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                        .accessibilityIdentifier("code.git.branchName")
                } else {
                    action(.branch, circle: false)
                }
                Spacer(minLength: 4)
                counts
            }
            if !sideRail {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { action(.pull, circle: false); action(.push, circle: false); action(.openPR, circle: false) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { action(.pull, circle: false); action(.push, circle: false); action(.openPR, circle: false) }
                    }
                }
            }
            if let running = git.running { CodeGitProgress(running: running) }
            if let reason = git.pushBlocked, !reason.isEmpty, git.running == nil {
                Label { Text(reason) } icon: { Image(systemName: "info.circle") }
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .accessibilityIdentifier("code.git.push.reason")
            }
        }
    }

    private var branchText: Text { Self.branchText(git) }

    static func branchText(_ git: CodeGitModel) -> Text {
        if let status = git.status, let branch = status.branch {
            return Text(verbatim: CodeVisibleText.plain(branch))
        }
        if let head = git.status?.head { return Text("Detached at \(String(head.prefix(7)))") }
        return Text("No branch")
    }

    @ViewBuilder private var counts: some View {
        if let status = git.status {
            HStack(spacing: 6) {
                if status.ahead > 0 {
                    SenkoBadge("\(status.ahead) to push", tone: .neutral, systemImage: "arrow.up").accessibilityIdentifier("code.git.ahead")
                }
                if status.behind > 0 {
                    SenkoBadge("\(status.behind) to pull", tone: .neutral, systemImage: "arrow.down").accessibilityIdentifier("code.git.behind")
                }
            }
        }
    }

    private func action(_ kind: CodeGitAction.Kind, circle: Bool) -> CodeGitAction {
        CodeGitAction(git: git, kind: kind, circle: circle, branchPicker: $branchPicker, pullRequest: $pullRequest)
    }

    @ViewBuilder private var railActions: some View {
        action(.branch, circle: true)
        action(.pull, circle: true)
        action(.push, circle: true)
        action(.openPR, circle: true)
    }

    /// The pull request sheet (Task 4b) for the branch's github.com upstream; nothing is created before its own tap.
    @ViewBuilder private var pullRequestSheet: some View {
        if let target = git.pullRequestTarget {
            let bases = git.branches.filter { !$0.remote && $0.name != target.head }.map(\.name)
            CodePullRequestSheet(model: CodePullRequestModel(client: CodeGitHub.client(), owner: target.owner, repo: target.repo,
                                                             head: target.head, bases: bases,
                                                             title: git.history.first?.summary ?? ""))
        }
    }
}


/// One of the Git tab's top actions (branch picker, Pull, Push, Open pull request), as a labelled pill or a side-rail
/// circle. Its own view, so it follows the model wherever it is drawn (the rail's overlay included).
struct CodeGitAction: View {
    enum Kind { case branch, pull, push, openPR }
    let git: CodeGitModel
    let kind: Kind
    let circle: Bool
    @Binding var branchPicker: Bool
    @Binding var pullRequest: Bool

    var body: some View {
        switch kind {
        case .branch: branchButton
        case .pull: pullMenu
        case .push: pushButton
        case .openPR: openPRButton
        }
    }

    @ViewBuilder private var branchButton: some View {
        Button { branchPicker = true } label: {
            if circle { SenkoCircleLabel(symbol: "arrow.triangle.branch") } else {
                Label { CodeGitTab.branchText(git).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: "arrow.triangle.branch") }
            }
        }
        .codeBarActionStyle(circle: circle, .secondary)
        .codeVisibleLTR()
        .disabled(git.busy || git.running != nil)
        .accessibilityLabel(Text("Branch \(CodeVisibleText.plain(git.status?.branch ?? ""))"))
        .accessibilityIdentifier("code.git.branchPicker")
    }

    @ViewBuilder private var pullMenu: some View {
        Menu {
            Button { git.pull(.ff) } label: { Label("Fast-forward only", systemImage: "forward") }
                .accessibilityIdentifier("code.git.pull.ff")
            Button { git.pull(.merge) } label: { Label("Merge (Git pull)", systemImage: "arrow.triangle.merge") }
                .accessibilityIdentifier("code.git.pull.merge")
            Button { git.fetch() } label: { Label("Fetch only", systemImage: "arrow.clockwise") }
                .accessibilityIdentifier("code.git.fetch")
        } label: {
            if circle { SenkoCircleLabel(symbol: "arrow.down.circle") } else { Label("Pull", systemImage: "arrow.down.circle") }
        }
        .menuStyle(.button)
        .codeBarActionStyle(circle: circle, .secondary)
        .disabled(!git.canPull)
        .accessibilityLabel(Text("Pull"))
        .accessibilityIdentifier("code.git.pull")
    }

    @ViewBuilder private var pushButton: some View {
        Button { git.push() } label: {
            if circle { SenkoCircleLabel(symbol: "arrow.up.circle") } else { Label("Push (Git)", systemImage: "arrow.up.circle") }
        }
        .codeBarActionStyle(circle: circle, .primary)
        .disabled(git.pushBlocked != nil)
        .accessibilityLabel(Text("Push (Git)"))
        .accessibilityIdentifier("code.git.push")
    }

    @ViewBuilder private var openPRButton: some View {
        if git.pullRequestTarget != nil {
            Button { pullRequest = true } label: {
                if circle { SenkoCircleLabel(symbol: "arrow.triangle.pull") } else { Label("Open pull request", systemImage: "arrow.triangle.pull") }
            }
            .codeBarActionStyle(circle: circle, .secondary)
            .disabled(git.running != nil)
            .accessibilityLabel(Text("Open pull request"))
            .accessibilityIdentifier("code.git.openPR")
        }
    }


}

extension View {
    /// A Git or Run bar action: in the rail, its circle as a plain button, at `opacity.disabled` while off (the circle
    /// draws no state of its own); otherwise the Style action of `kind`.
    @ViewBuilder func codeBarActionStyle(circle: Bool, _ kind: SenkoActionButtonStyle.Kind) -> some View {
        if circle { buttonStyle(.plain).modifier(CodeRailDimming()) } else { buttonStyle(.senko(kind)) }
    }
}

private struct CodeRailDimming: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View { content.opacity(enabled ? 1 : SenkoOpacity.disabled) }
}

/// The host-key question as a sheet item (its identity changes with the question, so a new one redraws the sheet).
struct GitHostKeySheetItem: Identifiable {
    let question: GitHostKeyQuestion
    var id: String {
        switch question {
        case .unknown(let key): "unknown-\(key.host)-\(key.port)-\(key.fingerprint)"
        case .changed(let host, let port, _, let actual): "changed-\(host)-\(port)-\(actual)"
        }
    }
}


/// A running fetch, pull or push, with its phase's count when the engine knows it.
struct CodeGitProgress: View {
    let running: CodeGitModel.Running

    var body: some View {
        HStack(spacing: 10) {
            SenkoSpinner()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                if let progress = running.progress, progress.total > 0 {
                    Text("\(Int(progress.done)) of \(Int(progress.total))")
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.git.progress")
    }

    private var title: LocalizedStringKey {
        switch running.kind {
        case .fetch: "Fetching…"
        case .pull: "Pulling…"
        case .push: "Pushing…"
        }
    }
}

/// Repository paths a notice names, plain, left to right, at most eight.
struct CodeGitPaths: View {
    let paths: [String]

    var body: some View {
        if !paths.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(paths.prefix(8).enumerated()), id: \.offset) { _, path in
                    Text(verbatim: CodeVisibleText.plain(path)).senkoMono(.caption)
                        .foregroundStyle(SenkoColor.ink).lineLimit(1).truncationMode(.middle)
                }
                if paths.count > 8 {
                    Text(String(format: AppLocalized("and %lld more (changed files)"), paths.count - 8)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
            .codeVisibleLTR()
            .accessibilityIdentifier("code.git.paths")
        }
    }
}

/// The notices: a failure or what to do next, a checkout that stopped partway, a merge in progress, files an abort kept.
struct CodeGitNotices: View {
    let git: CodeGitModel
    /// The merge-in-progress card (the tab's; the conflict list has its own Abort merge).
    var showsMerging = true
    @State private var abortAsk = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let incomplete = git.incomplete { incompleteCard(incomplete) }
            if showsMerging, git.status?.merging == true { mergingCard }
            if let notice = git.notice { noticeCard(notice) }
            if !git.kept.isEmpty {
                CodeGitCard(symbol: "doc.badge.ellipsis", text: Text("These files changed since the pull, so they were left as they are."),
                            paths: git.kept) {
                    Button { git.dismissKept() } label: { Label("Dismiss", systemImage: "xmark") }
                        .accessibilityIdentifier("code.git.kept.dismiss")
                }
                .accessibilityIdentifier("code.git.kept")
            }
        }
    }

    /// Its id names its kind (`code.git.notice.<kind>`).
    private func noticeCard(_ notice: CodeGitModel.Notice) -> some View {
        CodeGitCard(symbol: "exclamationmark.triangle", text: Text(notice.text), paths: notice.paths) {
                if notice.offersPull {
                    Button { git.pull(.merge) } label: { Label("Pull", systemImage: "arrow.down.circle") }
                        .disabled(!git.canPull)
                        .accessibilityIdentifier("code.git.notice.pull")
                }
                if notice.offersSaveAll {
                    Button { Task { await git.saveAllAndRetry() } } label: { Label("Save all", systemImage: "square.and.arrow.down") }
                        .accessibilityIdentifier("code.git.saveAll")
                }
                Button { git.notice = nil } label: { Label("Dismiss", systemImage: "xmark") }
                    .accessibilityIdentifier("code.git.notice.dismiss")
            }
            .accessibilityIdentifier("code.git.notice.\(notice.kind)")
    }

    private func incompleteCard(_ incomplete: CodeGitModel.Incomplete) -> some View {
        CodeGitCard(symbol: "exclamationmark.octagon",
                    text: Text(incomplete.pull ? "A pull stopped partway. Put the project back as it was before it."
                                               : "Switching stopped partway. Some files were left changed."),
                    paths: incomplete.paths) {
            if incomplete.pull {
                Button { Task { await git.finishIncomplete(back: true) } } label: { Label("Put it back", systemImage: "arrow.uturn.backward") }
                    .accessibilityIdentifier("code.git.incomplete.abort")
            } else {
                if let from = incomplete.from {
                    Button { Task { await git.finishIncomplete(back: true) } } label: {
                        Label("Go back to \(CodeVisibleText.plain(from))", systemImage: "arrow.uturn.backward")
                    }
                    .accessibilityIdentifier("code.git.incomplete.abort")
                }
                if let to = incomplete.to {
                    Button { Task { await git.finishIncomplete(back: false) } } label: {
                        Label("Finish switching to \(CodeVisibleText.plain(to))", systemImage: "checkmark")
                    }
                    .accessibilityIdentifier("code.git.incomplete.finish")
                }
            }
        }
        .disabled(git.busy)
        .accessibilityIdentifier("code.git.incomplete")
    }

    private var mergingCard: some View {
        CodeGitCard(symbol: "arrow.triangle.merge",
                    text: git.conflicts.isEmpty ? Text("Merging. Commit to finish the merge.")
                                                : Text("Merging. Settle the conflicts, then commit."),
                    paths: []) {
            if !git.conflicts.isEmpty {
                Button { git.showConflicts = true } label: { Label("Conflicts: \(git.conflicts.count)", systemImage: "exclamationmark.triangle") }
                    .accessibilityIdentifier("code.git.conflicts.open")
            }
            Button(role: .destructive) { abortAsk = true } label: { Label("Abort merge", systemImage: "xmark.octagon") }
                .accessibilityIdentifier("code.git.merging.abort")
        }
        .disabled(git.busy)
        .accessibilityIdentifier("code.git.merging")
        .confirmationDialog("Abort the merge?", isPresented: $abortAsk, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await git.abortMerge() } } label: { Label("Abort merge", systemImage: "xmark.octagon") }
            Button(role: .cancel) {} label: { Label("Cancel", systemImage: "xmark") }
        } message: {
            Text("The branch and its files go back to how they were before the pull. Files you edited since are kept as they are.")
        }
    }
}

/// A notice card: its glyph and sentence, the paths it names, and its buttons (icon and label each).
struct CodeGitCard<Actions: View>: View {
    let symbol: String
    let text: Text
    let paths: [String]
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                text.senkoType(.body).foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CodeGitPaths(paths: paths).padding(.leading, 26)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions() }
                VStack(alignment: .leading, spacing: 8) { actions() }
            }
            .buttonStyle(.senko(.secondary))
            .labelStyle(.titleAndIcon)
            .padding(.leading, 26)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .accessibilityElement(children: .contain)
    }
}

/// A section's title with its buttons.
struct CodeGitSectionHeader<Actions: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        // The buttons stay on one line each: beside the title when they fit, under it otherwise (Duo's outer display).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                titleText
                Spacer(minLength: 4)
                buttons
            }
            VStack(alignment: .leading, spacing: 6) {
                titleText
                HStack(spacing: 8) { buttons }
            }
        }
        .padding(.top, 6)
    }

    private var titleText: some View {
        Text(title).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
            .textCase(.uppercase).accessibilityAddTraits(.isHeader)
    }

    private var buttons: some View {
        // Each button keeps its label on one line ("Stage all" never wraps inside its capsule): when they don't all fit
        // beside the title, ViewThatFits takes the row under it.
        actions().buttonStyle(.senko(.secondary)).labelStyle(.titleAndIcon)
            .lineLimit(1).fixedSize()
    }
}
