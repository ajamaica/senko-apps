import Foundation
import UIKit

/// `senko-machines`: an ordinary chat's way to the person's build machines (Settings › Build machines). It lists them,
/// gives the device's public key, tests a connection, and, each behind a sheet the person answers every time, adds,
/// changes or removes a machine and runs a command in a machine's work folder. Nothing is remembered: every `add`,
/// `update`, `remove` and `run` asks again, whatever the tool's permission says ("Don't allow" turns the tool off).
/// A run here has no project, so nothing is copied to the machine (a project's own run, with its sync, is Senko Code's
/// `build_machine_run`). Host keys are never trusted from here: an unknown or changed key sends the person to
/// Settings › Build machines, where they check the fingerprint. The seed never passes through here.
/// A Code conversation's own shell never reaches it (`NativeToolGate`). Registered only while `CodeFeature` is on.
/// Android twin: sandbox/offload/MachinesOffloadHandler.kt.
enum MachinesAgentTool {
    static let name = "senko-machines"
    // l10n-ok: model-only help.
    static let help = """
    senko-machines — the user's build machines: their own computers, reached over SSH with this device's key
      list
      key
      test <machine>
      add --name <name> --host <host> --user <user> [--port <n>] [--folder <path>]
      update <machine> [--name <name>] [--host <host>] [--user <user>] [--port <n>] [--folder <path>]
      remove <machine>
      run <machine> --command <text>
    A machine is a name from list. add, update, remove and run each show the user a sheet and wait for
    their answer, every time; if they decline, don't try another way. run starts the command in the
    machine's work folder (no files are copied there) and returns its exit code and last lines; it waits
    up to 30 minutes. To set a machine up: the user adds the line from key to ~/.ssh/authorized_keys on
    the machine, then you add it, then test it. A host key is checked by the user only, in
    [Build machines](senko://settings/build-machines): send them there when test says so.
    For a Senko Code project (its files copied first), use senko-code ask instead.
    """

    static func run(_ call: NativeToolCall) -> Int32 {
        let args = Array(call.argv.dropFirst())
        // A background check has no one to answer a sheet.
        if RustNativeInvocation.current?.backgroundCheck == true, MachinesOffloadBridge.asks(args.first) {
            return DocsTool.output(call, MachinesOffloadBridge.failure(
                args.first ?? "unknown", "authorization_denied",
                "senko-machines \(args.first ?? "") needs the user's answer and can't run in a senko-wait background check.", exit: 4))
        }
        let result = MachinesOffloadBridge.run(args: args, fsContext: DocsTool.fsContext)
        if let help = result["help"] as? String { return call.help(help) }
        return DocsTool.output(call, result)
    }
}

/// How a chat's run on a build machine ended.
enum BuildMachineRunEnd: Equatable, Sendable {
    /// The machine's word: an exit status, or the signal that ended the command.
    case finished(exit: Int?, signal: String?)
    /// No pinned key, or another key than the pinned one: nothing ran.
    case hostKey(changed: Bool)
    case failed(BuildMachineProblem)
    /// Stopped by the chat (Stop) or by the time limit.
    case stopped(timedOut: Bool)
}

/// Runs a command in a machine's work folder (`SE_SSH_RUN`, project 0). Tests stub it.
protocol BuildMachineRunner: Sendable {
    /// The run's end and the last of what it printed (the terminal's bytes, at most `MachinesOffloadBridge.keptOutput`).
    /// `stopped` is polled: true stops the command (`^C`, INT, then KILL).
    func run(_ machine: BuildMachine, command: String, stopped: @escaping @Sendable () -> Bool) async -> (BuildMachineRunEnd, Data)
}

