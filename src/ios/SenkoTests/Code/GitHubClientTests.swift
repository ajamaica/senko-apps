import SenkoCode
import XCTest
@testable import Senko

/// The GitHub REST client (Phase 4 Task 4a): sign-in check and token kind, the commit email, paginated repos, pull
/// requests, checks with ETags, the failure context for a failed check, redirects that drop the token, and the
/// credential provider that hands the token to the engine only for github.com. Every request goes to
/// `GitHubStubProtocol` (the session's only protocol), which answers from `src/shared/code/github-fixtures/`; nothing
/// reaches the network. Android twin: code/git/GitHubClientTest.kt.
final class GitHubClientTests: XCTestCase {
    private let token = "ghp_TESTTOKEN0123456789abcdefABCDEF0123"

    override func setUp() {
        super.setUp()
        GitHubStubProtocol.reset()
    }

    override func tearDown() {
        GitHubStubProtocol.reset()
        super.tearDown()
    }

    private func client(token: String? = nil) -> GitHubClient {
        let value = token ?? self.token
        return GitHubClient(token: { value }, session: GitHubClient.makeSession(protocolClasses: [GitHubStubProtocol.self]))
    }

    // MARK: Account

    func testClassicTokenMissingWorkflowScope() async throws {
        GitHubStubProtocol.route("GET /user") { _ in .json(githubFixture("user.json"), headers: ["X-OAuth-Scopes": "repo"]) }
        GitHubStubProtocol.route("GET /user/emails") { _ in .json(githubFixture("user_emails.json")) }
        let account = try await client().account()
        XCTAssertEqual(account.login, "octocat")
        XCTAssertEqual(account.name, "The Octocat")
        XCTAssertEqual(account.id, 583231)
        XCTAssertEqual(account.tokenKind, .classic)
        XCTAssertEqual(account.scopes, ["repo"])
        XCTAssertEqual(account.missingScopes, ["workflow"])
        XCTAssertEqual(GitHubClient.tokenURL(for: account), GitHubClient.newTokenURL)
        XCTAssertEqual(GitHubClient.newTokenURL.absoluteString,
                       "https://github.com/settings/tokens/new?scopes=repo,workflow&description=Senko%20Code")
    }

    func testFineGrainedTokenHasNoScopeCheck() async throws {
        GitHubStubProtocol.route("GET /user") { _ in .json(githubFixture("user.json")) }
        GitHubStubProtocol.route("GET /user/emails") { _ in .json(githubFixture("user_emails.json")) }
        let account = try await client(token: "github_pat_11AAAAAAA0123456789_abcdefghijklmnopqrstuvwxyz").account()
        XCTAssertEqual(account.tokenKind, .fineGrained)
        XCTAssertNil(account.scopes)
        XCTAssertEqual(account.missingScopes, [])
        XCTAssertEqual(GitHubClient.tokenURL(for: account).absoluteString, "https://github.com/settings/personal-access-tokens/new")
    }

