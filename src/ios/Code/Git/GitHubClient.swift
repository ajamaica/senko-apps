import Foundation

/// GitHub's REST API for Code: the account behind the token, its repositories, pull requests, a commit's check runs and
/// the context of a failed check. It talks to `https://api.github.com` only, following a redirect (at most
/// `maxRedirects`, https only) to wherever GitHub sends it, such as the signed host a job log lives on; the token goes
/// with a request only while every hop stays on api.github.com. The token is read from `token` for each request, never
/// kept, and never logged, nor are headers, URLs, names or bodies. The session keeps no cookies or cache. Called from
/// card taps, the Git tab and `CodeChecksModel`, never from an agent-visible shell. Android twin: code/git/GitHubClient.kt.
actor GitHubClient {
    static let apiHost = "api.github.com"
    static let apiBase = "https://api.github.com"
    /// A classic token with what Code needs, for a classic token that lacks a scope.
    static let newTokenURL = URL(string: "https://github.com/settings/tokens/new?scopes=repo,workflow&description=Senko%20Code")!
    /// The integration catalog's page (`tokenURL` in src/shared/integrations/catalog.json): a fine-grained token.
    static let fineGrainedTokenURL = URL(string: "https://github.com/settings/personal-access-tokens/new")!
    static let apiVersion = "2022-11-28"
    static let maxRedirects = 3
    /// Largest JSON answer read.
    static let maxResponseBytes = 8 << 20
    /// The failure context's size at most, and the log lines it ends with.
    static let maxContextBytes = 16 << 10
    static let logLines = 200
    /// How much of a job log is asked for (its end) and read at most.
    static let logTailBytes = 256 << 10
    static let maxLogBytes = 32 << 20
    static let maxAnnotations = 50

    /// The page to make a token on: the classic one only for a classic token that lacks a scope.
    static func tokenURL(for account: GitHubAccount?) -> URL {
        guard let account, account.tokenKind == .classic, !account.missingScopes.isEmpty else { return fineGrainedTokenURL }
        return newTokenURL
    }

    private let token: @Sendable () -> String?
    private let session: URLSession

    init(token: @escaping @Sendable () -> String?, session: URLSession = GitHubClient.makeSession()) {
        self.token = token
        self.session = session
    }

    /// An ephemeral session: no cookies, no cache, no stored credentials. Tests pass their own protocol classes.
    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration)
    }

    // MARK: Account

    /// The account (GET /user) and its commit email (GET /user/emails, which a fine-grained token may not see: then
    /// the noreply address).
    func account() async throws -> GitHubAccount {
        let bearer = try currentToken()
        let (data, response) = try await send(get("/user"), token: bearer)
        guard let user = try? JSON.object(data), let login = user["login"] as? String, GitHubNames.isOwner(login),
              let id = JSON.int64(user["id"]) else { throw GitHubFailure.badResponse }
        let kind: GitHubAccount.TokenKind = bearer.hasPrefix("github_pat_") ? .fineGrained : .classic
        let scopes = response.value(forHTTPHeaderField: "X-OAuth-Scopes").map { header in
            Set(header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        }
        let email = await publicEmail(token: bearer) ?? GitHubAccount.noreplyEmail(id: id, login: login)
        return GitHubAccount(login: login, name: (user["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }, id: id,
                             commitEmail: email, tokenKind: kind, scopes: kind == .classic ? scopes : nil)
    }

    /// The primary, verified address when it is public; nil otherwise or when GitHub won't say.
    private func publicEmail(token: String) async -> String? {
        guard let (data, _) = try? await send(get("/user/emails"), token: token),
              let list = try? JSON.array(data) else { return nil }
        let primary = list.compactMap { $0 as? [String: Any] }.first { $0["primary"] as? Bool == true }
        guard let primary, primary["verified"] as? Bool == true, primary["visibility"] as? String == "public",
              let email = primary["email"] as? String, GitHubNames.isEmail(email) else { return nil }
        return email
    }

    // MARK: Repositories

    /// One page of the account's repositories, most recently pushed first (100 a page), and the next page's number.
    func repos(page: Int) async throws -> (repos: [GitHubRepo], next: Int?) {
        guard page >= 1 else { throw GitHubFailure.invalidRequest }
        let (data, response) = try await send(get("/user/repos", query: [("per_page", "100"), ("sort", "pushed"), ("page", String(page))]),
                                              token: currentToken())
        guard let list = try? JSON.array(data) else { throw GitHubFailure.badResponse }
        return (list.compactMap { Self.repo($0) }, Self.nextPage(link: response.value(forHTTPHeaderField: "Link")))
    }

    /// One repository (GET /repos/{owner}/{repo}), with whether the account may push.
    func repository(owner: String, repo: String) async throws -> GitHubRepo {
        let path = try Self.repoPath(owner: owner, repo: repo)
        let (data, _) = try await send(get(path), token: currentToken())
        guard let object = try? JSON.object(data), let found = Self.repo(object) else { throw GitHubFailure.badResponse }
        return found
    }

    /// Throws `.noPushAccess` unless the account may push to the repository.
    func requirePushAccess(owner: String, repo: String) async throws {
        let found = try await repository(owner: owner, repo: repo)
        guard found.canPush == true else { throw GitHubFailure.noPushAccess(repo: found.fullName) }
    }

    // MARK: Pull requests

    /// Opens a pull request from `head` into `base`. One already open for the branch is `.prExists` with its page.
    func createPullRequest(owner: String, repo: String, title: String, body: String, head: String, base: String) async throws -> GitHubPull {
        let path = try Self.repoPath(owner: owner, repo: repo) + "/pulls"
        guard GitHubNames.isBranch(head), GitHubNames.isBranch(base), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf8.count <= 1024, body.utf8.count <= 65_536 else { throw GitHubFailure.invalidRequest }
        let bearer = try currentToken()
        var request = try get(path)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["title": title, "body": body, "head": head, "base": base])
        do {
            let (data, _) = try await send(request, token: bearer)
            guard let object = try? JSON.object(data), let pull = Self.pull(object) else { throw GitHubFailure.badResponse }
            return pull
        } catch GitHubFailure.http(422) {
            throw await existingPull(path: path, owner: owner, head: head, base: base, token: bearer)
        }
    }

    /// After a 422: the open pull request for the branch (`.prExists`), else the 422 itself.
    private func existingPull(path: String, owner: String, head: String, base: String, token: String) async -> GitHubFailure {
        let request = try? get(path, query: [("head", owner + ":" + head), ("base", base), ("state", "open"), ("per_page", "1")])
        guard let request, let (data, _) = try? await send(request, token: token), let list = try? JSON.array(data),
              let first = list.first as? [String: Any], let pull = Self.pull(first) else { return .http(422) }
        return .prExists(url: pull.htmlURL)
    }

    /// The commit `branch` points at on GitHub (GET /repos/{o}/{r}/branches/{b}), or nil when GitHub has no such branch
    /// (404). A pull-request card opens only for a head that is on GitHub at the commit it shows.
    func branchHead(owner: String, repo: String, branch: String) async throws -> String? {
        guard GitHubNames.isBranch(branch) else { throw GitHubFailure.invalidRequest }
        let path = try Self.repoPath(owner: owner, repo: repo) + "/branches/" + GitHubNames.encodeSegment(branch)
        do {
            let (data, _) = try await send(get(path), token: currentToken())
            guard let object = try? JSON.object(data), let commit = object["commit"] as? [String: Any],
                  let sha = commit["sha"] as? String, sha.count == 40 || sha.count == 64,
                  sha.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw GitHubFailure.badResponse }
            return sha
        } catch GitHubFailure.http(404) {
            return nil
        }
    }

    // MARK: Checks

    /// The check runs of `ref` (a branch or commit). With the previous answer's `etag`, nil means nothing changed (304).
    func checkRuns(owner: String, repo: String, ref: String, etag: String?) async throws -> (runs: [GitHubCheckRun], etag: String?)? {
        guard GitHubNames.isBranch(ref) else { throw GitHubFailure.invalidRequest }
        let path = try Self.repoPath(owner: owner, repo: repo) + "/commits/" + GitHubNames.encodeSegment(ref) + "/check-runs"
        var request = try get(path, query: [("per_page", "100")])
        if let etag, GitHubNames.isHeaderValue(etag) { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await send(request, token: currentToken(), notModified: true)
        if response.statusCode == 304 { return nil }
        guard let object = try? JSON.object(data), let list = object["check_runs"] as? [Any] else { throw GitHubFailure.badResponse }
        return (list.compactMap { Self.checkRun($0) }, response.value(forHTTPHeaderField: "ETag"))
    }

    /// What Senko reads to fix a failed check: the run's title and summary, its annotations and the last `logLines`
    /// lines of its job log (GitHub Actions only), as plain text (no colour codes, controls or invisible characters),
    /// `maxContextBytes` at most. A log GitHub no longer has is left out. Model-only text (English, l10n-ok).
    func failureContext(owner: String, repo: String, run: GitHubCheckRun) async throws -> String {
        let repoPath = try Self.repoPath(owner: owner, repo: repo)
        let bearer = try currentToken()
        var head = "Check run \"\(Self.plain(run.name))\" (\(Self.plain(run.conclusion ?? run.status)))"
        if let title = run.title.map(Self.plain), !title.isEmpty { head += "\n" + title }
        if let summary = run.summary.map(Self.plain), !summary.isEmpty { head += "\n" + Self.clip(summary, bytes: 2048) }

        var notes: [String] = []
        if run.annotationsCount > 0 {
            let request = try get(repoPath + "/check-runs/\(run.id)/annotations", query: [("per_page", String(Self.maxAnnotations))])
            let (data, _) = try await send(request, token: bearer)
            notes = ((try? JSON.array(data)) ?? []).compactMap { Self.annotation($0) }
        }
        var log: [String]?
        if run.appSlug == "github-actions" {
            do { log = try await logTail(path: repoPath + "/actions/jobs/\(run.id)/logs", token: bearer) }
            catch let failure as GitHubFailure where failure == .notSignedIn || Self.isRateLimit(failure) { throw failure }
            catch is CancellationError { throw CancellationError() }
            catch { log = nil }
        }
        return Self.context(head: head, annotations: notes, log: log)
    }

    /// Joins the parts within `maxContextBytes`: the head and annotations first (up to 6 KiB), then as many of the log's
    /// last lines as fit, oldest dropped first.
    static func context(head: String, annotations: [String], log: [String]?) -> String {
        var top = clip(head, bytes: 3072)
        if !annotations.isEmpty { top += "\n\nAnnotations:\n" + annotations.joined(separator: "\n") }
        top = clip(top, bytes: 6144)
        guard let log else { return top + "\n\nLog unavailable." }
        var lines = Array(log.suffix(logLines))
        let room = maxContextBytes - top.utf8.count - 64
        var size = lines.reduce(0) { $0 + $1.utf8.count + 1 }
        while size > room, !lines.isEmpty { size -= lines.removeFirst().utf8.count + 1 }
        if lines.isEmpty, let last = log.last { lines = [clip(last, bytes: max(0, room))] }
        return clip(top + "\n\nLast \(lines.count) log lines:\n" + lines.joined(separator: "\n"), bytes: maxContextBytes)
    }

    /// The job log's last lines: its end is asked for (`Range`), at most `maxLogBytes` read; timestamps and colour
    /// codes removed.
    private func logTail(path: String, token: String) async throws -> [String] {
        var request = try get(path)
        request.setValue("bytes=-\(Self.logTailBytes)", forHTTPHeaderField: "Range")
        let (data, response) = try await send(request, token: token, tail: Self.logTailBytes)
        var text = String(decoding: data, as: UTF8.self)
        // A partial answer, or a cut tail, starts mid-line.
        if response.statusCode == 206 || data.count >= Self.logTailBytes, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            Self.plain(Self.droppingTimestamp(String(line)))
        }.reversed().drop { $0.isEmpty }.reversed()
    }

    // MARK: Transport

    private func currentToken() throws -> String {
        guard let value = token()?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              value.utf8.count <= 1024, value.utf8.allSatisfy({ (33...126).contains($0) }) else { throw GitHubFailure.notSignedIn }
        return value
    }

    private func get(_ path: String, query: [(String, String)] = []) throws -> URLRequest {
        var text = Self.apiBase + path
        if !query.isEmpty {
            text += "?" + query.map { GitHubNames.encodeQuery($0.0) + "=" + GitHubNames.encodeQuery($0.1) }.joined(separator: "&")
        }
        guard let url = URL(string: text) else { throw GitHubFailure.invalidRequest }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(SenkoUserAgent.default, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Sends `request` with the token, following redirects by hand: https only, the token dropped once a hop leaves
    /// api.github.com. Maps GitHub's failures (`GitHubFailure`). With `tail`, only the answer's last `tail` bytes are
    /// kept (at most `maxLogBytes` read); otherwise an answer over `maxResponseBytes` is `.badResponse`.
    private func send(_ request: URLRequest, token: String, notModified: Bool = false, tail: Int? = nil) async throws -> (Data, HTTPURLResponse) {
        var current = request
        current.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        for hop in 0...Self.maxRedirects {
            let (data, response) = try await load(current, tail: tail)
            if [301, 302, 303, 307, 308].contains(response.statusCode) {
                guard hop < Self.maxRedirects, let location = response.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: current.url)?.absoluteURL,
                      next.scheme?.lowercased() == "https", let host = next.host?.lowercased(), !host.isEmpty,
                      next.user == nil, next.password == nil else { throw GitHubFailure.badResponse }
                var follow = current
                follow.url = next
                if response.statusCode == 303 { follow.httpMethod = "GET"; follow.httpBody = nil }
                // The token stays only on https to api.github.com on its own port, hop after hop: another host or
                // port (the same host name on 8443 is another server) drops it.
                if !Self.isAPI(next) || !(current.url.map(Self.isAPI) ?? false) {
                    follow.setValue(nil, forHTTPHeaderField: "Authorization")
                }
                current = follow
                continue
            }
            if notModified, response.statusCode == 304 { return (data, response) }
            try Self.check(response)
            return (data, response)
        }
        throw GitHubFailure.badResponse
    }

    /// https://api.github.com with no port or 443.
    static func isAPI(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == apiHost && (url.port == nil || url.port == 443)
    }

    private func load(_ request: URLRequest, tail: Int?) async throws -> (Data, HTTPURLResponse) {
        do {
            if let tail {
                let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects.shared)
                guard let http = response as? HTTPURLResponse else { throw GitHubFailure.badResponse }
                var kept = Data()
                kept.reserveCapacity(min(tail * 2, Self.maxLogBytes))
                var read = 0
                for try await byte in bytes {
                    read += 1
                    if read > Self.maxLogBytes { break }
                    kept.append(byte)
                    if kept.count >= tail * 2 { kept.removeFirst(kept.count - tail) }
                }
                if kept.count > tail { kept.removeFirst(kept.count - tail) }
                return (kept, http)
            }
            let (data, response) = try await session.data(for: request, delegate: NoRedirects.shared)
            guard let http = response as? HTTPURLResponse, data.count <= Self.maxResponseBytes else { throw GitHubFailure.badResponse }
            return (data, http)
        } catch let failure as GitHubFailure {
            throw failure
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw GitHubFailure.network
        }
    }

    /// 2xx passes; 401 is `.notSignedIn`; a spent rate limit (403/429) is `.rateLimited` until GitHub's reset.
    private static func check(_ response: HTTPURLResponse) throws {
        let status = response.statusCode
        if (200...299).contains(status) { return }
        if status == 401 { throw GitHubFailure.notSignedIn }
        if status == 403 || status == 429 {
            if response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(TimeInterval.init)
                throw GitHubFailure.rateLimited(reset: reset.map(Date.init(timeIntervalSince1970:)) ?? Date().addingTimeInterval(60))
            }
            if let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) {
                throw GitHubFailure.rateLimited(reset: Date().addingTimeInterval(min(max(seconds, 1), 3600)))
            }
            if status == 429 { throw GitHubFailure.rateLimited(reset: Date().addingTimeInterval(60)) }
        }
        throw GitHubFailure.http(status)
    }

    private static func isRateLimit(_ failure: GitHubFailure) -> Bool {
        if case .rateLimited = failure { return true }
        return false
    }

    /// Refuses every redirect, so `send` sees each hop and decides where the token goes.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        static let shared = NoRedirects()
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    // MARK: Decoding

    static func nextPage(link: String?) -> Int? {
        guard let link else { return nil }
        for part in link.split(separator: ",") {
            let pieces = part.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard pieces.count >= 2, pieces.dropFirst().contains(#"rel="next""#),
                  pieces[0].hasPrefix("<"), pieces[0].hasSuffix(">"),
                  let url = URLComponents(string: String(pieces[0].dropFirst().dropLast())),
                  let page = url.queryItems?.first(where: { $0.name == "page" })?.value.flatMap(Int.init), page >= 1 else { continue }
            return page
        }
        return nil
    }

    private static func repo(_ value: Any) -> GitHubRepo? {
        guard let object = value as? [String: Any], let id = JSON.int64(object["id"]),
              let name = object["name"] as? String, let fullName = object["full_name"] as? String,
              let owner = (object["owner"] as? [String: Any])?["login"] as? String,
              GitHubNames.isOwner(owner), GitHubNames.isRepo(name), fullName == owner + "/" + name else { return nil }
        let branch = (object["default_branch"] as? String).flatMap { GitHubNames.isBranch($0) ? $0 : nil } ?? "main"
        let permissions = object["permissions"] as? [String: Any]
        return GitHubRepo(id: id, name: name, fullName: fullName, owner: owner, isPrivate: object["private"] as? Bool ?? false,
                          defaultBranch: branch, htmlURL: JSON.url(object["html_url"]), canPush: permissions?["push"] as? Bool,
                          pushedAt: (object["pushed_at"] as? String).flatMap(JSON.date))
    }

    private static func pull(_ object: [String: Any]) -> GitHubPull? {
        guard let number = JSON.int64(object["number"]), let url = JSON.url(object["html_url"]),
              let head = (object["head"] as? [String: Any])?["ref"] as? String,
              let base = (object["base"] as? [String: Any])?["ref"] as? String else { return nil }
        return GitHubPull(number: Int(number), htmlURL: url, state: object["state"] as? String ?? "open",
                          title: object["title"] as? String ?? "", head: head, base: base, draft: object["draft"] as? Bool ?? false)
    }

    private static func checkRun(_ value: Any) -> GitHubCheckRun? {
        guard let object = value as? [String: Any], let id = JSON.int64(object["id"]), let name = object["name"] as? String,
              let status = object["status"] as? String else { return nil }
        let output = object["output"] as? [String: Any]
        return GitHubCheckRun(id: id, name: name, status: status, conclusion: object["conclusion"] as? String,
                              htmlURL: JSON.url(object["html_url"]), detailsURL: JSON.url(object["details_url"]),
                              appSlug: (object["app"] as? [String: Any])?["slug"] as? String,
                              title: output?["title"] as? String, summary: output?["summary"] as? String,
                              annotationsCount: JSON.int64(output?["annotations_count"]).map { Int(clamping: $0) } ?? 0)
    }

    /// `path:line: level: title: message`, plain text, 600 bytes at most.
    private static func annotation(_ value: Any) -> String? {
        guard let object = value as? [String: Any], let message = object["message"] as? String else { return nil }
        var line = plain(object["path"] as? String ?? "")
        if let start = JSON.int64(object["start_line"]) { line += ":\(start)" }
        line += ": " + plain(object["annotation_level"] as? String ?? "notice")
        if let title = object["title"] as? String, !title.isEmpty { line += ": " + plain(title) }
        line += ": " + plain(message).replacingOccurrences(of: "\n", with: " ")
        return clip(line, bytes: 600)
    }

    // MARK: Text

    /// Text without terminal escapes, control characters (but newline and tab), carriage returns, or bidi and
    /// zero-width characters: what the model reads is what the text says.
    static func plain(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            if scalar.value == 0x1B {
                // CSI (ESC [ … final byte) or OSC (ESC ] … BEL or ESC \); any other escape drops its next character.
                guard let kind = scalars.next() else { break }
                if kind == "[" { while let next = scalars.next(), !(0x40...0x7E).contains(next.value) {} }
                else if kind == "]" {
                    while let next = scalars.next() {
                        if next.value == 0x07 { break }
                        if next.value == 0x1B { _ = scalars.next(); break }
                    }
                }
                continue
            }
            if scalar == "\n" || scalar == "\t" { out.append(scalar); continue }
            if scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format { continue }
            if [0x2028, 0x2029].contains(scalar.value) { continue }
            out.append(scalar)
        }
        return String(out)
    }

    /// GitHub prefixes each log line with an ISO time (`2026-11-29T10:00:00.0000000Z `): dropped.
    static func droppingTimestamp(_ line: String) -> String {
        let bytes = Array(line.utf8.prefix(40))
        guard bytes.count >= 21, bytes[4] == UInt8(ascii: "-"), bytes[10] == UInt8(ascii: "T"),
              let z = bytes.firstIndex(of: UInt8(ascii: "Z")), z >= 19, z + 1 < bytes.count, bytes[z + 1] == UInt8(ascii: " "),
              bytes[..<z].allSatisfy({ (48...57).contains($0) || [45, 58, 46, 84].contains($0) }) else { return line }
        return String(decoding: line.utf8.dropFirst(z + 2), as: UTF8.self)
    }

    /// At most `bytes` of UTF-8, cut at a character.
    static func clip(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var out = ""
        var size = 0
        for character in text {
            let length = character.utf8.count
            if size + length > bytes { break }
            out.append(character)
            size += length
        }
        return out
    }

    static func repoPath(owner: String, repo: String) throws -> String {
        guard GitHubNames.isOwner(owner), GitHubNames.isRepo(repo) else { throw GitHubFailure.invalidRequest }
        return "/repos/\(owner)/\(repo)"
    }
}

