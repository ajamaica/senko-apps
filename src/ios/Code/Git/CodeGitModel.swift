import Foundation
import os

/// What the Git tab shows and does for one open project. Every engine call goes through `CodeGitClient` (off the main
/// actor, in order); an answer is applied only if no newer request was made since (`issue`/`accept`), so a slow status
/// never overwrites a newer one. Network actions are jobs followed on the model's own task (`CodeJobStream`): only
/// closing the project cancels one; leaving the tab or folding the device does not, and the tab shows it running or
/// how it ended when it comes back. Fetch, pull and push happen only from the person's own tap here, with the URL
/// the app stores for the remote (`CodeProjectSettings.remotes`), read again at the tap; a remote only the repository's
/// config names asks first ("Use this remote?"). Push always sends the head the person saw (`expect`). After a checkout,
/// pull, stash, resolve or abort the workspace reads its files again (`foregrounded`), so clean tabs reload.
/// Android twin: code/git/CodeGitModel.kt.
@MainActor @Observable
final class CodeGitModel {
    enum Phase: Equatable {
        case loading
        case ready
        /// No repository of the project's own.
        case notRepo
        /// A repository the engine won't work on (`unsafeRepo`), with the paths it named.
        case unsafe([String])
        /// The first status read failed (`notice` says why): Retry reads it again.
        case failed
    }

    enum JobKind: String, Equatable { case fetch, pull, push }

    struct Running: Equatable {
        let kind: JobKind
        var progress: CodeJobProgress?
    }

    /// A banner under the header: `kind` names it for tests (`code.git.notice.<kind>`); `paths` are the repository's
    /// (shown through `CodeVisibleText`).
    struct Notice: Equatable {
        /// Each notice is its own (a Save all retry belongs to exactly one).
        var id = UUID()
        let kind: String
        let text: String
        var paths: [String] = []
        var offersPull = false
        var offersSaveAll = false
    }

    /// A checkout (or a pull) that stopped partway and couldn't be undone: either side finishes it (senko_code.h,
    /// `checkoutIncomplete`); a pull's goes back with Abort.
    struct Incomplete: Equatable {
        let from: String?
        let to: String?
        let paths: [String]
        let pull: Bool
    }

    struct DiffTarget: Identifiable, Equatable {
        let path: String
        let staged: Bool
        var id: String { (staged ? "staged:" : "unstaged:") + path }
    }

    /// One parent of the commit the form will make (a merge commit has two or more).
    struct Parent: Equatable {
        let oid: String
        let summary: String
    }

    static let historyPage = 50
    /// How long a job's progress stays on screen at least, so a quick one reads as having happened.
    static let minimumProgress: Duration = .seconds(2)

    let project: CodeProjectID
    let client: CodeGitClient
    private let settingsStore: CodeProjectSettingsStore
    @ObservationIgnored private weak var workspace: CodeWorkspaceModel?

    private(set) var phase = Phase.loading
    private(set) var status: GitStatus?
    private(set) var history: [GitCommit] = []
    /// The history's last page was shorter than a page: nothing older here.
    private(set) var historyEnded = false
    private(set) var stashes: [GitStashEntry] = []
    private(set) var branches: [GitBranch] = []
    private(set) var repoRemotes: [GitRemote] = []
    private(set) var storedRemotes: [String: String] = [:]
    private(set) var identity: CodeCommitIdentity?
    var message = ""
    private(set) var running: Running?
    /// Any change (Dismiss, a newer notice) drops the retry the previous one carried.
    var notice: Notice? {
        didSet { if notice?.id != retryNotice { retry = nil; retryNotice = nil } }
    }
    private(set) var incomplete: Incomplete?
    /// "Use this remote?" for a remote the repository's config names and the app hasn't stored.
    var askRemote: GitRemote?
    private(set) var conflicts: [GitConflict] = []
    var showConflicts = false
    /// The branch picker and the pull request sheet, opened from the stage bar or the wide header.
    var choosingBranch = false
    var openingPullRequest = false
    private(set) var mergeParents: [Parent] = []
    /// Files an abort left as they are (edited since the pull).
    private(set) var kept: [String] = []
    var diffTarget: DiffTarget?
    private(set) var diff: FileDiff?
    /// A local engine call is running (buttons wait).
    private(set) var busy = false
    /// An SSH remote's host-key question a fetch, pull or push met (the same sheet as Settings › Build machines).
    var hostKey: GitHostKeyQuestion?
    /// One of the tab's sheets is to show.
    var isAsking: Bool {
        hostKey != nil || askRemote != nil || diffTarget != nil || showConflicts || choosingBranch || openingPullRequest
    }
    /// The commit the form's Commit makes: the engine's dry run of the index the status shows (tree, parents, branch),
    /// made each time the status is read. The commit is bound to it (`expectTree`, `expectParents`, `expectBranch`).
    private(set) var commitPlan: GitCommitPreview?
    /// The host-key actions (`SE_SSH_TRUST`, `SE_SSH_FORGET`); tests give their own.
    @ObservationIgnored var hostKeys: BuildMachineEngine = CodeBuildMachineEngine()

