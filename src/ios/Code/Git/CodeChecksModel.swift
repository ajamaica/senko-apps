import Combine
import Foundation

/// Where `CodeChecksModel` reads check runs: `GitHubClient`, or a test's.
protocol GitHubChecksSource: Sendable {
    func checkRuns(owner: String, repo: String, ref: String, etag: String?) async throws -> (runs: [GitHubCheckRun], etag: String?)?
}

extension GitHubClient: GitHubChecksSource {}

/// The model's time: the system clock, or a test's.
protocol CodeChecksClock: Sendable {
    var now: Date { get }
    func sleep(until date: Date) async throws
}

struct CodeSystemChecksClock: CodeChecksClock {
    var now: Date { Date() }
    func sleep(until date: Date) async throws {
        let seconds = date.timeIntervalSinceNow
        if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) } else { try Task.checkCancellation() }
    }
}

/// The checks of one pushed ref at a glance.
enum ChecksSummary: Equatable, Sendable {
    /// None yet, or one still running.
    case pending
    case passed
    /// Every run finished and this many failed.
    case failed(Int)
}

/// The live checks of a pushed ref, for the checks card: polls GitHub every `pollInterval` with the last ETag (a 304
/// costs no rate limit), stops once every run has finished (or after `noRunsLimit` with none), waits out a rate limit
/// until its reset, and stops for good when signed out or the repository can't be read. Polling runs while the card
/// shows it (`start` / `stop`). Android twin: code/git/CodeChecksModel.kt.
@MainActor
final class CodeChecksModel: ObservableObject {
    static let pollInterval: TimeInterval = 15
    /// After a failure that may pass (no connection, a 5xx), the next try; `maxErrors` in a row stop the model.
    static let errorBackoff: TimeInterval = 60
    static let maxErrors = 5
    /// With no runs at all after this long, the ref has no checks.
    static let noRunsLimit: TimeInterval = 600

    @Published private(set) var runs: [GitHubCheckRun] = []
    @Published private(set) var summary: ChecksSummary = .pending
    /// Why polling stopped early (nil while it runs or after it ended normally).
    @Published private(set) var failure: GitHubFailure?
    @Published private(set) var isPolling = false

    private let source: GitHubChecksSource
    private let clock: CodeChecksClock
    private(set) var task: Task<Void, Never>?

    init(source: GitHubChecksSource, clock: CodeChecksClock = CodeSystemChecksClock()) {
        self.source = source
        self.clock = clock
    }

    func start(owner: String, repo: String, ref: String) {
        stop()
        runs = []
        summary = .pending
        failure = nil
        isPolling = true
        task = Task { [weak self] in await self?.poll(owner: owner, repo: repo, ref: ref) }
    }

    func stop() {
        task?.cancel()
        task = nil
        isPolling = false
    }

    private func poll(owner: String, repo: String, ref: String) async {
        let source = self.source, clock = self.clock
        let started = clock.now
        var etag: String?
        var errors = 0
        defer { if !Task.isCancelled { isPolling = false } }
        while !Task.isCancelled {
            let wake: Date
            do {
                if let answer = try await source.checkRuns(owner: owner, repo: repo, ref: ref, etag: etag) {
                    guard !Task.isCancelled else { return }
                    runs = answer.runs
                    etag = answer.etag ?? etag
                }
                errors = 0
                summary = Self.summary(of: runs)
                if !runs.isEmpty, runs.allSatisfy(\.isCompleted) { return }
                if runs.isEmpty, clock.now.timeIntervalSince(started) >= Self.noRunsLimit { return }
                wake = clock.now.addingTimeInterval(Self.pollInterval)
            } catch is CancellationError {
                return
            } catch let failure as GitHubFailure {
                switch failure {
                case .rateLimited(let reset):
                    wake = max(reset, clock.now.addingTimeInterval(1))
                case .network, .badResponse, .http(500...599):
                    errors += 1
                    if errors >= Self.maxErrors { self.failure = failure; return }
                    wake = clock.now.addingTimeInterval(Self.errorBackoff)
                default:
                    self.failure = failure
                    return
                }
            } catch {
                self.failure = .network
                return
            }
            do { try await clock.sleep(until: wake) } catch { return }
        }
    }

    /// Pending while there are no runs or one hasn't finished; then passed, or failed with the number of failures.
    static func summary(of runs: [GitHubCheckRun]) -> ChecksSummary {
        guard !runs.isEmpty, runs.allSatisfy(\.isCompleted) else { return .pending }
        let failed = runs.filter(\.isFailure).count
        return failed == 0 ? .passed : .failed(failed)
    }
}
