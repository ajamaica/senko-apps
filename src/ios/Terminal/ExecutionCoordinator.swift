import Foundation

/// Where an agent shell command runs. `.chat` is every chat's shell (starts in /root, full environment). A Code
/// project's shell (`.codeProject`) starts in the project's folder, has a HOME of its own (`home`, empty, outside the
/// project and /root) and never sees the GitHub token, the SSH agent or global git config (`CodeShellEnvironment`). Each
/// command is a fresh /bin/sh either way: nothing carries over between commands.
enum ShellScope: Sendable, Equatable {
    case chat
    case codeProject(guestRoot: String, home: String)

    /// The first lines of the command's script: the folder it starts in (and, for a project, its HOME made on demand).
    var startLine: String {
        switch self {
        case .chat: return "cd /root || exit"
        case .codeProject(let root, let home):
            return "mkdir -p \(Self.quoted(home)) 2>/dev/null; cd \(Self.quoted(root)) || exit"
        }
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// Chat sessions whose conversation owns its shell (a Code project's). Such a session runs commands only in its project
/// scope (a caller asking for the chat's own shell is refused) and calls no native host tool (`NativeToolGate`). A session
/// is known by a project-scoped command, by the chat refusing it a shell, or by its stored document kind, read from the
/// chat store the first time it is asked about. That lookup fails closed: a read error counts as owning. Only a session
/// whose row exists with another kind is remembered as ordinary. The `code` kind owns its shell whether or not Code is
/// registered (a build with the flag off still recognises an existing Code conversation).
enum ShellScopeRegistry {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var owned: Set<String> = []
    nonisolated(unsafe) private static var ordinary: Set<String> = []
    nonisolated(unsafe) private static var owningKinds: Set<String> = alwaysOwningKinds
    /// Kinds that own their shell even when nothing registered them.
    static let alwaysOwningKinds: Set<String> = ["code"]
    /// Tests: stands in for the chat store's lookup (a throw is a read error).
    nonisolated(unsafe) static var lookupForTests: (@Sendable (String) async throws -> String?)?

    static func markOwned(_ sessionId: String) {
        lock.withLock { _ = owned.insert(sessionId); ordinary.remove(sessionId) }
    }
    /// A session whose stored row was read (or made) by its chat with a kind that doesn't own its shell. A session
    /// known to own its shell stays so.
    static func noteOrdinary(_ sessionId: String) {
        lock.withLock { if !owned.contains(sessionId) { ordinary.insert(sessionId) } }
    }
    /// What is known without asking the store: true owns its shell, false ordinary, nil not known yet.
    static func known(_ sessionId: String) -> Bool? {
        lock.withLock { owned.contains(sessionId) ? true : ordinary.contains(sessionId) ? false : nil }
    }
    /// Known to own its shell, without asking the store.
    static func isOwned(_ sessionId: String) -> Bool { lock.withLock { owned.contains(sessionId) } }

    static func addOwningKind(_ kind: String) { lock.withLock { _ = owningKinds.insert(kind) } }
    static func kindOwnsShell(_ kind: String) -> Bool { lock.withLock { owningKinds.contains(kind) } }

    /// Whether `sessionId` owns its shell: known, else by its stored document kind (fail closed on a read error).
    static func owns(_ sessionId: String) async -> Bool {
        let known: Bool? = lock.withLock { owned.contains(sessionId) ? true : ordinary.contains(sessionId) ? false : nil }
        if let known { return known }
        let kind: String?
        do {
            if let lookupForTests { kind = try await lookupForTests(sessionId) }
            else { kind = try await ChatStore.shared.documentKind(sessionId: sessionId) }
        } catch {
            return true
        }
        guard let kind else { return false }
        if kindOwnsShell(kind) { markOwned(sessionId); return true }
        lock.withLock { _ = ordinary.insert(sessionId) }
        return false
    }

    /// `owns`, for a caller on a thread that may block (a native tool's handler thread, never the main thread).
    static func ownsBlocking(_ sessionId: String) -> Bool {
        if let known: Bool = lock.withLock({ owned.contains(sessionId) ? true : ordinary.contains(sessionId) ? false : nil }) {
            return known
        }
        let done = DispatchSemaphore(value: 0)
        let answer = LockedFlag(true)
        Task.detached { answer.set(await owns(sessionId)); done.signal() }
        // A store that never answers counts as owning (fail closed), after a bound.
        guard done.wait(timeout: .now() + 10) == .success else { return true }
        return answer.value
    }

    #if DEBUG
    /// Tests: forgets every session.
    static func resetForTests() { lock.withLock { owned = []; ordinary = [] } }
    #endif

    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Bool
        init(_ value: Bool) { stored = value }
        var value: Bool { lock.withLock { stored } }
        func set(_ value: Bool) { lock.withLock { stored = value } }
    }
}

/// The one door from a guest process to Senko's native host tools (`RustNativeRegistry.dispatch`, which every
/// `senko-*` and `apple-*` tool, ffmpeg included, goes through). A process of a conversation that owns its shell (Code)
/// may call only the tools on `ownedSessionAllowlist`, which is empty: scheduling, waits, other chats, the device and the
/// rest would each let a Code shell act outside its project.
enum NativeToolGate {
    static let ownedSessionAllowlist: Set<String> = []

