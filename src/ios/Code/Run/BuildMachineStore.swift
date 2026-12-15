import Foundation

/// The person's build machines, in Code's own app data: `<appData>/build-machines.json` (Application Support/Code for
/// the app), a JSON array of `{"id","name","host","port","user","workFolder"}` in the order they were added, and the
/// last connection test of each in `<appData>/build-machine-tests.json` (`{"<id>":{"passed":bool,"at":seconds}}`).
/// Neither holds a secret (the device key is in the Keychain, `CodeDeviceKey`), and neither is anywhere a Code shell can
/// reach: the runtime's guest sees only its image and the folders bound into it (the App Group's shared folders, a
/// chat's own folders, mounted folders, and for a Code shell its project, private HOME and /tmp), never Application
/// Support. A machine is added, changed or deleted only by the person: their taps in Settings, or their yes on the
/// sheet `senko-machines` shows for exactly that change (`MachinesOffloadBridge`); no model output writes here unasked.
/// Entries that break the rules (a hand-edited or damaged file) are dropped on load, never connected to.
/// Android twin: code/run/BuildMachineStore.kt (`filesDir/code/build-machines.json`).
@MainActor
final class BuildMachineStore: ObservableObject {
    static let shared = BuildMachineStore(root: CodeStore.applicationStore().appData)
    static let fileName = "build-machines.json"
    static let testsFileName = "build-machine-tests.json"
    /// More than anyone keeps; a file with more is cut there.
    static let maxMachines = 64

    enum Failure: Error, Equatable {
        case invalid([BuildMachineIssue])
        case tooMany
        case storage
    }

    /// The last connection test of a machine.
    struct TestRecord: Codable, Equatable, Sendable {
        let passed: Bool
        let at: Date
    }

    /// Goes up whenever a host key is trusted or forgotten (`BuildMachinesModel`), for this app's life: a build-machine
    /// card made before such a change does nothing (`CodeActionCard.MachineRun.keyEpoch`).
    private(set) static var keyEpoch = 0
    /// Posted (main thread) whenever `keyEpoch` goes up: a language server a tap started on a machine stops then
    /// (`CodeLanguageService`), and the next start needs a new tap.
    static let hostKeysChangedNotification = Notification.Name("code.buildMachines.hostKeysChanged")
    static func hostKeysChanged() {
        keyEpoch += 1
        NotificationCenter.default.post(name: hostKeysChangedNotification, object: nil)
    }

    @Published private(set) var machines: [BuildMachine]
    @Published private(set) var lastTests: [UUID: TestRecord]
    let root: URL

    init(root: URL) {
        self.root = root
        let loaded = Self.load(root.appendingPathComponent(Self.fileName))
        let ids = Set(loaded.map(\.id))
        machines = loaded
        lastTests = Self.loadTests(root.appendingPathComponent(Self.testsFileName)).filter { ids.contains($0.key) }
    }

    func validate(_ machine: BuildMachine) -> [BuildMachineIssue] { BuildMachineIssue.of(machine) }

    func machine(_ id: UUID) -> BuildMachine? { machines.first { $0.id == id } }

    /// Adds `machine`, or replaces the one with its id in place. Refused with its issues when it breaks a rule; the
    /// file is written before the list changes.
    func save(_ machine: BuildMachine) throws {
        let issues = validate(machine)
        guard issues.isEmpty else { throw Failure.invalid(issues) }
        var next = machines
        let before = self.machine(machine.id)
        if let index = next.firstIndex(where: { $0.id == machine.id }) { next[index] = machine }
        else {
            guard next.count < Self.maxMachines else { throw Failure.tooMany }
            next.append(machine)
        }
        try write(next)
        machines = next
        // Another host, port or account is another connection: the last result ("Connected") was not about it.
        if let before, before.host != machine.host || before.port != machine.port || before.user != machine.user,
           lastTests.removeValue(forKey: machine.id) != nil {
            writeTests()
        }
    }

    /// Removes the machine and its last result. Its pinned host key is the caller's (`BuildMachinesModel.delete`).
    func delete(_ id: UUID) {
        let next = machines.filter { $0.id != id }
        guard next.count != machines.count, (try? write(next)) != nil else { return }
        machines = next
        if lastTests.removeValue(forKey: id) != nil { writeTests() }
    }

    func recordTest(_ id: UUID, passed: Bool, at date: Date = Date()) {
        guard machine(id) != nil else { return }
        lastTests[id] = TestRecord(passed: passed, at: date)
        writeTests()
    }

    // MARK: Files

    private func write(_ list: [BuildMachine]) throws {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(list).write(to: root.appendingPathComponent(Self.fileName), options: .atomic)
        } catch {
            throw Failure.storage
        }
    }

    private func writeTests() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let byID = Dictionary(uniqueKeysWithValues: lastTests.map { ($0.key.uuidString, $0.value) })
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? encoder.encode(byID).write(to: root.appendingPathComponent(Self.testsFileName), options: .atomic)
    }

    private static func load(_ file: URL) -> [BuildMachine] {
        guard let data = try? Data(contentsOf: file),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        var seen = Set<UUID>()
        var machines: [BuildMachine] = []
        for row in rows.prefix(maxMachines) {
            guard let object = try? JSONSerialization.data(withJSONObject: row),
                  let machine = try? JSONDecoder().decode(BuildMachine.self, from: object),
                  BuildMachineIssue.of(machine).isEmpty, seen.insert(machine.id).inserted else { continue }
            machines.append(machine)
        }
        return machines
    }

    private static func loadTests(_ file: URL) -> [UUID: TestRecord] {
        guard let data = try? Data(contentsOf: file),
              let byID = try? JSONDecoder().decode([String: TestRecord].self, from: data) else { return [:] }
        return Dictionary(byID.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }, uniquingKeysWith: { a, _ in a })
    }
}
