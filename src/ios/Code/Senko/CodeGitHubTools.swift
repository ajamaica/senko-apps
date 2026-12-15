import Foundation

/// Senko's GitHub tools for an open project (Phase 4 Task 10). `github_checks` reads the checks of a branch and answers
/// with names and summaries only (no URLs, no log text: failure context reaches the model only through Fix this's chip,
/// in the next request's note), and leaves a live checks card. `github_pr_create` only makes a pull-request card and
/// waits for the person: the pull request is created here only from the card's own button, with the repository, head,
/// base, title and body the card shows then, and only while the head branch is on GitHub at the commit the card shows
/// (it never pushes). The repository is the github.com one the app stores for the branch's remote
/// (`CodeProjectSettings.remotes`), never one the repository's config names. Android twin: code/senko/CodeGitHubTools.kt.
@MainActor
struct CodeGitHubTools {
    let host: CodeEditorHost

    private var git: CodeGitClient { CodeGitClient(session: host.session) }
    private var settings: CodeProjectSettingsStore { host.projectSettings }
    private var cards: CodeActionCards { host.actionCards }

    static let maxSummaryCharacters = 500

    // l10n-ok: everything the model reads here is English.

    /// The github.com repository of `remote`'s stored URL.
    func target(remote: String) -> (owner: String, repo: String)? {
        settings.settings(host.project.id).remotes[remote].flatMap(CodeGitModel.gitHubRepo)
    }

    private func remoteName(_ status: GitStatus) -> String { status.upstreamRemote ?? "origin" }

    // MARK: github_checks

    func checksTool(_ args: ToolArguments, key: String) async -> EditorHostToolResult {
        do {
            let status = try await git.status()
            guard let ref = args.string("ref") ?? status.branch, GitHubNames.isBranch(ref) else {
                return CodeAgentTools.fail("invalid_args", "ref must be a branch name.")
            }
            guard let target = target(remote: remoteName(status)) else { return noGitHub }
            let runs = try await cards.github().checkRuns(owner: target.owner, repo: target.repo, ref: ref, etag: nil)?.runs ?? []
            let rows = CodeChecksCardView.rows(runs).map { CodeChecksCard.Check(name: $0.name, status: $0.status, url: nil) }
            host.cards.update(key, sessionID: host.chatSessionID) {
                $0.checks = CodeChecksCard(branch: ref, checks: rows, repo: "\(target.owner)/\(target.repo)")
            }
            return EditorHostToolResult(text: Self.summary(runs), success: true, imagePNG: nil)
        } catch let failure as GitHubFailure {
            return Self.gitHubFailure(failure)
        } catch {
            return CodeAgentTools.fail("git_" + CodeGitTools.code(error), CodeGitTools.reason(error))
        }
    }

    /// `{"state":"failed"|"passed"|"pending","checks":n,"failed":[{"name","summary"}]}`: names and summaries as plain
    /// text, no links.
    static func summary(_ runs: [GitHubCheckRun]) -> String {
        let failed = runs.filter(\.isFailure)
        let state = !failed.isEmpty ? "failed" : CodeChecksModel.summary(of: runs) == .passed ? "passed" : "pending"
        // The whole answer stays within `file_read`'s budget: failed checks past it are counted, not listed.
        var list: [[String: String]] = []
        var used = 0
        for run in failed {
            let summary = GitHubClient.plain(run.summary ?? run.title ?? run.conclusion ?? "")
            let entry = ["name": GitHubClient.plain(run.name),
                         "summary": summary.count > maxSummaryCharacters ? String(summary.prefix(maxSummaryCharacters)) + CodeContext.cutMarker : summary]
            let size = (entry["name"]?.count ?? 0) + (entry["summary"]?.count ?? 0)
            if used + size > CodeGitTools.maxDiffCharacters { break }
            used += size
            list.append(entry)
        }
        var answer: [String: Any] = ["state": state, "checks": runs.count, "failed": list]
        if list.count < failed.count { answer["moreFailed"] = failed.count - list.count }
        return CodeActionCards.answer(answer)
    }

    // MARK: github_pr_create

