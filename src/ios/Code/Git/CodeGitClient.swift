import Foundation

/// The Git tab's engine calls for one open project (SE_GIT_*), through its `CodeSession` (`git`, `gitJob`: outside the
/// session's lock, like `classify`). An actor: its calls run one at a time, in the order they were made, off the main
/// thread. Network actions (fetch, pull, push) start an engine job and answer its `CodeJobStream`; their URL is always
/// the one the app stores (`CodeProjectSettings.remotes`), passed in per call, never one the repository's config names.
/// Refusals throw `CodeFailure` (`.dirty`, `.git(CodeGitError)` with the engine's stable code and paths, …).
/// Android twin: code/git/CodeGitClient.kt.
actor CodeGitClient {
    let session: CodeSession

    init(session: CodeSession) { self.session = session }

    func status() throws -> GitStatus {
        try session.git(.gitStatus, Empty()).decode(GitStatus.self)
    }

    func diff(path: String, staged: Bool) throws -> FileDiff {
        struct Request: Encodable { let path: String; let staged: Bool }
        return try session.git(.gitDiff, Request(path: path, staged: staged)).decode(FileDiff.self)
    }

    /// The file as it is, or only `hunks` (ids from its unstaged diff; a stale one is `staleHunk`, nothing staged).
    func stage(_ path: String, hunks: [String]?) throws -> GitStatus {
        try session.git(.gitStage, Hunks(path: path, hunks: hunks)).decode(GitStatus.self)
    }

    func unstage(_ path: String, hunks: [String]?) throws -> GitStatus {
        try session.git(.gitUnstage, Hunks(path: path, hunks: hunks)).decode(GitStatus.self)
    }

    /// Stage all: every file of `paths` whole, in one engine call, one status back (a refused path stages none).
    func stage(paths: [String]) throws -> GitStatus {
        try session.git(.gitStage, ["paths": paths]).decode(GitStatus.self)
    }

    /// Unstage all: every file of `paths` back to HEAD's entry, in one engine call, one status back.
    func unstage(paths: [String]) throws -> GitStatus {
        try session.git(.gitUnstage, ["paths": paths]).decode(GitStatus.self)
    }

    /// Commits the index on HEAD (a merge's commit while merging); the new commit's id. With `expectTree`,
    /// `expectParents` and `expectBranch` (what a dry run showed), only if the tree of the index's entries, the parents
    /// (in order) and the checked-out branch are still exactly those: else the engine's `stale` and nothing is written.
    func commit(message: String, author: GitAuthor, expectTree: String? = nil, expectParents: [String]? = nil,
                expectBranch: String? = nil) throws -> String {
        struct Request: Encodable {
            let message: String; let author: GitAuthor; let expectTree: String?; let expectParents: [String]?
            let expectBranch: String?
        }
        struct Answer: Decodable { let oid: String }
        return try session.git(.gitCommit, Request(message: message, author: author, expectTree: expectTree,
                                                   expectParents: expectParents, expectBranch: expectBranch)).decode(Answer.self).oid
    }

    /// The commit `commit` would make now (SE_GIT_COMMIT dryRun): its tree, parents and files, after the same checks.
    /// Nothing is committed.
    func commitPreview(message: String, author: GitAuthor) throws -> GitCommitPreview {
        struct Request: Encodable { let message: String; let author: GitAuthor; let dryRun = true }
        return try session.git(.gitCommit, Request(message: message, author: author)).decode(GitCommitPreview.self)
    }

    func branches() throws -> [GitBranch] {
        try session.git(.gitBranches, Empty()).decode([GitBranch].self)
    }

    /// A new branch at `from` (default HEAD), switched to when `checkout`.
    func createBranch(_ name: String, from: String? = nil, checkout: Bool) throws -> GitStatus {
        struct Request: Encodable { let name: String; let from: String?; let checkout: Bool }
        return try session.git(.gitBranchCreate, Request(name: name, from: from, checkout: checkout)).decode(GitStatus.self)
    }

    func checkout(_ ref: String) throws -> GitStatus {
        try session.git(.gitCheckout, ["ref": ref]).decode(GitStatus.self)
    }

    func stash(_ op: StashOp) throws -> GitStatus {
        struct Request: Encodable { let op: String; let index: Int?; let message: String?; let includeUntracked: Bool? }
        let request: Request = switch op {
        case .push(let message, let untracked): Request(op: "push", index: nil, message: message, includeUntracked: untracked)
        case .pop(let index): Request(op: "pop", index: index, message: nil, includeUntracked: nil)
        case .apply(let index): Request(op: "apply", index: index, message: nil, includeUntracked: nil)
        case .drop(let index): Request(op: "drop", index: index, message: nil, includeUntracked: nil)
        }
        let output = try session.git(.gitStash, request)
        // Drop answers the status too; read it again if the shape ever differs.
        if let answer = try? output.decode(GitStatus.self) { return answer }
        return try status()
    }

    func stashList() throws -> [GitStashEntry] {
        try session.git(.gitStash, ["op": "list"]).decode([GitStashEntry].self)
    }

    /// Newest first, from HEAD (or `ref`); at most 200 a call.
    func log(ref: String? = nil, skip: Int, limit: Int) throws -> [GitCommit] {
        struct Request: Encodable { let ref: String?; let skip: Int; let limit: Int }
        return try session.git(.gitLog, Request(ref: ref, skip: skip, limit: min(max(limit, 1), 200))).decode([GitCommit].self)
    }

    /// The remotes the repository's own config names ("Not used by Senko yet" until confirmed).
    func remotes() throws -> [GitRemote] {
        try session.git(.gitRemotes, Empty()).decode([GitRemote].self)
    }

    func conflicts() throws -> [GitConflict] {
        try session.git(.gitConflicts, Empty()).decode([GitConflict].self)
    }

    func resolve(_ path: String, take: ConflictTake) throws -> GitStatus {
        struct Request: Encodable { let path: String; let take: ConflictTake }
        return try session.git(.gitResolve, Request(path: path, take: take)).decode(GitStatus.self)
    }

    /// Makes the project folder a repository on `main` with nothing committed (the person's tap only).
    func initRepository() throws -> GitStatus {
        try session.git(.gitInit, Empty()).decode(GitStatus.self)
    }

    /// Clears a merge started outside Senko (`.git/MERGE_HEAD` and the rest, no record of the engine's): the person's
    /// tap only (the Git tab, a commit card). Files and the index stay as they are.
    func discardOutsideMerge() throws -> GitStatus {
        try session.git(.gitDiscardMerge, Empty()).decode(GitStatus.self)
    }

    func abortMerge() throws -> GitAbortResult {
        try session.git(.gitAbortMerge, Empty()).decode(GitAbortResult.self)
    }

    // MARK: Network jobs (the URL is the app's, re-read at the tap)

    nonisolated func fetch(url: String, remoteName: String, unshallow: Bool) throws -> CodeJobStream {
        struct Request: Encodable { let url: String; let remoteName: String; let unshallow: Bool }
        return CodeJobStream(job: try session.gitJob(.gitFetch, Request(url: url, remoteName: remoteName, unshallow: unshallow)))
    }

    /// `author` is required for a merge (its commit, when clean).
    nonisolated func pull(url: String, remoteName: String, mode: PullMode, author: GitAuthor?) throws -> CodeJobStream {
        struct Request: Encodable { let url: String; let remoteName: String; let mode: PullMode; let author: GitAuthor? }
        return CodeJobStream(job: try session.gitJob(.gitPull, Request(url: url, remoteName: remoteName, mode: mode, author: author)))
    }

    /// What pushing `expect` as `branch` to `url` would send, asked of the remote itself (a job: it connects).
    nonisolated func outgoing(url: String, branch: String, expect: String) throws -> CodeJobStream {
        struct Request: Encodable { let url: String; let branch: String; let expect: String }
        return CodeJobStream(job: try session.gitJob(.gitOutgoing, Request(url: url, branch: branch, expect: expect)))
    }

    /// Pushes exactly `expect` (the head the person saw) to `branch`, never forced; `stale` when the branch moved. With
    /// `outgoing` (what Check what will be sent answered, as the card showed it), the engine works the list out again
    /// on the push's own connection just before it sends and refuses `stale` when anything differs.
    nonisolated func push(url: String, remoteName: String, branch: String, expect: String, setUpstream: Bool,
                          outgoing: GitPushShown? = nil) throws -> CodeJobStream {
        struct Request: Encodable {
            let url: String; let remoteName: String; let branch: String; let expect: String; let setUpstream: Bool
            let outgoing: GitPushShown?
        }
        return CodeJobStream(job: try session.gitJob(.gitPush, Request(url: url, remoteName: remoteName, branch: branch,
                                                                       expect: expect, setUpstream: setUpstream,
                                                                       outgoing: outgoing)))
    }

    /// Follows `stream` to its end: the decoded answer, or the job's failure thrown as `CodeFailure` (`.git(noJob)` when
    /// the engine lost it). `progress` hears each report as it comes.
    static func finish<T: Decodable>(_ stream: CodeJobStream, as type: T.Type,
                                     progress: @Sendable (CodeJobProgress) -> Void = { _ in }) async throws -> T {
        for await event in stream {
            switch event {
            case .output: continue
            case .progress(let report): progress(report)
            case .lost: throw CodeFailure.git(CodeGitError(code: "noJob"))
            case .done(let status, let result):
                if status == 0, let result { return try CodeOutput(bytes: result, project: 0, revision: 0).decode(T.self) }
                let body = result.flatMap { try? JSONDecoder().decode(CodeJobFailureBody.self, from: $0) }
                // An SSH remote's host key: the question the Git tab asks, with what the engine saw.
                if let body, let question = GitHostKeyQuestion(code: body.failure, detail: body.detail) {
                    throw question
                }
                throw CodeFailure.job(body ?? CodeJobFailureBody(failure: "internal", detail: nil))
            }
        }
        // Ended without its end (the stream was cancelled).
        throw CodeFailure.git(CodeGitError(code: "cancelled"))
    }

    private struct Empty: Encodable {}
    private struct Hunks: Encodable { let path: String; let hunks: [String]? }
}