extension CodeBuildMachineEngine: BuildMachineRunner {
    func run(_ machine: BuildMachine, command: String, stopped: @escaping @Sendable () -> Bool) async -> (BuildMachineRunEnd, Data) {
        struct Request: Encodable { let machine: BuildMachine.EngineForm; let command: String; let cols: Int; let rows: Int }
        struct Answer: Decodable { let job: UInt64 }
        guard await prepare() else { return (.failed(.notConfigured), Data()) }
        let request = Request(machine: machine.engineForm, command: command, cols: 120, rows: 40)
        let job: UInt64
        do {
            job = try await Task.detached(priority: .userInitiated) {
                try CodeNative.call(.sshRun, json: CodeNative.encode(request)).decode(Answer.self).job
            }.value
        } catch let error as CodeNative.BridgeError {
            return (Self.end(code: error.code), Data())
        } catch {
            return (.failed(.other), Data())
        }
        let stream = CodeJobStream(job: job, timeoutMs: 250)
        let began = ContinuousClock.now
        let watch = Task.detached(priority: .utility) { () -> Bool in
            while !Task.isCancelled {
                if stopped() { stream.cancel(); return false }
                if ContinuousClock.now - began >= MachinesOffloadBridge.runLimit { stream.cancel(); return true }
                try? await Task.sleep(for: .milliseconds(250))
            }
            return false
        }
        var output = Data()
        var end: BuildMachineRunEnd?
        for await event in stream {
            switch event {
            case .output(let data):
                output.append(data)
                if output.count > MachinesOffloadBridge.keptOutput * 2 { output = output.suffix(MachinesOffloadBridge.keptOutput) }
            case .done(let status, let result): end = Self.end(status: status, result: result)
            case .lost: end = .failed(.other)
            case .progress: continue
            }
        }
        watch.cancel()
        let timedOut = await watch.value
        if timedOut || stopped() {
            // A stop the machine answered keeps its word (exit 130, signal INT) only as output; the chat hears "stopped".
            return (.stopped(timedOut: timedOut), Data(output.suffix(MachinesOffloadBridge.keptOutput)))
        }
        return (end ?? .failed(.cancelled), Data(output.suffix(MachinesOffloadBridge.keptOutput)))
    }

    private static func end(status: UInt32, result: Data?) -> BuildMachineRunEnd {
        struct Ended: Decodable { let exit: Int?; let signal: String? }
        guard let result else { return .failed(.other) }
        if status == CodeNative.Status.ok {
            guard let ended = try? JSONDecoder().decode(Ended.self, from: result) else { return .failed(.other) }
            return .finished(exit: ended.exit, signal: ended.signal)
        }
        guard let body = try? JSONDecoder().decode(CodeJobFailureBody.self, from: result) else { return .failed(.other) }
        return end(code: body.failure)
    }

    private static func end(code: String) -> BuildMachineRunEnd {
        switch code {
        case "hostKeyUnknown": .hostKey(changed: false)
        case "hostKeyChanged": .hostKey(changed: true)
        default: .failed(BuildMachineProblem(code: code))
        }
    }
}

/// The work behind `senko-machines`, on the main actor.
@MainActor
enum MachinesOffloadBridge {
    nonisolated static let tool = MachinesAgentTool.name
    /// The longest command `run` takes from a chat, in characters: short enough to read whole on the sheet.
    nonisolated static let maxCommandCharacters = 4_000
    /// How long a run may take before it is stopped.
    nonisolated static let runLimit: Duration = .seconds(30 * 60)
    /// The bytes of a run's output kept for its last lines.
    nonisolated static let keptOutput = 256 << 10
    /// The output lines (and characters) a finished run tells the model: `build_machine_run`'s.
    nonisolated static let tailLines = 40
    nonisolated static let tailCharacters = 8_000
    /// How long a sheet waits for the person.
    nonisolated static let answerTimeout: TimeInterval = 120
    nonisolated static let settingsLink = "[Build machines](senko://settings/build-machines)" // l10n-ok: model-only.

    /// The subcommands that show a sheet.
    nonisolated static func asks(_ action: String?) -> Bool { ["add", "update", "remove", "run"].contains(action ?? "") }

    /// What the tool reaches; tests swap it.
    struct Environment {
        var store: @MainActor () -> BuildMachineStore
        var engine: BuildMachineEngine
        var runner: BuildMachineRunner
        var ensureKey: @Sendable () throws -> Void
        var comment: @MainActor () -> String
        var confirm: @MainActor (ActionConfirmation) async -> BrowserConfirmationAnswer
        var isForeground: @MainActor () -> Bool
        var level: @MainActor () -> OffloadPermissionLevel
        /// Removes a machine with its pin (`BuildMachinesModel.delete`).
        var delete: @MainActor (UUID) async -> Void

