import Foundation

/// Senko's git tools for an open project (Phase 4 Task 10): `git_status` and `git_diff` read and answer at once;
/// `git_commit` and `git_push` only make a card (`CodeActionCards`) and wait for the person. The commit and the push
/// themselves are done here only from the card's own button (`CodeActionCards.confirm`), for exactly what the card
/// shows: the commit with the shown tree and parents (`expectTree`, `expectParents`), the push of the shown commit
/// (`expect`) to the URL the app stores for the remote, read again at the tap. No tool takes a force flag, a token, a
/// key or a URL. Engine calls run off the main thread (`CodeGitClient` is an actor; job starts run detached).
/// Android twin: code/senko/CodeGitTools.kt.
@MainActor
struct CodeGitTools {
    let host: CodeEditorHost

    private var git: CodeGitClient { CodeGitClient(session: host.session) }
    private var settings: CodeProjectSettingsStore { host.projectSettings }
    private var project: CodeProjectID { host.project.id }
    private var cards: CodeActionCards { host.actionCards }

    /// Most characters `git_diff` answers with (`file_read`'s default budget).
    static let maxDiffCharacters = 15_000
    /// Most files `git_status` lists per section.
    static let maxStatusFiles = 200

    // l10n-ok: everything the model reads here is English.

    // MARK: git_status

    func status() async -> EditorHostToolResult {
        do {
            return done(Self.capped(Self.statusText(try await git.status())))
        } catch {
            return failure(error)
        }
    }

    /// A tool's text within `file_read`'s budget, cut with the context's marker past it.
    static func capped(_ text: String) -> String {
        text.count > maxDiffCharacters ? String(text.prefix(maxDiffCharacters)) + "\n" + CodeContext.cutMarker : text
    }

    static func statusText(_ status: GitStatus) -> String {
        var lines: [String] = []
        if let branch = status.branch {
            lines.append("Branch: \(branch)" + (status.head.map { " at \($0)" } ?? " (no commits yet)"))
        } else {
            lines.append("HEAD detached at \(status.head ?? "?")")
        }
        if let upstream = status.upstream {
            lines.append("Upstream: \(upstream), \(status.ahead) ahead, \(status.behind) behind")
        } else {
            lines.append("Upstream: none")
        }
        if status.shallow { lines.append("Shallow history") }
        if status.merging {
            lines.append("Merging: the next commit's parents are " + (status.mergeParents ?? []).joined(separator: ", "))
        }
        func section(_ name: String, _ files: [GitFileStatus], _ change: (GitFileStatus) -> GitChange) {
            guard !files.isEmpty else { return }
            lines.append("\(name):")
            for file in files.prefix(maxStatusFiles) { lines.append("  \(change(file).rawValue) \(file.path)") }
            if files.count > maxStatusFiles { lines.append("  … \(files.count - maxStatusFiles) more") }
        }
        section("Staged", status.staged) { $0.index }
        section("Not staged", status.unstaged) { $0.worktree }
        section("Conflicted", status.conflicted) { _ in .modified }
        if status.files.isEmpty { lines.append("Nothing to commit; the working folder is clean.") }
        if status.truncated { lines.append("(more files changed than are listed)") }
        return lines.joined(separator: "\n")
    }

    // MARK: git_diff

    func diff(_ args: ToolArguments) async -> EditorHostToolResult {
        guard let raw = args.string("path"), !raw.isEmpty, let rel = host.agentTools.relative(raw), !rel.isEmpty else {
            return CodeAgentTools.fail("invalid_args", "path must be a file of the project.")
        }
        let staged = args.bool("staged") ?? false
        do {
            let diff = try await git.diff(path: rel, staged: staged)
            return done(Self.diffText(diff, staged: staged))
        } catch {
            return failure(error)
        }
    }

    static func diffText(_ diff: FileDiff, staged: Bool) -> String {
        var text = "Diff of \(diff.path) (" + (staged ? "staged, against HEAD" : "not staged, against the index") + ")\n"
        if diff.binary { return text + "Binary file (no lines shown)." }
        if diff.hunks.isEmpty { return text + "No changes." }
        for hunk in diff.hunks {
            text += hunk.header + "\n"
            for line in hunk.lines { text += line.kind + line.text + "\n" }
            if text.count > maxDiffCharacters { break }
        }
        if text.count > maxDiffCharacters { text = String(text.prefix(maxDiffCharacters)) + "\n" + CodeContext.cutMarker }
        else if diff.truncated { text += CodeContext.cutMarker }
        return text
    }

    // MARK: git_commit

