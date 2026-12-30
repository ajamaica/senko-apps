import Foundation
import os

/// One project's runs (the Run tab): saved commands, suggestions, and one run at a time, on this device
/// (`CodeLocalRunner`, confined like the project's shell) or on a build machine (SE_RUN_REMOTE: the engine syncs the
/// project to its mirror, then runs the command there on a terminal). Every run starts from the person's own tap on a
/// command whose full text and target are on screen (`run(_:on:)` has no other caller); nothing the model writes reaches
/// it. Output is the process's or the machine's bytes: it goes to `emulator` and nowhere else (never parsed, never to the
/// model). The controller lives as long as the project's workspace: leaving the tab keeps a run going (the tab shows it
/// on return); closing the project stops a run on this device and cancels a machine's job (`close`). Engine calls run
/// off the main thread; a job is followed on its own task (`CodeJobStream`). Android twin: code/run/CodeRunController.kt.
@MainActor @Observable
final class CodeRunController {
    /// Stop: an interrupt first, then the kill this long after (a machine's job does the same in the engine).
    static let stopGrace: Duration = .seconds(3)
    static let historyLimit = 20

    private(set) var state: CodeRunState = .idle
    /// The terminal the current (or last) run draws in: a new one per run.
    private(set) var emulator = CodeRunController.runEmulator(cols: 80, rows: 24)
    /// The run on screen, active or ended.
    private(set) var current: CodeRunRecord?
    /// Earlier runs this session, newest first.
    private(set) var history: [CodeRunRecord] = []
    /// From the project's files (SE_RUN_SUGGEST), untrusted data.
    private(set) var suggestions: [CodeRunSuggestion] = []
    /// Programs the runtime has, of those `device` suggestions need (nil until checked).
    private(set) var deviceTools: Set<String>?
    /// The current run has drawn something (a run that failed before it started has no terminal to show).
    private(set) var hasOutput = false
    /// Typing reaches the command (a machine's job drops bytes sent before its `running` phase).
    var acceptsInput: Bool { state == .running }
    /// A command a card's Open in Run brought here (a command Senko ran): the tab shows it with its target, and only the
    /// tab's own Run starts it. Nil once the person picks a saved command.
    var revealed: CodeRunCommand?
    /// The command editor's sheet: a new command, or a saved one.
    var editing: CodeRunEditing?
    /// The last 64 KiB of the current run's output, for the tail a build-machine card reports when it ends.
    @ObservationIgnored private(set) var outputTail = Data()
    static let outputTailBytes = 64 << 10
    /// Who hears when run `id` ends (a build-machine card waiting for its run).
    @ObservationIgnored private var endWatchers: [UUID: (CodeRunRecord?) -> Void] = [:]
    @ObservationIgnored private var starting = false

    let commands: CodeRunCommandStore
    /// The project's folder in the runtime; nil when the runtime can't see it (an opened folder): no runs on this device.
    let guestRoot: String?
    var localRunsAvailable: Bool { guestRoot != nil }

    @ObservationIgnored private let project: CodeProjectID
    @ObservationIgnored let title: String
    @ObservationIgnored private weak var session: CodeSession?
    @ObservationIgnored private let settings: CodeProjectSettingsStore
    @ObservationIgnored private let machines: @MainActor () -> [BuildMachine]
    @ObservationIgnored private let save: () async throws -> Void
    @ObservationIgnored private let local: CodeLocalRunning
    @ObservationIgnored private let variables: @MainActor () -> [String: String]
    @ObservationIgnored private let prepareEngine: () async -> Bool
    @ObservationIgnored private var localRun: CodeLocalRun?
    @ObservationIgnored private var stream: CodeJobStream?
    @ObservationIgnored private var job: UInt64?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var killTask: Task<Void, Never>?
    @ObservationIgnored private var stopRequested = false
    @ObservationIgnored private var killed = false
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var closed = false
    /// Increases with each run: a callback from an older run is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let inputQueue = DispatchQueue(label: "code.run.remote.input")
    @ObservationIgnored private let log = Logger(subsystem: "com.usesenko.app", category: "code.run")

    init(project: CodeProjectID, title: String, session: CodeSession?, guestRoot: String?, settings: CodeProjectSettingsStore,
         machines: @escaping @MainActor () -> [BuildMachine] = { BuildMachineStore.shared.machines },
         save: @escaping () async throws -> Void, local: CodeLocalRunning = CodeLocalRunner(),
         variables: @escaping @MainActor () -> [String: String] = { EnvVarStore.shared.allAsDict() },
         prepareEngine: @escaping () async -> Bool = { CodeCoordinator.shared.prepareEngine() }) {
        self.project = project
        self.title = title
        self.session = session
        self.guestRoot = guestRoot
        self.settings = settings
        self.machines = machines
        self.save = save
        self.local = local
        self.variables = variables
        self.prepareEngine = prepareEngine
        commands = CodeRunCommandStore(project: project, settings: settings)
    }

