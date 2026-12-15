import Foundation

// Records the trace lifecycle separately from HTTP wire fixtures. The real
// trace is DEBUG-only and process-wide; this boundary is lock-protected too.
final class AgentRequestTrace: @unchecked Sendable {
    static let shared = AgentRequestTrace()
    private let lock = NSLock()
    private var statuses: [Int] = []
    private var errors: [String?] = []
    var recordedStatuses: [Int] { lock.withLock { statuses } }
    var finishedErrors: [String?] { lock.withLock { errors } }
    func reset() { lock.withLock { statuses = []; errors = [] } }
    func step(_ label: String, detail: String = "") {}
    func finish(error: String? = nil) { lock.withLock { errors.append(error) } }
    func setHTTPResponse(status: Int, body: String?) { lock.withLock { statuses.append(status) } }
}
