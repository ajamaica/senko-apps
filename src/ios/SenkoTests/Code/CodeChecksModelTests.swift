import XCTest
@testable import Senko

/// The live checks of a pushed branch (Phase 4 Task 4a): `CodeChecksModel` polls GitHub's check runs every 15 s with
/// the last ETag, stops once every run has finished, and waits out a rate limit until its reset. Time is a fake clock
/// that jumps to each wake-up at once (and stops the model past its horizon), so nothing sleeps for real; requests go
/// to `GitHubStubProtocol`. Android twin: code/git/CodeChecksModelTest.kt.
@MainActor
final class CodeChecksModelTests: XCTestCase {
    override func setUp() async throws {
        GitHubStubProtocol.reset()
    }

    override func tearDown() async throws {
        GitHubStubProtocol.reset()
    }

    private let start = Date(timeIntervalSince1970: 1_795_000_000)

    private func client() -> GitHubClient {
        GitHubClient(token: { "ghp_CHECKSTOKEN0123456789" },
                     session: GitHubClient.makeSession(protocolClasses: [GitHubStubProtocol.self]))
    }

    func testChecksModelStopsPollingWhenDone() async throws {
        let clock = FakeChecksClock(now: start, horizon: 600)
        let answers = Answers([githubFixture("check_runs_running.json"), githubFixture("check_runs_failed.json")])
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { _ in
            .json(answers.next(), headers: ["ETag": #""e1""#])
        }
        let source = TimedSource(client: client(), clock: clock)
        let model = CodeChecksModel(source: source, clock: clock)
        model.start(owner: "octocat", repo: "Hello-World", ref: "feature")
        XCTAssertEqual(model.summary, .pending)
        await model.task?.value
        XCTAssertEqual(source.times, [0, 15], "a request at once, then one 15 s later")
        XCTAssertEqual(model.summary, .failed(1))
        XCTAssertEqual(model.runs.map(\.name), ["build", "test"])
        XCTAssertFalse(model.isPolling)
        XCTAssertNil(model.failure)
        // Done: no request in the next 60 s (the model sleeps no more; the clock never moved past the last poll).
        XCTAssertEqual(clock.elapsed, 15)
        XCTAssertEqual(GitHubStubProtocol.requests.count, 2)
        XCTAssertEqual(GitHubStubProtocol.requests[1].value(forHTTPHeaderField: "If-None-Match"), #""e1""#)
    }

    func testRateLimitBacksOff() async throws {
        let clock = FakeChecksClock(now: start, horizon: 600)
        let reset = start.addingTimeInterval(120)
        let calls = Answers([Data(), githubFixture("check_runs_failed.json")])
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { _ in
            let body = calls.next()
            return body.isEmpty
                ? .status(403, body: Data(#"{"message":"API rate limit exceeded"}"#.utf8),
                          headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": String(Int(reset.timeIntervalSince1970))])
                : .json(body)
        }
        let source = TimedSource(client: client(), clock: clock)
        let model = CodeChecksModel(source: source, clock: clock)
        model.start(owner: "octocat", repo: "Hello-World", ref: "feature")
        await model.task?.value
        XCTAssertEqual(source.times, [0, 120], "the second request waits for the reset")
        XCTAssertEqual(source.failures, [.rateLimited(reset: reset)])
        XCTAssertEqual(model.summary, .failed(1))
    }

    /// Passed when every run finished without a failure; pending while one runs or none exists yet.
    func testSummary() {
        func run(_ status: String, _ conclusion: String?) -> GitHubCheckRun {
            GitHubCheckRun(id: 1, name: "x", status: status, conclusion: conclusion, htmlURL: nil, detailsURL: nil, appSlug: nil,
                           title: nil, summary: nil, annotationsCount: 0)
        }
        XCTAssertEqual(CodeChecksModel.summary(of: []), .pending)
        XCTAssertEqual(CodeChecksModel.summary(of: [run("completed", "success"), run("in_progress", nil)]), .pending)
        XCTAssertEqual(CodeChecksModel.summary(of: [run("completed", "success"), run("completed", "skipped"), run("completed", "neutral")]), .passed)
        XCTAssertEqual(CodeChecksModel.summary(of: [run("completed", "failure"), run("completed", "timed_out"), run("completed", "success")]), .failed(2))
    }

    /// Signed out or a repository GitHub won't show: the model stops at once and says why.
    func testStopsOnNotSignedIn() async {
        let clock = FakeChecksClock(now: start, horizon: 600)
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { _ in
            .status(401, body: Data(#"{"message":"Bad credentials"}"#.utf8))
        }
        let model = CodeChecksModel(source: TimedSource(client: client(), clock: clock), clock: clock)
        model.start(owner: "octocat", repo: "Hello-World", ref: "feature")
        await model.task?.value
        XCTAssertEqual(model.failure, .notSignedIn)
        XCTAssertEqual(GitHubStubProtocol.requests.count, 1)
        XCTAssertEqual(clock.elapsed, 0)
    }

    func testStopCancelsPolling() async {
        let clock = FakeChecksClock(now: start, horizon: 600)
        GitHubStubProtocol.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { _ in
            .json(githubFixture("check_runs_running.json"))
        }
        let model = CodeChecksModel(source: TimedSource(client: client(), clock: clock), clock: clock)
        clock.onSleep = { [weak model] in Task { @MainActor in model?.stop() } }
        model.start(owner: "octocat", repo: "Hello-World", ref: "feature")
        let task = model.task
        await task?.value
        XCTAssertFalse(model.isPolling)
        XCTAssertLessThanOrEqual(GitHubStubProtocol.requests.count, 2)
    }
}

/// Answers in order; the last one repeats.
private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Data]
    init(_ queue: [Data]) { self.queue = queue }
    func next() -> Data { lock.withLock { queue.count > 1 ? queue.removeFirst() : queue[0] } }
}

/// A clock that jumps to each wake-up at once. Past `horizon` seconds it throws (as a cancelled sleep), so a model that
/// never stops ends the test instead of spinning.
final class FakeChecksClock: CodeChecksClock, @unchecked Sendable {
    private let lock = NSLock()
    private let start: Date
    private let horizon: TimeInterval
    private var current: Date
    var onSleep: (@Sendable () -> Void)?

    init(now: Date, horizon: TimeInterval) {
        start = now
        current = now
        self.horizon = horizon
    }

    var now: Date { lock.withLock { current } }
    var elapsed: TimeInterval { now.timeIntervalSince(start) }

    func sleep(until date: Date) async throws {
        try Task.checkCancellation()
        let past = lock.withLock { () -> Bool in
            if date > current { current = date }
            return current.timeIntervalSince(start) > horizon
        }
        onSleep?()
        await Task.yield()
        if past { throw CancellationError() }
        try Task.checkCancellation()
    }
}

/// The real client, with the fake clock's time of each request and every failure recorded.
private final class TimedSource: GitHubChecksSource, @unchecked Sendable {
    private let client: GitHubClient
    private let clock: FakeChecksClock
    private let lock = NSLock()
    private var recordedTimes: [TimeInterval] = []
    private var recordedFailures: [GitHubFailure] = []

    init(client: GitHubClient, clock: FakeChecksClock) {
        self.client = client
        self.clock = clock
    }

    var times: [TimeInterval] { lock.withLock { recordedTimes } }
    var failures: [GitHubFailure] { lock.withLock { recordedFailures } }

    func checkRuns(owner: String, repo: String, ref: String, etag: String?) async throws -> (runs: [GitHubCheckRun], etag: String?)? {
        lock.withLock { recordedTimes.append(clock.elapsed) }
        do { return try await client.checkRuns(owner: owner, repo: repo, ref: ref, etag: etag) }
        catch let failure as GitHubFailure {
            lock.withLock { recordedFailures.append(failure) }
            throw failure
        }
    }
}