    @ObservationIgnored private var pendingRemote: ((String, String) -> Void)?
    /// What Save all runs again: the action of the "save first" notice `retryNotice`, and only while that one shows.
    @ObservationIgnored private var retry: (() async -> Void)?
    @ObservationIgnored private var retryNotice: UUID?
    @ObservationIgnored private var issued = 0
    @ObservationIgnored private var accepted = 0
    @ObservationIgnored private var jobTask: Task<Void, Never>?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private let log = Logger(subsystem: "com.usesenko.app", category: "code.git")

    init(session: CodeSession, workspace: CodeWorkspaceModel?, settings: CodeProjectSettingsStore) {
        project = session.id
        client = CodeGitClient(session: session)
        settingsStore = settings
        self.workspace = workspace
    }

    // MARK: Reading

    /// Status, remotes, settings, stashes and the first page of history; conflicts and the merge's parents while merging.
    func refresh() async {
        guard !closed else { return }
        let ticket = issue()
        readSettings()
        do {
            let status = try await client.status()
            guard accept(ticket) else { return }
            apply(status)
            phase = .ready
            await planCommit()
            repoRemotes = (try? await client.remotes()) ?? []
            stashes = (try? await client.stashList()) ?? []
            await loadHistory(reset: true)
            await loadMerge()
        } catch {
            guard accept(ticket) else { return }
            switch error as? CodeFailure {
            case .git(let failure) where failure.code == "notRepo": phase = .notRepo
            case .git(let failure) where failure.code == "unsafeRepo" && status == nil: phase = .unsafe(failure.paths)
            case .git(let failure) where failure.code == "checkoutIncomplete" && failure.pull:
                phase = .ready
                incomplete = Incomplete(from: nil, to: nil, paths: failure.paths, pull: true)
            default:
                handle(error)
                // Nothing was ever read: the tab shows why, with Retry, instead of waiting forever.
                if status == nil, phase == .loading || phase == .failed { phase = .failed }
            }
        }
    }

    func loadHistory(reset: Bool) async {
        guard status?.head != nil else { history = []; historyEnded = true; return }
        let skip = reset ? 0 : history.count
        guard let page = try? await client.log(skip: skip, limit: Self.historyPage) else { return }
        history = reset ? page : history + page
        historyEnded = page.count < Self.historyPage
    }

    func loadBranches() async {
        branches = (try? await client.branches()) ?? branches
    }

    private func loadMerge() async {
        guard let status, status.merging else {
            conflicts = []
            mergeParents = []
            showConflicts = false
            return
        }
        conflicts = (try? await client.conflicts()) ?? []
        if conflicts.isEmpty { showConflicts = false }
        if message.isEmpty { message = Self.mergeMessage(status) }
        // Exactly the parents the engine's commit will use (GitStatus `mergeParents`, from its own pull record);
        // `.git/MERGE_HEAD` is never read here.
        var parents: [Parent] = []
        for oid in status.mergeParents ?? [] where !parents.contains(where: { $0.oid == oid }) {
            let summary = oid == status.head ? history.first?.summary
                : (try? await client.log(ref: oid, skip: 0, limit: 1))?.first?.summary
            parents.append(Parent(oid: oid, summary: summary ?? ""))
        }
        mergeParents = parents
    }

