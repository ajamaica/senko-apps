import Foundation

// What Code knows of the person's GitHub account and of their repositories, pull requests and checks, as GitHubClient
// reads them from the REST API (decoded leniently: an entry that doesn't fit is dropped, never the page). None of these
// holds the token. Android twin: code/git/GitHubAccount.kt.

/// The signed-in account: who commits, and what the token may do.
struct GitHubAccount: Codable, Equatable, Sendable {
    enum TokenKind: String, Codable, Sendable {
        /// `ghp_…` and other OAuth tokens: GitHub lists their scopes (`X-OAuth-Scopes`).
        case classic
        /// `github_pat_…`: permissions per repository, no scopes to check.
        case fineGrained
    }

    let login: String
    let name: String?
    let id: Int64
    /// The address commits are made with: the account's primary, verified, public address, else GitHub's noreply one.
    let commitEmail: String
    let tokenKind: TokenKind
    /// A classic token's scopes; nil when GitHub didn't say (fine-grained tokens).
    let scopes: Set<String>?

    /// What Code needs a classic token to have: push (`repo`) and changing workflow files (`workflow`).
    static let requiredScopes: Set<String> = ["repo", "workflow"]

    /// The required scopes a classic token lacks; none for a fine-grained token or unknown scopes.
    var missingScopes: Set<String> {
        guard tokenKind == .classic, let scopes else { return [] }
        return Self.requiredScopes.subtracting(scopes)
    }

    /// GitHub's private commit address for an account.
    static func noreplyEmail(id: Int64, login: String) -> String { "\(id)+\(login)@users.noreply.github.com" }
}

/// One repository the account can reach.
struct GitHubRepo: Codable, Equatable, Hashable, Sendable, Identifiable {
    let id: Int64
    let name: String
    /// `owner/name`, checked to be safe in `https://github.com/<fullName>.git`.
    let fullName: String
    let owner: String
    let isPrivate: Bool
    let defaultBranch: String
    let htmlURL: URL?
    /// Whether the account may push; nil when GitHub didn't say.
    let canPush: Bool?
    let pushedAt: Date?
}

/// A pull request GitHub made.
struct GitHubPull: Codable, Equatable, Sendable {
    let number: Int
    let htmlURL: URL
    let state: String
    let title: String
    let head: String
    let base: String
    let draft: Bool
}

/// One check run of a commit.
struct GitHubCheckRun: Codable, Equatable, Hashable, Sendable, Identifiable {
    let id: Int64
    let name: String
    /// `queued`, `in_progress`, `completed`, `waiting`, `requested` or `pending`.
    let status: String
    /// Once completed: `success`, `failure`, `neutral`, `cancelled`, `skipped`, `timed_out`, `action_required`,
    /// `startup_failure` or `stale`.
    let conclusion: String?
    let htmlURL: URL?
    let detailsURL: URL?
    /// The app that made it (`github-actions` has a job log).
    let appSlug: String?
    let title: String?
    let summary: String?
    let annotationsCount: Int

    static let failingConclusions: Set<String> = ["failure", "timed_out", "cancelled", "action_required", "startup_failure"]

    var isCompleted: Bool { status == "completed" }
    var isFailure: Bool { isCompleted && conclusion.map(Self.failingConclusions.contains) == true }
}

/// Why a GitHub request didn't give an answer. The descriptions name no repository, URL or token: errors end up in
/// crash reports and logs.
enum GitHubFailure: Error, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, LocalizedError {
    /// No token, or GitHub refused it (401).
    case notSignedIn
    /// A classic token without these scopes.
    case missingScopes(Set<String>)
    /// The account can read the repository (`owner/name`) but not push to it.
    case noPushAccess(repo: String)
    /// An open pull request for the branch already exists, at this page.
    case prExists(url: URL)
    /// Out of requests until `reset`.
    case rateLimited(reset: Date)
    /// Any other HTTP status.
    case http(Int)
    /// A name, branch or text Code won't send (checked before any request).
    case invalidRequest
    /// An answer Code couldn't read, too large, or a redirect it won't follow.
    case badResponse
    /// No connection.
    case network

    var description: String {
        switch self {
        case .notSignedIn: "GitHubFailure.notSignedIn"
        case .missingScopes(let scopes): "GitHubFailure.missingScopes(\(scopes.sorted().joined(separator: ",")))"
        case .noPushAccess: "GitHubFailure.noPushAccess"
        case .prExists: "GitHubFailure.prExists"
        case .rateLimited: "GitHubFailure.rateLimited"
        case .http(let status): "GitHubFailure.http(\(status))"
        case .invalidRequest: "GitHubFailure.invalidRequest"
        case .badResponse: "GitHubFailure.badResponse"
        case .network: "GitHubFailure.network"
        }
    }

    var debugDescription: String { description }
    var errorDescription: String? { description }
}