        static var live: Environment {
            Environment(store: { .shared }, engine: CodeBuildMachineEngine(), runner: CodeBuildMachineEngine(),
                        ensureKey: { try CodeDeviceKey.ensure() }, comment: { CodeDeviceKey.comment() },
                        confirm: { await OffloadPermissionManager.shared.confirm($0, timeout: answerTimeout) },
                        isForeground: { UIApplication.shared.applicationState == .active },
                        level: { OffloadPermissionManager.shared.permissionLevel(for: tool) },
                        delete: { await BuildMachinesModel().delete($0) })
        }
    }

    static var environment = Environment.live

    /// One invocation from the guest thread: the work hops to the main actor and the guest thread waits for it (a run
    /// can take minutes; Stop in the chat ends it).
    nonisolated static func run(args: [String], fsContext: UInt64) -> NSDictionary {
        let runtime = RustNativeInvocation.current
        if wantsHelp(args) { return ["exit": 0, "help": MachinesAgentTool.help] }
        let done = DispatchSemaphore(value: 0)
        let box = ResultBox()
        Task { @MainActor in
            box.value = await execute(args, stopped: { runtime?.isCancelled == true })
            done.signal()
        }
        done.wait()
        return box.value ?? failure(args.first ?? "unknown", "internal_error", "No answer.")
    }

    private final class ResultBox: @unchecked Sendable { var value: NSDictionary? }

    /// `args` without argv[0]. `stopped` is the chat's Stop.
    static func execute(_ args: [String], stopped: @escaping @Sendable () -> Bool = { false }) async -> NSDictionary {
        if wantsHelp(args) { return ["exit": 0, "help": MachinesAgentTool.help] }
        let env = environment
        let action = args[0]
        guard let parsed = CodeOffloadBridge.Arguments(Array(args.dropFirst())) else { return invalid(action) }
        if case .notAllowed = env.level() {
            return failure(action, "authorization_denied",
                           "The user turned senko-machines off. They can change it: [Open Permissions](senko://settings/permissions)", exit: 4)
        }
        let store = env.store()
        switch action {
        case "list":
            guard parsed.positional.isEmpty, parsed.flags.isEmpty else { return invalid(action) }
            return ok(action, ["machines": store.machines.map { describe($0, store) }])
        case "key":
            guard parsed.positional.isEmpty, parsed.flags.isEmpty else { return invalid(action) }
            return await key(env)
        case "test":
            guard parsed.flags.isEmpty, let machine = one(parsed, store) else { return notFound(action, parsed, store) }
            return await test(machine, env, store)
        case "add":
            guard parsed.positional.isEmpty else { return invalid(action) }
            return await save(action, BuildMachine(), parsed.flags, required: ["name", "host", "user"], env, store, stopped)
        case "update":
            guard !parsed.flags.isEmpty else { return invalid(action) }
            guard let machine = one(parsed, store) else { return notFound(action, parsed, store) }
            return await save(action, machine, parsed.flags, required: [], env, store, stopped)
        case "remove":
            guard parsed.flags.isEmpty, let machine = one(parsed, store) else { return notFound(action, parsed, store) }
            return await remove(machine, env, store, stopped)
        case "run":
            guard Set(parsed.flags.keys) == ["command"], let command = parsed.flags["command"] else {
                return failure(action, "invalid_args", "run needs <machine> --command <text>.\n" + MachinesAgentTool.help)
            }
            guard let machine = one(parsed, store) else { return notFound(action, parsed, store) }
            return await run(machine, command, env, store, stopped)
        default:
            return invalid(action)
        }
    }

    // MARK: The actions

    private static func key(_ env: Environment) async -> NSDictionary {
        let ensure = env.ensureKey
        let made = await Task.detached(priority: .userInitiated) { (try? ensure()) != nil }.value
        guard made, await env.engine.prepare(), let key = try? await env.engine.publicKey(comment: env.comment()) else {
            return failure("key", "unavailable", "This device's key couldn't be read. The user can open \(settingsLink) to see why.")
        }
        return ok("key", ["publicKey": key.openssh, "fingerprint": key.fingerprint,
                          "use": "The user adds publicKey as one line to ~/.ssh/authorized_keys on the machine. It is not a secret."])
    }

