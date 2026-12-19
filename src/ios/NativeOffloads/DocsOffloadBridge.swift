import Foundation
import UIKit

/// `senko-docs` for the guest shell (SPEC.md "Agent tool and Draft with Senko" B). Called from
/// DocsTool on the guest thread; the command itself (`DocsCommand`) runs on the main actor,
/// serialized with the editor (rule 18).
@objc public final class DocsOffloadBridge: NSObject {
    private static let tool = DocsCommand.tool
    private static let outputFlags: Set<String> = ["--compact", "-q", "--quiet"]
    /// B.2: an input file is UTF-8 text of at most 1 MiB.
    static let maxInputBytes = 1024 * 1024
    /// How long the guest thread waits for the permission decision: the prompt's own 30 s and a margin.
    static let decisionTimeout: TimeInterval = 35

    /// One invocation. `args` excludes argv[0]. Returns `["exit": Int, "json": envelope]`, or
    /// `["exit": 0, "help": text]`.
    ///
    /// Blocks the calling thread while the work hops to the MainActor. That is safe only because the
    /// handler runs on the guest thread, never the main thread (as WaitOffloadBridge). The wait for a
    /// permission decision is bounded (`decisionTimeout`); after it, the write is denied and never runs.
    @objc public static func run(args: [String], fsContext: UInt64) -> NSDictionary {
        // The kernel hands absolute arguments over as host paths; the command speaks guest paths.
        let runtime = RustNativeInvocation.current
        let guestArgs = runtime == nil ? args.map(guestArgument) : args
        let sessionId = runtime != nil ? runtime?.sessionID : SenkoFsRouter.shared.sid(for: fsContext)
        let invocation = Invocation(timeout: decisionTimeout)
        Task.detached { @MainActor in
            invocation.finish(await handle(guestArgs, sessionId: sessionId, env: environment(sessionId: sessionId, runtime: runtime),
                                           proceed: { runtime?.isCancelled != true && invocation.proceed() }, abandoned: { invocation.isAbandoned || runtime?.isCancelled == true }))
        }
        return outcome(of: invocation, args: guestArgs)
    }

    /// What the guest gets: the command's result or, when the main actor didn't pick the work up in
    /// time, a denial for a write (which then never runs) and `busy` for a read, which needs no
    /// permission and so never timed out on one.
    static func outcome(of invocation: Invocation, args: [String]) -> NSDictionary {
        if let result = invocation.wait() { return result }
        if DocsCommand.isWrite(args) { return denial(args, timedOut) }
        return ["exit": 1, "json": NativeTool.failure(tool, action(args), code: "busy", busyMessage)]
    }

    static let busyMessage = "Senko is busy; try again."

    /// The handshake between the waiting guest thread and the main-actor work: the work may start
    /// writing only if the guest thread hasn't given up waiting for the permission decision.
    final class Invocation: @unchecked Sendable {
        private let lock = NSLock()
        private let decided = DispatchSemaphore(value: 0)
        private let done = DispatchSemaphore(value: 0)
        private let timeout: TimeInterval
        private let deadline: TimeInterval
        private var started = false
        private var abandoned = false
        private var result: NSDictionary?

        init(timeout: TimeInterval) {
            self.timeout = timeout
            self.deadline = ProcessInfo.processInfo.systemUptime+timeout
        }
        var remainingTime: TimeInterval { max(0,deadline-ProcessInfo.processInfo.systemUptime) }

        /// The guest thread stopped waiting: a queued permission check is skipped (no stale prompt).
        var isAbandoned: Bool {
            lock.lock()
            defer { lock.unlock() }
            return abandoned || remainingTime == 0
        }

        /// The work is allowed to run the command; false once the guest thread stopped waiting.
        func proceed() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !abandoned,remainingTime > 0 else { abandoned = true;return false }
            started = true
            decided.signal()
            return true
        }

        func finish(_ result: NSDictionary) {
            lock.lock()
            self.result = result
            lock.unlock()
            decided.signal()
            done.signal()
        }

