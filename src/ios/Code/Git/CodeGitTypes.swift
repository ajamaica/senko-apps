import Foundation

// Codable twins of the engine's git JSON (senko_code.h, SE_GIT_*). Everything in them comes from the repository (paths,
// branch names, messages, authors, diff text, remote addresses): untrusted, shown only through `CodeVisibleText`, as
// plain text, never as markdown or a link. Android twin: code/git/CodeGitClient.kt.

/// A file's change, from HEAD to the index ("index") or from the index to the folder ("worktree"). A word this build
/// doesn't know reads as `modified`.
enum GitChange: String, Codable, Sendable {
    case none, added, modified, deleted, renamed, typechange, untracked

    init(from decoder: Decoder) throws {
        self = GitChange(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .modified
    }
}

struct GitFileStatus: Codable, Hashable, Sendable {
    let path: String
    let index: GitChange
    let worktree: GitChange
    let conflicted: Bool
}

/// SE_GIT_STATUS (and what the other changing actions answer).
struct GitStatus: Codable, Equatable, Sendable {
    /// Nil: HEAD detached.
    var branch: String?
    /// Nil before the first commit.
    var head: String?
    /// "origin/main".
    var upstream: String?
    var ahead: Int
    var behind: Int
    var shallow: Bool
    var merging: Bool
    /// While merging: the parents the next commit gets, in order (HEAD's commit, then each merged one), from the engine's
    /// own record (the commit's source); nil otherwise. The only source the commit form shows.
    var mergeParents: [String]?
    /// A `.git/MERGE_HEAD` the engine's own pull did not record: a merge started outside Senko. No parents come from
    /// it; the commit refuses (`outsideMerge`) until the person discards it (`CodeGitClient.discardOutsideMerge`).
    var outsideMerge: Bool?
    var files: [GitFileStatus]
    var truncated: Bool

    var staged: [GitFileStatus] { files.filter { !$0.conflicted && $0.index != .none } }
    var unstaged: [GitFileStatus] { files.filter { !$0.conflicted && $0.worktree != .none } }
    var conflicted: [GitFileStatus] { files.filter(\.conflicted) }
    /// The upstream's remote name ("origin" of "origin/main").
    var upstreamRemote: String? { upstream.flatMap { $0.split(separator: "/", maxSplits: 1).first.map(String.init) } }
}

struct GitDiffLine: Codable, Hashable, Sendable {
    /// " ", "+" or "-".
    let kind: String
    let text: String
    let old: Int?
    let new: Int?
}

struct GitHunk: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let header: String
    let oldStart: Int
    let oldLines: Int
    let newStart: Int
    let newLines: Int
    let lines: [GitDiffLine]
}

/// SE_GIT_DIFF: the folder against the index, or (staged) the index against HEAD.
struct FileDiff: Codable, Hashable, Sendable {
    let path: String
    let binary: Bool
    let truncated: Bool
    let hunks: [GitHunk]
}

/// SE_GIT_BRANCHES: local branches, then remote-tracking ones ("origin/main", `remote`).
struct GitBranch: Codable, Hashable, Sendable {
    let name: String
    let current: Bool
    let upstream: String?
    let ahead: Int
    let behind: Int
    let remote: Bool
}

/// SE_GIT_LOG.
struct GitCommit: Codable, Hashable, Sendable {
    let oid: String
    let summary: String
    /// "Name <email>".
    let author: String
    /// Seconds since 1970 UTC.
    let time: Int64
    let parents: [String]

    /// The author's name alone (what the history row shows).
    var authorName: String {
        guard let open = author.lastIndex(of: "<") else { return author }
        return author[..<open].trimmingCharacters(in: .whitespaces)
    }
}

/// SE_GIT_STASH list.
struct GitStashEntry: Codable, Hashable, Sendable {
    let index: Int
    let message: String
    let oid: String
}

/// SE_GIT_REMOTES: a remote the repository's own config names (never used until the person confirms it).
struct GitRemote: Codable, Hashable, Sendable {
    let name: String
    let url: String
    let host: String
    /// "https", "ssh", "file" or "other".
    let kind: String
    let source: String

}

/// A remote's address split into the parts "Use this remote?" shows (scheme, user, host, port, path), each exactly as
/// it is written in the address, by plain splitting (never a URL parser that could read it another way). `url` is
/// those parts put back together; an address that doesn't come back character for character is not split (nil), so
/// what is stored is always exactly what was shown. scp-like `user@host:path` is ssh with `scpLike` set.
struct GitRemoteParts: Equatable, Sendable {
    let scheme: String
    let user: String
    let host: String
    let port: String
    let path: String
    let scpLike: Bool

    init?(_ address: String) {
        if let separator = address.range(of: "://") {
            scheme = String(address[..<separator.lowerBound])
            let rest = address[separator.upperBound...]
            let slash = rest.firstIndex(of: "/") ?? rest.endIndex
            let authority = rest[..<slash]
            path = String(rest[slash...])
            var hostPort = authority
            if let at = authority.lastIndex(of: "@") {
                user = String(authority[..<at])
                hostPort = authority[authority.index(after: at)...]
            } else {
                user = ""
            }
            if hostPort.hasPrefix("["), let close = hostPort.firstIndex(of: "]") {
                host = String(hostPort[...close])
                let after = hostPort[hostPort.index(after: close)...]
                port = after.hasPrefix(":") ? String(after.dropFirst()) : String(after)
            } else if let colon = hostPort.lastIndex(of: ":") {
                host = String(hostPort[..<colon])
                port = String(hostPort[hostPort.index(after: colon)...])
            } else {
                host = String(hostPort)
                port = ""
            }
            scpLike = false
        } else if let colon = address.firstIndex(of: ":"), !address[..<colon].contains("/") {
            let authority = address[..<colon]
            if let at = authority.lastIndex(of: "@") {
                user = String(authority[..<at])
                host = String(authority[authority.index(after: at)...])
            } else {
                user = ""
                host = String(authority)
            }
            scheme = "ssh"
            port = ""
            path = String(address[address.index(after: colon)...])
            scpLike = true
        } else {
            return nil
        }
        guard url == address else { return nil }
    }

