import Darwin
import Foundation

/// App-owned native entry points. Selection uses the handler identifier attached
/// to an exec path by the host, never guest argv[0]. The caller must attach its
/// trusted invocation context before dispatching. Arguments remain guest paths.
@objc(RustNativeRegistry)
public final class RustNativeRegistry: NSObject {
    public typealias Handler = @convention(block) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, Int32, Int32, Int32) -> Int32
    public typealias Abort = @convention(block) (Int32) -> Bool
    private struct Entry { let handler: Handler; var abort: Abort? }
    private static let lock = NSLock()
    private static var entries: [String: Entry] = [:]
    private static let ffmpegSlot = DispatchSemaphore(value: 1)

    @objc(registerName:handler:)
    public static func register(name: String, handler: @escaping Handler) -> Int32 {
        guard !name.isEmpty, name.utf8.count <= 128,
              name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }),
              name != ".", name != ".." else { return -1 }
        lock.lock(); defer { lock.unlock() }
        guard entries[name] != nil || entries.count < 128 else { return -1 }
        entries[name] = Entry(handler: handler, abort: entries[name]?.abort)
        return 0
    }
    @objc(setAbortName:handler:)
    public static func setAbort(name: String, handler: @escaping Abort) -> Int32 {
        lock.lock(); defer { lock.unlock() }
        guard entries[name] != nil else { return -1 }
        entries[name]?.abort = handler
        return 0
    }
    static var commands: [RustRuntimeSession.NativeCommand] {
        lock.lock(); defer { lock.unlock() }
        return entries.keys.sorted().map { .init(path: "/usr/local/bin/\($0)", handler: $0) }
    }
    static func handler(scope: @escaping () -> RustNativeScope) -> RustRuntimeProcess.NativeHandler {
        { request, job in
            let invocation = RustNativeInvocation(scope: scope(), job: job)
            return try invocation.withCurrent { try dispatch(request, job: job) }
        }
    }
    static func dispatch(_ request: RustRuntimeSession.NativeRequest, job: RustRuntimeJob) throws -> UInt8 {
        try job.checkActive()
        // A Code project's shell calls no host tool (one check for every tool, here).
        if let refusal = NativeToolGate.refusal(handler: request.handler, sessionId: RustNativeInvocation.current?.sessionID) {
            try job.writeOutput(Data(refusal.utf8), descriptor: 2)
            return UInt8(NativeTool.Exit.notAvailable)
        }
        lock.lock(); let entry = entries[request.handler]; lock.unlock()
        guard let entry else {
            try job.writeOutput(Data(("Native handler unavailable: \(request.handler)\n").utf8), descriptor: 2)
            return 127
        }
        // FFmpeg's abort hook controls process-global state. Only the invocation
        // holding its slot may install that hook; cancelling a queued invocation
        // must never interrupt another chat's active transcode.
        let serialized = request.handler == "ffmpeg"
        if serialized {
            while ffmpegSlot.wait(timeout: .now() + 0.02) != .success { try job.checkActive() }
        }
        defer { if serialized { ffmpegSlot.signal() } }
        try job.checkActive()
        let args = [request.handler] + request.args.dropFirst()
        guard args.count <= 256, args.reduce(0, { $0 + $1.utf8.count + 1 }) <= 65536,
              args.allSatisfy({ !$0.utf8.contains(0) }) else {
            throw RustRuntimeSession.Failure(message: "Invalid native arguments")
        }
        var argv: [UnsafeMutablePointer<CChar>?] = []
        // Native handlers may free/remove options and compact argv (FFmpeg does).
        // Only the final null-terminated list still owns strings after the call.
        defer { for pointer in argv { guard let pointer else { break }; free(pointer) } }
        for argument in args {
            guard let pointer = strdup(argument) else { throw RustRuntimeSession.Failure(message: "Native argv allocation failed") }
            argv.append(pointer)
        }
        argv.append(nil)
        return try RustRuntimeNativeIO.run(job: job, abort: { _ = entry.abort?(SIGTERM) }) { input, output, error in
            let code = argv.withUnsafeMutableBufferPointer { entry.handler(Int32(args.count), $0.baseAddress, input, output, error) }
            guard (0...255).contains(code) else { throw RustRuntimeSession.Failure(message: "Invalid native exit status") }
            return UInt8(code)
        }
    }
}