    private static func test(_ machine: BuildMachine, _ env: Environment, _ store: BuildMachineStore) async -> NSDictionary {
        switch await env.engine.test(machine) {
        case .connected(let uname, let workFolder):
            store.recordTest(machine.id, passed: true)
            return ok("test", ["name": machine.name, "status": "connected", "system": CodeVisibleText.plain(uname),
                               "workFolder": CodeVisibleText.plain(workFolder)])
        case .hostKeyUnknown: return hostKey("test", machine, changed: false)
        case .hostKeyChanged:
            store.recordTest(machine.id, passed: false)
            return hostKey("test", machine, changed: true)
        case .failed(let problem):
            if problem != .cancelled { store.recordTest(machine.id, passed: false) }
            return failure("test", code(problem), explain(problem))
        }
    }

    private static func save(_ action: String, _ before: BuildMachine, _ flags: [String: String], required: Set<String>,
                             _ env: Environment, _ store: BuildMachineStore, _ stopped: @Sendable () -> Bool) async -> NSDictionary {
        let known: Set<String> = ["name", "host", "user", "port", "folder"]
        guard Set(flags.keys).isSubset(of: known), required.isSubset(of: Set(flags.keys)) else { return invalid(action) }
        var machine = before
        if let name = flags["name"] { machine.name = name }
        if let host = flags["host"] { machine.host = host }
        if let user = flags["user"] { machine.user = user }
        if let folder = flags["folder"] { machine.workFolder = folder }
        if let port = flags["port"] {
            guard let number = Int(port) else { return failure(action, "invalid_args", "port is a number from 1 to 65535.") }
            machine.port = number
        }
        let issues = store.validate(machine)
        guard issues.isEmpty else {
            return failure(action, "invalid_args", "Nothing was saved. " + issues.map { explain($0) }.joined(separator: " "))
        }
        let adding = action == "add"
        if store.machines.contains(where: { $0.id != machine.id && $0.name == machine.name }) {
            return failure(action, "invalid_args", "Another build machine is already named \"\(machine.name)\". Pick another name; nothing was saved.")
        }
        guard machine != before else { return ok(action, ["status": "unchanged", "machine": describe(machine, store)]) }
        guard env.isForeground() else { return background(action) }
        let shownName = CodeVisibleText.plain(machine.name)
        let subject = before.name.isEmpty || before.name == machine.name ? shownName : "\(CodeVisibleText.plain(before.name)) → \(shownName)"
        let card = ActionConfirmation(
            title: adding ? AppLocalized("Add this build machine?") : AppLocalized("Change this build machine?"),
            app: AppLocalized("Build machines"), subject: subject,
            detail: AppLocalized("Senko will be able to ask to run commands there."), icon: "server.rack",
            code: summary(machine))
        switch await env.confirm(card) {
        case .allowed: break
        case .declined: return declined(action)
        case .unanswered: return unanswered(action)
        }
        guard !stopped() else { return failure(action, "cancelled", "Command cancelled. Nothing was saved.") }
        // The store as it is now: the answer took time.
        guard adding || store.machine(before.id) == before else {
            return failure(action, "conflict", "That build machine changed while the sheet was up. Nothing was saved; run list and try again.")
        }
        do { try store.save(machine) } catch {
            return failure(action, "internal_error", "The build machine couldn't be saved.")
        }
        var data: [String: Any] = ["status": adding ? "added" : "updated", "machine": describe(machine, store)]
        if adding || before.host != machine.host || before.port != machine.port || before.user != machine.user {
            data["next"] = "Run test \(machine.name). The first connection asks the user to check the machine's host key in \(settingsLink)."
        }
        return ok(action, data)
    }

    private static func remove(_ machine: BuildMachine, _ env: Environment, _ store: BuildMachineStore,
                               _ stopped: @Sendable () -> Bool) async -> NSDictionary {
        guard env.isForeground() else { return background("remove") }
        let card = ActionConfirmation(
            title: AppLocalized("Remove this build machine?"), app: AppLocalized("Build machines"),
            subject: CodeVisibleText.plain(machine.name),
            detail: AppLocalized("Senko forgets the machine and its saved key. Nothing on the machine changes."),
            icon: "server.rack", code: summary(machine))
        switch await env.confirm(card) {
        case .allowed: break
        case .declined: return declined("remove")
        case .unanswered: return unanswered("remove")
        }
        guard !stopped(), store.machine(machine.id) == machine else {
            return failure("remove", "conflict", "That build machine changed while the sheet was up. Nothing was removed.")
        }
        await env.delete(machine.id)
        return ok("remove", ["status": "removed", "name": machine.name])
    }