    /// The parts put back together: exactly the address they came from.
    var url: String {
        let who = user.isEmpty ? "" : user + "@"
        if scpLike { return who + host + ":" + path }
        return scheme + "://" + who + host + (port.isEmpty ? "" : ":" + port) + path
    }

    /// Code may store it: it names a host (a `file://` remote only in DEBUG test runs with `-codeTestRemotes`).
    var usable: Bool {
        if !host.isEmpty { return true }
        #if DEBUG
        return scheme == "file" && ProcessInfo.processInfo.arguments.contains("-codeTestRemotes")
        #else
        return false
        #endif
    }
}

/// SE_GIT_CONFLICTS.
struct GitConflict: Codable, Hashable, Sendable {
    struct Sides: Codable, Hashable, Sendable { let base: Bool; let ours: Bool; let theirs: Bool }
    let path: String
    let binary: Bool
    let truncated: Bool
    let present: Sides
    let base: String?
    let ours: String?
    let theirs: String?
}

enum PullMode: String, Codable, Sendable { case ff, merge }

/// How SE_GIT_RESOLVE settles a file: ours (HEAD's), theirs, or the folder's copy as the person edited it.
enum ConflictTake: String, Codable, Sendable { case ours, theirs, working }

/// SE_GIT_STASH's changing operations (the list is `CodeGitClient.stashList`).
enum StashOp: Equatable, Sendable {
    case push(message: String?, includeUntracked: Bool)
    case pop(Int), apply(Int), drop(Int)
}

/// Who a commit is by.
typealias GitAuthor = CodeCommitIdentity

/// SE_GIT_ABORT_MERGE: the status, and the files a pull's undo left as they are (edited since).
struct GitAbortResult: Decodable, Equatable, Sendable {
    let status: GitStatus
    let kept: [String]

    init(from decoder: Decoder) throws {
        status = try GitStatus(from: decoder)
        struct Kept: Decodable { let kept: [String]? }
        kept = (try? Kept(from: decoder).kept) ?? []
    }
}

/// SE_GIT_COMMIT with dryRun: the tree the index would commit, the parents in order, and the files against the first
/// parent.
struct GitCommitPreview: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        let path: String
        let change: GitChange
    }
    /// The checked-out branch; nil when HEAD is detached. Passed back as `expectBranch`.
    var branch: String? = nil
    let tree: String
    let parents: [String]
    let files: [File]
    let truncated: Bool
}

/// SE_GIT_OUTGOING: what a push of a commit would send, from the remote's own answer for its branch (never a
/// `refs/remotes` ref). `state`: "new", "ahead", "upToDate" or "diverged"; `commits` newest first (50 at most); `count`
/// all of them, exact unless `countExact` is false.
struct GitOutgoing: Codable, Equatable, Sendable {
    struct Commit: Codable, Equatable, Sendable {
        let oid: String
        let summary: String
    }
    let remoteOid: String?
    let state: String
    let commits: [Commit]
    let count: Int
    let countExact: Bool
    /// Names this answer (the engine's); a push bound to it (`GitPushShown`) refuses `stale` when anything differs.
    var digest: String? = nil
}

/// SE_GIT_PUSH's `outgoing`: what Check what will be sent answered (`remoteOid`, `count`, `digest`), as shown.
struct GitPushShown: Codable, Equatable, Sendable {
    let remoteOid: String?
    let count: Int
    let digest: String

    /// `remoteOid` goes as JSON null when the remote had no such branch (the engine reads a missing one the same).
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(remoteOid, forKey: .remoteOid)
        try c.encode(count, forKey: .count)
        try c.encode(digest, forKey: .digest)
    }
}

/// An SSH remote's host key met by a fetch, pull or push (a git job's `hostKeyUnknown` / `hostKeyChanged` with its
/// detail): the Git tab asks with the same sheet Settings › Build machines uses. The host's text, shown only through
/// `CodeVisibleText` / `CodeExactText`.
enum GitHostKeyQuestion: Error, Equatable, Sendable {
    case unknown(BuildMachineHostKey)
    case changed(host: String, port: Int, expected: String, actual: String)

    /// Nil for any other code, or a host-key code without the detail the person would check.
    init?(code: String, detail: CodeFailureDetail?) {
        switch code {
        case "hostKeyUnknown":
            guard let host = detail?.host, let port = detail?.port, let fingerprint = detail?.fingerprint else { return nil }
            self = .unknown(BuildMachineHostKey(host: host, port: port, fingerprint: fingerprint))
        case "hostKeyChanged":
            guard let host = detail?.host, let port = detail?.port, let expected = detail?.expected,
                  let actual = detail?.actual else { return nil }
            self = .changed(host: host, port: port, expected: expected, actual: actual)
        default:
            return nil
        }
    }
}

struct GitPushResult: Codable, Equatable, Sendable {
    let branch: String
    let oid: String
    let tracking: String
    let upstream: String?
}

struct GitPullResult: Codable, Equatable, Sendable {
    /// "upToDate", "fastForward", "merged" or "conflicts".
    let outcome: String
    let head: String?
    let conflicts: [String]
}

struct GitFetchResult: Codable, Equatable, Sendable {
    let updated: Int
    let shallow: Bool
}