    var availableMachines: [BuildMachine] { machines() }

    func machine(_ id: UUID) -> BuildMachine? { machines().first { $0.id == id } }

    // MARK: Suggestions

    /// Reads the project's suggestions (off the main thread) and, when runs on this device are possible, which programs
    /// the runtime has. Showing them runs nothing.
    func loadSuggestions() async {
        guard let session else { return }
        struct Empty: Encodable {}
        let read = await Task.detached(priority: .utility) { () -> [CodeRunSuggestion]? in
            try? session.run(.runSuggest, Empty()).decode([CodeRunSuggestion].self)
        }.value
        guard !closed else { return }
        suggestions = (read ?? []).filter { $0.knownKind != nil }
        let tools = Set(suggestions.compactMap(\.deviceTool))
        guard localRunsAvailable, !tools.isEmpty, deviceTools == nil else { return }
        let found = await Task.detached(priority: .utility) { Self.runtimeHas(tools) }.value
        guard !closed else { return }
        deviceTools = found
    }

    /// Which of `tools` are on the runtime's PATH folders (looked up by name only; nothing runs).
    nonisolated static func runtimeHas(_ tools: Set<String>) -> Set<String> {
        let folders = ["/usr/local/sbin", "/usr/local/bin", "/usr/sbin", "/usr/bin", "/sbin", "/bin", "/opt/bin"]
        return (try? SandboxKernel.shared.withFiles { files in
            Set(tools.filter { tool in folders.contains { (try? files.stat($0 + "/" + tool)) != nil } })
        }) ?? []
    }

    /// Why a suggestion can't be used here, or nil.
    func unavailableReason(_ suggestion: CodeRunSuggestion) -> CodeRunSuggestionBlock? {
        guard suggestion.runsOnDevice else { return nil }
        if !localRunsAvailable { return .noLocalRuns }
        if let tool = suggestion.deviceTool, let tools = deviceTools, !tools.contains(tool) { return .missingTool(tool) }
        return nil
    }

    /// Suggestions not saved already (by command text).
    var visibleSuggestions: [CodeRunSuggestion] {
        let saved = Set(commands.commands.map(\.command))
        return suggestions.filter { !saved.contains($0.command) }
    }

    // MARK: Running

    /// Why `command` can't run on `target` now, or nil.
    func blocked(_ command: CodeRunCommand, on target: CodeRunCommand.Target) -> CodeRunProblem? {
        switch target {
        case .device: return localRunsAvailable ? nil : .noLocalRuns
        case .machine(let id): return machine(id) == nil ? .machineMissing : nil
        }
    }

    /// Runs `command` on `target`: the person tapped Run under its full text. Open files are saved first; a machine's
    /// run then syncs (progress) and runs. Nothing else starts a run.
    func run(_ command: CodeRunCommand, on target: CodeRunCommand.Target, id: UUID = UUID()) async {
        guard !closed, !state.isActive else { return }
        generation += 1
        let generation = generation
        stopRequested = false
        killed = false
        interrupted = false
        let machine: BuildMachine?
        if case .machine(let id) = target { machine = self.machine(id) } else { machine = nil }
        if let current, !current.state.isActive { history.insert(current, at: 0) }
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        emulator = Self.runEmulator(cols: emulator.cols, rows: emulator.rows)
        hasOutput = false
        outputTail = Data()
        #if DEBUG
        transcriptForTests = Data()
        #endif
        emulator.onResponse = { [weak self] data in self?.send(data) }
        current = CodeRunRecord(id: id, command: command, target: target, machine: machine, started: Date(), state: .saving)
        if let problem = blocked(command, on: target) { return finish(.failed(problem), generation) }
        guard CodeRunCommand.problem(command: command.command) == nil else { return finish(.failed(.refused), generation) }
        set(.saving, generation)
        do { try await save() } catch { return finish(.failed(.saveFailed), generation) }
        guard generation == self.generation, !closed else { return }
        if stopRequested { return finish(.failed(.stoppedBeforeStart), generation) }
        switch target {
        case .device: await runHere(command, generation)
        case .machine: if let machine { await runThere(command, on: machine, generation) }
        }
    }

