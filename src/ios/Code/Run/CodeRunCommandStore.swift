import Foundation

/// A project's saved run commands, kept in its Senko settings (`CodeProjectSettings.runCommands`, app data, never the
/// project folder). Read from disk when made and after every change, so what the tab shows is what is stored. Only the
/// person's own taps in the Run tab change them. Android twin: code/run/CodeRunCommandStore.kt.
@MainActor @Observable
final class CodeRunCommandStore {
    static let maxCommands = 50

    private(set) var commands: [CodeRunCommand] = []
    @ObservationIgnored private let project: CodeProjectID
    @ObservationIgnored private let settings: CodeProjectSettingsStore

    init(project: CodeProjectID, settings: CodeProjectSettingsStore) {
        self.project = project
        self.settings = settings
        reload()
    }

    func reload() {
        var seen = Set<UUID>()
        // A duplicated id (a hand-edited file) keeps its first command only, so a row's id always names one command.
        commands = settings.settings(project).runCommands.filter { seen.insert($0.id).inserted }
    }

    func command(_ id: UUID) -> CodeRunCommand? { commands.first { $0.id == id } }

    /// Adds `command`, or replaces the one with its id. False when it can't be saved (a bad command, the list full, the
    /// write failed); nothing changes then.
    @discardableResult
    func save(_ command: CodeRunCommand) -> Bool {
        guard CodeRunCommand.problem(command: command.command) == nil else { return false }
        let exists = commands.contains { $0.id == command.id }
        guard exists || commands.count < Self.maxCommands else { return false }
        let ok = settings.update(project) { settings in
            if let index = settings.runCommands.firstIndex(where: { $0.id == command.id }) {
                settings.runCommands[index] = command
            } else {
                settings.runCommands.append(command)
            }
        }
        reload()
        return ok
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool {
        let ok = settings.update(project) { $0.runCommands.removeAll { $0.id == id } }
        reload()
        return ok
    }
}