        /// The result, or nil when no decision came in time (the command then never runs).
        func wait() -> NSDictionary? {
            if decided.wait(timeout: .now() + timeout) == .timedOut {
                lock.lock()
                if !started && result == nil {
                    abandoned = true
                    lock.unlock()
                    return nil
                }
                lock.unlock()
            }
            done.wait()
            lock.lock()
            defer { lock.unlock() }
            return result
        }
    }

    /// Checks the "Documents" permission for a write (B.11; reads never ask), then runs the command
    /// if `proceed` still allows it.
    @MainActor static func handle(_ args: [String], sessionId: String?, env: DocsEnvironment,
                                  proceed: () -> Bool = { true },
                                  abandoned: @escaping @MainActor () -> Bool = { false }) async -> NSDictionary {
        if DocsCommand.isWrite(args) {
            let permission = await checkPermission(([tool] + args).joined(separator: " "), sessionId: sessionId,
                                                   abandoned: abandoned)
            if case .denied(let message) = permission { return denial(args, message) }
        }
        guard proceed() else { return denial(args, timedOut) }
        let output = await DocsCommand.run(args, env: env)
        if let code = output.code {
            return ["exit": Int(output.exit), "json": NativeTool.failure(tool, output.action, code: code, output.message ?? "")]
        }
        guard let data = output.data else { return ["exit": Int(output.exit), "help": output.message ?? DocsCommand.help] }
        return ["exit": Int(output.exit), "json": NativeTool.envelope(tool, output.action, data)]
    }

    static let timedOut = "Permission denied: the request for 'senko-docs' timed out. Nothing was written. "
        + "To change permissions: [Open Permissions](senko://settings/permissions)"

    /// The text written to stdout: as `NativeTool.render` (pretty and sorted unless `compact`; only
    /// `data`, or `error`, when `quiet`), but `/` is never escaped, so a `senko://` link or a path
    /// can be copied from it as is.
    @objc public static func outputText(_ envelope: NSDictionary, compact: Bool, quiet: Bool) -> String {
        var output: Any = envelope
        if quiet { output = (envelope["ok"] as? Bool == true ? envelope["data"] : envelope["error"]) ?? NSNull() }
        guard !(output is NSNull) else { return "{}" }
        guard JSONSerialization.isValidJSONObject(output), let text = DocsCommand.json(output, compact: compact) else {
            return #"{"error":"json_serialization_failed"}"#
        }
        return text
    }

    private static func action(_ args: [String]) -> String {
        args.first { !outputFlags.contains($0) } ?? "unknown"
    }

    private static func denial(_ args: [String], _ message: String) -> NSDictionary {
        ["exit": Int(NativeTool.Exit.authDenied), "json": NativeTool.failure(tool, action(args), .authorizationDenied, message)]
    }

    /// One prompt at a time: a second request would replace the first one's prompt, which would then
    /// never be answered.
    @MainActor private static var permissionQueue: Task<Void, Never>?

    @MainActor private static func checkPermission(_ command: String, sessionId: String?,
                                                   abandoned: @escaping @MainActor () -> Bool) async -> PermissionResult {
        let previous = permissionQueue
        let check = Task { @MainActor in
            await previous?.value
            // Its guest thread gave up while it was queued: no prompt for a write that can't happen.
            if abandoned() { return PermissionResult.denied(timedOut) }
            return await OffloadPermissionManager.shared.checkPermission(for: tool, sessionId: sessionId, fullCommand: command)
        }
        permissionQueue = Task { _ = await check.value }
        return await check.value
    }

    /// The app's `senko-docs` environment: the Documents folder, the bundled templates, guest files
    /// resolved as the shell resolves them (`hostPath(forGuest:sessionId:)`), the editors
    /// (`OfficeOpenDocuments`, or the Ask Senko host of chat `sessionId`'s running message) and the Rust core.
    @MainActor static func environment(documentsDir: URL = OfficeEnvironment.documentsURL,
                                       sessionId: String?, runtime: RustNativeInvocation? = nil) -> DocsEnvironment {
        DocsEnvironment(
            documentsDir: documentsDir,
            template: { try OfficeEnvironment.template($0) },
            readInput: { path in
                hostPath(forGuest: path, sessionId: sessionId, runtime: runtime).flatMap { readText($0, roots: allowedRoots(sessionId: sessionId, runtime: runtime)) }
            },
            readBinary: { path in
                hostPath(forGuest: path, sessionId: sessionId, runtime: runtime).flatMap { readBytes($0, roots: allowedRoots(sessionId: sessionId, runtime: runtime)) }
            },
            resolveOutput: { path in hostPath(forGuest: path, sessionId: sessionId, runtime: runtime, writing: true).map { URL(fileURLWithPath: $0) } },
            // While Ask Senko's message runs on the open document, this chat's writes go through its host (one Undo step,
            // under its lock, no banner); another chat's writes to a held document are refused busy by the editor's own
            // session; reads are unaffected (phase 5 plan, Global Constraints "Routing").
            openDocument: { url in DocsEditorHost.messageHost(for: url, session: sessionId) ?? OfficeOpenDocuments.model(for: url) },
            showInEditor: { show($0, from: sessionId) },
            isLocked: { path in isLocked(path, sessionId: sessionId, runtime: runtime) },
            // Documents no editor has open are read, edited, created and exported on WordCraft's model
            // in the Rust core.
            openCore: { name, file in try await DocsEngineCore.open(name: name, file: file) })
    }

    /// A folder the user locked (a read-only mount), by the guest path as given and by where it
    /// resolves, as `file_write` checks (`MountedFolderCoordinator`).
    static func isLocked(_ path: String, sessionId: String?, runtime: RustNativeInvocation? = nil) -> Bool {
        if let runtime { return runtime.isLocked(path) }
        let path = DocsCommand.normalizedGuestPath(path)
        if MountedFolderCoordinator.isLinuxPathUnderReadOnlyMount(path) { return true }
        guard let host = hostPath(forGuest: path, sessionId: sessionId) else { return false }
        return MountedFolderCoordinator.isUnderReadOnlyMount(URL(fileURLWithPath: host))
    }

    /// A regular UTF-8 file of at most `maxInputBytes`, else nil (`invalid_args`). The file is opened
    /// first and the opened descriptor's real path (`F_GETPATH`) must be inside `roots`, so a link
    /// swapped in after `hostPath` checked the path can't lead the read anywhere else.
    static func readText(_ hostPath: String, roots: [String]) -> String? {
        readBytes(hostPath, roots: roots, maxBytes: maxInputBytes).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func readBytes(_ hostPath: String, roots: [String], maxBytes: Int = 20 << 20) -> Data? {
        let fd = open(hostPath, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, Int(info.st_size) <= maxBytes,
              fcntl(fd, F_GETPATH, &buffer) == 0,
              contained(String(cString: buffer), roots: roots) != nil else { return nil }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &chunk, chunk.count)
            guard count >= 0 else { return nil }
            if count == 0 { break }
            data.append(contentsOf: chunk[0..<count])
            guard data.count <= maxBytes else { return nil }
        }
        return data
    }

    /// `open` (B.8): the editor showing this document is already open; another editor is busy;
    /// another full-screen screen covers the app, so nothing could show (`covered`); otherwise the
    /// app presents the editor (ContentView, `pendingOfficeDocument`; over Documents when it is up).
    /// While App Lock is on, Office's presenter holds the request and shows it after unlock
    /// (`OfficePresentationGate`, R5b fix round 2). The window that shows chat `session` presents it.
    @MainActor static func show(_ url: URL, from session: String? = nil, coordinator: DeepLinkCoordinator? = nil) -> DocsShowResult {
        if let current = OfficeOpenDocuments.current {
            return OfficeOpenDocuments.model(for: url) === current ? .alreadyOpen : .busy
        }
        // A spreadsheet is open in the Sheets screen.
        if OfficeOpenDocuments.openSheets > 0 { return .busy }
        if appIsCovered(for: session) { return .covered }
        (coordinator ?? .shared).requestDocument(url, from: session)
        return .shown
    }

    /// Whether the window that would show the document (the one showing chat `session`, else the
    /// key window; the first app window when none is registered) shows something presented over
    /// its root (a full-screen cover such as the terminal, or a sheet), which the editor can't
    /// present over. The Documents screen (Home › Office) with nothing over it doesn't count: it
    /// opens the document in its own editor (final review 12).
    @MainActor static func appIsCovered(for session: String? = nil, registry: SenkoWindowRegistry = .shared) -> Bool {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let target = registry.target(origin: session)?.window ?? windows.first(where: { $0.windowLevel == .normal && !$0.isHidden }),
              let presented = target.rootViewController?.presentedViewController else { return false }
        return presented.presentedViewController != nil || !OfficeDocumentsMarker.shows(presented)
    }

    // MARK: - Guest paths

    /// Host folders mounted at fixed guest paths, most specific first.
    private static var staticRoots: [(host: String, guest: String)] {
        [(AIChatViewModel.senkoSharedPersistentDir.path, AIChatViewModel.senkoSharedLinuxDir),
         (AIChatViewModel.senkoMemoryPersistentDir.path, AIChatViewModel.senkoMemoryLinuxDir),
         (AIChatViewModel.senkoSkillsPersistentDir.path, AIChatViewModel.senkoSkillsLinuxDir)]
    }

    /// The user's mounted folders, `/var/senko/mounts/<name>`, by their host folders.
    private static var mountRoots: [(host: String, guest: String)] {
        guard Thread.isMainThread else { return [] }
        return MainActor.assumeIsolated {
            MountedFoldersManager.shared.entries.compactMap { entry in
                MountedFoldersManager.shared.resolvedURL(forName: entry.name)
                    .map { ($0.path, AIChatViewModel.senkoMountsLinuxDir + "/" + entry.name) }
            }
        }
    }

    /// `guestArgument` for `senko-sheets` (its `--commands-file` path).
    static func guestArgumentForSheets(_ arg: String) -> String { guestArgument(arg) }

    private static func guestArgument(_ arg: String) -> String {
        guard arg.hasPrefix("/") else { return arg }
        let mounts = Thread.isMainThread ? mountRoots : DispatchQueue.main.sync { mountRoots }
        return SenkoFsRouter.shared.guestPath(forHost: arg) ?? guestPath(arg, roots: mounts + staticRoots)
    }

    /// The host folders a guest path may reach, symlinks resolved: this chat's own folders, the fixed
    /// mounts, the user's mounted folders and the root filesystem (never another chat's folders).
    static func allowedRoots(sessionId: String?, runtime: RustNativeInvocation? = nil) -> [String] {
        if let runtime { return runtime.allowedRoots }
        var roots = (mountRoots + staticRoots).map(\.host)
        if let sessionId {
            roots += ["/var/senko/workspace", "/var/senko/attachments", "/var/senko/offloads", "/var/senko/browser"]
                .compactMap { SenkoFsRouter.shared.hostURL(forGuest: $0, sid: sessionId)?.path }
        }
        return roots.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    }

    /// `host` with symlinks resolved (its folder's, when it doesn't exist yet), when that is at or
    /// under one of `roots` (already resolved); else nil.
    ///
    /// A root matches in both of its spellings, with and without `/private`: the Rust runtime's
    /// roots are canonical (`/private/var/…` on a device), while `resolvingSymlinksInPath` drops
    /// `/private`, so every runtime path was refused on a device. The two spellings name the same
    /// folder, and the comparison stays lexical (no root is resolved through a link).
    static func contained(_ host: String, roots: [String]) -> String? {
        let url = URL(fileURLWithPath: host)
        let exists = (try? FileManager.default.attributesOfItem(atPath: host)) != nil
        let real = exists ? url.resolvingSymlinksInPath()
            : url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
        let path = real.path
        return roots.contains { root in
            root == "/" || spellings(root).contains { path == $0 || path.hasPrefix($0 + "/") }
        } ? path : nil
    }

    /// `arg` with a host root replaced by its guest path. Lexical only, so `..` and the like stay
    /// for `senko-docs` to refuse; anything outside the roots is returned as is.
    static func guestPath(_ arg: String, roots: [(host: String, guest: String)]) -> String {
        guard arg.hasPrefix("/") else { return arg }
        for root in roots where !root.host.isEmpty {
            for host in spellings(root.host) {
                if arg == host { return root.guest.isEmpty ? "/" : root.guest }
                if arg.hasPrefix(host + "/") { return root.guest + arg.dropFirst(host.count) }
            }
        }
        return arg
    }

    private static func spellings(_ host: String) -> [String] {
        host.hasPrefix("/private/") ? [host, String(host.dropFirst("/private".count))] : [host, "/private" + host]
    }

    /// The host path of a guest path, the way the shell's mounts resolve it, after collapsing `.` and
    /// `..` against `/` (never above it): the chat's own folders (`SenkoFsRouter`), then the fixed
    /// mounts, then the root filesystem. Every argument is a guest path here (the kernel's host paths
    /// were mapped back), so a host path the guest typed stays inside the root filesystem and can't
    /// reach the app's container. Nil for a relative path.
    ///
    /// The result is the real path, symlinks resolved, and only when it stays inside
    /// `allowedRoots` (a link out of the mounts is refused); it is what gets read and written.
    static func hostPath(forGuest path: String, sessionId: String?, runtime: RustNativeInvocation? = nil, writing: Bool = false) -> String? {
        guard path.hasPrefix("/") else { return nil }
        if let runtime {
            return runtime.hostPath(path, writing: writing).flatMap { contained($0, roots: runtime.allowedRoots) }
        }
        let path = DocsCommand.normalizedGuestPath(path)
        let mapped: String?
        if let sessionId, let url = SenkoFsRouter.shared.hostURL(forGuest: path, sid: sessionId) {
            mapped = url.path
        } else {
            mapped = hostPath(path, roots: mountRoots + staticRoots)
        }
        return mapped.flatMap { contained($0, roots: allowedRoots(sessionId: sessionId)) }
    }

    /// `guest` under the first root whose guest path holds it; the root with guest `""` is `/`.
    static func hostPath(_ guest: String, roots: [(host: String, guest: String)]) -> String? {
        for root in roots where !root.guest.isEmpty {
            if guest == root.guest || guest.hasPrefix(root.guest + "/") { return root.host + guest.dropFirst(root.guest.count) }
        }
        return roots.first { $0.guest.isEmpty }.map { $0.host + guest }
    }
}
