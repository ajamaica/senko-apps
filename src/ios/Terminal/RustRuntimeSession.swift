import Foundation
import SenkoRuntime

/// Experimental shared interpreter adapter. Use on a worker queue with a trusted,
/// extracted ARM64 rootfs, and optionally an app-owned persistent store.
final class RustRuntimeSession {
    struct Mount {
        let source: URL
        let target: String
        var readOnly: Bool = true
        /// An app folder (memory, skills, shared, mcp-servers, a chat's folders),
        /// not one the user connected: the runtime removes host links in it that
        /// could leave it, on attach and on refresh.
        var appOwned: Bool = false
    }
    struct NativeCommand {
        let path: String
        let handler: String
    }
    /// A path in a mounted folder that changed, as the guest names it: `deleted` when it lost its entry, otherwise
    /// its entry is new or changed; `file` when that entry is a regular file.
    struct MountChange: Decodable, Equatable {
        let path: String
        let deleted: Bool
        let file: Bool
    }
    struct NativeRequest: Decodable {
        let id: UInt64
        let pid: UInt64
        let handler: String
        let args: [String]
        let env: [String]
        let cwd: String
    }
    /// `external`: the host's network without the device itself (no loopback or link-local destination but the
    /// session's own servers), for a Code project's shell.
    enum NetworkPolicy: String { case disabled, loopback, host, external }
    /// What a confined session (a Code project's shell) may change and see, as guest paths: the runtime resolves every
    /// path first and the longest root containing it decides; anything under no root is read-only (`senko_runtime.h`).
    struct Confinement: Equatable, Sendable {
        var writable: [String]
        var readable: [String] = []
        var hidden: [String] = []
        /// Each repository's `.git/config`, `hooks` and `info` inside the writable roots read-only, `.git` kept in place.
        var protectGit = false
    }
    enum NativeState { case running, stopped, finished }
    struct Reply {
        let status: UInt32
        let code: UInt32
        let value: UInt64
        let stdout: Data
        let stderr: Data
        let error: String
    }
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    private let lock = NSLock()
    private var handle: UInt64 = 0

