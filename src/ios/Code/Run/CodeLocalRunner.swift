import Foundation

/// A run started on this device, on its own terminal (`SandboxKernel.startCodeRun`). Writes and resizes go through a
/// serial queue of its own, so a command that stops reading never holds up the main thread.
final class CodeLocalRun: @unchecked Sendable {
    private let process: RustRuntimeProcess
    private let queue = DispatchQueue(label: "code.run.local.input")

    init(process: RustRuntimeProcess) { self.process = process }

    var isAlive: Bool { process.isAlive }

    func write(_ data: Data) {
        let process = process
        queue.async {
            var offset = 0
            while offset < data.count && process.isAlive {
                let count = process.write(data.subdata(in: offset..<min(data.count, offset + 65536)))
                offset += count
                if count == 0 { Thread.sleep(forTimeInterval: 0.002) }
            }
        }
    }

    func resize(columns: Int, rows: Int) {
        let process = process
        queue.async { try? process.resize(columns: UInt16(clamping: max(1, columns)), rows: UInt16(clamping: max(1, rows))) }
    }

    /// Ctrl-C on the terminal: the runtime's line discipline sends SIGINT to the command's foreground group.
    func interrupt() { write(Data([0x03])) }

    /// Ends it outright (the runtime's cancel; it exits with 130).
    func kill() { process.cancel() }
}

/// What a run on this device needs from its project: the folder as the runtime sees it, the private HOME, the run's id
/// (its scratch folder), the command and the terminal's first size.
struct CodeLocalRunRequest: Sendable {
    let runID: String
    let guestRoot: String
    let home: String
    let command: String
    let columns: Int
    let rows: Int
    let environment: [String: String]
}

/// Starts runs on this device for the Run tab. Tests stub it.
protocol CodeLocalRunning: Sendable {
    /// Blocking (the runtime may boot): call it off the main thread. `output` and `onExit` come on the runtime's threads.
    func start(_ request: CodeLocalRunRequest, output: @escaping @Sendable (Data) -> Void,
               onExit: @escaping @Sendable (Int) -> Void) throws -> CodeLocalRun
}

/// The Run tab's runs on this device: the Code containment contract, as the project's shell has it. The runtime
/// session is confined to the project root, the project's private empty HOME and a scratch folder at `/tmp` of its own
/// (`CodeShellConfinement`; `.git/config`, hooks, info and objects/info read-only), gets the environment allowlist only
/// (`CodeShellEnvironment.allowed`, over the person's variables with every GitHub credential and the SSH agent gone,
/// `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_TERMINAL_PROMPT=0`), no native host tools and network
/// `external`. Never the person's Terminal (`startKeptTerminal`). Android twin: code/run/CodeLocalRunner.kt.
struct CodeLocalRunner: CodeLocalRunning {
    /// The run's id for `project`: its scratch folder (`CodeShellConfinement.scratchDirectory`), one per project, apart
    /// from every chat's.
    static func runID(for project: CodeProjectID) -> String { "code-run-" + project.raw.uuidString.lowercased() }

    /// The environment a run gets from `variables` (the person's, `EnvVarStore`): no GitHub credential by name or by
    /// value, no SSH agent, the private HOME, no global or system git config, no prompt for credentials, then only the
    /// allowlisted names (the runtime applies the allowlist again).
    static func environment(_ variables: [String: String], home: String) -> [String: String] {
        let integrations = ServiceIntegration.catalog
        var env = CodeShellEnvironment.isolated(CodeShellEnvironment.filtered(variables, integrations: integrations,
            githubToken: CodeShellEnvironment.githubToken(in: variables, integrations: integrations)), home: home)
        env["GIT_TERMINAL_PROMPT"] = "0"
        return CodeShellEnvironment.allowed(env)
    }

    func start(_ request: CodeLocalRunRequest, output: @escaping @Sendable (Data) -> Void,
               onExit: @escaping @Sendable (Int) -> Void) throws -> CodeLocalRun {
        let process = try SandboxKernel.shared.startCodeRun(
            runID: request.runID, projectRoot: request.guestRoot, home: request.home, command: request.command,
            environment: request.environment, columns: UInt16(clamping: max(1, request.columns)),
            rows: UInt16(clamping: max(1, request.rows)), output: output, onExit: onExit)
        return CodeLocalRun(process: process)
    }
}