    /// Stages `paths` (the index only: staging commits nothing), then makes the commit card for what is staged and
    /// waits for the person.
    func commitTool(_ args: ToolArguments, key: String) async -> EditorHostToolResult {
        guard let message = args.string("message"), !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return CodeAgentTools.fail("invalid_args", "message is required.")
        }
        guard let author = settings.settings(project).commitIdentity else {
            return CodeAgentTools.fail("no_identity", "The project has no commit author yet. Ask the user to add who commits are by in the Git tab.")
        }
        if let value = args.values["paths"] {
            let paths: [String]
            if let list = value as? [String] { paths = list }
            else if let text = value as? String { paths = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty } }
            else { return CodeAgentTools.fail("invalid_args", "paths must be project paths, one per line.") }
            for raw in paths {
                guard let rel = host.agentTools.relative(raw), !rel.isEmpty else {
                    return CodeAgentTools.fail("invalid_args", "\(raw) isn't a path in the project.")
                }
                do { _ = try await git.stage(rel, hunks: nil) } catch { return failure(error) }
            }
        }
        switch await buildCommit(message: message, author: author) {
        case .failure(let refusal): return refusal.result
        case .success(let card): return answer(await cards.propose(key, card))
        }
    }

    func buildCommit(message: String, author: CodeCommitIdentity) async -> Result<CodeActionCard, Refusal> {
        do {
            let status = try await git.status()
            if status.outsideMerge == true {
                // A merge started outside Senko: no parents from it, ever. The card says so and offers only the
                // person's Discard outside merge state (fix round 1, I1).
                let plan = CodeActionCard.Commit(message: message, author: author, branch: status.branch, tree: "",
                                                 parents: [], files: [], filesTruncated: false)
                return .success(CodeActionCard(kind: .commit, state: .blocked, version: 0, commit: plan,
                                               note: CodeGitMessages.outsideMerge, outsideMerge: true))
            }
            let preview = try await git.commitPreview(message: message, author: author)
            // The branch the dry run saw: the commit goes only while it is still the one checked out.
            let plan = CodeActionCard.Commit(message: message, author: author, branch: preview.branch, tree: preview.tree,
                                             parents: preview.parents, files: preview.files, filesTruncated: preview.truncated)
            return .success(CodeActionCard(kind: .commit, state: .ready, version: 0, commit: plan))
        } catch {
            return .failure(Refusal(failure(error), note: Self.message(error)))
        }
    }

    /// The card's Commit: exactly the shown tree on the shown parents, with the message and author the card shows now.
    func commit(_ key: String, _ card: CodeActionCard) async {
        guard let plan = card.commit else { return }
        guard !plan.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            cards.set(key) { $0.state = .ready; $0.note = AppLocalized("Write a commit message first.") }
            return
        }
        guard settings.settings(project).commitIdentity == plan.author else {
            return await cards.rebuild(key, card, note: AppLocalized("Who commits are by changed. Read the card again."))
        }
        do {
            let oid = try await git.commit(message: plan.message, author: plan.author, expectTree: plan.tree, expectParents: plan.parents,
                                           expectBranch: plan.branch)
            let branch = plan.branch ?? "(detached HEAD)"
            cards.ended(key, state: .done, result: oid,
                        answer: CodeActionCards.answer(["status": "done", "commit": oid, "branch": branch]),
                        later: "The person made your commit from its card: \(oid) on \(branch).")
            await host.workspace?.git?.refresh()
        } catch CodeFailure.git(let failure) where failure.code == "stale" {
            await cards.rebuild(key, card, note: AppLocalized("What’s staged changed since the card was made. Read it again."))
        } catch {
            cards.ended(key, state: .failed, note: Self.message(error),
                        answer: CodeActionCards.answer(["status": "failed", "reason": Self.reason(error)]),
                        later: "Your commit card failed when the person tapped it: \(Self.reason(error)).")
        }
    }

    func rebuildCommit(_ card: CodeActionCard) async -> CodeActionCard {
        guard let plan = card.commit else { return card }
        let author = settings.settings(project).commitIdentity ?? plan.author
        switch await buildCommit(message: plan.message, author: author) {
        case .success(let built): return built
        case .failure(let refusal):
            var blocked = card
            blocked.state = .blocked
            blocked.note = refusal.note ?? AppLocalized("Git couldn’t do that.")
            return blocked
        }
    }

    // MARK: git_push

    func pushTool(_ args: ToolArguments, key: String) async -> EditorHostToolResult {
        do {
            let status = try await git.status()
            let branch: String
            if let named = args.string("branch") {
                branch = named
            } else if let current = status.branch {
                branch = current
            } else {
                return CodeAgentTools.fail("detached", "HEAD is detached; name a branch to push.")
            }
            let branches = try await git.branches()
            guard let local = branches.first(where: { !$0.remote && $0.name == branch }) else {
                return CodeAgentTools.fail("invalid_args", "\(branch) isn't a local branch.")
            }
            let remoteName = local.upstream.flatMap { $0.split(separator: "/", maxSplits: 1).first.map(String.init) } ?? "origin"
            switch await buildPush(branch: branch, remoteName: remoteName, setUpstream: local.upstream == nil) {
            case .failure(let refusal): return refusal.result
            case .success(let card): return answer(await cards.propose(key, card))
            }
        } catch {
            return failure(error)
        }
    }

    func buildPush(branch: String, remoteName: String, setUpstream: Bool) async -> Result<CodeActionCard, Refusal> {
        let remotes = settings.settings(project).remotes
        var name = remoteName
        var url = remotes[remoteName]
        if url == nil, setUpstream, remotes.count == 1, let only = remotes.first { (name, url) = (only.key, only.value) }
        guard let url else {
            return .failure(Refusal(CodeAgentTools.fail("no_remote", "Senko has no address stored for the remote \(remoteName). Ask the user to push once from the Git tab, where they confirm the remote."),
                                    note: CodeGitMessages.noRemote))
        }
        do {
            guard let head = try await git.log(ref: branch, skip: 0, limit: 1).first?.oid else {
                return .failure(Refusal(CodeAgentTools.fail("nothing_to_push", "\(branch) has no commits.")))
            }
            // What will be sent is never read from a ref on disk (`refs/remotes` is the agent's to write): the card
            // asks the remote only on the person's Check what will be sent (`checkPush`).
            let plan = CodeActionCard.Push(remoteName: name, url: url, branch: branch, head: head, setUpstream: setUpstream)
            return .success(CodeActionCard(kind: .push, state: .ready, version: 0, push: plan))
        } catch {
            return .failure(Refusal(failure(error), note: Self.message(error)))
        }
    }

    /// The card's Push: the shown commit (`expect`) to the shown branch at the URL the app stores for the remote, read
    /// again now; a changed URL or a moved branch builds the card again instead.
    func push(_ key: String, _ card: CodeActionCard) async {
        guard let plan = card.push else { return }
        // Push goes only after the person's check, for exactly the head it was made for.
        guard let check = card.pushCheck, check.allowsPush, check.checkedHead == plan.head, let digest = check.digest else {
            cards.set(key) { $0.state = .ready }
            return
        }
        guard settings.settings(project).remotes[plan.remoteName] == plan.url else {
            return await cards.rebuild(key, card, note: AppLocalized("The remote’s address changed since the card was made. Read it again."))
        }
        let localHead = (try? await git.log(ref: plan.branch, skip: 0, limit: 1))?.first?.oid
        guard localHead == plan.head else {
            return await cards.rebuild(key, card, note: CodeGitMessages.message(CodeGitError(code: "stale")))
        }
        let client = git
        do {
            // Bound to the list the card showed: the engine works it out again just before sending (`stale` otherwise).
            let shown = GitPushShown(remoteOid: check.remoteOid, count: check.count, digest: digest)
            let stream = try await Task.detached(priority: .userInitiated) {
                try client.push(url: plan.url, remoteName: plan.remoteName, branch: plan.branch, expect: plan.head,
                                setUpstream: plan.setUpstream, outgoing: shown)
            }.value
            let result = try await CodeGitClient.finish(stream, as: GitPushResult.self)
            cards.ended(key, state: .done, result: result.oid,
                        answer: CodeActionCards.answer(["status": "done", "pushed": result.oid, "branch": plan.branch,
                                                        "remote": plan.remoteName]),
                        later: "The person pushed \(result.oid) to \(plan.remoteName)/\(plan.branch) from your push card.")
        } catch CodeFailure.git(let failure) where failure.code == "stale" {
            await cards.rebuild(key, card, note: CodeGitMessages.message(failure))
        } catch CodeFailure.git(let failure) where failure.code == "noJob" {
            cards.ended(key, state: .failed, note: CodeGitMessages.message(failure),
                        answer: CodeActionCards.answer(["status": "unknown", "reason": "the push's outcome is unknown; check git_status"]),
                        later: "The push from your card may or may not have gone through; check git_status.")
        } catch {
            cards.ended(key, state: .failed, note: Self.message(error),
                        answer: CodeActionCards.answer(["status": "failed", "reason": Self.reason(error)]),
                        later: "Your push card failed when the person tapped it: \(Self.reason(error)).")
        }
        await host.workspace?.git?.refresh()
    }

    /// The card's Check what will be sent (the person's tap): the remote is asked (SE_GIT_OUTGOING, a job) at the
    /// stored URL re-read now, for the head the card shows; its answer goes on the card, which must then be read again
    /// (a new version) before Push. A changed URL or head builds the card again instead.
    func checkPush(_ key: String, _ card: CodeActionCard) async {
        guard let plan = card.push else { return }
        guard settings.settings(project).remotes[plan.remoteName] == plan.url else {
            return await cards.rebuild(key, card, note: AppLocalized("The remote’s address changed since the card was made. Read it again."))
        }
        let localHead = (try? await git.log(ref: plan.branch, skip: 0, limit: 1))?.first?.oid
        guard localHead == plan.head else {
            return await cards.rebuild(key, card, note: CodeGitMessages.message(CodeGitError(code: "stale")))
        }
        let client = git
        do {
            let stream = try await Task.detached(priority: .userInitiated) {
                try client.outgoing(url: plan.url, branch: plan.branch, expect: plan.head)
            }.value
            let answer = try await CodeGitClient.finish(stream, as: GitOutgoing.self)
            let check = CodeActionCard.PushCheck(
                remoteOid: answer.remoteOid, state: answer.state,
                commits: answer.commits.prefix(CodeActionCard.Push.maxCommits).map { .init(oid: $0.oid, summary: $0.summary) },
                count: answer.count, countExact: answer.countExact, checkedHead: plan.head, digest: answer.digest)
            cards.advance(key) { $0.pushCheck = check; $0.note = nil }
        } catch {
            cards.set(key) { $0.note = Self.message(error) }
        }
    }

    /// The person's Discard outside merge state on a commit card: the engine clears it (files and index untouched),
    /// then the card is built again from what is staged now, as an ordinary commit.
    func discardOutsideMerge(_ key: String, _ card: CodeActionCard) async {
        do {
            _ = try await git.discardOutsideMerge()
        } catch {
            cards.set(key) { $0.note = Self.message(error) }
            return
        }
        await host.workspace?.git?.refresh()
        await cards.rebuild(key, card, note: nil)
    }

    func rebuildPush(_ card: CodeActionCard) async -> CodeActionCard {
        guard let plan = card.push else { return card }
        switch await buildPush(branch: plan.branch, remoteName: plan.remoteName, setUpstream: plan.setUpstream) {
        case .success(let built): return built
        case .failure(let refusal):
            var blocked = card
            blocked.state = .blocked
            blocked.note = refusal.note ?? AppLocalized("Git couldn’t do that.")
            return blocked
        }
    }

    // MARK: Answers

    /// A tool's refusal: what the model reads, and what a card being built again says (nil: the general sentence).
    struct Refusal: Error {
        let result: EditorHostToolResult
        var note: String?

        init(_ result: EditorHostToolResult, note: String? = nil) {
            self.result = result
            self.note = note
        }
    }

    private func done(_ text: String) -> EditorHostToolResult { EditorHostToolResult(text: text, success: true, imagePNG: nil) }

    /// The card's outcome as the tool's result: done is a success; declined, waiting and failures are not.
    func answer(_ text: String) -> EditorHostToolResult {
        EditorHostToolResult(text: text, success: text.contains("\"status\":\"done\""), imagePNG: nil)
    }

    private func failure(_ error: Error) -> EditorHostToolResult {
        CodeAgentTools.fail("git_" + Self.code(error), Self.reason(error))
    }

    static func code(_ error: Error) -> String {
        switch error as? CodeFailure {
        case .git(let failure): failure.code
        case .dirty: "dirty"
        default: "failed"
        }
    }

    /// One English line for the model (never the engine's message, which can hold paths).
    static func reason(_ error: Error) -> String {
        switch error as? CodeFailure {
        case .git(let failure):
            switch failure.code {
            case "rejected": "push rejected: pull first"
            case "nothingToCommit": "nothing is staged to commit"
            case "conflict": "conflicts are left in the index: " + failure.paths.prefix(20).joined(separator: ", ")
            case "notRepo": "the project has no git repository of its own"
            case "unsafeRepo": "the engine won't work on this repository"
            case "auth": "the remote wants a sign-in Senko doesn't have, or refused it"
            case "network": "couldn't reach the remote"
            case "notFound": "nothing at the remote's address"
            default: failure.code
            }
        case .dirty(let paths): "open files have unsaved edits: " + paths.prefix(20).joined(separator: ", ")
        case .hostKeyUnknown, .hostKeyChanged: "the remote server's host key isn't trusted; the user checks it from the Git tab's Pull or Push"
        default:
            error is GitHostKeyQuestion
                ? "the remote server's host key isn't trusted; the user checks it from the Git tab's Pull or Push"
                : "git couldn't do that"
        }
    }

    /// The card's sentence for a failure.
    static func message(_ error: Error) -> String {
        if let question = error as? GitHostKeyQuestion { return CodeGitMessages.hostKey(question) }
        if case .git(let failure)? = error as? CodeFailure { return CodeGitMessages.message(failure) }
        if case .dirty? = error as? CodeFailure { return CodeGitMessages.saveFirst }
        return CodeFailure.message(for: error)
    }
}
