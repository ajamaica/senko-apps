import Foundation

/// What Code's GitHub screens share: the app's client (the token read from the integration at each request, never
/// kept), the clone URL of a repository, the github.com pages the app links to (built by the app, never taken from an
/// answer as they are), the commit identity of an account, and one sentence per failure. Android twin:
/// code/git/CodeGitHub.kt.
enum CodeGitHub {
    /// The app's client. DEBUG UI tests (`-codeGitHubFixtures <folder>`) get one answered from that folder's fixtures
    /// (`CodeGitHubFixtures`), never the network.
    static func client() -> GitHubClient {
        #if DEBUG
        if let fixtures = CodeGitHubFixtures.launchFolder {
            CodeGitHubFixtures.folder = fixtures
            return GitHubClient(token: { CodeGitHubFixtures.token },
                                session: GitHubClient.makeSession(protocolClasses: [CodeGitHubFixtures.self]))
        }
        #endif
        return GitHubClient(token: { CodeCredentialProvider.storedToken() })
    }

    /// Where a repository is cloned from: its https URL on github.com (`fullName` is checked by the client's decoder).
    static func cloneURL(_ repo: GitHubRepo) -> String { "https://github.com/\(repo.fullName).git" }

    /// The commit identity a GitHub account gives: its name (else its login) and its commit address.
    static func identity(_ account: GitHubAccount) -> CodeCommitIdentity {
        let name = account.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return CodeCommitIdentity(name: name.isEmpty ? account.login : name, email: account.commitEmail)
    }

    /// `https://github.com/<owner>/<repo>/pull/<number>`, built from checked names.
    static func pullPage(owner: String, repo: String, number: Int) -> URL? {
        guard GitHubNames.isOwner(owner), GitHubNames.isRepo(repo), number > 0 else { return nil }
        return URL(string: "https://github.com/\(owner)/\(repo)/pull/\(number)")
    }

    /// A pull request page GitHub answered with, as a link the app may show: only when it is exactly that repository's
    /// `https://github.com/<owner>/<repo>/pull/<number>` (no user, port, query or further path); rebuilt from its parts.
    static func pullPage(from url: URL, owner: String, repo: String) -> URL? {
        guard url.scheme == "https", url.host == "github.com", url.port == nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard parts.count == 4, parts[0] == owner, parts[1] == repo, parts[2] == "pull",
              let number = Int(parts[3]), String(number) == parts[3] else { return nil }
        return pullPage(owner: owner, repo: repo, number: number)
    }

    /// Scope names as GitHub spells them, in order: "repo, workflow".
    static func scopesText(_ scopes: Set<String>) -> String { scopes.sorted().joined(separator: ", ") }

    /// One sentence for a GitHub failure; it names nothing GitHub sent (no repository, URL or text).
    static func message(_ failure: GitHubFailure) -> String {
        switch failure {
        case .notSignedIn: AppLocalized("GitHub didn’t accept the token. Connect GitHub again in Settings › Integrations.")
        case .missingScopes: AppLocalized("The GitHub token is missing access Code needs.")
        case .noPushAccess: AppLocalized("Your account can read this repository but can’t push to it.")
        case .prExists: AppLocalized("A pull request for this branch is already open.")
        case .rateLimited(let reset):
            AppLocalized("GitHub asked Code to wait. Try again after \(reset.formatted(date: .omitted, time: .shortened)).")
        case .network: AppLocalized("Couldn’t reach GitHub. Check your connection and try again.")
        case .http(404): AppLocalized("GitHub couldn’t find that, or the token can’t see it.")
        case .http(403): AppLocalized("GitHub refused the request. Check the token’s access.")
        case .http, .badResponse: AppLocalized("GitHub didn’t answer as expected. Try again.")
        case .invalidRequest: AppLocalized("Code won’t send that to GitHub: check the names and the title.")
        }
    }
}

#if DEBUG
/// DEBUG UI tests: `-codeGitHubFixtures <folder>` answers every GitHub request from that folder (the shared
/// `src/shared/code/github-fixtures`) inside the app, so the GitHub screens run with no network and no real token.
/// `-codeGitHubScopes <list>` sets the classic token's `X-OAuth-Scopes` (default "repo, workflow");
/// `-codeGitHubSignedOut YES` gives no token. Never in a release build.
final class CodeGitHubFixtures: URLProtocol {
    nonisolated(unsafe) static var folder: URL?