    func testCommitEmailFallsBackToNoreply() async throws {
        GitHubStubProtocol.route("GET /user") { _ in .json(githubFixture("user.json"), headers: ["X-OAuth-Scopes": "repo, workflow"]) }
        GitHubStubProtocol.route("GET /user/emails") { _ in .status(404, body: Data(#"{"message":"Not Found"}"#.utf8)) }
        let account = try await client().account()
        XCTAssertEqual(account.commitEmail, "583231+octocat@users.noreply.github.com")
        XCTAssertEqual(account.scopes, ["repo", "workflow"])
        XCTAssertEqual(account.missingScopes, [])
    }

    /// A primary, verified, public address is the commit email; a private one never is (GitHub would refuse the push).
    func testCommitEmailUsesOnlyAPublicPrimaryAddress() async throws {
        GitHubStubProtocol.route("GET /user") { _ in .json(githubFixture("user.json")) }
        GitHubStubProtocol.route("GET /user/emails") { _ in .json(githubFixture("user_emails.json")) }
        let account = try await client().account()
        XCTAssertEqual(account.commitEmail, "octocat@github.com")

        GitHubStubProtocol.route("GET /user/emails") { _ in
            .json(Data(#"[{"email":"octocat@github.com","verified":true,"primary":true,"visibility":"private"}]"#.utf8))
        }
        let hidden = try await client().account()
        XCTAssertEqual(hidden.commitEmail, "583231+octocat@users.noreply.github.com")
    }

    func testNoTokenIsNotSignedInWithoutARequest() async {
        await assertGitHubThrows(GitHubFailure.notSignedIn) { _ = try await self.client(token: "  ").account() }
        GitHubStubProtocol.route("GET /user") { _ in .status(401, body: Data(#"{"message":"Bad credentials"}"#.utf8)) }
        await assertGitHubThrows(GitHubFailure.notSignedIn) { _ = try await self.client(token: "ghp_bad\ntoken").account() }
        XCTAssertTrue(GitHubStubProtocol.requests.isEmpty, "no request without a usable token")
        await assertGitHubThrows(GitHubFailure.notSignedIn) { _ = try await self.client().account() }
        XCTAssertEqual(GitHubStubProtocol.requests.count, 1)
    }

    /// Every API request carries the token as a bearer, GitHub's media type and API version and Senko's user agent,
    /// and goes to https://api.github.com only.
    func testRequestsCarryGitHubHeaders() async throws {
        GitHubStubProtocol.route("GET /user") { _ in .json(githubFixture("user.json")) }
        GitHubStubProtocol.route("GET /user/emails") { _ in .json(githubFixture("user_emails.json")) }
        _ = try await client().account()
        XCTAssertEqual(GitHubStubProtocol.requests.count, 2)
        for request in GitHubStubProtocol.requests {
            XCTAssertEqual(request.url?.scheme, "https")
            XCTAssertEqual(request.url?.host, "api.github.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(token)")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2022-11-28")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), SenkoUserAgent.default)
        }
    }

    // MARK: Repositories

    func testReposPaginate() async throws {
        GitHubStubProtocol.route("GET /user/repos?per_page=100&sort=pushed&page=1") { _ in
            .json(githubFixture("repos_page1.json"), headers: ["Link":
                #"<https://api.github.com/user/repos?per_page=100&sort=pushed&page=2>; rel="next", <https://api.github.com/user/repos?per_page=100&sort=pushed&page=2>; rel="last""#])
        }
        GitHubStubProtocol.route("GET /user/repos?per_page=100&sort=pushed&page=2") { _ in
            .json(githubFixture("repos_page2.json"), headers: ["Link":
                #"<https://api.github.com/user/repos?per_page=100&sort=pushed&page=1>; rel="prev", <https://api.github.com/user/repos?per_page=100&sort=pushed&page=1>; rel="first""#])
        }
        let github = client()
        let first = try await github.repos(page: 1)
        XCTAssertEqual(first.next, 2)
        XCTAssertEqual(first.repos.map(\.fullName), ["octocat/Hello-World", "octocat/Spoon-Knife"])
        XCTAssertEqual(first.repos[1].defaultBranch, "trunk")
        XCTAssertEqual(first.repos[1].isPrivate, true)
        XCTAssertEqual(first.repos[0].canPush, true)
        let second = try await github.repos(page: 2)
        XCTAssertNil(second.next)
        XCTAssertEqual(second.repos.map(\.fullName), ["octo-org/octo-repo"])
        XCTAssertEqual(second.repos[0].owner, "octo-org")
    }

    /// An entry whose name could not be cloned as `https://github.com/<fullName>.git` is dropped, not the page.
    func testReposDropEntriesWithUnsafeNames() async throws {
        GitHubStubProtocol.route("GET /user/repos?per_page=100&sort=pushed&page=1") { _ in
            .json(Data(#"[{"id":1,"name":"ok","full_name":"octocat/ok","owner":{"login":"octocat"},"private":false,"default_branch":"main"},{"id":2,"name":"..","full_name":"octocat/..","owner":{"login":"octocat"},"private":false,"default_branch":"main"},{"id":3,"name":"x","full_name":"octo/x?y","owner":{"login":"octo"},"private":false,"default_branch":"main"},{"id":4}]"#.utf8))
        }
        let page = try await client().repos(page: 1)
        XCTAssertEqual(page.repos.map(\.fullName), ["octocat/ok"])
    }

    func testNoPushAccess() async throws {
        GitHubStubProtocol.route("GET /repos/octo-org/octo-repo") { _ in .json(githubFixture("repo_permissions.json")) }
        let github = client()
        let repo = try await github.repository(owner: "octo-org", repo: "octo-repo")
        XCTAssertEqual(repo.canPush, false)
        await assertGitHubThrows(GitHubFailure.noPushAccess(repo: "octo-org/octo-repo")) {
            try await github.requirePushAccess(owner: "octo-org", repo: "octo-repo")
        }
        await assertGitHubThrows(GitHubFailure.invalidRequest) { _ = try await github.repository(owner: "../x", repo: "y") }
    }

    // MARK: Pull requests

    func testCreatePullRequestBody() async throws {
        GitHubStubProtocol.route("POST /repos/octocat/Hello-World/pulls") { _ in .status(201, body: githubFixture("pull_created.json")) }
        let github = client()
        let pull = try await github.createPullRequest(owner: "octocat", repo: "Hello-World", title: "Add the settings screen",
                                                      body: "Adds the settings screen and its tests.", head: "feature", base: "main")
        XCTAssertEqual(pull.number, 1347)
        XCTAssertEqual(pull.htmlURL.absoluteString, "https://github.com/octocat/Hello-World/pull/1347")
        XCTAssertEqual(pull.head, "feature")
        XCTAssertEqual(pull.base, "main")
        let sent = try XCTUnwrap(GitHubStubProtocol.requests.first)
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(GitHubStubProtocol.bodies.first)) as? NSDictionary)
        XCTAssertEqual(body, ["title": "Add the settings screen", "body": "Adds the settings screen and its tests.",
                              "head": "feature", "base": "main"] as NSDictionary)

        // An open pull request for the branch already exists: its page.
        GitHubStubProtocol.reset()
        GitHubStubProtocol.route("POST /repos/octocat/Hello-World/pulls") { _ in .status(422, body: githubFixture("pull_422_exists.json")) }
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/pulls?head=octocat:feature&base=main&state=open&per_page=1") { _ in
            .json(Data("[".utf8) + githubFixture("pull_created.json") + Data("]".utf8))
        }
        await assertGitHubThrows(GitHubFailure.prExists(url: URL(string: "https://github.com/octocat/Hello-World/pull/1347")!)) {
            _ = try await github.createPullRequest(owner: "octocat", repo: "Hello-World", title: "t", body: "b", head: "feature", base: "main")
        }
        await assertGitHubThrows(GitHubFailure.invalidRequest) {
            _ = try await github.createPullRequest(owner: "octocat", repo: "Hello-World", title: "t", body: "b", head: "a\nb", base: "main")
        }
    }

    // MARK: Checks

    func testChecksUseETag() async throws {
        let etag = #"W/"3f8c1b""#
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/commits/feature%2Fsettings/check-runs?per_page=100") { request in
            request.value(forHTTPHeaderField: "If-None-Match") == etag
                ? .status(304, body: Data())
                : .json(githubFixture("check_runs_running.json"), headers: ["ETag": etag])
        }
        let github = client()
        let first = try await github.checkRuns(owner: "octocat", repo: "Hello-World", ref: "feature/settings", etag: nil)
        XCTAssertEqual(first?.etag, etag)
        XCTAssertEqual(first?.runs.map(\.name), ["build", "test"])
        XCTAssertEqual(first?.runs.map(\.isCompleted), [true, false])
        XCTAssertNil(GitHubStubProtocol.requests[0].value(forHTTPHeaderField: "If-None-Match"))
        let second = try await github.checkRuns(owner: "octocat", repo: "Hello-World", ref: "feature/settings", etag: first?.etag)
        XCTAssertNil(second, "304: nothing changed")
        XCTAssertEqual(GitHubStubProtocol.requests[1].value(forHTTPHeaderField: "If-None-Match"), etag)
    }

    func testRateLimitMapsToRateLimited() async {
        GitHubStubProtocol.route("GET /user") { _ in
            .status(403, body: Data(#"{"message":"API rate limit exceeded"}"#.utf8),
                    headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1795000000"])
        }
        await assertGitHubThrows(GitHubFailure.rateLimited(reset: Date(timeIntervalSince1970: 1_795_000_000))) {
            _ = try await self.client().account()
        }
        GitHubStubProtocol.route("GET /user") { _ in .status(403, body: Data(#"{"message":"Forbidden"}"#.utf8)) }
        await assertGitHubThrows(GitHubFailure.http(403)) { _ = try await self.client().account() }
    }

    func testFailureContextIsBounded() async throws {
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { _ in
            .json(githubFixture("check_runs_failed.json"))
        }
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/check-runs/4002/annotations?per_page=50") { _ in .json(githubFixture("annotations.json")) }
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/actions/jobs/4002/logs") { _ in
            .status(302, body: Data(), headers: ["Location": "https://logs.example/jobs/4002.txt?sig=signed"])
        }
        GitHubStubProtocol.route("GET logs.example /jobs/4002.txt?sig=signed") { _ in .text(githubFixture("job_log.txt")) }
        let github = client()
        let answer = try await github.checkRuns(owner: "octocat", repo: "Hello-World", ref: "feature", etag: nil)
        let runs = try XCTUnwrap(answer).runs
        let failed = try XCTUnwrap(runs.first { $0.isFailure })
        XCTAssertEqual(failed.name, "test")
        let context = try await github.failureContext(owner: "octocat", repo: "Hello-World", run: failed)
        XCTAssertLessThanOrEqual(context.utf8.count, GitHubClient.maxContextBytes)
        XCTAssertTrue(context.contains("src/app.ts:12: failure: TypeError: Cannot read properties of undefined (reading 'id')"))
        XCTAssertTrue(context.contains(".github:1: warning: Node.js 20 actions are deprecated."))
        let lines = Set(context.components(separatedBy: "\n"))
        XCTAssertTrue(lines.contains("log line 61"), "the 200th line from the end")
        XCTAssertFalse(lines.contains("log line 60"), "older than the last 200 lines")
        XCTAssertTrue(lines.contains("##[error]Process completed with exit code 1."))
        XCTAssertTrue(lines.contains("FAIL src/app.test.ts > loads the user"), "colour codes and timestamps removed")
        XCTAssertFalse(context.unicodeScalars.contains { $0.value == 0x1B })
        let blob = try XCTUnwrap(GitHubStubProtocol.requests.last)
        XCTAssertEqual(blob.url?.host, "logs.example")
        XCTAssertNil(blob.value(forHTTPHeaderField: "Authorization"), "the token never leaves api.github.com")

        // A log of long lines: still 16 KiB at most, and it ends with the log's last line.
        let long = (1...300).map { "2026-11-29T10:00:00.0000000Z " + String(repeating: "x", count: 900) + " end \($0)" }.joined(separator: "\n")
        GitHubStubProtocol.route("GET logs.example /jobs/4002.txt?sig=signed") { _ in .text(Data(long.utf8)) }
        let bounded = try await github.failureContext(owner: "octocat", repo: "Hello-World", run: failed)
        XCTAssertLessThanOrEqual(bounded.utf8.count, GitHubClient.maxContextBytes)
        XCTAssertTrue(bounded.hasSuffix(" end 300"))
        XCTAssertTrue(bounded.contains("TypeError"))
    }

    /// A redirect to another host never carries the token, and one to plain http is refused.
    func testCrossHostRedirectDropsAuthorization() async throws {
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World") { _ in
            .status(301, body: Data(), headers: ["Location": "https://api.github.com/repositories/1296269"])
        }
        GitHubStubProtocol.route("GET /repositories/1296269") { _ in .json(githubFixture("repo_permissions.json")) }
        let github = client()
        _ = try await github.repository(owner: "octocat", repo: "Hello-World")
        XCTAssertEqual(GitHubStubProtocol.requests.map { $0.value(forHTTPHeaderField: "Authorization") },
                       ["Bearer \(token)", "Bearer \(token)"], "same host: still signed in")
        XCTAssertFalse(GitHubStubProtocol.requests.contains { $0.value(forHTTPHeaderField: GitHubStubProtocol.followedBySession) != nil })

        GitHubStubProtocol.reset()
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World") { _ in
            .status(307, body: Data(), headers: ["Location": "https://elsewhere.example/repo"])
        }
        GitHubStubProtocol.route("GET elsewhere.example /repo") { _ in .json(githubFixture("repo_permissions.json")) }
        _ = try await github.repository(owner: "octocat", repo: "Hello-World")
        XCTAssertEqual(GitHubStubProtocol.requests.map { $0.url?.host }, ["api.github.com", "elsewhere.example"])
        XCTAssertEqual(GitHubStubProtocol.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer \(token)")
        XCTAssertNil(GitHubStubProtocol.requests[1].value(forHTTPHeaderField: "Authorization"))
        // The stub reported the 307 to URLSession (`wasRedirectedTo`): the task's delegate refused it, so the second
        // request is the client's own hop, never one the session made with the first request's headers.
        XCTAssertFalse(GitHubStubProtocol.requests.contains { $0.value(forHTTPHeaderField: GitHubStubProtocol.followedBySession) != nil },
                       "URLSession followed the redirect itself")

        GitHubStubProtocol.reset()
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World") { _ in
            .status(302, body: Data(), headers: ["Location": "http://api.github.com/repos/octocat/Hello-World"])
        }
        await assertGitHubThrows(GitHubFailure.badResponse) { _ = try await github.repository(owner: "octocat", repo: "Hello-World") }
        XCTAssertEqual(GitHubStubProtocol.requests.count, 1)
    }

    /// No failure's text names the token, a repository or a URL (they end up in crash reports).
    func testFailuresDescribeNoSecrets() {
        let failures: [GitHubFailure] = [.notSignedIn, .missingScopes(["workflow"]), .noPushAccess(repo: "octo-org/secret-repo"),
                                         .prExists(url: URL(string: "https://github.com/octo-org/secret-repo/pull/1")!),
                                         .rateLimited(reset: .now), .http(500), .invalidRequest, .badResponse, .network]
        for failure in failures {
            for text in [String(describing: failure), String(reflecting: failure), failure.localizedDescription] {
                XCTAssertFalse(text.contains("secret-repo"), text)
                XCTAssertFalse(text.contains(token), text)
            }
        }
    }

    // MARK: Credential provider

    func testProviderGivesTokenOnlyToGitHub() throws {
        let given = "ghp_PROVIDERTOKEN0123456789"
        func answer(_ url: String, host: String, kind: UInt32 = UInt32(SE_CRED_GITHUB_TOKEN), purpose: String = "push") -> String? {
            let request = try! JSONSerialization.data(withJSONObject: ["kind": kind == UInt32(SE_CRED_SSH_SEED) ? "sshSeed" : "githubToken",
                                                                     "url": url, "host": host, "purpose": purpose, "project": 1])
            var out = [UInt8](repeating: 0xAA, count: 4096)
            var length = 0
            let status = request.withUnsafeBytes { raw in
                out.withUnsafeMutableBufferPointer { buffer in
                    CodeCredentialProvider.respond(kind: kind, request: raw.bindMemory(to: UInt8.self).baseAddress, length: raw.count,
                                                   out: buffer.baseAddress, capacity: buffer.count, outLength: &length) { given }
                }
            }
            guard status == 0 else {
                XCTAssertEqual(length, 0)
                XCTAssertTrue(out.allSatisfy { $0 == 0xAA }, "nothing written for none")
                return nil
            }
            return String(decoding: out[..<length], as: UTF8.self)
        }
        XCTAssertEqual(answer("https://github.com/octocat/Hello-World.git", host: "github.com"), given)
        XCTAssertEqual(answer("https://github.com:443/octocat/Hello-World.git", host: "github.com"), given)
        XCTAssertEqual(answer("https://GITHUB.COM./octocat/Hello-World.git", host: "github.com."), given, "trailing dot and case normalized")
        XCTAssertEqual(answer("https://github.com/octocat/Hello-World.git", host: "github.com", purpose: "clone"), given)
        for (url, host) in [("https://gitlab.com/octocat/x.git", "gitlab.com"),
                            ("https://github.com.evil.example/octocat/x.git", "github.com.evil.example"),
                            ("https://127.0.0.1/octocat/x.git", "127.0.0.1"),
                            ("https://github.com:8443/octocat/x.git", "github.com"),
                            ("http://github.com/octocat/x.git", "github.com"),
                            ("https://x@github.com/octocat/x.git", "github.com"),
                            ("https://github.com/octocat/x.git", "gitlab.com"),
                            ("https://gitlab.com/octocat/x.git", "github.com"),
                            ("https://gіthub.com/octocat/x.git", "gіthub.com"),
                            ("https://xn--gthub-n4a.com/octocat/x.git", "xn--gthub-n4a.com"),
                            ("https://github.com../octocat/x.git", "github.com.."),
                            ("https://github%2Ecom/octocat/x.git", "github%2Ecom"),
                            ("https://gist.github.com/x.git", "gist.github.com"),
                            ("https://github.com/x.git?a=b", "github.com"),
                            ("https://github.com/x .git", "github.com"),
                            ("https://github.com", "")] {
            XCTAssertNil(answer(url, host: host), "\(url) \(host)")
        }
        XCTAssertNil(answer("https://github.com/x.git", host: "github.com", purpose: "ssh"))
        XCTAssertNil(answer("https://github.com/x.git", host: "github.com", kind: UInt32(SE_CRED_SSH_SEED)), "the seed is Task 7's")
        XCTAssertNil(answer("https://github.com/x.git", host: "github.com", kind: 9))

        // No token stored, or one that isn't printable ASCII: none.
        for stored in [nil, "", "  ", "ghp_bad token", "ghp_tökén"] as [String?] {
            let request = Data(#"{"kind":"githubToken","url":"https://github.com/x.git","host":"github.com","purpose":"push","project":0}"#.utf8)
            var out = [UInt8](repeating: 0, count: 64)
            var length = 0
            let status = request.withUnsafeBytes { raw in
                out.withUnsafeMutableBufferPointer { buffer in
                    CodeCredentialProvider.respond(kind: UInt32(SE_CRED_GITHUB_TOKEN), request: raw.bindMemory(to: UInt8.self).baseAddress,
                                                   length: raw.count, out: buffer.baseAddress, capacity: buffer.count, outLength: &length) { stored }
                }
            }
            XCTAssertEqual(status, 1, String(describing: stored))
        }
        // A token longer than the engine's buffer: none, nothing written.
        let request = Data(#"{"kind":"githubToken","url":"https://github.com/x.git","host":"github.com","purpose":"push","project":0}"#.utf8)
        var small = [UInt8](repeating: 0, count: 8)
        var length = 0
        let status = request.withUnsafeBytes { raw in
            small.withUnsafeMutableBufferPointer { buffer in
                CodeCredentialProvider.respond(kind: UInt32(SE_CRED_GITHUB_TOKEN), request: raw.bindMemory(to: UInt8.self).baseAddress,
                                               length: raw.count, out: buffer.baseAddress, capacity: buffer.count, outLength: &length) { given }
            }
        }
        XCTAssertEqual(status, 1)
        XCTAssertEqual(small, [UInt8](repeating: 0, count: 8))
    }

    /// The token comes from the GitHub integration's keys, GH_TOKEN first, read at the moment of use.
    func testStoredTokenOrder() {
        XCTAssertEqual(CodeCredentialProvider.tokenKeys, ["GH_TOKEN", "GITHUB_TOKEN"])
        XCTAssertEqual(CodeCredentialProvider.token(from: ["GH_TOKEN": " a ", "GITHUB_TOKEN": "b"]), "a")
        XCTAssertEqual(CodeCredentialProvider.token(from: ["GH_TOKEN": "  ", "GITHUB_TOKEN": "b"]), "b")
        XCTAssertNil(CodeCredentialProvider.token(from: [:]))
    }
}

// MARK: - Stub transport

/// The only protocol of the test session: answers each request from its route ("METHOD /path?query" for
/// api.github.com, "METHOD host /path?query" for another host) and records it. An unknown route is a test failure
/// answered 599, never a network request.
final class GitHubStubProtocol: URLProtocol {
    struct Reply {
        var status: Int
        var headers: [String: String]
        var body: Data

        static func json(_ body: Data, headers: [String: String] = [:]) -> Reply {
            Reply(status: 200, headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a }, body: body)
        }
        static func text(_ body: Data) -> Reply { Reply(status: 200, headers: ["Content-Type": "text/plain"], body: body) }
        static func status(_ status: Int, body: Data, headers: [String: String] = [:]) -> Reply {
            Reply(status: status, headers: headers, body: body)
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: @Sendable (URLRequest) -> Reply] = [:]
    nonisolated(unsafe) private static var recorded: [URLRequest] = []
    nonisolated(unsafe) private static var recordedBodies: [Data] = []

    /// The header the stub puts on the request it hands URLSession with a redirect.
    static let followedBySession = "X-Stub-Followed-By-Session"

    static var requests: [URLRequest] { lock.withLock { recorded } }
    static var bodies: [Data] { lock.withLock { recordedBodies } }

    static func reset() { lock.withLock { routes = [:]; recorded = []; recordedBodies = [] } }

    static func route(_ key: String, _ reply: @escaping @Sendable (URLRequest) -> Reply) { lock.withLock { routes[key] = reply } }

    static func key(for request: URLRequest) -> String {
        let url = request.url
        var target = url?.path(percentEncoded: true) ?? ""
        if let query = url?.query(percentEncoded: true) { target += "?" + query }
        let host = url?.host == "api.github.com" ? "" : (url?.host ?? "") + " "
        return (request.httpMethod ?? "GET") + " " + host + target
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                body.append(buffer, count: read)
            }
            stream.close()
        }
        let key = Self.key(for: request)
        let handler = Self.lock.withLock { () -> (@Sendable (URLRequest) -> Reply)? in
            Self.recorded.append(request)
            Self.recordedBodies.append(body)
            return Self.routes[key]
        }
        if handler == nil { XCTFail("unexpected request: \(key)") }
        let reply = handler?(request) ?? .status(599, body: Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        // A redirect goes to URLSession as a real one would: the session (and the task's delegate) decides whether to
        // follow it. A request the session makes itself carries `followedBySession`, so a test can tell it from the
        // client's own hop; when the delegate refuses, the 3xx is delivered as the answer.
        if (300...399).contains(reply.status), let location = reply.headers["Location"],
           let target = URL(string: location, relativeTo: request.url)?.absoluteURL {
            var redirected = request
            redirected.url = target
            redirected.setValue("1", forHTTPHeaderField: Self.followedBySession)
            client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// A file of src/shared/code/github-fixtures (read by its source path, as the other shared fixtures are).
func githubFixture(_ name: String) -> Data {
    // src/ios/SenkoTests/Code/this file → src/shared/code/github-fixtures/<name>.
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/code/github-fixtures/" + name)
    return (try? Data(contentsOf: url)) ?? Data()
}

func assertGitHubThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                        _ body: () async throws -> Void) async {
    do {
        try await body()
        XCTFail("no error; expected \(expected)", file: file, line: line)
    } catch let error as E {
        XCTAssertEqual(error, expected, file: file, line: line)
    } catch {
        XCTFail("unexpected \(type(of: error))", file: file, line: line)
    }
}
