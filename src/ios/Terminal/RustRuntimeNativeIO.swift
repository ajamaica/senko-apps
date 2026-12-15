import Darwin
import Foundation
import SenkoRuntime

/// Adapts existing native C handlers' stdin/stdout/stderr descriptors to guest
/// streams. One I/O worker multiplexes three bounded socket pairs, so stdout
/// backpressure cannot prevent stdin or stderr from progressing. No iSH task is
/// involved. Descriptors belong to this invocation and must not escape it.
enum RustRuntimeNativeIO {
    static func run(
        job: RustRuntimeJob, abort: @escaping () -> Void = {},
        handler: (Int32, Int32, Int32) throws -> UInt8
    ) throws -> UInt8 {
        let channels = try Channels(abort: abort)
        let finished = DispatchSemaphore(value: 0)
        Thread {
            defer { finished.signal() }
            do { try channels.pump(job) } catch { channels.fail(error) }
        }.start()
        let result: Result<UInt8, Error>
        do { result = .success(try handler(channels.pairs[0].native, channels.pairs[1].native, channels.pairs[2].native)) }
        catch { result = .failure(error) }
        channels.finishHandler()
        finished.wait()
        if let error = channels.error { throw error }
        return try result.get()
    }

    private struct Pair {
        let pump: Int32
        let native: Int32
    }
    private final class Channels: @unchecked Sendable {
        var pairs: [Pair] = []
        private let lock = NSLock()
        private var ended = false
        private var failure: Error?
        private let abort: () -> Void

        init(abort: @escaping () -> Void) throws {
            self.abort = abort
            do {
                for _ in 0..<3 {
                    var descriptors: [Int32] = [-1, -1]
                    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw posix("socketpair") }
                    pairs.append(Pair(pump: descriptors[0], native: descriptors[1]))
                    for fd in descriptors {
                        var enabled: Int32 = 1
                        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0,
                              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw posix("configure native stream") }
                    }
                    let flags = fcntl(descriptors[0], F_GETFL)
                    guard flags >= 0, fcntl(descriptors[0], F_SETFL, flags | O_NONBLOCK) == 0 else { throw posix("nonblocking native stream") }
                }
            } catch {
                for pair in pairs { Darwin.close(pair.pump); Darwin.close(pair.native) }
                pairs.removeAll()
                throw error
            }
        }
        deinit { for pair in pairs { Darwin.close(pair.pump); Darwin.close(pair.native) } }
        var error: Error? { lock.lock(); defer { lock.unlock() }; return failure }
        private var handlerEnded: Bool { lock.lock(); defer { lock.unlock() }; return ended }
        func finishHandler() {
            lock.lock(); ended = true; lock.unlock()
            // Output sockets retain already-written bytes until the pump drains
            // them. Stdin is no longer needed once the handler has returned.
            shutdown(pairs[0].pump, SHUT_RDWR)
            shutdown(pairs[1].native, SHUT_WR)
            shutdown(pairs[2].native, SHUT_WR)
        }
        func fail(_ error: Error) {
            lock.lock()
            let first = failure == nil
            if first { failure = error }
            lock.unlock()
            guard first else { return }
            // shutdown wakes a native handler blocked in read/write without
            // closing and recycling descriptors underneath its stack.
            for pair in pairs { shutdown(pair.pump, SHUT_RDWR); shutdown(pair.native, SHUT_RDWR) }
            abort() // Must be a prompt, thread-safe cooperative abort hook.
        }
        func pump(_ job: RustRuntimeJob) throws {
            var input = Data()
            var inputEnded = false
            var outputs = [Data(), Data()]
            var outputEnded = [false, false]
            var bytes = [UInt8](repeating: 0, count: 65527)
            while true {
                try job.checkActive()
                var progressed = false
                if handlerEnded { inputEnded = true; input.removeAll() }
                if !inputEnded, input.isEmpty {
                    let reply = try job.pollInput()
                    switch reply.status {
                    case UInt32(SR_READY):
                        input = reply.stdout
                        if input.isEmpty { inputEnded = true; shutdown(pairs[0].pump, SHUT_WR) }
                        progressed = true
                    case UInt32(SR_WAITING): break
                    case UInt32(SR_CANCELLED): throw CancellationError()
                    default: throw RustRuntimeSession.Failure(message: reply.error.isEmpty ? "Native stdin failed" : reply.error)
                    }
                }
                if !input.isEmpty {
                    let count = input.withUnsafeBytes { Darwin.write(pairs[0].pump, $0.baseAddress, $0.count) }
                    if count > 0 { input.removeFirst(count); progressed = true }
                    else if count < 0, errno == EPIPE || errno == ECONNRESET {
                        inputEnded = true; input.removeAll(); progressed = true
                    } else if count < 0, errno != EAGAIN && errno != EINTR { throw posix("native stdin write") }
                }
                for index in 0..<2 {
                    if outputs[index].isEmpty, !outputEnded[index] {
                        let count = Darwin.read(pairs[index + 1].pump, &bytes, bytes.count)
                        if count > 0 { outputs[index] = Data(bytes.prefix(count)); progressed = true }
                        else if count == 0 { outputEnded[index] = true; progressed = true }
                        else if errno != EAGAIN && errno != EINTR { throw posix("native output read") }
                    }
                    if !outputs[index].isEmpty {
                        let reply = try job.pollOutput(outputs[index], descriptor: UInt8(index + 1))
                        switch reply.status {
                        case UInt32(SR_READY):
                            guard reply.value > 0, reply.value <= outputs[index].count else {
                                throw RustRuntimeSession.Failure(message: "Invalid native output count")
                            }
                            outputs[index].removeFirst(Int(reply.value)); progressed = true
                        case UInt32(SR_WAITING): break
                        case UInt32(SR_CANCELLED): throw CancellationError()
                        default: throw RustRuntimeSession.Failure(message: reply.error.isEmpty ? "Native output failed" : reply.error)
                        }
                    }
                }
                if handlerEnded, outputEnded.allSatisfy({ $0 }), outputs.allSatisfy({ $0.isEmpty }) { return }
                if !progressed { Thread.sleep(forTimeInterval: 0.002) }
            }
        }
        private func posix(_ operation: String) -> Error {
            NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "\(operation): \(String(cString: strerror(errno)))"])
        }
    }
}