    static var launchFolder: URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-codeGitHubFixtures"), index + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    private static func launchValue(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// A fake classic token (never a real one); nil when signed out.
    static var token: String? {
        launchValue("-codeGitHubSignedOut") == "YES" ? nil : "ghp_FIXTURE0000000000000000000000000000"
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, headers, body) = Self.answer(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func file(_ name: String) -> Data {
        guard let folder else { return Data() }
        return (try? Data(contentsOf: folder.appendingPathComponent(name))) ?? Data()
    }

    private static func answer(_ request: URLRequest) -> (Int, [String: String], Data) {
        let json = ["Content-Type": "application/json"]
        guard let url = request.url, url.host == GitHubClient.apiHost else { return (404, json, Data()) }
        let path = url.path
        let query = url.query ?? ""
        let method = request.httpMethod ?? "GET"
        switch (method, path) {
        case ("GET", "/user"):
            return (200, json.merging(["X-OAuth-Scopes": launchValue("-codeGitHubScopes") ?? "repo, workflow"]) { a, _ in a },
                    file("user.json"))
        case ("GET", "/user/emails"): return (200, json, file("user_emails.json"))
        case ("GET", "/user/repos"):
            if query.contains("page=2") { return (200, json, file("repos_page2.json")) }
            return (200, json.merging(["Link": #"<https://api.github.com/user/repos?per_page=100&sort=pushed&page=2>; rel="next""#]) { a, _ in a },
                    file("repos_page1.json"))
        default: break
        }
        if method == "POST", path.hasSuffix("/pulls") { return (201, json, file("pull_created.json")) }
        if path.hasSuffix("/check-runs"), path.contains("/commits/") { return (200, json, file("check_runs_failed.json")) }
        if method == "GET", path.contains("/branches/") {
            // `-codeGitHubBranchHead <sha>`: the branch is on GitHub at that commit; without, GitHub has no such branch.
            guard let sha = launchValue("-codeGitHubBranchHead") else { return (404, json, Data(#"{"message":"Branch not found"}"#.utf8)) }
            return (200, json, Data(#"{"name":"b","commit":{"sha":"\#(sha)"}}"#.utf8))
        }
        if path.hasSuffix("/annotations") { return (200, json, file("annotations.json")) }
        if path.hasSuffix("/logs") { return (200, ["Content-Type": "text/plain"], file("job_log.txt")) }
        if method == "GET", path.split(separator: "/").count == 3, path.hasPrefix("/repos/") {
            return (200, json, file("repo_permissions.json"))
        }
        return (404, json, Data(#"{"message":"Not Found"}"#.utf8))
    }

    /// The clone UI tests make: no network, a folder with a README and a `.git` folder, done after 25 polls (5 s).
    final class Cloner: CodeCloneStarter, @unchecked Sendable {
        private let lock = NSLock()
        private var targets: [UInt64: (url: URL, polls: Int)] = [:]
        private var nextID: UInt64 = 1

        func start(url: String, parent: URL, name: String, depth: UInt32) throws -> UInt64 {
            try start(url: url, parent: parent, name: name, depth: depth, auth: nil)
        }

        func start(url: String, parent: URL, name: String, depth: UInt32, auth: CodeCloneAuth?) throws -> UInt64 {
            lock.withLock {
                let id = nextID
                nextID += 1
                targets[id] = (parent.appendingPathComponent(name, isDirectory: true), 0)
                return id
            }
        }

        func poll(_ clone: UInt64) throws -> CodeCloneState {
            let (target, polls) = lock.withLock { () -> (URL?, Int) in
                guard var entry = targets[clone] else { return (nil, 0) }
                entry.polls += 1
                targets[clone] = entry
                return (entry.url, entry.polls)
            }
            guard let target else { throw CodeFailure.clone(.io) }
            if polls < 25 { return CodeCloneState(phase: .receiving, receivedBytes: UInt64(polls) * 4096, objects: UInt64(polls), totalObjects: 25) }
            try FileManager.default.createDirectory(at: target.appendingPathComponent(".git"), withIntermediateDirectories: true)
            try Data("ref: refs/heads/main\n".utf8).write(to: target.appendingPathComponent(".git/HEAD"))
            try Data("# Hello-World\n".utf8).write(to: target.appendingPathComponent("README.md")) // l10n-ok: a test fixture
            return CodeCloneState(phase: .done, objects: 25, totalObjects: 25, path: target.path)
        }

        func cancel(_ clone: UInt64) {}
    }
}
#endif
