import Foundation

/// The file descriptors and arguments supplied by the native command registry.
struct NativeToolCall {
    let tool: String
    let argv: [String]
    let stdin: Int32
    let stdout: Int32
    let stderr: Int32

    init(tool: String, argv: [String], stdin: Int32 = -1, stdout: Int32 = 1, stderr: Int32 = 2) {
        self.tool = tool
        self.argv = argv
        self.stdin = stdin
        self.stdout = stdout
        self.stderr = stderr
    }

    init(tool: String, argc: Int32, argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, stdin: Int32, stdout: Int32, stderr: Int32) {
        var arguments: [String] = []
        if let argv, argc > 0 {
            for index in 0..<Int(argc) {
                guard let argument = argv[index] else { break }
                arguments.append(String(cString: argument))
            }
        }
        self.init(tool: tool, argv: arguments, stdin: stdin, stdout: stdout, stderr: stderr)
    }

    // A long option may consume its following non-option token. Short flags do
    // not consume one. This is also the command locator's historical grammar.
    private func bareIndices(startingAt start: Int) -> [Int] {
        var result: [Int] = []
        var index = start
        while index < argv.count {
            let token = argv[index]
            if token.hasPrefix("--") {
                index += 1
                if index < argv.count, !argv[index].hasPrefix("-") { index += 1 }
            } else if token.hasPrefix("-") {
                index += 1
            } else {
                result.append(index)
                index += 1
            }
        }
        return result
    }

    var subcommandIndex: Int? { bareIndices(startingAt: 1).first }
    var subcommand: String? { subcommandIndex.map { argv[$0] } }
    var argumentsAfterSubcommand: [String] {
        guard let index = subcommandIndex else { return [] }
        return Array(argv.dropFirst(index + 1))
    }
    var positionals: [String] {
        guard let index = subcommandIndex else { return [] }
        return bareIndices(startingAt: index + 1).map { argv[$0] }
    }
    var quiet: Bool { has("--quiet", "-q") }
    var compact: Bool { has("--compact") }
    var wantsHelp: Bool { has("--help", "-h") }

    func has(_ flags: String...) -> Bool { flags.contains { argv.contains($0) } }
    func value(_ name: String) -> String? {
        guard let index = argv.firstIndex(of: name), index + 1 < argv.count else { return nil }
        return argv[index + 1]
    }
    func value(_ names: String...) -> String? {
        for name in names { if let found = value(name) { return found } }
        return nil
    }
    func values(_ name: String) -> [String] {
        argv.indices.compactMap { index in
            argv[index] == name && index + 1 < argv.count ? argv[index + 1] : nil
        }
    }
    func int(_ names: String...) -> Int? {
        for name in names { if let text = value(name) { return Int(text) } }
        return nil
    }
    func double(_ names: String...) -> Double? {
        for name in names { if let text = value(name) { return Double(text) } }
        return nil
    }
    func hostPath(_ guest: String) -> String? { RustNativeInvocation.current?.hostPath(guest, writing: false) }
    func hostPathForWriting(_ guest: String) -> String? { RustNativeInvocation.current?.hostPath(guest, writing: true) }

    func write(_ text: String, to fd: Int32) {
        guard fd >= 0 else { return }
        let bytes = Data((text + "\n").utf8)
        bytes.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if written > 0 { offset += written }
                else if written < 0 && errno == EINTR { continue }
                else { break }
            }
        }
    }
    func readStdin() -> String? {
        guard stdin >= 0 else { return nil }
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 4096)
        // An interactive socket need not reach EOF. Wait briefly for its first
        // bytes and stop once a partially received input stops making progress.
        while data.count <= 1_048_576 {
            var descriptor = pollfd(fd: stdin, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&descriptor, 1, data.isEmpty ? 100 : 50)
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { break }
            let count = Darwin.read(stdin, &bytes, bytes.count)
            if count > 0 { data.append(contentsOf: bytes.prefix(count)) }
            else if count < 0 && errno == EINTR { continue }
            else { break }
        }
        guard !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func emit(_ dict: [String: Any]) { write(NativeTool.render(dict, compact: compact, quiet: quiet), to: stdout) }
    @discardableResult func ok(_ action: String, _ data: Any?) -> Int32 {
        emit(NativeTool.envelope(tool, action, data)); return NativeTool.Exit.success
    }
    @discardableResult func fail(_ action: String, _ code: NativeTool.ErrorCode, _ message: String, exit: Int32 = NativeTool.Exit.error) -> Int32 {
        emit(NativeTool.failure(tool, action, code, message)); return exit
    }
    @discardableResult func usage(_ action: String, _ message: String) -> Int32 {
        fail(action, .invalidArgs, message, exit: NativeTool.Exit.invalidArgs)
    }
    func help(_ text: String) -> Int32 { write(text, to: stderr); return NativeTool.Exit.success }
    func refuseInBackgroundCheck() -> Int32? {
        guard RustNativeInvocation.current?.backgroundCheck == true,
              NativeTool.permissionBlocksBackgroundCheck(tool) else { return nil }
        return fail(subcommand ?? "unknown", .authorizationDenied,
                    "\(tool) is not allowed in a senko-wait background check (its permission is not \"Allow\").",
                    exit: NativeTool.Exit.authDenied)
    }
}

