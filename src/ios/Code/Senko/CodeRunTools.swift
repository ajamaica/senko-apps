import Foundation

/// `build_machine_run` (Phase 4 Task 10): a command on one of the person's build machines. Every call makes a card that
/// shows the machine (name, `user@host:port`, work folder) and the whole command, and waits; nothing is remembered, so
/// every command asks every time (ruling 2026-11-29: no "allow for this project"; a remembered answer could be added
/// to `CodeActionCards` later as another state of the same card). The run starts here only from the card's Run once,
/// through the Run tab's own controller (`CodeRunController.start`, which saves open files, syncs the project's mirror
/// and runs), with exactly the shown text on the shown machine; a machine changed or removed since the card was made,
/// or a host key trusted or forgotten since, stops the card instead. What the machine prints stays in the Run tab;
/// the model gets the exit status and the output's last lines as plain text. Android twin: code/senko/CodeRunTools.kt.
@MainActor
struct CodeRunTools {
    let host: CodeEditorHost

    private var cards: CodeActionCards { host.actionCards }

    /// The output lines (and characters) a finished run tells the model.
    static let tailLines = 40
    static let tailCharacters = 8_000

    // l10n-ok: everything the model reads here is English.

    func runTool(_ args: ToolArguments, key: String) async -> EditorHostToolResult {
        guard let command = args.string("command"), !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              CodeRunCommand.problem(command: command) == nil else {
            return CodeAgentTools.fail("invalid_args", "command is required (at most 32 KiB, no NUL).")
        }
        let machines = cards.machines()
        guard !machines.isEmpty else {
            return CodeAgentTools.fail("no_machine", "The user has no build machines. They add one in Settings › Build machines.")
        }
        let machine: BuildMachine
        if let wanted = args.string("machine") {
            guard let found = machines.first(where: { $0.id.uuidString.lowercased() == wanted.lowercased() || $0.name == wanted }) else {
                return CodeAgentTools.fail("invalid_args", "No build machine named \(wanted). Machines: " + Self.names(machines))
            }
            machine = found
        } else if machines.count == 1, let only = machines.first {
            machine = only
        } else {
            return CodeAgentTools.fail("which_machine", "Name the machine to use. Machines: " + Self.names(machines))
        }
        let answer = await host.agentTools.requestOncePerProject(buildMachine: machine, command: command, key: key)
        return CodeGitTools(host: host).answer(answer)
    }

    static func names(_ machines: [BuildMachine]) -> String {
        machines.map { CodeVisibleText.plain($0.name) }.joined(separator: ", ")
    }

    static func card(machine: BuildMachine, command: String) -> CodeActionCard {
        CodeActionCard(kind: .machineRun, state: .ready, version: 0, machineRun: .init(
            machine: machine.id, name: machine.name, host: machine.host, port: machine.port, user: machine.user,
            workFolder: machine.workFolder, command: command, keyEpoch: BuildMachineStore.keyEpoch))
    }

    /// The card's Run once: the shown command on the shown machine, if both are still exactly as shown.
    func run(_ key: String, _ card: CodeActionCard) {
        guard let plan = card.machineRun else { return }
        guard let machine = cards.machines().first(where: { $0.id == plan.machine }), plan.matches(machine),
              plan.keyEpoch == BuildMachineStore.keyEpoch else {
            cards.ended(key, state: .blocked, note: AppLocalized("This build machine changed since the card was made. Nothing ran. Ask Senko again."),
                        answer: CodeActionCards.answer(["status": "failed", "reason": "the build machine changed or was removed since the card was made; nothing ran"]),
                        later: "Your build machine card didn't run: the machine changed since it was made.")
            return
        }
        let command = CodeRunCommand(label: "", command: plan.command, target: .machine(machine.id))
        let start = cards.startRun ?? { [weak host] command, target, ended in
            host?.workspace?.run?.start(command, on: target, ended: ended)
        }
        let started = start(command, .machine(machine.id)) { [weak host] record in
            guard let host else { return }
            CodeRunTools(host: host).finished(key, plan, record)
        }
        guard started != nil else {
            cards.set(key) { $0.state = .ready; $0.note = AppLocalized("A run is already going in the Run tab. Try again when it ends.") }
            return
        }
        cards.set(key) { $0.state = .working }
    }

    /// The run ended: a command card for it (in the Run tab with Open in Run), and the tool's answer.
    func finished(_ key: String, _ plan: CodeActionCard.MachineRun, _ record: CodeRunRecord?) {
        guard let record else {
            cards.ended(key, state: .failed, note: AppLocalized("The run didn’t start."),
                        answer: CodeActionCards.answer(["status": "failed", "reason": "the run didn't start"]),
                        later: "The build machine run from your card didn't start.")
            return
        }
        let output = cards.runOutput()
        let plain = CodePlainOutput.plain(String(decoding: output, as: UTF8.self))
        var lines = plain.components(separatedBy: "\n")
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        var tail = lines.suffix(Self.tailLines).joined(separator: "\n")
        if tail.count > Self.tailCharacters { tail = String(tail.suffix(Self.tailCharacters)) }
        let transcriptID = UUID().uuidString
        host.cards.saveTranscript(transcriptID, plain)
        var exit: Int?
        var values: [String: Any] = ["status": "done", "output": tail]
        let state: CodeActionCard.State
        switch record.state {
        case .finished(let code, let signal):
            exit = code
            values["exitCode"] = code.map { $0 as Any } ?? NSNull()
            if let signal { values["signal"] = signal }
            state = .done
        case .failed(let problem):
            values = ["status": "failed", "reason": "the run failed before it finished (\(problem.id))", "output": tail]
            state = .failed
        default:
            values = ["status": "failed", "reason": "the run was lost", "output": tail]
            state = .failed
        }
        host.cards.update(key, sessionID: nil) {
            $0.command = CodeCommandCard(command: plan.command, target: plan.machine.uuidString, machineName: plan.name,
                                         machineAddress: plan.address, exitCode: exit,
                                         tail: Array(lines.suffix(CodeCommandCard.tailLines)), transcriptID: transcriptID)
        }
        let result = exit.map { AppLocalized("Exit code \($0)") } ?? AppLocalized("Stopped (command)")
        cards.ended(key, state: state, note: state == .failed ? AppLocalized("The run didn’t finish. See the Run tab.") : nil,
                    result: result, answer: CodeActionCards.answer(values),
                    later: "The person ran your build machine command; it ended: \(exit.map(String.init) ?? "stopped").")
    }

    /// A build-machine card can't be built again with another machine: it stays what it was, or stops when that machine
    /// changed.
    func rebuildRun(_ card: CodeActionCard) -> CodeActionCard {
        guard let plan = card.machineRun, let machine = cards.machines().first(where: { $0.id == plan.machine }),
              plan.matches(machine) else {
            var blocked = card
            blocked.state = .blocked
            blocked.note = AppLocalized("This build machine changed since the card was made. Nothing ran. Ask Senko again.")
            return blocked
        }
        return Self.card(machine: machine, command: plan.command)
    }
}