    private func runHere(_ command: CodeRunCommand, _ generation: Int) async {
        guard let guestRoot else { return finish(.failed(.noLocalRuns), generation) }
        set(.starting, generation)
        let request = CodeLocalRunRequest(runID: CodeLocalRunner.runID(for: project), guestRoot: guestRoot,
                                          home: CodeShellEnvironment.home(for: project), command: command.command,
                                          columns: emulator.cols, rows: emulator.rows,
                                          environment: CodeLocalRunner.environment(variables(), home: CodeShellEnvironment.home(for: project)))
        let local = local
        // Output is gathered off the main thread and drained one bounded piece at a time (`CodeRunOutputPump`): a command
        // that prints faster than the terminal draws never queues the main thread without bound, and Stop stays quick.
        let pump = CodeRunOutputPump(deliver: { [weak self] data, skipped in
            self?.output(data, generation, skipped: skipped)
        }, exited: { [weak self] status in
            self?.localExited(status, generation)
        })
        let started: Result<CodeLocalRun, Error> = await Task.detached(priority: .userInitiated) {
            Result {
                // The pump keeps the runtime's order: output, then the exit.
                try local.start(request, output: { pump.output($0) }, onExit: { pump.exited($0) })
            }
        }.value
        guard generation == self.generation else {
            if case .success(let run) = started { run.kill() }
            return
        }
        switch started {
        case .failure:
            log.error("local run start failed")
            finish(.failed(.startFailed), generation)
        case .success(let run):
            if closed { run.kill(); return }
            // It may have ended already (its exit came first).
            guard state.isActive else { return }
            localRun = run
            if state == .starting { set(.running, generation) }
            if stopRequested { stop() }
        }
    }

    private func localExited(_ status: Int, _ generation: Int) {
        guard generation == self.generation, state.isActive else { return }
        killTask?.cancel()
        localRun = nil
        if killed { return finish(.finished(exit: nil, signal: "KILL"), generation) }
        if interrupted && status == 130 { return finish(.finished(exit: 130, signal: "INT"), generation) }
        finish(.finished(exit: status, signal: nil), generation)
    }

    private func runThere(_ command: CodeRunCommand, on machine: BuildMachine, _ generation: Int) async {
        guard let session else { return finish(.failed(.other), generation) }
        set(.syncing(nil), generation)
        guard await prepareEngine() else { return finish(.failed(.other), generation) }
        guard generation == self.generation, !closed else { return }
        if stopRequested { return finish(.failed(.stoppedBeforeStart), generation) }
        let request = RemoteRequest(machine: machine.engineForm, mirror: mirror(), command: command.command,
                                    cols: min(max(emulator.cols, 1), 500), rows: min(max(emulator.rows, 1), 300))
        let started: Result<UInt64, CodeRunProblem> = await Task.detached(priority: .userInitiated) {
            struct Answer: Decodable { let job: UInt64 }
            do { return .success(try session.run(.runRemote, request).decode(Answer.self).job) }
            catch let error as CodeNative.BridgeError {
                return .failure(CodeRunProblem(code: error.code, detail: error.detail, running: false))
            } catch { return .failure(.other) }
        }.value
        guard generation == self.generation else { return }
        let job: UInt64
        switch started {
        case .failure(let problem): return finish(.failed(problem), generation)
        case .success(let id): job = id
        }
        let stream = CodeJobStream(job: job, timeoutMs: 250)
        self.stream = stream
        self.job = job
        if closed || stopRequested { stream.cancel() }
        var tracker = CodeRunRemoteProgress()
        for await event in stream {
            guard generation == self.generation else { continue }
            switch event {
            case .output(let data):
                output(data, generation)
            case .progress(let progress):
                let wasRunning = tracker.running
                let next = tracker.note(progress)
                if let next, state != .stopping { set(next, generation) }
                // The terminal's first size is the newest resize: the one on screen now.
                if tracker.running && !wasRunning { sendResize(cols: emulator.cols, rows: emulator.rows) }
            case .done(let status, let result):
                var end = tracker.ending(status: status, result: result)
                // Stopped while the command was being started: it may have started (never "nothing ran").
                if stopRequested, case .failed(let problem) = end, problem == .connectionLost,
                   !tracker.running {
                    end = .failed(.stoppedWhileStarting)
                }
                finish(end, generation)
            case .lost:
                finish(.lost, generation)
            }
        }
        if generation == self.generation, state.isActive { finish(.lost, generation) }
    }