/// Shared result envelopes and adapters for native tools in all configurations.
enum NativeTool {
    typealias Handler = (NativeToolCall) -> Int32
    enum Exit {
        static let success: Int32 = 0
        static let error: Int32 = 1
        static let invalidArgs: Int32 = 2
        static let authDenied: Int32 = 3
        static let notAvailable: Int32 = 4
    }
    enum ErrorCode: String {
        case authorizationDenied = "authorization_denied"
        case authorizationNotDetermined = "authorization_not_determined"
        case internalError = "internal_error"
        case invalidArgs = "invalid_args"
        case noData = "no_data"
        case notAvailable = "not_available"
    }
    @discardableResult static func register(_ name: String, handler: @escaping Handler) -> Bool {
        RustNativeRegistry.register(name: name) { count, arguments, input, output, error in
            handler(NativeToolCall(tool: name, argc: count, argv: arguments, stdin: input, stdout: output, stderr: error))
        } == 0
    }
    @discardableResult static func setAbort(_ name: String, _ abort: @escaping (Int32) -> Bool) -> Bool {
        RustNativeRegistry.setAbort(name: name, handler: abort) == 0
    }
    static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
    static func parseDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if text.first == "-", let unit = text.last,
           let amount = Int(text.dropFirst().dropLast()), amount > 0 {
            let seconds: Double?
            switch unit {
            case "d": seconds = 86_400
            case "h": seconds = 3_600
            case "m": seconds = 60
            default: seconds = nil
            }
            if let seconds { return Date().addingTimeInterval(-Double(amount) * seconds) }
        }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = .current
        day.isLenient = false
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            day.dateFormat = pattern
            if let date = day.date(from: text) { return date }
        }
        return nil
    }
    static func envelope(_ tool: String, _ action: String, _ data: Any?) -> [String: Any] {
        ["tool": tool, "action": action, "ok": true, "data": data ?? NSNull(), "timestamp": format(Date())]
    }
    static func failure(_ tool: String, _ action: String, _ code: ErrorCode, _ message: String) -> [String: Any] {
        failure(tool, action, code: code.rawValue, message)
    }
    static func failure(_ tool: String, _ action: String, code: String, _ message: String) -> [String: Any] {
        ["tool": tool, "action": action, "ok": false, "error": ["code": code, "message": message], "timestamp": format(Date())]
    }
    static func render(_ dict: [String: Any], compact: Bool, quiet: Bool) -> String {
        let value: Any
        if quiet {
            if dict["ok"] as? Bool == true {
                guard let data = dict["data"], !(data is NSNull) else { return "{}" }
                value = data
            } else if let error = dict["error"] { value = error }
            else { return "{}" }
        } else { value = dict }
        let options: JSONSerialization.WritingOptions = compact ? [.fragmentsAllowed] : [.fragmentsAllowed, .prettyPrinted, .sortedKeys]
        let failure = "{\"error\":\"json_serialization_failed\"}"
        // Wrapping also validates scalar fragments without attempting an unsafe
        // Foundation serialization of unsupported nested values.
        guard JSONSerialization.isValidJSONObject([value]),
              let data = try? JSONSerialization.data(withJSONObject: value, options: options),
              let text = String(data: data, encoding: .utf8) else { return failure }
        return text
    }
    static var isCancelled: Bool { RustNativeInvocation.current?.isCancelled ?? false }
    static func permissionBlocksBackgroundCheck(_ tool: String) -> Bool {
        let level = UserDefaults.standard.integer(forKey: "offloadPermission.\(tool)")
        return level == 1 || level == 2
    }
    static func wait(_ semaphore: DispatchSemaphore, seconds: TimeInterval) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, seconds)
        repeat {
            if isCancelled { return false }
            let remaining = max(0, deadline - ProcessInfo.processInfo.systemUptime)
            if semaphore.wait(timeout: .now() + min(0.05, remaining)) == .success { return true }
        } while ProcessInfo.processInfo.systemUptime < deadline
        return false
    }
    static func onMain<T>(_ body: @escaping @MainActor () -> T?) -> T? {
        if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
        let invocation = RustNativeInvocation.current
        return DispatchQueue.main.sync {
            var result: T?
            if let invocation {
                invocation.perform {
                    if !isCancelled { result = body() }
                }
            } else { result = body() }
            return result
        }
    }
    static func onMain<T>(timeout: TimeInterval, _ body: @escaping @MainActor () -> T?) -> (value: T?, timedOut: Bool) {
        if Thread.isMainThread { return (MainActor.assumeIsolated { body() }, false) }
        let pending = NativeToolCompletion<T>()
        let invocation = RustNativeInvocation.current
        DispatchQueue.main.async {
            var result: T?
            if let invocation {
                invocation.perform {
                    if !isCancelled { result = body() }
                }
            } else { result = body() }
            pending.finish(result)
        }
        let finished = wait(pending.signal, seconds: timeout)
        return (finished ? pending.value : nil, !finished)
    }
    static func run<T: Sendable>(seconds: TimeInterval, _ operation: @escaping @Sendable () async -> T) -> T? {
        let pending = NativeToolCompletion<T>()
        let task = Task { pending.finish(await operation()) }
        guard wait(pending.signal, seconds: seconds) else {
            task.cancel()
            return nil
        }
        return pending.value
    }
}

private final class NativeToolCompletion<T>: @unchecked Sendable {
    let signal = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var stored: T?
    var value: T? { lock.lock(); defer { lock.unlock() }; return stored }
    func finish(_ value: T?) { lock.lock(); stored = value; lock.unlock(); signal.signal() }
}
