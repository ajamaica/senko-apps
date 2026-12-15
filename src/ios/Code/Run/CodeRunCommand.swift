import CryptoKit
import Foundation

/// A run command the person saved for a project (`CodeProjectSettings.runCommands`, schema 2): its name in the Run tab
/// (`label`), the command line as typed, and where it runs (`machine`: a build machine's id; nil for this device).
/// Task 4b's shape plus a stable `id`: a file written before ids existed gets one made from the other fields, so it
/// stays the same on every read. Android twin: code/run/CodeRunCommand.kt.
struct CodeRunCommand: Codable, Equatable, Hashable, Sendable, Identifiable {
    enum Target: Equatable, Hashable, Sendable {
        case device
        case machine(UUID)
    }

    var id: UUID
    var label: String
    var command: String
    var machine: String?

    init(id: UUID = UUID(), label: String, command: String, machine: String? = nil) {
        self.id = id
        self.label = label
        self.command = command
        self.machine = machine
    }

    init(id: UUID = UUID(), label: String, command: String, target: Target) {
        self.init(id: id, label: label, command: command, machine: nil)
        self.target = target
    }

    /// Where it runs. A machine id that isn't a UUID reads as that machine being gone (`.machine` of a fresh UUID never
    /// matches a stored machine): never as this device.
    var target: Target {
        get {
            guard let machine else { return .device }
            return UUID(uuidString: machine).map(Target.machine) ?? .machine(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
        }
        set {
            switch newValue {
            case .device: machine = nil
            case .machine(let id): machine = id.uuidString
            }
        }
    }

    private enum CodingKeys: String, CodingKey { case id, label, command, machine }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        command = try c.decode(String.self, forKey: .command)
        machine = try c.decodeIfPresent(String.self, forKey: .machine)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? Self.derivedID(label: label, command: command, machine: machine)
    }

    /// A UUID from the fields (SHA-256's first 16 bytes): the same for the same command.
    static func derivedID(label: String, command: String, machine: String?) -> UUID {
        let digest = Array(SHA256.hash(data: Data((label + "\u{0}" + command + "\u{0}" + (machine ?? "")).utf8)))
        return UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                           digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
    }

    /// Longest command the engine runs on a build machine (`MAX_RUN_COMMAND_BYTES`); the same rule for this device.
    static let maxCommandBytes = 32 << 10
    static let maxLabelCharacters = 80

    /// Why `command` can't be saved, or nil: blank, a NUL, or over 32 KiB.
    static func problem(command: String) -> CodeRunCommandProblem? {
        if command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        if command.utf8.contains(0) { return .nul }
        if command.utf8.count > maxCommandBytes { return .tooLong }
        return nil
    }
}

enum CodeRunCommandProblem: String, Equatable, Sendable {
    case empty, nul, tooLong
}

/// One suggestion from the project's files (SE_RUN_SUGGEST): data only, never run by being shown. `title` and `name`
/// are command words from project files (untrusted): the Run tab builds its own localized label from `kind` + `name`
/// and never shows `title` as prose.
struct CodeRunSuggestion: Decodable, Equatable, Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable { case xcodeTest, gradleTest, cargoTest, npmScript, makeTarget }

    let title: String
    let command: String
    /// "device" or "machine".
    let target: String
    let needsEdit: Bool
    let kind: String
    let name: String

    var id: String { kind + "\u{0}" + command }
    var knownKind: Kind? { Kind(rawValue: kind) }
    var runsOnDevice: Bool { target == "device" }

    /// The program a `device` suggestion needs in the runtime, or nil.
    var deviceTool: String? {
        switch knownKind {
        case .cargoTest: "cargo"
        case .npmScript: "npm"
        case .makeTarget: "make"
        case .xcodeTest, .gradleTest, nil: nil
        }
    }
}

/// What a run is doing. `syncing` and `running` are a build machine's job phases; `starting` is the runtime starting a
/// run on this device. Typing reaches the command only while `running` (the engine drops bytes sent before).
enum CodeRunState: Equatable, Sendable {
    case idle
    /// Open files being saved before the run.
    case saving
    case starting
    case syncing(CodeJobProgress?)
    case running
    /// Stop was tapped: interrupt sent, killed after `CodeRunController.stopGrace` if still running.
    case stopping
    case finished(exit: Int?, signal: String?)
    case failed(CodeRunProblem)
    /// The engine no longer knows the job: nobody can tell how it ended.
    case lost

    var isActive: Bool {
        switch self {
        case .saving, .starting, .syncing, .running, .stopping: true
        case .idle, .finished, .failed, .lost: false
        }
    }
}

