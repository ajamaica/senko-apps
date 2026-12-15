import Foundation
import SenkoRuntime

/// One native invocation. Host handlers must carry this explicit context into
/// their workers, resolve guest paths here, and check cancellation while working.
final class RustRuntimeJob: @unchecked Sendable {
    let request: RustRuntimeSession.NativeRequest
    private let runtime: RustRuntimeSession
    private let lock = NSLock()
    private var cancelled = false
    private var resources: [AnyObject] = []
    func retainResource(_ resource: AnyObject) { lock.lock(); resources.append(resource); lock.unlock() }

    init(runtime: RustRuntimeSession, request: RustRuntimeSession.NativeRequest) {
        self.runtime = runtime
        self.request = request
    }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool {
        lock.lock(); let stopped = cancelled; lock.unlock()
        if stopped { return true }
        guard let state = try? runtime.nativeState(job: request.id) else { return true }
        return state == .finished
    }
    func checkActive() throws {
        while true {
            lock.lock(); let stopped = cancelled; lock.unlock()
            if stopped { throw CancellationError() }
            switch try runtime.nativeState(job: request.id) {
            case .running: return
            case .finished: throw CancellationError()
            case .stopped: Thread.sleep(forTimeInterval: 0.002)
            }
        }
    }
    func writeOutput(_ data: Data, descriptor: UInt8 = 1) throws {
        var position = 0
        while position < data.count {
            try checkActive()
            let packet = data.subdata(in: position..<min(position + 65527, data.count))
            let reply = try runtime.writeNativeOutput(job: request.id, descriptor: descriptor, bytes: packet)
            switch reply.status {
            case UInt32(SR_READY):
                guard reply.value > 0, reply.value <= packet.count else {
                    throw RustRuntimeSession.Failure(message: "Invalid native output count")
                }
                position += Int(reply.value)
            case UInt32(SR_WAITING): Thread.sleep(forTimeInterval: 0.002)
            case UInt32(SR_CANCELLED): throw CancellationError()
            default: throw RustRuntimeSession.Failure(message: reply.error.isEmpty ? "Native output closed" : reply.error)
            }
        }
    }
    // The descriptor adapter multiplexes all streams on one I/O worker. These
    // operations report backpressure instead of blocking that worker.
    func pollInput() throws -> RustRuntimeSession.Reply { try runtime.readNativeInput(job: request.id) }
    func pollOutput(_ data: Data, descriptor: UInt8) throws -> RustRuntimeSession.Reply {
        try runtime.writeNativeOutput(job: request.id, descriptor: descriptor, bytes: data)
    }
    func file(_ path: String, write: Bool = false) throws -> URL {
        try checkActive()
        return try runtime.nativePath(job: request.id, path: path, write: write)
    }
}

