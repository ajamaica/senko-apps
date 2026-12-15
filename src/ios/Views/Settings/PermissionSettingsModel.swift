import Combine
import Foundation

@MainActor
final class PermissionSettingsModel: ObservableObject {
    struct ClearResult: Equatable {
        let table: String
        let succeeded: Bool?
    }

    @Published var showClearConfirmation = false
    @Published var showClearedAlert = false
    @Published private(set) var clearResults: [ClearResult] = []
    private let adapter: PermissionSettingsAdapter
    private var subscriptions = Set<AnyCancellable>()

    init(adapter: PermissionSettingsAdapter) {
        self.adapter = adapter
        adapter.changes.sink { [weak self] in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }.store(in: &subscriptions)
        // Defaults can be written off the main actor. Invalidate on main, then
        // read on demand; do not snapshot an owner's pre-didSet publication.
        adapter.notifications.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.objectWillChange.send() }
            }.store(in: &subscriptions)
    }

    var commands: [OffloadCommandInfo] { adapter.commands.filter(\.showInSettings) }
    var configEnabled: Bool {
        get { adapter.readConfigEnabled() }
        set { adapter.writeConfigEnabled(newValue) }
    }
    var learningEnabled: Bool {
        get { adapter.readLearningEnabled() }
        set { adapter.writeLearningEnabled(newValue) }
    }
    func level(for command: OffloadCommandInfo) -> OffloadPermissionLevel {
        let key = "offloadPermission.\(command.name)"
        guard adapter.defaults.object(forKey: key) != nil else { return command.defaultLevel }
        return OffloadPermissionLevel(rawValue: adapter.defaults.integer(forKey: key)) ?? .bypass
    }
    func select(_ level: OffloadPermissionLevel, for command: OffloadCommandInfo) {
        adapter.writeLevel(level, command.name)
        objectWillChange.send()
    }
    func openSettings() { adapter.openSettings() }
    func requestClear() { showClearConfirmation = true }
    func cancelClear() { showClearConfirmation = false }

    func clearSavedCorrections() async {
        showClearConfirmation = false
        var results: [ClearResult] = []
        let clear = adapter.beginClearSession()
        for table in ["confusion_dictionary", "typed_vocabulary", "correction_events"] {
            let result: Bool?
            if let clear { result = await clear(table) }
            else { result = nil }
            results.append(ClearResult(table: table, succeeded: result))
        }
        clearResults = results
        // Preserve existing presentation, including absent DB / SQL failure.
        // The outcome is now testable; a new error alert is a separate change.
        showClearedAlert = true
    }
}