    /// The merge commit's message, as git words it (commit text, not UI copy: l10n-ok).
    static func mergeMessage(_ status: GitStatus) -> String {
        status.upstream.map { "Merge remote-tracking branch '\($0)'" } ?? "Merge" // l10n-ok
    }

    private func readSettings() {
        let settings = settingsStore.settings(project)
        storedRemotes = settings.remotes
        identity = settings.commitIdentity
    }

    private func apply(_ status: GitStatus) {
        let branchChanged = status.branch != self.status?.branch || status.head != self.status?.head
        self.status = status
        if branchChanged { workspace?.gitBranchChanged(status.branch ?? status.head.map { String($0.prefix(7)) }) }
    }

    // MARK: Changes

    func stage(_ path: String, hunks: [String]? = nil) async {
        await change { try await self.client.stage(path, hunks: hunks) }
    }

    func unstage(_ path: String, hunks: [String]? = nil) async {
        await change { try await self.client.unstage(path, hunks: hunks) }
    }

    /// Stage all: one engine call for the whole list, one status applied.
    func stageAll() async {
        guard let paths = status?.unstaged.map(\.path), !paths.isEmpty else { return }
        await change { try await self.client.stage(paths: paths) }
    }

    /// Unstage all: one engine call for the whole list, one status applied.
    func unstageAll() async {
        guard let paths = status?.staged.map(\.path), !paths.isEmpty else { return }
        await change { try await self.client.unstage(paths: paths) }
    }

    /// The dry run the form's Commit is bound to, for the index as it is now (nil when there is nothing to commit or no
    /// author yet: Commit then makes a fresh one at the tap and goes only if it matches what the form shows).
    private func planCommit() async {
        guard let identity, let status, !status.staged.isEmpty || status.merging else { commitPlan = nil; return }
        // The message is checked by the engine only for being there; the real one goes with the commit.
        commitPlan = try? await client.commitPreview(message: "plan", author: identity) // l10n-ok
    }

    /// The plan matches what the form shows: the same staged files (the plan's are the tree against the first parent).
    private static func plan(_ plan: GitCommitPreview, matches status: GitStatus) -> Bool {
        Set(plan.files.map(\.path)) == Set(status.staged.map(\.path)) && plan.branch == status.branch
            && plan.parents.first == status.head
    }

    func openDiff(_ path: String, staged: Bool) async {
        diff = nil
        diffTarget = DiffTarget(path: path, staged: staged)
        await reloadDiff()
    }

    func reloadDiff() async {
        guard let target = diffTarget else { return }
        do {
            let answer = try await client.diff(path: target.path, staged: target.staged)
            guard diffTarget == target else { return }
            // Nothing left to show (every hunk staged or unstaged): the diff closes.
            if answer.hunks.isEmpty && !answer.binary { diffTarget = nil; diff = nil } else { diff = answer }
        } catch {
            handle(error)
        }
    }

    /// One hunk of the shown diff staged (unstaged diff) or unstaged (staged diff), by the id it was shown with.
    func toggle(_ hunk: GitHunk) async {
        guard let target = diffTarget else { return }
        await change {
            target.staged ? try await self.client.unstage(target.path, hunks: [hunk.id])
                : try await self.client.stage(target.path, hunks: [hunk.id])
        }
        await reloadDiff()
    }

    func commit() async {
        guard let identity else {
            notice = Notice(kind: "identity", text: AppLocalized("Add who the commits are by first."))
            return
        }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let shown = status else { return }
        busy = true
        defer { busy = false }
        do {
            // Bound to the dry run of what the form shows: a different index, parents or branch is `stale` and nothing
            // is committed (the form is read again).
            let plan: GitCommitPreview
            if let made = commitPlan, Self.plan(made, matches: shown) { plan = made }
            else { plan = try await client.commitPreview(message: text, author: identity) }
            guard Self.plan(plan, matches: shown) else { throw CodeFailure.git(CodeGitError(code: "stale")) }
            _ = try await client.commit(message: text, author: identity, expectTree: plan.tree, expectParents: plan.parents,
                                        expectBranch: plan.branch)
            message = ""
            notice = nil
            await refresh()
        } catch CodeFailure.git(let failure) where failure.code == "stale" {
            notice = Notice(kind: "stale", text: CodeGitMessages.commitStale)
            await refresh()
        } catch {
            handle(error)
        }
    }

