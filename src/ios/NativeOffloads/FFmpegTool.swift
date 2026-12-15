import Foundation
import Synchronization

/// `ffmpeg`: guest `ffmpeg` commands run in-process through FFmpeg.framework's
/// `ffmpeg_main()` on a worker thread, with stdio streamed back to the guest.
/// The fftools globals live behind FFmpegRuntime.c.
enum FFmpegTool {
    static let name = "ffmpeg"

    /// FFmpeg owns global codec state, so one invocation at a time. The worker
    /// keeps this slot until its cleanup finishes, even when a platform codec
    /// ignores cancellation.
    private static let busy = Atomic<Bool>(false)
    private static let abortRequested = Atomic<Bool>(false)

    static func run(_ call: NativeToolCall) -> Int32 {
        if NativeTool.isCancelled { return 130 }
        guard busy.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged else {
            call.write("ffmpeg: the previous media worker is still stopping; retry after it exits", to: call.stderr)
            return 75
        }
        abortRequested.store(false, ordering: .releasing)

        // The job owns copies of argv and the streams, so this handler can return
        // after a bounded cancellation wait while the worker still runs.
        guard let job = Job(arguments: rewriteForVideoToolbox(call.argv), input: call.stdin, output: call.stdout, error: call.stderr) else {
            busy.store(false, ordering: .releasing)
            return 1
        }
        if NativeTool.isCancelled { abortRequested.store(true, ordering: .sequentiallyConsistent) }

        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        pthread_attr_setstacksize(&attributes, 8 * 1024 * 1024)
        var thread: pthread_t?
        let context = Unmanaged.passRetained(job).toOpaque()
        let started = pthread_create(&thread, &attributes, { context in
            Unmanaged<Job>.fromOpaque(context).takeRetainedValue().work()
            return nil
        }, context)
        pthread_attr_destroy(&attributes)
        guard started == 0, let thread else {
            Unmanaged<Job>.fromOpaque(context).release()
            busy.store(false, ordering: .releasing)
            return 1
        }

        var abortStarted: UInt64 = 0
        while !job.done.load(ordering: .acquiring) {
            if NativeTool.isCancelled { _ = abort(SIGTERM) }
            if abortRequested.load(ordering: .acquiring) {
                let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
                if abortStarted == 0 { abortStarted = now }
                if now - abortStarted >= 5_000_000_000 {
                    // A wedged platform codec can't be force-killed in-process: the
                    // worker keeps its state and the admission slot until it exits.
                    pthread_detach(thread)
                    call.write("ffmpeg: cancelled; waiting for the media worker to release its resources", to: call.stderr)
                    return 130
                }
            }
            usleep(20_000)
        }
        pthread_join(thread, nil)
        return job.result < 0 ? 1 : job.result
    }

    /// The guest's `kill`: stop the running transcode.
    static func abort(_ signal: Int32) -> Bool {
        abortRequested.store(true, ordering: .releasing)
        senko_ffmpeg_request_abort()
        return true
    }

    /// Software encoders become VideoToolbox ones, `-crf` becomes a bitrate, and
    /// options VideoToolbox doesn't take are dropped with their values.
    static func rewriteForVideoToolbox(_ arguments: [String]) -> [String] {
        // libx264/libx265 options, plus `-pass`: multi-pass rate control uses
        // software-encoder globals that corrupt the heap on the second in-process
        // run, and VideoToolbox ignores it anyway (-b:v is enough).
        let unsupported: Set<String> = ["-preset", "-tune", "-profile:v", "-q:v", "-qscale:v", "-pass", "-passlogfile"]
        var rewritten: [String] = []
        var i = 0
        while i < arguments.count {
            let argument = arguments[i]
            if argument == "-c:v" || argument == "-vcodec", i + 1 < arguments.count {
                let codec = arguments[i + 1]
                rewritten += [argument, codec == "libx265" ? "hevc_videotoolbox" : codec == "libx264" ? "h264_videotoolbox" : codec]
                i += 2
            } else if argument == "-crf", i + 1 < arguments.count {
                // bitrate ≈ 8000 * 2^((18 - crf) / 6) kbps: CRF 18→8M, 23→4.5M, 28→2.5M…
                let crf = atoi(arguments[i + 1])
                let kbps = min(max(8000.0 * pow(2.0, (18.0 - Double(crf)) / 6.0), 100), 20000)
                rewritten += ["-b:v", "\(Int32(kbps))k"]
                i += 2
            } else if unsupported.contains(argument) {
                // The value goes too, unless the next argument is itself an option.
                if i + 1 < arguments.count, !isOption(arguments[i + 1]) { i += 1 }
                i += 1
            } else {
                rewritten.append(argument)
                i += 1
            }
        }
        return rewritten
    }

    private static func isOption(_ argument: String) -> Bool {
        argument.hasPrefix("-") && argument.utf8.count > 1
    }

    /// One run's private copies of argv and the guest streams, shared by the
    /// handler and the worker; whichever finishes last frees them.
    private final class Job: @unchecked Sendable {
        let done = Atomic<Bool>(false)
        private(set) var result: Int32 = 1
        private let argv: [UnsafeMutablePointer<CChar>?]
        private let input: Int32
        private let output: Int32
        private let error: Int32
        private let invocation = RustNativeInvocation.current

        init?(arguments: [String], input: Int32, output: Int32, error: Int32) {
            argv = arguments.map { strdup($0) } + [nil]
            self.input = dup(input)
            self.output = dup(output)
            self.error = dup(error)
            guard !argv.dropLast().contains(where: { $0 == nil }),
                  self.input >= 0, self.output >= 0, self.error >= 0 else { return nil }
            for fd in [self.input, self.output, self.error] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        }

        deinit {
            argv.forEach { free($0) }
            for fd in [input, output, error] where fd >= 0 { close(fd) }
        }

        /// Runs on the worker thread.
        func work() {
            autoreleasepool {
                var argv = argv
                let context = invocation.map { Unmanaged.passUnretained($0).toOpaque() }
                let resolve: GuestPathResolver? = context == nil ? nil : resolveGuestPath
                result = senko_ffmpeg_run(Int32(argv.count - 1), &argv, context, resolve,
                                          input, output, error, { FFmpegTool.abortRequested.load(ordering: .acquiring) })
                FFmpegTool.busy.store(false, ordering: .releasing)
                done.store(true, ordering: .releasing)
            }
        }
    }
}

private typealias GuestPathResolver = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Int32) -> UnsafeMutablePointer<CChar>?

/// FFmpeg's guest path hook: the host path for `path`, malloc'd, or nil.
private func resolveGuestPath(_ context: UnsafeMutableRawPointer?, _ path: UnsafePointer<CChar>?, _ writing: Int32) -> UnsafeMutablePointer<CChar>? {
    autoreleasepool {
        guard let context, let path, let guest = String(validatingCString: path) else { return nil }
        let invocation = Unmanaged<RustNativeInvocation>.fromOpaque(context).takeUnretainedValue()
        guard !invocation.isCancelled, let host = invocation.hostPath(guest, writing: writing != 0) else { return nil }
        return strdup((host as NSString).fileSystemRepresentation)
    }
}