/// Why a run didn't finish. Decoded only from the Run tab's own answers (SE_RUN_REMOTE's call and job), never through
/// the shared `CodeFailure.from`.
enum CodeRunProblem: Error, Equatable, Sendable {
    /// The machine's host key isn't pinned yet, or it changed: the person goes to Settings › Build machines.
    case hostKeyUnknown
    case hostKeyChanged
    /// The connection went while the command ran: it may still be running on the machine.
    case connectionLost
    /// The machine couldn't be reached (before anything ran).
    case network
    case auth
    /// The folder at the mirror's place isn't this project's mirror.
    case notMirror
    /// Stop came before the command started: nothing ran.
    case stoppedBeforeStart
    /// Stop came while the command was being started on the machine: it may have started and may still run there.
    case stoppedWhileStarting
    /// The machine refused to run the command.
    case refused
    /// Another sync of this project to that machine is running.
    case busy
    /// A file of the person's on the machine is where the mirror needs a folder, or a path leaves the mirror.
    case conflict([String])
    /// The saved command names a machine that was deleted.
    case machineMissing
    /// Open files couldn't be saved, so nothing ran.
    case saveFailed
    /// This project's folder isn't in the runtime: no runs on this device.
    case noLocalRuns
    /// The runtime couldn't start the command.
    case startFailed
    case other

    /// A refusal's or a job failure's code. `running`: the command had started (a dropped connection is then
    /// `connectionLost`).
    init(code: String, detail: CodeFailureDetail?, running: Bool) {
        switch code {
        case "hostKeyUnknown": self = .hostKeyUnknown
        case "hostKeyChanged": self = .hostKeyChanged
        case "network": self = running ? .connectionLost : .network
        case "auth": self = .auth
        case "notMirror": self = .notMirror
        case "cancelled": self = .stoppedBeforeStart
        case "invalid": self = .refused
        case "busy": self = .busy
        case "conflict", "escapes": self = .conflict(detail?.paths ?? [])
        default: self = .other
        }
    }

    /// The notice's test id (`code.run.notice.<id>`).
    var id: String {
        switch self {
        case .hostKeyUnknown: "hostKeyUnknown"
        case .hostKeyChanged: "hostKeyChanged"
        case .connectionLost: "connectionLost"
        case .network: "network"
        case .auth: "auth"
        case .notMirror: "notMirror"
        case .stoppedBeforeStart: "stoppedBeforeStart"
        case .stoppedWhileStarting: "stoppedWhileStarting"
        case .refused: "refused"
        case .busy: "busy"
        case .conflict: "conflict"
        case .machineMissing: "machineMissing"
        case .saveFailed: "saveFailed"
        case .noLocalRuns: "noLocalRuns"
        case .startFailed: "startFailed"
        case .other: "other"
        }
    }

    /// Settings › Build machines is where it's fixed.
    var opensMachines: Bool {
        switch self {
        case .hostKeyUnknown, .hostKeyChanged, .auth, .machineMissing: true
        default: false
        }
    }
}

/// One run this session: what ran, where, and how it ended (the Run tab's "This session" list).
struct CodeRunRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    let command: CodeRunCommand
    let target: CodeRunCommand.Target
    /// The machine as it was when the run started (its name and address are what the output panel shows), nil on this
    /// device.
    let machine: BuildMachine?
    let started: Date
    var state: CodeRunState

    /// The machine's name at the start (untrusted text), nil on this device.
    var machineName: String? { machine?.name }
}

/// Why Run again is off for the run on screen.
enum CodeRunAgainBlock: Equatable, Sendable {
    /// The run's build machine was removed, or its name or address changed since: what the panel shows is no longer where
    /// it would run.
    case machineChanged
}

/// A machine run's progress as its job reports it. The engine says `running` only after the machine answered the exec
/// request, so once any progress came the command may have started (a connection that drops then may leave it running);
/// with no progress at all nothing was sent to run.
struct CodeRunRemoteProgress: Sendable {
    private(set) var seenProgress = false
    private(set) var running = false

    /// The state a progress report puts the run in (nil: no change).
    mutating func note(_ progress: CodeJobProgress) -> CodeRunState? {
        seenProgress = true
        if progress.phase == "running" { running = true; return .running }
        return running ? nil : .syncing(progress)
    }

    /// The job's end.
    func ending(status: UInt32, result: Data?) -> CodeRunState {
        CodeRunController.ending(status: status, result: result, running: seenProgress)
    }
}