    func saveIdentity(name: String, email: String) {
        let identity = CodeCommitIdentity(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                          email: email.trimmingCharacters(in: .whitespacesAndNewlines))
        settingsStore.update(project) { $0.commitIdentity = identity }
        readSettings()
    }

    // MARK: Branches and stash (they change files: the workspace reads them again after)

    func checkout(_ ref: String) async {
        let from = status?.branch ?? status?.head
        await switching(from: from, to: ref) { try await self.client.checkout(ref) }
    }

    func createBranch(_ name: String) async -> Bool {
        let from = status?.branch ?? status?.head
        return await switching(from: from, to: name) { try await self.client.createBranch(name, checkout: true) }
    }

    /// A remote branch checked out as a local one that tracks nothing yet (its name without the remote).
    func checkoutRemote(_ branch: GitBranch) async {
        let local = branch.name.split(separator: "/", maxSplits: 1).last.map(String.init) ?? branch.name
        if branches.contains(where: { !$0.remote && $0.name == local }) { return await checkout(local) }
        let from = status?.branch ?? status?.head
        await switching(from: from, to: local) { try await self.client.createBranch(local, from: branch.name, checkout: true) }
    }

    func stash(_ op: StashOp) async {
        await switching(from: nil, to: nil) { try await self.client.stash(op) }
    }

    /// Finishes a checkout that stopped partway: to where it was going, or back.
    func finishIncomplete(back: Bool) async {
        guard let incomplete else { return }
        if incomplete.pull { return await abortMerge() }
        guard let ref = back ? incomplete.from : incomplete.to else { return }
        await switching(from: incomplete.from, to: incomplete.to) { try await self.client.checkout(ref) }
    }