/// Drives one guest process tree without an iSH task, host subprocess, or PTY.
/// Input is bounded to 64 KiB; callers retry the unaccepted suffix. Output is
/// delivered synchronously on the guest worker: consume it or forward through a
/// bounded channel before returning. Native work runs on separate workers.
final class RustRuntimeProcess: @unchecked Sendable {
    typealias NativeHandler = (RustRuntimeSession.NativeRequest, RustRuntimeJob) throws -> UInt8
    private let runtime: RustRuntimeSession
    private let handler: NativeHandler
    private let renewableBudget: Bool
    private let governor: RuntimeCPUGovernor?
    private let output: (Data, Data) -> Void
    private let onExit: (Int) -> Void
    private let closeFailure: (RustRuntimeSession, Error) -> Void
    private let onClosed: (RustRuntimeSession) -> Void
    private let condition = NSCondition()
    private var cancelled = false
    private var input = Data()
    private var inputClosed = false
    private var exitCode: Int?
    private var jobs: [UInt64: RustRuntimeJob] = [:]
    private let nativeWorkers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "senko-native-command"
        queue.maxConcurrentOperationCount = 32
        return queue
    }()

    init(
        runtime: RustRuntimeSession, renewableBudget: Bool = false, governor: RuntimeCPUGovernor? = nil,
        handler: @escaping NativeHandler,
        output: @escaping (Data, Data) -> Void,
        onExit: @escaping (Int) -> Void = { _ in },
        closeFailure: @escaping (RustRuntimeSession, Error) -> Void,
        onClosed: @escaping (RustRuntimeSession) -> Void = { _ in }
    ) {
        self.runtime = runtime
        self.renewableBudget = renewableBudget
        self.governor = governor
        self.handler = handler
        self.output = output
        self.onExit = onExit
        self.closeFailure = closeFailure
        self.onClosed = onClosed
        DispatchQueue(label: "senko-guest-process", qos: .userInitiated).async { self.run() }
    }

    var isAlive: Bool {
        condition.lock(); defer { condition.unlock() }
        return exitCode == nil
    }
    @discardableResult
    func write(_ bytes: Data) -> Int {
        condition.lock(); defer { condition.unlock() }
        guard !cancelled, !inputClosed, exitCode == nil else { return 0 }
        let count = min(bytes.count, 65536 - input.count)
        input.append(bytes.prefix(count))
        return count
    }
    func endInput() { condition.lock(); inputClosed = true; condition.unlock() }
    func cancel() {
        condition.lock()
        cancelled = true
        input.removeAll()
        let pending = Array(jobs.values)
        condition.unlock()
        runtime.cancel()
        for job in pending { job.cancel() }
    }
    func resize(columns: UInt16, rows: UInt16) throws { try runtime.resize(columns: columns, rows: rows) }

    /// Worker-thread wait. A timeout does not cancel implicitly; the owner decides.
    func wait(timeout: TimeInterval) -> Int? {
        let deadline = Date(timeIntervalSinceNow: max(0, timeout))
        condition.lock(); defer { condition.unlock() }
        while exitCode == nil {
            if !condition.wait(until: deadline) { return exitCode }
        }
        return exitCode
    }

    private var isCancelled: Bool {
        condition.lock(); defer { condition.unlock() }
        return cancelled
    }
    private func run() {
        var status = 125
        var pending = Data()
        var sent = 0
        var eof = false
        var lastJobCheck = 0.0
        var lastCheckpoint = ProcessInfo.processInfo.systemUptime
        do {
            while !isCancelled {
                condition.lock()
                if sent == pending.count { pending = input; input.removeAll(); sent = 0 }
                let ended = inputClosed && input.isEmpty
                condition.unlock()
                if sent < pending.count {
                    let remaining = pending.subdata(in: sent..<pending.count)
                    let count = try runtime.write(remaining)
                    guard (0...remaining.count).contains(count) else {
                        throw RustRuntimeSession.Failure(message: "Invalid runtime input count")
                    }
                    sent += count
                }
                if !eof, sent == pending.count, ended { try runtime.endInput(); eof = true }
                let reply: RustRuntimeSession.Reply
                if let governor {
                    guard let next = try governor.slice(cancelled: { self.isCancelled }, { try runtime.step() }) else { break }
                    reply = next
                } else { reply = try runtime.step() }
                if !reply.stdout.isEmpty || !reply.stderr.isEmpty { output(reply.stdout, reply.stderr) }
                if reply.status >= SR_EXITED {
                    if !reply.error.isEmpty { output(Data(), Data((reply.error + "\n").utf8)) }
                    status = reply.status == SR_EXITED ? Int(reply.code) : (reply.status == SR_CANCELLED ? 130 : 125)
                    break
                }
                if renewableBudget { try runtime.renewBudget() }
                while let request = try runtime.nextNativeRequest() { startNative(request) }
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastJobCheck >= 0.01 {
                    condition.lock(); let active = Array(jobs.values); condition.unlock()
                    for job in active where try runtime.nativeState(job: job.request.id) == .finished { job.cancel() }
                    lastJobCheck = now
                }
                if renewableBudget, now - lastCheckpoint >= 2 {
                    try runtime.checkpoint()
                    lastCheckpoint = now
                }
                if reply.status == SR_WAITING { Thread.sleep(forTimeInterval: 0.002) }
            }
            if isCancelled { status = 130 }
        } catch {
            status = isCancelled ? 130 : 125
            if !isCancelled { output(Data(), Data(("Runtime error: \(error.localizedDescription)\n").utf8)) }
        }
        runtime.cancel()
        condition.lock(); let active = Array(jobs.values); jobs.removeAll(); condition.unlock()
        for job in active { job.cancel() }
        nativeWorkers.cancelAllOperations()
        do { try runtime.close(); onClosed(runtime) }
        catch { status = 125; closeFailure(runtime, error) }
        condition.lock(); exitCode = status; input.removeAll(); condition.broadcast(); condition.unlock()
        onExit(status)
    }

    private func startNative(_ request: RustRuntimeSession.NativeRequest) {
        let job = RustRuntimeJob(runtime: runtime, request: request)
        condition.lock(); jobs[request.id] = job; condition.unlock()
        nativeWorkers.addOperation { [self] in
            defer { condition.lock(); jobs.removeValue(forKey: request.id); condition.unlock() }
            do {
                try job.checkActive()
                let code = try handler(request, job)
                try job.checkActive()
                _ = try runtime.completeNative(job: request.id, exitCode: code)
            } catch {
                if !(error is CancellationError) {
                    try? job.writeOutput(Data(("Native command failed: \(error.localizedDescription)\n").utf8), descriptor: 2)
                }
                _ = try? runtime.abortNative(job: request.id, exitCode: error is CancellationError ? 130 : 125)
            }
        }
    }
}