    private static func run(_ machine: BuildMachine, _ command: String, _ env: Environment, _ store: BuildMachineStore,
                            _ stopped: @escaping @Sendable () -> Bool) async -> NSDictionary {
        guard CodeRunCommand.problem(command: command) == nil, command.count <= maxCommandCharacters,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return failure("run", "invalid_args",
                           "command is 1 to \(maxCommandCharacters) characters, without NUL. Put a longer script in a file on the machine and run that. Nothing ran.")
        }
        guard env.isForeground() else { return background("run") }
        let epoch = BuildMachineStore.keyEpoch
        let card = ActionConfirmation(
            title: AppLocalized("Run this on your build machine?"), app: AppLocalized("Build machines"),
            subject: CodeVisibleText.plain(machine.name),
            detail: CodeVisibleText.plain(machine.address) + " · " + CodeVisibleText.plain(machine.workFolder),
            icon: "server.rack", code: CodeVisibleText.plain(command), allowLabel: AppLocalized("Run once"),
            denyLabel: AppLocalized("Don’t run"))
        switch await env.confirm(card) {
        case .allowed: break
        case .declined: return declined("run")
        case .unanswered: return unanswered("run")
        }
        // Exactly what was shown, where it was shown: a machine or a pinned key changed since stops it.
        guard !stopped(), store.machine(machine.id) == machine, epoch == BuildMachineStore.keyEpoch else {
            return failure("run", "conflict", "The build machine changed while the sheet was up. Nothing ran; run list and ask again.")
        }
        let (end, bytes) = await env.runner.run(machine, command: command, stopped: stopped)
        let tail = Self.tail(bytes)
        switch end {
        case .finished(let exit, let signal):
            var data: [String: Any] = ["status": "done", "name": machine.name, "exitCode": exit.map { $0 as Any } ?? NSNull(), "output": tail]
            if let signal { data["signal"] = signal }
            return ok("run", data)
        case .hostKey(let changed):
            return hostKey("run", machine, changed: changed)
        case .stopped(let timedOut):
            let why = timedOut ? "The run passed 30 minutes and was stopped." : "The run was stopped."
            return ["exit": 1, "json": failureBody("run", timedOut ? "timeout" : "cancelled",
                                                  why + " The command may have changed things on the machine before it stopped.", ["output": tail])]
        case .failed(let problem):
            let ran = !bytes.isEmpty
            return ["exit": 1, "json": failureBody("run", code(problem),
                                                  explain(problem) + (ran ? " The command had started; it may still be running there." : " Nothing ran."),
                                                  ["output": tail])]
        }
    }

    // MARK: Model-only text (English: only the model reads it)

    // l10n-ok: everything below is model-only text.

    /// The last lines of a run's terminal bytes as plain text: colour and cursor sequences dropped, `\r\n` as `\n`.
    nonisolated static func tail(_ bytes: Data) -> String {
        var text = String(decoding: bytes, as: UTF8.self)
        text = text.replacing(#/\u{1B}\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\)/#, with: "")
        text = text.replacing(#/\u{1B}\[[0-?]*[ -\/]*[@-~]/#, with: "")
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = CodePlainOutput.plain(text).components(separatedBy: "\n")
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        let tail = lines.suffix(tailLines).joined(separator: "\n")
        return tail.count > tailCharacters ? String(tail.suffix(tailCharacters)) : tail
    }

    private static func describe(_ machine: BuildMachine, _ store: BuildMachineStore) -> [String: Any] {
        var row: [String: Any] = ["name": machine.name, "address": machine.address, "workFolder": machine.workFolder]
        if let last = store.lastTests[machine.id] {
            row["lastTest"] = ["connected": last.passed, "at": NativeTool.format(last.at)]
        }
        return row
    }

    /// The machine as the sheet shows it, one field a line.
    private static func summary(_ machine: BuildMachine) -> String {
        [CodeVisibleText.plain(machine.name), CodeVisibleText.plain(machine.address), CodeVisibleText.plain(machine.workFolder)]
            .joined(separator: "\n")
    }

    private static func one(_ parsed: CodeOffloadBridge.Arguments, _ store: BuildMachineStore) -> BuildMachine? {
        guard parsed.positional.count == 1 else { return nil }
        let name = parsed.positional[0]
        if let exact = store.machines.first(where: { $0.name == name }) { return exact }
        let loose = store.machines.filter { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        return loose.count == 1 ? loose[0] : nil
    }

    private static func notFound(_ action: String, _ parsed: CodeOffloadBridge.Arguments, _ store: BuildMachineStore) -> NSDictionary {
        guard parsed.positional.count == 1, parsed.flags.isEmpty || action == "update" || action == "run" else { return invalid(action) }
        let names = store.machines.map(\.name).joined(separator: ", ")
        return failure(action, "not_found", "No build machine is named \"\(parsed.positional[0])\". Machines: \(names.isEmpty ? "none; add one with add" : names).")
    }

    private static func hostKey(_ action: String, _ machine: BuildMachine, changed: Bool) -> NSDictionary {
        failure(action, changed ? "host_key_changed" : "host_key_unknown", changed
            ? "\(machine.name) answered with another host key than the one the user trusted. Nothing ran. Only the user can look into it: send them to \(settingsLink)."
            : "The user hasn't checked \(machine.name)'s host key yet. Nothing ran. Ask them to open \(settingsLink), tap the machine, then Test connection, and trust the key if its fingerprint is right. Then try again.")
    }

    private static func code(_ problem: BuildMachineProblem) -> String {
        switch problem {
        case .auth: "auth"
        case .network: "network"
        case .cancelled: "cancelled"
        case .badRequest: "invalid_args"
        case .invalid, .io, .notConfigured, .limit, .other: "unavailable"
        }
    }

    private static func explain(_ problem: BuildMachineProblem) -> String {
        switch problem {
        case .auth: "The machine didn't accept this device's key. The user adds the line from senko-machines key to ~/.ssh/authorized_keys there."
        case .network: "The machine couldn't be reached (off, asleep, another network, or the wrong address or port)."
        case .invalid: "The machine connected but couldn't run the command (no usable home folder or shell)."
        case .cancelled: "Cancelled."
        case .badRequest: "The machine's details or the command break a rule."
        case .io, .notConfigured, .limit, .other: "Senko couldn't do that right now."
        }
    }

    private static func explain(_ issue: BuildMachineIssue) -> String {
        switch issue {
        case .emptyName: "name is needed."
        case .badName: "name is at most 128 bytes, without control characters."
        case .badHost: "host is a host name or an IP address alone (no user@, no :port)."
        case .badPort: "port is 1 to 65535."
        case .emptyUser: "user is needed."
        case .badUser: "user is 1 to 64 of A-Z a-z 0-9 . _ - and doesn't start with -."
        case .workFolderUnsafe: "folder is absolute (/…) or in the home folder (~/…), never / or ~ itself, with no .. part."
        }
    }

    private static func declined(_ action: String) -> NSDictionary {
        failure(action, "declined", "The user said no. Nothing was done. Don't try another way.", exit: 4)
    }

    private static func unanswered(_ action: String) -> NSDictionary {
        failure(action, "declined", "The user didn't answer the sheet in time. Nothing was done. Ask them before trying again.", exit: 4)
    }

    private static func background(_ action: String) -> NSDictionary {
        failure(action, "busy", "Senko is in the background, so the user can't be asked. Nothing was done.")
    }

    private static func invalid(_ action: String) -> NSDictionary { failure(action, "invalid_args", MachinesAgentTool.help) }

    private static func ok(_ action: String, _ data: [String: Any]) -> NSDictionary {
        ["exit": 0, "json": NativeTool.envelope(tool, action, data)]
    }

    nonisolated static func failure(_ action: String, _ code: String, _ message: String, exit: Int = 1) -> NSDictionary {
        ["exit": exit, "json": NativeTool.failure(tool, action, code: code, message)]
    }

    /// A failure that still carries data (a run's last lines).
    private static func failureBody(_ action: String, _ code: String, _ message: String, _ data: [String: Any]) -> [String: Any] {
        var body = NativeTool.failure(tool, action, code: code, message)
        body["data"] = data
        return body
    }

    /// Help: no arguments, `help`, or `--help` anywhere except as a flag's value (a command can be any text).
    nonisolated static func wantsHelp(_ args: [String]) -> Bool {
        if args.isEmpty || args.first == "help" { return true }
        var i = 0
        while i < args.count {
            if args[i] == "--help" { return true }
            i += args[i].hasPrefix("--") ? 2 : 1
        }
        return false
    }
}