    @discardableResult
    private func switching(from: String?, to: String?, _ body: @escaping () async throws -> GitStatus) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let status = try await body()
            incomplete = nil
            notice = nil
            apply(status)
            await workspace?.foregrounded()
            await refresh()
            return true
        } catch {
            if case .git(let failure)? = error as? CodeFailure, failure.code == "checkoutIncomplete" {
                incomplete = Incomplete(from: from, to: to, paths: failure.paths, pull: failure.pull)
                await workspace?.foregrounded()
                handle(error)
            } else {
                handle(error, retry: { [weak self] in _ = await self?.switching(from: from, to: to, body) })
            }
            return false
        }
    }

    // MARK: Conflicts

    func resolve(_ path: String, take: ConflictTake) async {
        busy = true
        defer { busy = false }
        do {
            apply(try await client.resolve(path, take: take))
            notice = nil
            await workspace?.foregrounded()
            await refresh()
        } catch {
            handle(error)
        }
    }

    func abortMerge() async {
        busy = true
        defer { busy = false }
        do {
            let result = try await client.abortMerge()
            apply(result.status)
            kept = result.kept
            incomplete = nil
            notice = nil
            message = ""
            showConflicts = false
            await workspace?.foregrounded()
            await refresh()
        } catch {
            handle(error, retry: { [weak self] in await self?.abortMerge() })
        }
    }

    func dismissKept() { kept = [] }

    /// Create repository (the person's tap, in a project that has none): the folder becomes a repository on `main`
    /// with every file untracked, and the tab reads it.
    func createRepository() async {
        guard phase == .notRepo, !busy else { return }
        busy = true
        defer { busy = false }
        do { apply(try await client.initRepository()) } catch { handle(error) }
        // Read again either way: a repository made meanwhile (the Terminal's own `git init`) shows too.
        await refresh()
    }

    /// Discard outside merge state (the person's tap): a `.git/MERGE_HEAD` Senko's own pull didn't make goes, with
    /// MERGE_MSG and MERGE_MODE; files and the index stay. The next commit has one parent.
    func discardOutsideMerge() async {
        busy = true
        defer { busy = false }
        do {
            apply(try await client.discardOutsideMerge())
            notice = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    /// Edit in Code: the file in the editor (its tab), where the person settles it by hand.
    func edit(_ path: String) async {
        showConflicts = false
        await workspace?.open(path)
        workspace?.showCode()
    }

    // MARK: Remotes and network jobs (the person's taps only)

    var pushRemoteName: String { status?.upstreamRemote ?? "origin" }

    /// Why Push is off, or nil when it can go. Off without a reason while something runs.
    var pushBlocked: String? {
        guard let status else { return "" }
        if running != nil || busy { return "" }
        if status.merging { return AppLocalized("Finish the merge first.") }
        guard status.branch != nil else { return AppLocalized("Switch to a branch to push.") }
        guard status.head != nil else { return AppLocalized("Make a commit first.") }
        if storedRemotes.isEmpty && repoRemotes.isEmpty { return CodeGitMessages.noRemote }
        if status.upstream != nil && status.ahead == 0 { return AppLocalized("Nothing to push.") }
        return nil
    }

    var canPull: Bool {
        guard let status, running == nil, !busy, !status.merging, status.branch != nil else { return false }
        return !storedRemotes.isEmpty || !repoRemotes.isEmpty
    }

    var canFetch: Bool { running == nil && !busy && (!storedRemotes.isEmpty || !repoRemotes.isEmpty) }

    /// The github.com repository of the branch's upstream remote, as the app stores it: Open pull request shows only for
    /// it (owner and name checked), with the branch as head.
    var pullRequestTarget: (owner: String, repo: String, head: String)? {
        guard let status, let branch = status.branch, let remote = status.upstreamRemote,
              let url = storedRemotes[remote], let target = Self.gitHubRepo(url), GitHubNames.isBranch(branch) else { return nil }
        return (target.owner, target.repo, branch)
    }

    /// `owner/repo` of a github.com address (`https://github.com/o/r(.git)`, `git@github.com:o/r.git`,
    /// `ssh://git@github.com/o/r.git`), nil for any other.
    static func gitHubRepo(_ url: String) -> (owner: String, repo: String)? {
        var path: Substring
        if let components = URLComponents(string: url), let scheme = components.scheme?.lowercased(), url.contains("://") {
            guard components.host?.lowercased() == "github.com", components.port == nil || components.port == 443,
                  scheme == "https" || (scheme == "ssh" && components.user == "git"), components.query == nil else { return nil }
            path = Substring(components.path)
        } else if url.hasPrefix("git@github.com:") {
            path = url.dropFirst("git@github.com:".count)
        } else {
            return nil
        }
        if path.hasPrefix("/") { path = path.dropFirst() }
        if path.hasSuffix(".git") { path = path.dropLast(4) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, GitHubNames.isOwner(parts[0]), GitHubNames.isRepo(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    func push() {
        guard let status, pushBlocked == nil, let branch = status.branch, let head = status.head else { return }
        let setUpstream = status.upstream == nil
        withRemote(pushRemoteName) { [weak self] name, url in
            guard let self else { return }
            let client = self.client
            self.runJob(.push, start: { try client.push(url: url, remoteName: name, branch: branch, expect: head,
                                                        setUpstream: setUpstream) },
                        as: GitPushResult.self) { _ in }
        }
    }

    func pull(_ mode: PullMode) {
        guard canPull else { return }
        if mode == .merge, identity == nil {
            notice = Notice(kind: "identity", text: AppLocalized("Add who the commits are by first."))
            return
        }
        let author = identity
        withRemote(pushRemoteName) { [weak self] name, url in
            guard let self else { return }
            let client = self.client
            self.runJob(.pull, start: { try client.pull(url: url, remoteName: name, mode: mode, author: mode == .merge ? author : nil) },
                        as: GitPullResult.self, changesFiles: true) { [weak self] result in
                if result.outcome == "conflicts" { self?.message = "" }
            }
        }
    }

    func fetch(unshallow: Bool = false) {
        guard canFetch else { return }
        withRemote(pushRemoteName) { [weak self] name, url in
            guard let self else { return }
            let client = self.client
            self.runJob(.fetch, start: { try client.fetch(url: url, remoteName: name, unshallow: unshallow) },
                        as: GitFetchResult.self) { _ in }
        }
    }

    /// Runs `action` with the stored URL of remote `name`, read from the settings now (the tap). A remote only the
    /// repository's config names asks first; with none, the notice says so.
    private func withRemote(_ name: String, _ action: @escaping (String, String) -> Void) {
        readSettings()
        if let url = storedRemotes[name] { return action(name, url) }
        if status?.upstream == nil, storedRemotes.count == 1, let only = storedRemotes.first { return action(only.key, only.value) }
        let candidate = repoRemotes.first { $0.name == name } ?? (repoRemotes.count == 1 ? repoRemotes.first : nil)
        guard let candidate else {
            notice = Notice(kind: "noRemote", text: CodeGitMessages.noRemote)
            return
        }
        guard candidate.kind != "other", GitRemoteParts(candidate.url)?.usable == true else {
            notice = Notice(kind: "badRemote", text: CodeGitMessages.message(CodeGitError(code: "badRemote")))
            return
        }
        pendingRemote = action
        askRemote = candidate
    }

    /// "Use this remote": exactly the address the sheet showed (`shown`, by value) is stored for the project, then the
    /// action that asked goes on. An address the sheet can't show part by part exactly, or with no host, is never
    /// stored.
    func useRemote(_ shown: GitRemote) {
        guard let remote = askRemote, remote == shown, let parts = GitRemoteParts(remote.url), parts.usable else { return }
        askRemote = nil
        settingsStore.update(project) { $0.remotes[remote.name] = parts.url }
        readSettings()
        let action = pendingRemote
        pendingRemote = nil
        guard let url = storedRemotes[remote.name] else { return }
        action?(remote.name, url)
    }

    func cancelRemote() {
        askRemote = nil
        pendingRemote = nil
    }

    /// A job from start to end: progress while it runs (on screen at least `minimumProgress`, so it never just flashes), its
    /// failure as a notice, and the status read again after it, whatever happened.
    private func runJob<T: Decodable & Sendable>(_ kind: JobKind, start: @escaping @Sendable () throws -> CodeJobStream, as type: T.Type,
                                                 changesFiles: Bool = false, done: @escaping (T) async -> Void) {
        guard running == nil, !closed else { return }
        notice = nil
        kept = []
        running = Running(kind: kind)
        let shown = ContinuousClock.now
        let reports = WeakGitModel(self)
        jobTask = Task { [weak self] in
            let outcome: Result<T, Error>
            do {
                let stream = try await Task.detached(priority: .userInitiated) { try start() }.value
                outcome = .success(try await CodeGitClient.finish(stream, as: T.self) { report in
                    Task { @MainActor in reports.model?.progressed(kind, report) }
                })
            } catch {
                outcome = .failure(error)
            }
            let elapsed = ContinuousClock.now - shown
            if elapsed < Self.minimumProgress { try? await Task.sleep(for: Self.minimumProgress - elapsed) }
            guard let self, !self.closed else { return }
            self.running = nil
            switch outcome {
            case .success(let value): await done(value)
            case .failure(let error): self.jobFailed(kind, error)
            }
            if changesFiles { await self.workspace?.foregrounded() }
            await self.refresh()
        }
    }

    fileprivate func progressed(_ kind: JobKind, _ report: CodeJobProgress) {
        if running?.kind == kind { running?.progress = report }
    }

    private func jobFailed(_ kind: JobKind, _ error: Error) {
        if let question = error as? GitHostKeyQuestion {
            hostKey = question
            notice = Notice(kind: "hostKey", text: CodeGitMessages.hostKey(question))
            return
        }
        guard case .git(let failure)? = error as? CodeFailure else { return handle(error) }
        switch (kind, failure.code) {
        case (_, "cancelled") where Task.isCancelled || closed: return
        case (.push, "rejected"):
            notice = Notice(kind: "rejected", text: CodeGitMessages.message(failure), offersPull: true)
        case (.pull, "rejected"):
            notice = Notice(kind: "diverged", text: CodeGitMessages.pullDiverged)
        case (.pull, "invalid"):
            notice = Notice(kind: "noHistory", text: CodeGitMessages.noSharedHistory)
        default:
            handle(error)
            if !failure.kept.isEmpty { kept = failure.kept }
        }
    }

    /// Trust on the host-key sheet: pins exactly `shown` (the question that was on screen, by value), and only while
    /// it is still the current one; a different question means the sheet shows that one and nothing is pinned. The
    /// person then taps Pull or Push again.
    func trustHostKey(_ shown: GitHostKeyQuestion) async {
        guard hostKey == shown, case .unknown(let key) = shown else { return }
        hostKey = nil
        BuildMachineStore.hostKeysChanged()
        do {
            try await hostKeys.trust(key)
            notice = Notice(kind: "hostKeyTrusted", text: CodeGitMessages.hostKeyTrusted)
        } catch {
            notice = Notice(kind: "failure", text: CodeGitMessages.hostKeyNotSaved)
        }
    }

    /// Forget saved key on the changed-key sheet (after its own confirmation): the pin for exactly the shown host and
    /// port goes; nothing new is pinned until the next try asks about the new key.
    func forgetHostKey(_ shown: GitHostKeyQuestion) async {
        guard hostKey == shown, case .changed(let host, let port, _, _) = shown else { return }
        hostKey = nil
        BuildMachineStore.hostKeysChanged()
        do {
            try await hostKeys.forget(host: host, port: port)
            notice = Notice(kind: "hostKeyForgotten", text: CodeGitMessages.hostKeyForgotten)
        } catch {
            notice = Notice(kind: "failure", text: CodeGitMessages.hostKeyNotSaved)
        }
    }

    func dismissHostKey() { hostKey = nil }

    /// Stops the running job: only `close` calls it (the project closed). Leaving the tab never does.
    private func cancelJobs() {
        jobTask?.cancel()
        jobTask = nil
        running = nil
    }

    func close() {
        closed = true
        cancelJobs()
    }

    // MARK: Failures

    /// Save all, then the action that asked for it again.
    func saveAllAndRetry() async {
        do {
            try await workspace?.saveNow()
        } catch {
            return handle(error)
        }
        guard notice?.offersSaveAll == true else { return }
        let again = retry
        notice = nil
        await again?()
    }

    /// `retry`: what Save all runs again if this is a "save first" (dirty) refusal; it lives with that notice only.
    func handle(_ error: Error, retry: (() async -> Void)? = nil) {
        guard !closed else { return }
        log.error("git: \(String(describing: type(of: error)), privacy: .public)")
        switch error as? CodeFailure {
        case .dirty(let paths):
            let shown = Notice(kind: "dirty", text: CodeGitMessages.saveFirst, paths: paths, offersSaveAll: true)
            notice = shown
            self.retry = retry
            retryNotice = retry == nil ? nil : shown.id
        case .git(let failure):
            switch failure.code {
            case "notRepo": phase = .notRepo
            case "stale", "noJob":
                notice = Notice(kind: failure.code, text: CodeGitMessages.message(failure))
                Task { await refresh() }
            case "staleHunk":
                notice = Notice(kind: failure.code, text: CodeGitMessages.message(failure))
                Task { await reloadDiff() }
            case "badRequest", "invalid":
                notice = Notice(kind: "invalid", text: AppLocalized("Git can’t use that. Check the name and try again."))
            default:
                notice = Notice(kind: failure.code, text: CodeGitMessages.message(failure), paths: failure.paths + failure.kept)
            }
        case .some(let failure):
            notice = Notice(kind: "failure", text: failure.message)
        case nil:
            notice = Notice(kind: "failure", text: CodeFailure.message(for: error))
        }
    }

    // MARK: Ordering

    private func issue() -> Int {
        issued += 1
        return issued
    }

    /// Whether the answer to request `ticket` is still the newest: an older one that comes late is dropped.
    private func accept(_ ticket: Int) -> Bool {
        guard ticket >= accepted, !closed else { return false }
        accepted = ticket
        return true
    }

    private func change(_ body: @escaping () async throws -> GitStatus) async {
        let ticket = issue()
        busy = true
        defer { busy = false }
        do {
            let status = try await body()
            guard accept(ticket) else { return }
            apply(status)
            notice = nil
            await planCommit()
        } catch {
            handle(error)
        }
    }
}

/// The model, weakly, for a job's progress reports (sent from the job's own task).
private final class WeakGitModel: @unchecked Sendable {
    weak var model: CodeGitModel?
    init(_ model: CodeGitModel) { self.model = model }
}