    /// Nil: the call may go on. Otherwise the refusal to print. A call with no session id is let through: those are
    /// processes started for no chat (the terminal outside a chat, Senko's own service commands), which use these tools,
    /// and the session id alone can't tell them from a confined one. A Code project's shell can't make such a call at
    /// all: its runtime session is created with no native commands (`RustRuntimeKernel.createProcess`).
    static func refusal(handler: String, sessionId: String?) -> String? {
        guard let sessionId, !ownedSessionAllowlist.contains(handler), ShellScopeRegistry.ownsBlocking(sessionId) else { return nil }
        // l10n-ok: model-only tool result.
        return "unavailable: \(handler) isn't available in a Code project's shell. Senko's host tools (scheduling, waits, other chats, device access) are off here; tell the user what you need instead.\n"
    }
}

struct SandboxCommandResult {
    let output: String
    let exitCode: Int
    /// Guest paths of the regular files in mounted folders that the command left new or changed, sorted.
    var changedFiles: [String] = []
}
enum SandboxCoordinatorError: Error, LocalizedError {
    case kernelNotBooted
    /// A command for a conversation that owns its shell, asked for in another scope (`ShellScopeRegistry`).
    case shellUnavailable
    var errorDescription: String? {
        switch self {
        case .kernelNotBooted: return "The Linux runtime is not ready"
        // l10n-ok: model-only text.
        case .shellUnavailable: return "shell_unavailable: this conversation's shell is its Code project's, and it can't run here."
        }
    }
}

/// Concurrent commands share storage, with a separate mount namespace and
/// cancellation owner for each invocation. No guest-provided ID selects a chat.
actor ExecutionCoordinator {
    static let shared = ExecutionCoordinator()
    struct ExternalMountSpec: Sendable {
        let linuxDir: String
        let hostPath: String
        let readOnly: Bool
    }
    private static let stateLock = NSLock()
    nonisolated(unsafe) private static var executions: [UUID: Run] = [:]
    nonisolated(unsafe) private static var externalMounts: [ExternalMountSpec] = []
    nonisolated(unsafe) private static var mountedSession: String?

    func execute(sessionId: String, command: String, timeout: TimeInterval?, runID: String? = nil,
                 backgroundCheck: Bool = false, scope: ShellScope = .chat, lineCallback: @escaping (String) -> Void,
                 pidCallback: @escaping (Int32) -> Void) async throws -> SandboxCommandResult {
        guard SandboxKernel.shared.isBooted else { throw SandboxCoordinatorError.kernelNotBooted }
        // The scope belongs to the conversation: a Code conversation's commands never run as the chat's own.
        if case .codeProject = scope { ShellScopeRegistry.markOwned(sessionId) }
        else if await ShellScopeRegistry.owns(sessionId) { throw SandboxCoordinatorError.shellUnavailable }
        let managed: [String: String]
        #if DEBUG
        if let hook = Self.managedEnvironmentForTests { managed = await hook(sessionId) }
        else { managed = await SenkoTypeSafe.shared.environment(sessionId: sessionId) }
        #else
        managed = await SenkoTypeSafe.shared.environment(sessionId: sessionId)
        #endif
        var environment = managed.merging(EnvVarStore.shared.allAsDict()) { _, user in user }
        environment["SENKO_CHAT_SESSION_ID"] = sessionId
        if let runID { environment["SENKO_RUN_ID"] = runID } else { environment.removeValue(forKey: "SENKO_RUN_ID") }
        // A Code project's shell: no GitHub credentials (by name or by value), no SSH agent, its own HOME and no
        // global or system git config.
        if case .codeProject(_, let home) = scope {
            let integrations = ServiceIntegration.catalog
            environment = CodeShellEnvironment.isolated(CodeShellEnvironment.filtered(environment, integrations: integrations,
                githubToken: CodeShellEnvironment.githubToken(in: environment, integrations: integrations)), home: home)
        }
        // A Code project's shell writes only its project, its HOME and its own /tmp, and can't read the chats' home or
        // the folders Senko reads later (the runtime enforces it for the whole session, children included).
        let confinement: RustRuntimeSession.Confinement? = {
            guard case .codeProject(let root, let home) = scope else { return nil }
            return CodeShellConfinement.confinement(projectRoot: root, home: home)
        }()
        try Task.checkCancellation()
        mountForSession(sessionId)
        let fsContext = SenkoFsRouter.shared.context(for: sessionId)
        let run = Run(session: sessionId, pidChanged: pidCallback)
        Self.stateLock.withLock { Self.executions[run.id] = run }
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard run.install(continuation) else { return }
                // A subshell prevents a script's stdin from remaining open to
                // background children; a trailing newline preserves heredocs.
                let input = Data("\(scope.startLine)\n( exec 0</dev/null; \(command)\n)\n".utf8)
                let pid: Int32
                do {
                    pid = try ShellExecutor.startExecutable("/bin/sh", arguments: nil,
                        environment: environment, stdinData: input, fsContext: fsContext, runID: runID,
                        backgroundCheck: backgroundCheck, confinement: confinement, lineCallback: { text, _ in lineCallback(text) },
                        completion: { result in
                            var output = result.output
                            if !result.errorOutput.isEmpty { output += (output.isEmpty ? "" : "\n") + result.errorOutput }
                            if result.exitCode != 0 { output += "\n(exit code: \(result.exitCode))" }
                            if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { output = "(command completed with no output)" }
                            run.finish(SandboxCommandResult(output: output, exitCode: Int(result.exitCode),
                                                            changedFiles: result.changedFiles))
                        })
                } catch {
                    let detail = error.localizedDescription
                    NSLog("Runtime command creation failed: %@", detail)
                    let message = detail.isEmpty ? "Could not create Linux command" : "Could not create Linux command: \(detail)"
                    run.finish(SandboxCommandResult(output: message, exitCode: 125))
                    return
                }
                if pid < 0 { run.finish(SandboxCommandResult(output: "Could not create Linux command", exitCode: 125)); return }
                run.started(pid)
                let requested = timeout ?? 300
                let seconds = requested.isFinite ? max(0.001, requested) : 300
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [weak run] in
                    run?.cancel(code: 124, message: "(command timed out after \(Int(seconds))s)")
                }
            }
        }, onCancel: { run.cancel() })
    }

    func mountForSession(_ sessionId: String) {
        _ = SenkoFsRouter.shared.context(for: sessionId)
        Self.stateLock.lock(); Self.mountedSession = sessionId; Self.stateLock.unlock()
        applyExternalMountSnapshot()
    }
    func sessionDidTerminate(sessionId: String) {
        Self.stopAllNonisolated(sessionId: sessionId)
        Self.stateLock.lock()
        if Self.mountedSession == sessionId { Self.mountedSession = nil }
        Self.stateLock.unlock()
    }
    @discardableResult nonisolated static func stopAllNonisolated(sessionId: String? = nil) -> Int {
        stateLock.lock(); let active = executions.values.filter { sessionId == nil || $0.session == sessionId }; stateLock.unlock()
        for run in active { run.cancel() }
        return active.count
    }
    nonisolated static var hasRunningCommands: Bool {
        stateLock.lock(); defer { stateLock.unlock() }; return !executions.isEmpty
    }
    nonisolated static var mountedSessionIdSnapshot: String? {
        stateLock.lock(); defer { stateLock.unlock() }; return mountedSession
    }
    nonisolated static func setExternalMountSnapshot(_ snapshot: [ExternalMountSpec]) {
        stateLock.lock(); externalMounts = snapshot; stateLock.unlock()
    }
    nonisolated static var runtimeExternalMounts: [RustRuntimeSession.Mount] {
        stateLock.lock(); let snapshot = externalMounts; stateLock.unlock()
        return snapshot.map { .init(source: URL(fileURLWithPath: $0.hostPath), target: $0.linuxDir, readOnly: $0.readOnly) }
    }
    func applyExternalMountSnapshot() { SandboxKernel.shared.setExternalMounts(Self.runtimeExternalMounts) }
    #if DEBUG
    /// Tests: stands in for Senko's managed variables (`SenkoTypeSafe.environment`), injected exactly where they are.
    nonisolated(unsafe) static var managedEnvironmentForTests: (@Sendable (String) async -> [String: String])?
    #endif

    private final class Run: @unchecked Sendable {
        let id = UUID()
        let session: String
        private let lock = NSLock()
        private let callbacks = DispatchQueue(label: "senko.command.identity")
        private var pid: Int32 = 0
        /// Set once the process was told to stop: how its end is reported.
        private var stopped: (code: Int, message: String)?
        private var result: SandboxCommandResult?
        private var continuation: CheckedContinuation<SandboxCommandResult, Never>?
        private let pidChanged: (Int32) -> Void
        init(session: String, pidChanged: @escaping (Int32) -> Void) { self.session = session; self.pidChanged = pidChanged }
        func install(_ continuation: CheckedContinuation<SandboxCommandResult, Never>) -> Bool {
            lock.lock()
            if let result { lock.unlock(); continuation.resume(returning: result); return false }
            self.continuation = continuation
            lock.unlock()
            return true
        }
        func started(_ id: Int32) {
            lock.lock(); pid = id; let ended = result != nil
            if !ended { callbacks.async { self.pidChanged(id) } }
            lock.unlock()
            if ended { ShellExecutor.killProcessGroup(id) }
        }
        /// A running process is told to stop, and its own end finishes the run: only then is it known what it
        /// changed. A run with no process yet ends here.
        func cancel(code: Int = 130, message: String = "(command cancelled)") {
            lock.lock()
            let process = pid
            let running = process > 0 && result == nil
            if running, stopped == nil { stopped = (code, message) }
            lock.unlock()
            if running { ShellExecutor.killProcessGroup(process) }
            else { finish(SandboxCommandResult(output: message, exitCode: code), cancelProcess: true) }
        }
        func finish(_ value: SandboxCommandResult, cancelProcess: Bool = false) {
            lock.lock()
            guard result == nil else { lock.unlock(); return }
            let value = stopped.map { SandboxCommandResult(output: $0.message, exitCode: $0.code, changedFiles: value.changedFiles) } ?? value
            result = value
            let waiter = continuation; continuation = nil
            let process = pid
            callbacks.async { self.pidChanged(0) }
            lock.unlock()
            if cancelProcess && process > 0 { ShellExecutor.killProcessGroup(process) }
            ExecutionCoordinator.stateLock.lock(); ExecutionCoordinator.executions.removeValue(forKey: id); ExecutionCoordinator.stateLock.unlock()
            waiter?.resume(returning: value)
        }
    }
}