/// The names Code sends to GitHub or puts in a clone URL, checked first.
enum GitHubNames {
    /// An account or organization: letters, digits and single hyphens, 1 to 39, not starting or ending with a hyphen.
    static func isOwner(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...39).contains(bytes.count), bytes.first != UInt8(ascii: "-"), bytes.last != UInt8(ascii: "-") else { return false }
        return bytes.allSatisfy { isAlphanumeric($0) || $0 == UInt8(ascii: "-") }
    }

    /// A repository: letters, digits, `.`, `_` and `-`, 1 to 100, not `.` or `..`.
    static func isRepo(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...100).contains(bytes.count), name != ".", name != ".." else { return false }
        return bytes.allSatisfy { isAlphanumeric($0) || [UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "-")].contains($0) }
    }

    /// A branch or ref as git allows it, and nothing that could change a URL or header: printable ASCII but space and
    /// `~^:?*[\`, no `..`, `@{`, `//`, leading `-` or `/`, trailing `/`, `.` or `.lock`, 255 bytes at most.
    static func isBranch(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...255).contains(bytes.count), !name.hasPrefix("-"), !name.hasPrefix("/"), !name.hasSuffix("/"),
              !name.hasSuffix("."), !name.hasSuffix(".lock"), !name.contains(".."), !name.contains("@{"), !name.contains("//"),
              !name.contains("/.") , !name.hasPrefix(".") else { return false }
        return bytes.allSatisfy { (33...126).contains($0) && !"~^:?*[\\".utf8.contains($0) }
    }

    static func isEmail(_ text: String) -> Bool {
        text.utf8.count <= 254 && text.utf8.allSatisfy { (33...126).contains($0) } && text.contains("@")
    }

    static func isHeaderValue(_ text: String) -> Bool { text.utf8.count <= 256 && text.utf8.allSatisfy { (32...126).contains($0) } }

    /// One path segment: unreserved characters stay, everything else (`/` included) is percent-encoded.
    static func encodeSegment(_ text: String) -> String { encode(text, keeping: "-._~") }

    static func encodeQuery(_ text: String) -> String { encode(text, keeping: "-._~:") }

    private static func encode(_ text: String, keeping: String) -> String {
        var out = ""
        for byte in text.utf8 {
            if isAlphanumeric(byte) || keeping.utf8.contains(byte) { out.append(Character(UnicodeScalar(byte))) }
            else { out += String(format: "%%%02X", byte) }
        }
        return out
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }
}

/// Lenient JSON reading for GitHubClient: GitHub adds fields freely, and one odd entry must not lose a page.
private enum JSON {
    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw GitHubFailure.badResponse }
        return object
    }

    static func array(_ data: Data) throws -> [Any] {
        guard let array = try JSONSerialization.jsonObject(with: data) as? [Any] else { throw GitHubFailure.badResponse }
        return array
    }

    static func int64(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.int64Value
    }

    /// An https URL only.
    static func url(_ value: Any?) -> URL? {
        guard let text = value as? String, text.hasPrefix("https://"), let url = URL(string: text) else { return nil }
        return url
    }

    static func date(_ text: String) -> Date? { try? Date(text, strategy: .iso8601) }
}