    /// A run job's end: `{"exit":n|null,"signal"?:s}`, or a failure's `{"failure",…}`.
    nonisolated static func ending(status: UInt32, result: Data?, running: Bool) -> CodeRunState {
        struct Ended: Decodable { let exit: Int?; let signal: String? }
        guard let result else { return .failed(.other) }
        if status == CodeNative.Status.ok {
            guard let ended = try? JSONDecoder().decode(Ended.self, from: result) else { return .failed(.other) }
            return .finished(exit: ended.exit, signal: ended.signal)
        }
        guard let body = try? JSONDecoder().decode(CodeJobFailureBody.self, from: result) else { return .failed(.other) }
        return .failed(CodeRunProblem(code: body.failure, detail: body.detail, running: running))
    }

    private struct RemoteRequest: Encodable, Sendable {
        let machine: BuildMachine.EngineForm
        let mirror: Mirror
        let command: String
        let cols: Int
        let rows: Int
    }

    private struct Mirror: Encodable, Sendable {
        struct Remote: Encodable, Sendable { let name: String; let url: String }
        let projectId: String
        let deviceId: String
        let name: String
        let remote: Remote?
    }

    /// The project's mirror: its id, this install's stable id, its name (the engine makes a safe folder name of it) and
    /// the remote Senko stored for it (`origin`), if any.
    private func mirror() -> Mirror {
        let remotes = settings.settings(project).remotes
        let remote = remotes["origin"].map { Mirror.Remote(name: "origin", url: $0) }
        return Mirror(projectId: project.raw.uuidString.lowercased(), deviceId: DeviceIdentity.deviceId, name: title, remote: remote)
    }

    // MARK: Stop, input, size

    /// Stop: before the command started nothing runs; on this device the command gets an interrupt, then is killed after
    /// `stopGrace`; on a machine the job is cancelled (the engine sends INT, then KILL after the same grace).
    func stop() {
        guard state.isActive else { return }
        stopRequested = true
        switch state {
        case .saving:
            return
        case .starting:
            if localRun == nil { return }
        default:
            break
        }
        set(.stopping, generation)
        if let localRun {
            interrupted = true
            localRun.interrupt()
            killTask?.cancel()
            killTask = Task { [weak self, localRun] in
                try? await Task.sleep(for: Self.stopGrace)
                guard !Task.isCancelled, let self, localRun.isAlive else { return }
                self.killed = true
                localRun.kill()
            }
        } else {
            stream?.cancel()
        }
    }

    /// Typed bytes (and the emulator's replies). Dropped unless the command is running.
    func send(_ data: Data) {
        guard acceptsInput || state == .stopping, !data.isEmpty else { return }
        if let localRun { localRun.write(data); return }
        guard let job else { return }
        inputQueue.async {
            for start in stride(from: 0, to: data.count, by: 64 << 10) {
                let chunk = data.subdata(in: start..<min(data.count, start + (64 << 10)))
                struct Input: Encodable { let job: UInt64; let data: String }
                _ = try? CodeNative.call(.jobInput, json: CodeNative.encode(Input(job: job, data: chunk.base64EncodedString())))
            }
        }
    }

