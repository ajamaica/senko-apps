import XCTest
@testable import Senko

/// The shared `senko-publish` fixtures (`src/shared/publish/fixtures`), read from the source tree.
enum PublishFixtures {
    static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/publish/fixtures")
    }

    static func pack(_ name: String) -> URL { root.appendingPathComponent("pack/\(name)", isDirectory: true) }

    static func json(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent(name))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// True when everything in `expected` is in `actual` with the same value. Objects may carry more
    /// keys than expected; arrays must match item for item; `null` must be present as `null`.
    static func contains(_ actual: Any?, _ expected: Any) -> Bool {
        if let expected = expected as? [String: Any] {
            guard let actual = actual as? [String: Any] else { return false }
            return expected.allSatisfy { contains(actual[$0.key], $0.value) }
        }
        if let expected = expected as? [Any] {
            guard let actual = actual as? [Any], actual.count == expected.count else { return false }
            return zip(actual, expected).allSatisfy { contains($0, $1) }
        }
        guard let actual = actual as? NSObject, let expected = expected as? NSObject else { return false }
        return actual.isEqual(expected)
    }
}

/// A backend that answers a fixed list of calls in order and notes anything it did not expect.
@MainActor
final class PublishScriptedServer {
    struct Step {
        var method: String
        var path: String
        var body: [String: Any]?
        var files: Int?
        var status: Int
        var json: Any?

        init(_ method: String, _ path: String, body: [String: Any]? = nil, files: Int? = nil, status: Int = 200, json: Any? = [String: Any]()) {
            self.method = method
            self.path = path
            self.body = body
            self.files = files
            self.status = status
            self.json = json
        }

        init(fixture: [String: Any]) {
            self.init(fixture["method"] as? String ?? "", fixture["path"] as? String ?? "",
                      body: fixture["body"] as? [String: Any], files: fixture["files"] as? Int,
                      status: fixture["status"] as? Int ?? 0, json: fixture["json"])
        }
    }

    private(set) var steps: [Step]
    private(set) var requests: [URLRequest] = []
    private(set) var problems: [String] = []
    var token: String? = "token-1"

    init(_ steps: [Step]) { self.steps = steps }

    var unanswered: Int { steps.count }

    /// The backend keeps the server alive, so a test may build one inline.
    var backend: PublishBackend {
        PublishBackend(dependencies: .init(
            prepareBackend: {},
            baseURL: { URL(string: "https://api.example") },
            accessToken: {
                guard let token = self.token else { throw URLError(.userAuthenticationRequired) }
                return token
            },
            send: { try self.answer($0) }))
    }

    private func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        let method = request.httpMethod ?? ""
        let path = request.url?.path ?? ""
        guard !steps.isEmpty else {
            problems.append("unexpected call \(method) \(path)")
            throw URLError(.badServerResponse)
        }
        let step = steps.removeFirst()
        if step.method != method || step.path != path {
            problems.append("expected \(step.method) \(step.path), got \(method) \(path)")
        }
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer token-1" {
            problems.append("\(method) \(path) was sent without the install's token")
        }
        let sent = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        if let body = step.body, !PublishFixtures.contains(sent, body) {
            problems.append("\(method) \(path) body \(String(describing: sent?.filter { $0.key != "files" })) lacks \(body)")
        }
        if let files = step.files, (sent?["files"] as? [Any])?.count != files {
            problems.append("\(method) \(path) sent \((sent?["files"] as? [Any])?.count ?? -1) files, expected \(files)")
        }
        // Status 0 in a fixture is "no reply".
        guard step.status != 0 else { throw URLError(.notConnectedToInternet) }
        let data = try step.json.map { try JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed]) } ?? Data()
        let response = HTTPURLResponse(url: request.url!, statusCode: step.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, response)
    }
}

/// A chat's files for a test: real folders on disk behind the roots a command may publish from.
final class PublishTestFiles: @unchecked Sendable {
    let base: URL
    private let roots = ["/var/senko/workspace": "workspace", "/var/senko/attachments": "attachments",
                         "/var/senko/shared": "shared", "/var/senko/mounts/vault": "vault"]

    init() throws {
        // Resolved, so the only links on the way to a folder are the ones a test puts there.
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("publish-files-\(UUID().uuidString)", isDirectory: true)
        for name in roots.values {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    /// The host folder behind a guest root, as the app's mount table would give it.
    func root(_ guest: String) -> URL? { roots[guest].map { base.appendingPathComponent($0, isDirectory: true) } }

    /// The host location of a guest path below a root, whether or not anything is there.
    func host(_ guest: String) -> URL? {
        guard let path = PublishFolder.parse(guest, cwd: "/"), let root = root(path.root) else { return nil }
        return path.below.reduce(root) { $0.appendingPathComponent($1) }
    }

    /// Stands a copy of a pack fixture at `guest`. Links inside the fixture stay links.
    func place(_ fixture: String, at guest: String) throws {
        let destination = try XCTUnwrap(host(guest), "\(guest) is not below a root")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: PublishFixtures.pack(fixture), to: destination)
    }
}

extension PublishConsentCoordinator {
    /// A coordinator that shows nothing on screen; `shown` records what it would have shown.
    @MainActor static func forTests(canAsk: Bool = true, observesApp: Bool = false,
                                    shown: @escaping @MainActor (PublishConsentRequest) -> Bool = { _ in true }) -> PublishConsentCoordinator {
        let consent = PublishConsentCoordinator(canAsk: { canAsk }, observesApp: observesApp)
        consent.show = shown
        consent.hide = { _, done in done() }
        consent.isOnScreen = { _ in true }
        consent.gap = 0
        return consent
    }
}

/// A consent sheet for tests of the screens: answers at once and keeps what it was asked.
final class PublishAskRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [PublishConsentRequest] = []
    private let answer: PublishConsentAnswer

    init(_ answer: PublishConsentAnswer = .accepted) { self.answer = answer }

    var asked: [PublishConsentRequest] { lock.withLock { seen } }

    func ask(_ request: PublishConsentRequest) -> PublishConsentAnswer {
        lock.withLock { seen.append(request) }
        return answer
    }
}

extension PublishTool.Environment {
    /// What a tap in the app gets: someone is there, the sheet is `ask`.
    @MainActor static func forScreens(chat: String = "chat-1", files: PublishTestFiles, server: PublishScriptedServer,
                                      links: PublishedAppLinks,
                                      ask: @escaping @Sendable (PublishConsentRequest) async -> PublishConsentAnswer) -> PublishTool.Environment {
        PublishTool.Environment(
            chat: chat,
            root: { files.root($0) },
            pack: { try PublishPacker.pack(directory: $0, fallbackName: $1) },
            backend: server.backend,
            attended: { true },
            ask: ask,
            links: links)
    }
}
