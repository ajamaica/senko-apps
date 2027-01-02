import Foundation

/// Compatibility surface for the app's command callers, backed only by Rust.
enum ShellExecutorError: Int {
    case none = 0, processCreationFailed = -1, execFailed = -2, timeout = -3, cancelled = -4
}
struct ShellExecutionResult {
    let exitCode: Int32
    let pid: Int32
    let error: ShellExecutorError
    let output: String
    let errorOutput: String
    let duration: TimeInterval
    /// Guest paths of the regular files in mounted folders that the command left new or changed, sorted.
    var changedFiles: [String] = []
}
enum ShellExecutor {
    typealias LineCallback = (String, Bool) -> Void
    typealias Completion = (ShellExecutionResult) -> Void

    @discardableResult
    static func startExecutable(_ executable: String, arguments: [String]?, environment: [String: String]?,
                                stdinData: Data? = nil, fsContext: UInt64 = 0,
                                runID: String? = nil, backgroundCheck: Bool = false,
                                confinement: RustRuntimeSession.Confinement? = nil,
                                lineCallback: LineCallback?, completion: Completion?) throws -> Int32 {
        let delivery = Delivery(line: lineCallback, completion: completion)
        return try SandboxKernel.shared.execute(arguments: [executable] + (arguments ?? []), environment: environment ?? [:],
            input: stdinData, sessionID: SenkoFsRouter.shared.sid(for: fsContext), runID: runID,
            fsContext: fsContext, backgroundCheck: backgroundCheck, confinement: confinement,
            line: delivery.append, completion: { result in delivery.finish(convert(result)) })
    }

    @discardableResult
    static func executeExecutable(_ executable: String, arguments: [String]?, environment: [String: String]?,
                                  stdinData: Data? = nil, fsContext: UInt64 = 0,
                                  runID: String? = nil, backgroundCheck: Bool = false,
                                  confinement: RustRuntimeSession.Confinement? = nil,
                                  lineCallback: LineCallback?, completion: Completion?) -> Int32 {
        do {
            return try startExecutable(executable, arguments: arguments, environment: environment,
                stdinData: stdinData, fsContext: fsContext, runID: runID,
                backgroundCheck: backgroundCheck, confinement: confinement,
                lineCallback: lineCallback, completion: completion)
        } catch {
            NSLog("Runtime command creation failed: %@", error.localizedDescription)
            return Int32(ShellExecutorError.processCreationFailed.rawValue)
        }
    }
    private static func convert(_ result: RustCommandExecutor.Result) -> ShellExecutionResult {
        ShellExecutionResult(exitCode: Int32(result.exitCode), pid: result.id,
            error: result.exitCode == 130 ? .cancelled : .none,
            output: result.output, errorOutput: result.errorOutput, duration: result.duration,
            changedFiles: result.changedFiles)
    }

    /// Worker-only blocking API; completion never depends on the main queue.
    static func executeCommandSync(_ command: String, timeout: TimeInterval, sessionID: String? = nil,
                                   lineCallback: LineCallback?) -> ShellExecutionResult {
        executeSync(arguments: ["/bin/sh", "-c", "cd /root || exit; \(command)"],
                    sessionID: sessionID, timeout: timeout, lineCallback: lineCallback)
    }
    static func executeSync(arguments: [String], environment: [String: String] = [:], input: Data? = nil,
                            sessionID: String? = nil, timeout: TimeInterval, lineCallback: LineCallback?) -> ShellExecutionResult {
        let finished = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: ShellExecutionResult?
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let id = try SandboxKernel.shared.execute(arguments: arguments, environment: environment, input: input, sessionID: sessionID,
                line: lineCallback, completion: { value in
                    lock.lock(); result = convert(value); lock.unlock(); finished.signal()
                })
            let deadline: DispatchTime = timeout > 0 ? .now() + timeout : .distantFuture
            if finished.wait(timeout: deadline) == .timedOut {
                SandboxKernel.shared.cancel(id)
                _ = finished.wait(timeout: .now() + 2)
                lock.lock(); let partial = result; lock.unlock()
                return ShellExecutionResult(exitCode: 124, pid: id, error: .timeout,
                    output: partial?.output ?? "", errorOutput: partial?.errorOutput ?? "Command timed out",
                    duration: ProcessInfo.processInfo.systemUptime - started)
            }
            lock.lock(); defer { lock.unlock() }; return result!
        } catch {
            return ShellExecutionResult(exitCode: 125, pid: 0, error: .processCreationFailed,
                output: "", errorOutput: error.localizedDescription, duration: ProcessInfo.processInfo.systemUptime - started)
        }
    }
    static func killProcessGroup(_ pid: Int32) { SandboxKernel.shared.cancel(pid) }
    static func leakGuardStatus() -> String { "activeExecutions=\(SandboxKernel.shared.activeCommandCount) liveReaders=0" }

    /// Coalesce callback delivery and bound pending main-thread work. Once the
    /// queue fills, live updates truncate while the final result remains bounded.
    private final class Delivery: @unchecked Sendable {
        private let condition = NSCondition()
        private var pending: [(String, Bool)] = []
        private var scheduled = false
        private var result: ShellExecutionResult?
        private let line: LineCallback?
        private let completion: Completion?
        init(line: LineCallback?, completion: Completion?) { self.line = line; self.completion = completion }
        func append(_ text: String, error: Bool) {
            guard line != nil else { return }
            condition.lock()
            // Bounded output already caps total delivered text. Under UI
            // pressure, drop the oldest waiting lines, so the live view still
            // ends with the command's last lines; final output keeps its own cap.
            if pending.count >= 256 { pending.removeFirst() }
            pending.append((text, error))
            scheduleLocked()
            condition.unlock()
        }
        func finish(_ value: ShellExecutionResult) {
            condition.lock(); result = value; scheduleLocked(); condition.unlock()
        }
        private func scheduleLocked() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { self.drain() }
        }
        private func drain() {
            condition.lock()
            let batch = pending; pending.removeAll(keepingCapacity: true)
            let finished = result; result = nil; scheduled = false
            condition.unlock()
            for (text, error) in batch { line?(text, error) }
            if let finished { completion?(finished) }
        }
    }
}