    func pullRequestTool(_ args: ToolArguments, key: String) async -> EditorHostToolResult {
        guard let title = args.string("title"), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return CodeAgentTools.fail("invalid_args", "title is required.")
        }
        let body = args.string("body") ?? ""
        do {
            let status = try await git.status()
            guard let head = status.branch, GitHubNames.isBranch(head), let headOid = status.head else {
                return CodeAgentTools.fail("detached", "Switch to a branch with commits first.")
            }
            let remote = remoteName(status)
            guard let target = target(remote: remote) else { return noGitHub }
            switch await buildPullRequest(owner: target.owner, repo: target.repo, remote: remote, head: head, headOid: headOid,
                                          base: args.string("base"), title: title, body: body) {
            case .failure(let refusal): return refusal.result
            case .success(let card):
                return CodeGitTools(host: host).answer(await cards.propose(key, card))
            }
        } catch {
            return CodeAgentTools.fail("git_" + CodeGitTools.code(error), CodeGitTools.reason(error))
        }
    }

    func buildPullRequest(owner: String, repo: String, remote: String, head: String, headOid: String, base: String?,
                          title: String, body: String) async -> Result<CodeActionCard, CodeGitTools.Refusal> {
        let client = cards.github()
        do {
            let repository = try await client.repository(owner: owner, repo: repo)
            let local = ((try? await git.branches()) ?? []).filter { !$0.remote && $0.name != head }.map(\.name)
            var seen = Set<String>()
            let bases = ([repository.defaultBranch] + local).filter { GitHubNames.isBranch($0) && $0 != head && seen.insert($0).inserted }
            let chosen = base.flatMap { bases.contains($0) ? $0 : nil } ?? bases.first ?? repository.defaultBranch
            let onGitHub = try await client.branchHead(owner: owner, repo: repo, branch: head)
            let plan = CodeActionCard.PullRequest(owner: owner, repo: repo, remoteName: remote, head: head, headOid: headOid,
                                                  base: chosen, title: title, body: body, bases: bases)
            var card = CodeActionCard(kind: .pullRequest, state: .ready, version: 0, pullRequest: plan)
            if onGitHub != headOid {
                card.state = .blocked
                card.note = AppLocalized("This branch isn’t on GitHub at this commit. Push it first, then ask again.")
            }
            return .success(card)
        } catch let failure as GitHubFailure {
            return .failure(.init(Self.gitHubFailure(failure), note: CodeGitHub.message(failure)))
        } catch {
            return .failure(.init(CodeAgentTools.fail("github_failed", "GitHub couldn't be reached."), note: CodeGitHub.message(.network)))
        }
    }

    /// The card's Open pull request: with the title, body and base the card shows now, and only while the branch is
    /// still at the shown commit here and on GitHub and the stored remote is still that repository.
    func open(_ key: String, _ card: CodeActionCard) async {
        guard let plan = card.pullRequest else { return }
        guard !plan.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, plan.base != plan.head, GitHubNames.isBranch(plan.base) else {
            cards.set(key) { $0.state = .ready; $0.note = AppLocalized("Add a title and pick another branch to merge into.") }
            return
        }
        let localHead = (try? await git.log(ref: plan.head, skip: 0, limit: 1))?.first?.oid
        guard let now = target(remote: plan.remoteName), now.owner == plan.owner, now.repo == plan.repo, localHead == plan.headOid else {
            return await cards.rebuild(key, card, note: AppLocalized("The branch or its remote changed since the card was made. Read it again."))
        }
        let client = cards.github()
        do {
            guard try await client.branchHead(owner: plan.owner, repo: plan.repo, branch: plan.head) == plan.headOid else {
                return await cards.rebuild(key, card, note: AppLocalized("The branch or its remote changed since the card was made. Read it again."))
            }
            let pull = try await client.createPullRequest(owner: plan.owner, repo: plan.repo, title: plan.title, body: plan.body,
                                                          head: plan.head, base: plan.base)
            var values: [String: Any] = ["status": "done", "number": pull.number]
            if let page = CodeGitHub.pullPage(owner: plan.owner, repo: plan.repo, number: pull.number) { values["url"] = page.absoluteString }
            cards.ended(key, state: .done, result: "#\(pull.number)", answer: CodeActionCards.answer(values),
                        later: "The person opened pull request #\(pull.number) from your card.")
        } catch let failure as GitHubFailure {
            cards.ended(key, state: .failed, note: CodeGitHub.message(failure),
                        answer: CodeActionCards.answer(["status": "failed", "reason": Self.reason(failure)]),
                        later: "Your pull request card failed when the person tapped it: \(Self.reason(failure)).")
        } catch {
            cards.ended(key, state: .failed, note: CodeGitHub.message(.network),
                        answer: CodeActionCards.answer(["status": "failed", "reason": "GitHub couldn't be reached"]),
                        later: "Your pull request card failed: GitHub couldn't be reached.")
        }
    }

    func rebuildPullRequest(_ card: CodeActionCard) async -> CodeActionCard {
        guard let plan = card.pullRequest else { return card }
        let headOid = (try? await git.log(ref: plan.head, skip: 0, limit: 1))?.first?.oid
        guard let target = target(remote: plan.remoteName), let headOid else {
            var blocked = card
            blocked.state = .blocked
            blocked.note = AppLocalized("The branch or its remote changed since the card was made. Ask Senko again.")
            return blocked
        }
        switch await buildPullRequest(owner: target.owner, repo: target.repo, remote: plan.remoteName, head: plan.head,
                                      headOid: headOid, base: plan.base, title: plan.title, body: plan.body) {
        case .success(let built): return built
        case .failure(let refusal):
            var blocked = card
            blocked.state = .blocked
            blocked.note = refusal.note
            return blocked
        }
    }

    // MARK: Answers

    private var noGitHub: EditorHostToolResult {
        CodeAgentTools.fail("no_github_remote", "The branch's remote isn't a github.com repository Senko has stored. Ask the user to push once from the Git tab.")
    }

    static func reason(_ failure: GitHubFailure) -> String {
        switch failure {
        case .notSignedIn: "GitHub isn't connected, or refused the token; the user connects it in Settings › Integrations"
        case .missingScopes: "the GitHub token lacks access Code needs"
        case .noPushAccess: "the account can't push to this repository"
        case .prExists: "a pull request for this branch is already open"
        case .rateLimited: "GitHub asked to wait (rate limit)"
        case .network: "GitHub couldn't be reached"
        case .http(let status): "GitHub answered \(status)"
        case .invalidRequest: "a name, branch or title GitHub won't take"
        case .badResponse: "GitHub's answer couldn't be read"
        }
    }

    static func gitHubFailure(_ failure: GitHubFailure) -> EditorHostToolResult {
        CodeAgentTools.fail("github_failed", reason(failure))
    }
}
