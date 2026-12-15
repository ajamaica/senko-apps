#if DEBUG
import Foundation

struct AgentTraceStep {
    let timestamp: Date
    let label: String
    let detail: String
}

/// A caller-owned trace entry. Snapshots synchronize with direct property writes.
final class AgentRequestTraceEntry {
    let id = UUID().uuidString
    let startedAt = Date()
    private let mutex = NSLock()
    private var recordedSteps: [AgentTraceStep] = []
    private var request: String?
    private var responseCode: Int?
    private var response: String?
    private var failure: String?

    private func locked<T>(_ action: () -> T) -> T {
        mutex.lock(); defer { mutex.unlock() }
        return action()
    }

    var steps: [AgentTraceStep] {
        get { locked { recordedSteps } }
        set { locked { recordedSteps = newValue } }
    }
    var httpRequestBody: String? {
        get { locked { request } }
        set { locked { request = newValue } }
    }
    var httpResponseStatus: Int? {
        get { locked { responseCode } }
        set { locked { responseCode = newValue } }
    }
    var httpResponseBody: String? {
        get { locked { response } }
        set { locked { response = newValue } }
    }
    var error: String? {
        get { locked { failure } }
        set { locked { failure = newValue } }
    }

    func add(_ label: String, detail: String = "") {
        locked { recordedSteps.append(AgentTraceStep(timestamp: Date(), label: label, detail: detail)) }
    }

    func toDict() -> [String: Any] {
        let snapshot = locked { (recordedSteps, request, responseCode, response, failure) }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func nullable<T>(_ value: T?) -> Any { value as Any? ?? NSNull() }
        return [
            "id": id, "startedAt": formatter.string(from: startedAt),
            "steps": snapshot.0.map { step -> [String: Any] in
                ["t": formatter.string(from: step.timestamp), "label": step.label,
                 "detail": String(step.detail.prefix(4000)),
                 "ms": Int(step.timestamp.timeIntervalSince(startedAt) * 1000)]
            },
            "httpRequestBody": nullable(snapshot.1.map { String($0.prefix(8000)) }),
            "httpResponseStatus": nullable(snapshot.2),
            "httpResponseBody": nullable(snapshot.3.map { String($0.prefix(2000)) }),
            "error": nullable(snapshot.4)
        ]
    }
}

/// Five finished requests plus the active request, in chronological order.
final class AgentRequestTrace {
    static let shared = AgentRequestTrace()
    private let mutex = NSLock()
    private var finished: [AgentRequestTraceEntry] = []
    private var active: AgentRequestTraceEntry?
    private var paused = false

    private func locked<T>(_ action: () -> T) -> T {
        mutex.lock(); defer { mutex.unlock() }
        return action()
    }

    @discardableResult func begin() -> AgentRequestTraceEntry {
        locked {
            let entry = AgentRequestTraceEntry()
            if !paused { active = entry }
            return entry
        }
    }

    func setPaused(_ paused: Bool) {
        locked {
            self.paused = paused
            if paused { active = nil }
        }
    }

    var isPaused: Bool { locked { paused } }

    @discardableResult func clear() -> Int {
        locked {
            let count = finished.count
            finished.removeAll(keepingCapacity: true)
            active = nil
            return count
        }
    }

    func step(_ label: String, detail: String = "") {
        locked { active?.add(label, detail: detail) }
    }

    func finish(error: String? = nil) {
        locked {
            guard let entry = active else { return }
            entry.error = error
            if finished.count == 5 { finished.removeFirst() }
            finished.append(entry)
            active = nil
        }
    }

    func setHTTPResponse(status: Int, body: String?) {
        locked {
            active?.httpResponseStatus = status
            active?.httpResponseBody = body
        }
    }

    func getAll() -> [[String: Any]] {
        locked {
            var result = finished.map { $0.toDict() }
            if let entry = active {
                var value = entry.toDict()
                value["inProgress"] = true
                result.append(value)
            }
            return result
        }
    }

    func getLast() -> [String: Any]? {
        locked {
            if let entry = active {
                var value = entry.toDict()
                value["inProgress"] = true
                return value
            }
            return finished.last?.toDict()
        }
    }
}
#endif