    init(rootfs: URL, arguments: [String], environment: [String], terminal: (columns: UInt16, rows: UInt16)? = nil, storage: URL? = nil, legacyMetadata: URL? = nil, mounts: [Mount] = [], nativeCommands: [NativeCommand] = [], nativeDirectory: URL? = nil, createMountTargets: Bool = false, network: NetworkPolicy = .disabled, confinement: Confinement? = nil) throws {
        var config: [String: Any] = ["rootfs": rootfs.path, "args": arguments, "env": environment, "stdin": true, "create_mount_targets": createMountTargets, "network": network.rawValue]
        if let nativeDirectory { config["native_directory"] = nativeDirectory.path }
        if let storage { config["storage"] = storage.path }
        if let legacyMetadata { config["legacy_metadata"] = legacyMetadata.path }
        if !mounts.isEmpty { config["mounts"] = mounts.map { ["source": $0.source.path, "target": $0.target, "read_only": $0.readOnly, "app_owned": $0.appOwned] as [String: Any] } }
        if !nativeCommands.isEmpty { config["native_commands"] = nativeCommands.map { ["path": $0.path, "handler": $0.handler] } }
        if let terminal { config["terminal"] = [terminal.columns, terminal.rows] }
        if let confinement {
            config["confinement"] = ["writable": confinement.writable, "readable": confinement.readable, "hidden": confinement.hidden,
                                     "protect_git": confinement.protectGit] as [String: Any]
        }
        let input = try JSONSerialization.data(withJSONObject: config)
        let result = input.withUnsafeBytes { sr_call(UInt32(SR_CREATE), 0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        let reply = Self.consume(result)
        guard reply.status == SR_READY else { throw Failure(message: reply.error.isEmpty ? "Could not create Rust runtime session" : reply.error) }
        handle = result.session
    }
    deinit {
        do { try close() }
        catch { NSLog("Rust runtime close failed; unsaved state retained in runtime: %@", error.localizedDescription) }
    }

    /// Always deliver stdout/stderr before acting on an exit, cancellation, or error.
    /// READY requests another slice; WAITING returns control while guest I/O is pending.
    func step() throws -> Reply { try call(UInt32(SR_STEP)) }
    func write(_ bytes: Data) throws -> Int {
        guard bytes.count <= 65536 else { throw Failure(message: "Runtime input exceeds 64 KiB") }
        let reply = try call(UInt32(SR_INPUT), bytes)
        guard reply.status == SR_READY else { throw Failure(message: reply.error) }
        return Int(reply.value) // Retain and retry any bytes beyond this count.
    }
    func endInput() throws { try check(call(UInt32(SR_EOF))) }
    func resize(columns: UInt16, rows: UInt16) throws {
        let bytes = Data([UInt8(truncatingIfNeeded: columns), UInt8(columns >> 8), UInt8(truncatingIfNeeded: rows), UInt8(rows >> 8)])
        try check(call(UInt32(SR_RESIZE), bytes))
    }
    func cancel() {
        lock.lock(); let id = handle; lock.unlock()
        sr_cancel(id)
    }
    func refreshMounts() throws { try maintain(UInt32(SR_REFRESH_MOUNTS)) }
    /// What changed in this session's mounted folders since the last call, or since it began: everything done
    /// through the runtime by any session or file view, and the host's own changes as of the last refresh. The
    /// runtime keeps the list as it works, so asking costs what the changes do, not what the folders hold. It
    /// answers however the process ended, until the session is closed.
    func mountChanges() throws -> [MountChange] {
        lock.lock(); defer { lock.unlock() }
        guard handle != 0 else { return [] }
        let reply = Self.consume(sr_call(UInt32(SR_MOUNT_CHANGES), handle, nil, 0))
        try check(reply)
        return try JSONDecoder().decode([MountChange].self, from: reply.stdout)
    }
    func renewBudget() throws { try check(call(UInt32(SR_RENEW_BUDGET))) }
    func checkpoint() throws { try maintain(UInt32(SR_CHECKPOINT)) }
    func nextNativeRequest() throws -> NativeRequest? {
        let reply = try call(UInt32(SR_NATIVE_NEXT))
        if reply.status == SR_WAITING || reply.status == SR_CANCELLED { return nil }
        try check(reply)
        return try JSONDecoder().decode(NativeRequest.self, from: reply.stdout)
    }
    /// READY stdout is native stdin data; an empty READY read is EOF.
    func readNativeInput(job: UInt64, maximum: UInt32 = 65536) throws -> Reply {
        guard (1...65536).contains(maximum) else { throw Failure(message: "Invalid native read size") }
        return try call(UInt32(SR_NATIVE_READ), Self.word(job) + Self.word(UInt64(maximum)).prefix(4))
    }
    /// READY value is accepted bytes; retain/retry the remainder on backpressure.
    func writeNativeOutput(job: UInt64, descriptor: UInt8, bytes: Data) throws -> Reply {
        guard bytes.count <= 65527, descriptor == 1 || descriptor == 2 else { throw Failure(message: "Invalid native output chunk") }
        return try call(UInt32(SR_NATIVE_WRITE), Self.word(job) + Data([descriptor]) + bytes)
    }
    func nativePath(job: UInt64, path: String, write: Bool = false) throws -> URL {
        let payload = try JSONSerialization.data(withJSONObject: ["job": job, "path": path, "write": write])
        let reply = try call(UInt32(SR_NATIVE_PATH), payload)
        try check(reply)
        guard let path = String(data: reply.stdout, encoding: .utf8) else { throw Failure(message: "Invalid native path") }
        return URL(fileURLWithPath: path)
    }
    func abortNative(job: UInt64, exitCode: UInt8 = 1) throws -> Bool {
        guard exitCode != 0 else { throw Failure(message: "Native abort requires a failure status") }
        let reply = try call(UInt32(SR_NATIVE_ABORT), Self.word(job) + Data([exitCode]))
        if reply.status == SR_CANCELLED { return false }
        try check(reply)
        return true
    }
    func completeNative(job: UInt64, exitCode: UInt8) throws -> Bool {
        let reply = try call(UInt32(SR_NATIVE_COMPLETE), Self.word(job) + Data([exitCode]))
        if reply.status == SR_CANCELLED { return false }
        try check(reply)
        return true
    }
    func nativeState(job: UInt64) throws -> NativeState {
        let reply = try call(UInt32(SR_NATIVE_STATUS), Self.word(job))
        if reply.status == SR_CANCELLED { return .finished }
        try check(reply)
        return reply.value == 2 ? .stopped : .running
    }
    private static func word(_ value: UInt64) -> Data {
        Data((0..<8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }
    func close() throws {
        lock.lock(); defer { lock.unlock() }
        if handle != 0 {
            sr_cancel(handle)
            try check(Self.consume(sr_call(UInt32(SR_CLOSE), handle, nil, 0)))
            handle = 0
        }
    }
    /// A successfully closed session already saved its changes.
    private func maintain(_ action: UInt32) throws {
        lock.lock(); defer { lock.unlock() }
        guard handle != 0 else { return }
        let reply = Self.consume(sr_call(action, handle, nil, 0))
        // A cancelled owner cannot execute again and is about to close. Its
        // refresh must not prevent a different command from starting.
        if action == SR_REFRESH_MOUNTS && reply.status == SR_CANCELLED { return }
        try check(reply)
    }
    private func check(_ reply: Reply) throws {
        guard reply.status == SR_READY else { throw Failure(message: reply.error) }
    }
    private func call(_ action: UInt32, _ input: Data = Data()) throws -> Reply {
        lock.lock(); defer { lock.unlock() }
        guard handle != 0 else { throw Failure(message: "Runtime session is closed") }
        return input.withUnsafeBytes { Self.consume(sr_call(action, handle, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)) }
    }
    static func consume(_ result: SrResult) -> Reply {
        defer { sr_release(result.buffer) }
        let bytes = result.data.map { Data(bytes: $0, count: result.len) } ?? Data()
        let split = result.stdout_len + result.stderr_len
        return Reply(status: result.status, code: result.code, value: result.value,
                     stdout: bytes.subdata(in: 0..<result.stdout_len), stderr: bytes.subdata(in: result.stdout_len..<split),
                     error: String(decoding: bytes[split...], as: UTF8.self))
    }
}
