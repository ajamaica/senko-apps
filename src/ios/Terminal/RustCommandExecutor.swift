import Foundation

/// Owns one-shot commands and bounded output. IDs identify host-owned executions;
/// guest PIDs are local to each Rust machine and cannot select another command.
final class RustCommandExecutor: @unchecked Sendable {
    struct Result {
        let id: Int32
        let exitCode: Int
        let output: String
        let errorOutput: String
        let duration: TimeInterval
    }
    private final class Entry {
        let started = ProcessInfo.processInfo.systemUptime
        let capture = Capture()
        var process: RustRuntimeProcess?
        var cancelled = false
    }
    private let kernel: RustRuntimeKernel
    private let lock = NSLock()
    private var nextID: Int32 = 2
    private var entries: [Int32: Entry] = [:]

    init(kernel: RustRuntimeKernel) { self.kernel = kernel }

    @discardableResult
    func execute(arguments: [String], environment: [String: String] = [:], input: Data? = nil,
                 scope: RustNativeScope,
                 line: ((String, Bool) -> Void)? = nil,
                 completion: @escaping (Result) -> Void) throws -> Int32 {
        let entry = Entry()
        lock.lock()
        guard entries.count < 32 else {
            lock.unlock()
            throw RustRuntimeSession.Failure(message: "Too many active commands")
        }
        while entries[nextID] != nil { nextID = nextID == Int32.max ? 2 : nextID + 1 }
        let id = nextID
        nextID = nextID == Int32.max ? 2 : nextID + 1
        entries[id] = entry
        lock.unlock()
        do {
            let process = try kernel.startProcess(arguments: arguments, environment: environment,
                mounts: scope.mounts, confinement: scope.confinement, handler: RustNativeRegistry.handler(scope: { scope }),
                output: { stdout, stderr in
                    entry.capture.append(stdout, error: false, line: line)
                    entry.capture.append(stderr, error: true, line: line)
                }, onExit: { [self] status in
                    entry.capture.finish(line: line)
                    let result = Result(id: id, exitCode: status,
                        output: entry.capture.text(error: false), errorOutput: entry.capture.text(error: true),
                        duration: ProcessInfo.processInfo.systemUptime - entry.started)
                    lock.lock(); entries.removeValue(forKey: id); entry.process = nil; lock.unlock()
                    completion(result)
                })
            lock.lock()
            if entries[id] != nil { entry.process = process }
            let cancelled = entry.cancelled
            lock.unlock()
            if cancelled { process.cancel() }
            if let input, !input.isEmpty {
                DispatchQueue.global(qos: .userInitiated).async {
                    var offset = 0
                    while offset < input.count && process.isAlive {
                        let chunk = input.subdata(in: offset..<min(input.count, offset + 65536))
                        let accepted = process.write(chunk)
                        offset += accepted
                        if accepted == 0 { Thread.sleep(forTimeInterval: 0.002) }
                    }
                    process.endInput()
                }
            } else { process.endInput() }
            return id
        } catch {
            lock.lock(); entries.removeValue(forKey: id); lock.unlock()
            throw error
        }
    }

    @discardableResult
    func cancel(_ id: Int32) -> Bool {
        lock.lock()
        guard let entry = entries[id] else { lock.unlock(); return false }
        entry.cancelled = true
        let process = entry.process
        lock.unlock()
        process?.cancel()
        return true
    }
    func cancelAll() {
        lock.lock(); let ids = Array(entries.keys); lock.unlock()
        for id in ids { cancel(id) }
    }
    var activeCount: Int { lock.lock(); defer { lock.unlock() }; return entries.count }

    /// Stream callbacks happen serially on the guest process queue. Keep byte
    /// boundaries until newline so a UTF-8 scalar split across slices survives.
    private final class Capture {
        private struct Stream {
            var bytes = Data()
            var pending = Data()
            var discarded = false
            var truncated = false
        }
        private var streams = [Stream(), Stream()]
        private let maximum = 1_000_000
        private let lineMaximum = 16384
        func append(_ data: Data, error: Bool, line: ((String, Bool) -> Void)?) {
            guard !data.isEmpty else { return }
            let index = error ? 1 : 0
            let available = maximum - streams[index].bytes.count
            streams[index].bytes.append(data.prefix(available))
            if data.count > available { streams[index].truncated = true }
            guard let line else { return }
            for byte in data.prefix(available) {
                if byte == 10 {
                    let text = String(decoding: streams[index].pending, as: UTF8.self)
                    line(text + (streams[index].discarded ? " …[line truncated]" : ""), error)
                    streams[index].pending.removeAll(keepingCapacity: true)
                    streams[index].discarded = false
                } else if streams[index].pending.count < lineMaximum {
                    streams[index].pending.append(byte)
                } else { streams[index].discarded = true }
            }
        }
        func finish(line: ((String, Bool) -> Void)?) {
            guard let line else { return }
            for index in 0..<2 where !streams[index].pending.isEmpty || streams[index].discarded {
                line(String(decoding: streams[index].pending, as: UTF8.self) +
                    (streams[index].discarded ? " …[line truncated]" : ""), index == 1)
                streams[index].pending.removeAll()
            }
        }
        func text(error: Bool) -> String {
            let stream = streams[error ? 1 : 0]
            return String(decoding: stream.bytes, as: UTF8.self) + (stream.truncated ? "\n[output truncated]" : "")
        }
    }
}