    /// The terminal's grid size changed on screen.
    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        emulator.resize(cols: cols, rows: rows)
        if let localRun { localRun.resize(columns: cols, rows: rows) }
        else if state == .running || state == .stopping { sendResize(cols: cols, rows: rows) }
    }

    private func sendResize(cols: Int, rows: Int) {
        guard let job else { return }
        struct Resize: Encodable { let job: UInt64; let cols: Int; let rows: Int }
        let request = Resize(job: job, cols: min(max(cols, 1), 500), rows: min(max(rows, 1), 300))
        inputQueue.async { _ = try? CodeNative.call(.jobResize, json: CodeNative.encode(request)) }
    }

    /// The project closed: a run on this device ends now, a machine's job is cancelled; nothing starts after.
    func close() {
        guard !closed else { return }
        closed = true
        stopRequested = true
        killTask?.cancel()
        localRun?.kill()
        stream?.cancel()
        runTask?.cancel()
    }

    /// Why Run again is off for the run on screen, or nil. A machine run's machine must be exactly as it was (name,
    /// address, user, port and work folder): what the panel shows is where it would run again.
    func againBlock() -> CodeRunAgainBlock? {
        guard let record = current, case .machine(let id) = record.target else { return nil }
        guard let now = machine(id), let then = record.machine, now == then else { return .machineChanged }
        return nil
    }

    /// Run again: exactly the command text and target the output panel shows for the run on screen.
    func runAgain() {
        guard let record = current, !state.isActive, againBlock() == nil else { return }
        start(record.command, on: record.target)
    }

    /// A run's terminal: its output is plain text for the app (`ignoresHostMarkers`).
    static func runEmulator(cols: Int, rows: Int) -> TerminalEmulator {
        let emulator = TerminalEmulator(cols: cols, rows: rows)
        emulator.ignoresHostMarkers = true
        return emulator
    }

    /// Starts `run` on its own task (a view's button, or a build-machine card's Run once): the new run's id, or nil when
    /// a run is already going or starting (nothing starts). `ended` hears the run's record when it ends, or nil when it
    /// never began (the project closed first).
    @discardableResult
    func start(_ command: CodeRunCommand, on target: CodeRunCommand.Target,
               ended: ((CodeRunRecord?) -> Void)? = nil) -> UUID? {
        guard !closed, !state.isActive, !starting else { return nil }
        starting = true
        let id = UUID()
        if let ended { endWatchers[id] = ended }
        runTask = Task { [weak self] in
            guard let self else { return }
            self.starting = false
            await self.run(command, on: target, id: id)
            if self.current?.id != id { self.endWatchers.removeValue(forKey: id)?(nil) }
        }
        return id
    }

    /// Open in Run on a card: the tab shows `command` (nothing runs).
    func reveal(_ command: CodeRunCommand) { revealed = command }

    // MARK: State

    private func output(_ data: Data, _ generation: Int, skipped: Bool = false) {
        guard generation == self.generation else { return }
        if !hasOutput { hasOutput = true }
        if skipped {
            // Older output went to keep up: the terminal says so where it went.
            let note = AppLocalized("Some output was skipped to keep up.")
            emulator.feed(Data("\r\n\u{1b}[2m[\(note)]\u{1b}[0m\r\n".utf8))
        }
        emulator.feed(data)
        outputTail.append(data)
        if outputTail.count > Self.outputTailBytes { outputTail.removeFirst(outputTail.count - Self.outputTailBytes) }
        #if DEBUG
        transcriptForTests.append(data)
        #endif
    }

    private func set(_ next: CodeRunState, _ generation: Int) {
        guard generation == self.generation else { return }
        state = next
        current?.state = next
    }

    private func finish(_ end: CodeRunState, _ generation: Int) {
        guard generation == self.generation else { return }
        localRun = nil
        stream = nil
        job = nil
        killTask?.cancel()
        set(end, generation)
        if let current, !current.state.isActive { endWatchers.removeValue(forKey: current.id)?(current) }
    }

    #if DEBUG
    /// Tests: the job a machine's run follows.
    var jobForTests: UInt64? { job }
    /// Tests: every byte the current run's terminal was fed.
    @ObservationIgnored var transcriptForTests = Data()
    #endif
}

/// Why a suggestion can't be used.
enum CodeRunSuggestionBlock: Equatable, Sendable {
    case noLocalRuns
    case missingTool(String)
}

/// A run's output on this device, from the runtime's thread to the main one: gathered under a lock and drained on the
/// main queue by one pending drain at a time, at most `chunk` bytes a drain (so taps, Stop included, get the main thread
/// between drains). Past `cap` bytes waiting, the oldest go and the next drain says output was skipped. The exit is
/// delivered after the last output.
final class CodeRunOutputPump: @unchecked Sendable {
    static let cap = 1 << 20
    static let chunk = 128 << 10
    private let lock = NSLock()
    private var pending = Data()
    private var skipped = false
    private var exit: Int?
    private var scheduled = false
    private let deliver: @MainActor (Data, Bool) -> Void
    private let onExit: @MainActor (Int) -> Void

    init(deliver: @escaping @MainActor (Data, Bool) -> Void, exited: @escaping @MainActor (Int) -> Void) {
        self.deliver = deliver
        onExit = exited
    }

    /// From the runtime's thread.
    func output(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        pending.append(data)
        if pending.count > Self.cap {
            pending = Data(pending.suffix(Self.cap / 2))
            skipped = true
        }
        let schedule = !scheduled
        scheduled = true
        lock.unlock()
        if schedule { DispatchQueue.main.async { self.drain() } }
    }

    func exited(_ status: Int) {
        lock.lock()
        exit = status
        let schedule = !scheduled
        scheduled = true
        lock.unlock()
        if schedule { DispatchQueue.main.async { self.drain() } }
    }

    private func drain() {
        lock.lock()
        let take = min(pending.count, Self.chunk)
        let data = Data(pending.prefix(take))
        pending = Data(pending.dropFirst(take))
        let wasSkipped = skipped
        skipped = false
        let more = !pending.isEmpty
        let ended = more ? nil : exit
        if !more { exit = nil }
        scheduled = more
        lock.unlock()
        MainActor.assumeIsolated {
            if !data.isEmpty || wasSkipped { deliver(data, wasSkipped) }
            if let ended { onExit(ended) }
        }
        if more { DispatchQueue.main.async { self.drain() } }
    }
}
