import Foundation

/// The Run tab's words. Names from the person's machines and from project files are passed through
/// `CodeVisibleText.plain` before they go in a sentence. Android twin: code/run/CodeRunMessages.kt.
@MainActor
enum CodeRunMessages {
    static var noLocalRuns: String {
        AppLocalized("This project’s folder is outside Code’s library, so its commands can’t run on this device. Run them on a build machine instead.")
    }

    static var againChanged: String {
        AppLocalized("This run’s build machine was changed or removed since it ran, so Run again is off. Pick the command above to run it.")
    }

    static var lost: String {
        AppLocalized("Code lost track of this run, so it can’t tell how it ended.")
    }

    /// A suggestion's label, made from its kind and name (never its title).
    static func label(_ suggestion: CodeRunSuggestion) -> String {
        let name = CodeVisibleText.plain(suggestion.name)
        switch suggestion.knownKind {
        case .xcodeTest: return AppLocalized("Xcode tests: \(name)")
        case .gradleTest: return suggestion.name == "." ? AppLocalized("Gradle tests") : AppLocalized("Gradle tests in \(name)")
        case .cargoTest: return AppLocalized("Cargo tests")
        case .npmScript: return AppLocalized("npm script: \(name)")
        case .makeTarget: return AppLocalized("Make target: \(name)")
        case nil: return name
        }
    }

    static func blocked(_ block: CodeRunSuggestionBlock) -> String {
        switch block {
        case .noLocalRuns: return AppLocalized("Needs this device, and this project can’t run here.")
        case .missingTool(let tool): return AppLocalized("\(tool) isn’t installed on this device.")
        }
    }

    static func targetName(_ target: CodeRunCommand.Target, run: CodeRunController) -> String {
        switch target {
        case .device: return AppLocalized("This device (Run target)")
        case .machine(let id):
            guard let machine = run.machine(id) else { return AppLocalized("Removed build machine") }
            return CodeVisibleText.plain(machine.name)
        }
    }

    static func runsOn(_ machine: BuildMachine) -> String {
        let name = CodeVisibleText.plain(machine.name), user = CodeHostKeySheet.isolated(CodeVisibleText.plain(machine.user))
        return AppLocalized("Code saves your files and copies the project to \(name) first. The command runs there with the access \(user) has.")
    }

    /// One line for a run's state.
    static func status(_ record: CodeRunRecord) -> String {
        let place = record.machineName.map(CodeVisibleText.plain)
        switch record.state {
        case .idle: return ""
        case .saving: return AppLocalized("Saving open files…")
        case .starting: return AppLocalized("Starting…")
        case .syncing(let progress):
            let name = place ?? ""
            if let progress, progress.total > 0 {
                let done = ByteCountFormatter.string(fromByteCount: Int64(clamping: progress.done), countStyle: .file)
                let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: progress.total), countStyle: .file)
                return AppLocalized("Copying the project to \(name)… \(done) of \(total)")
            }
            return AppLocalized("Copying the project to \(name)…")
        case .running:
            if let place { return AppLocalized("Running on \(place)") }
            return AppLocalized("Running on this device")
        case .stopping: return AppLocalized("Stopping…")
        case .finished(let exit, let signal):
            if let signal {
                return AppLocalized("Stopped by signal \(CodeVisibleText.plain(signal))")
            }
            if let exit { return AppLocalized("Exited with code \(exit)") }
            return AppLocalized("Stopped (Run)")
        case .failed(let problem): return message(problem, machine: record.machineName)
        case .lost: return lost
        }
    }

    static func symbol(_ state: CodeRunState) -> String {
        switch state {
        case .finished(let exit, let signal): return exit == 0 && signal == nil ? "checkmark.circle" : "xmark.circle"
        case .failed, .lost: return "exclamationmark.triangle"
        default: return "play.circle"
        }
    }

    /// A failure's sentence. `machine`: the run's machine name (untrusted) when it had one.
    static func message(_ problem: CodeRunProblem, machine: String?) -> String {
        let name = CodeVisibleText.plain(machine ?? "")
        switch problem {
        case .hostKeyUnknown:
            return AppLocalized("\(name) isn’t trusted yet. Open Build machines, test the connection and check its fingerprint. Nothing ran.")
        case .hostKeyChanged:
            return AppLocalized("The key of \(name) changed, so Code stopped before connecting. Check it in Build machines. Nothing ran.")
        case .connectionLost:
            return AppLocalized("Connection to \(name) was lost. The command may still be running there.")
        case .network:
            return AppLocalized("Couldn’t reach \(name). Check that it’s on and accepts SSH connections. Nothing ran.")
        case .auth:
            return AppLocalized("\(name) didn’t accept this device’s key. Add the key on the machine from Build machines. Nothing ran.")
        case .notMirror:
            return AppLocalized("The folder Code copies this project to on \(name) holds other files. Pick another work folder in Build machines, or empty that folder. Nothing ran.")
        case .stoppedBeforeStart:
            return AppLocalized("Stopped before the command started. Nothing ran.")
        case .stoppedWhileStarting:
            return AppLocalized("Stopped while the command was starting on \(name). It may have started and may still be running there.")
        case .refused:
            return AppLocalized("The command couldn’t be run. Check it and try again.")
        case .busy:
            return AppLocalized("This project is already being copied to \(name). Try again in a moment.")
        case .conflict(let paths):
            let list = paths.prefix(5).map(CodeVisibleText.plain).joined(separator: ", ")
            return AppLocalized("Your own files on \(name) are in the way of the copy: \(list). Nothing ran.")
        case .machineMissing:
            return AppLocalized("This command’s build machine was removed. Pick where it runs.")
        case .saveFailed:
            return AppLocalized("Open files couldn’t be saved, so nothing ran.")
        case .noLocalRuns:
            return noLocalRuns
        case .startFailed:
            return AppLocalized("The command couldn’t start on this device.")
        case .other:
            return AppLocalized("The run didn’t finish. Try again.")
        }
    }

    static func commandProblem(_ problem: CodeRunCommandProblem) -> String {
        switch problem {
        case .empty: return AppLocalized("Type the command to run.")
        case .nul: return AppLocalized("The command has a character that can’t be run.")
        case .tooLong: return AppLocalized("The command is too long.")
        }
    }
}
