import Combine
import Foundation

/// What the Device environment screen does to the on-device runtime. Every
/// call blocks, so the model only makes them off the main actor.
struct RootfsEnvironmentOperations: Sendable {
    var isBooted: @Sendable () -> Bool
    var rootfsExists: @Sendable () -> Bool
    var size: @Sendable () throws -> Int64
    var boot: @Sendable () throws -> Void
    /// Returns the backup it wrote, when asked to keep user data.
    var reset: @Sendable (_ keepUserData: Bool) throws -> URL?
    var restore: @Sendable (_ backup: URL) throws -> Void

    static let live = RootfsEnvironmentOperations(
        isBooted: { SandboxKernel.shared.isBooted },
        rootfsExists: {
            FileManager.default.fileExists(
                atPath: RootfsManager.shared.storagePath.appendingPathComponent("rootfs.bin").path)
        },
        size: { try RootfsManager.shared.getRootfsSize() },
        boot: { try SandboxKernel.shared.boot() },
        reset: { try RootfsManager.shared.reset(keepUserData: $0) },
        restore: { try RootfsManager.shared.restoreUserData(from: $0) }
    )
}

/// Maintenance state that outlives any one Device environment screen: the
/// screen opens from three places, so a reopened copy must still see the
/// operation in flight, its result and the saved backup.
@MainActor
final class RootfsMaintenanceStore: ObservableObject {
    static let shared = RootfsMaintenanceStore()

    @Published fileprivate(set) var running: RootfsEnvironmentModel.Operation?
    @Published fileprivate(set) var outcome: RootfsEnvironmentModel.Outcome?
    /// The newest backup a kept reset returned, for "Restore saved files".
    @Published fileprivate(set) var retainedBackup: URL?
    /// Fires when an operation ends either way, so every open screen re-checks.
    let finished = PassthroughSubject<Void, Never>()

    init() {}
}

/// State for the Device environment screen: whether the runtime is installed,
/// how much it stores, and one maintenance operation at a time.
@MainActor
final class RootfsEnvironmentModel: ObservableObject {
    enum Operation: Equatable {
        case install
        case reset(keepUserData: Bool)
        case restore
    }

    enum StorageSize: Equatable {
        case measuring
        case bytes(Int64)
        case unavailable
    }

    enum Outcome: Equatable {
        case succeeded(Operation)
        case failed(Operation, reason: String)
        /// Restore was asked for with no backup. The screen hides the row
        /// then, so only a direct call reaches this.
        case noBackup

        var isSuccess: Bool {
            if case .succeeded = self { return true }
            return false
        }
    }

    /// Nil until the first check finishes.
    @Published private(set) var isInstalled: Bool?
    @Published private(set) var storage: StorageSize = .measuring
    /// A check is running; maintenance waits for it so its rows match the result.
    @Published private(set) var isRefreshing = false

    var running: Operation? { store.running }
    var outcome: Outcome? { store.outcome }
    var retainedBackup: URL? { store.retainedBackup }
    var isProcessing: Bool { running != nil }
    var hasBackup: Bool { retainedBackup != nil }
    /// Maintenance rows act only on a settled, current state.
    var canOperate: Bool { running == nil && !isRefreshing && isInstalled != nil }

    private let operations: RootfsEnvironmentOperations
    private let store: RootfsMaintenanceStore
    private var subscriptions = Set<AnyCancellable>()
    /// Bumped by each refresh (and by `cancelRefresh`); a finished check
    /// publishes only while its token is still the newest.
    private var refreshToken = 0

    init(operations: RootfsEnvironmentOperations = .live, store: RootfsMaintenanceStore = .shared) {
        self.operations = operations
        self.store = store
        store.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        store.finished
            .sink { [weak self] in self?.refresh() }
            .store(in: &subscriptions)
    }

    /// Re-reads the installed state and, when installed, the storage size,
    /// off the main actor.
    func refresh() {
        refreshToken += 1
        let token = refreshToken
        let operations = operations
        isRefreshing = true
        Task {
            let installed = await Self.offMain { operations.isBooted() || operations.rootfsExists() }
            guard token == refreshToken else { return }
            isInstalled = installed
            isRefreshing = false
            guard installed else { return }
            if case .bytes = storage {} else { storage = .measuring }
            let size = await Self.offMain { try? operations.size() }
            guard token == refreshToken else { return }
            storage = size.map(StorageSize.bytes) ?? .unavailable
        }
    }

    /// The screen went away: drop any check still running.
    func cancelRefresh() {
        refreshToken += 1
        isRefreshing = false
    }

    func install() {
        perform(.install) { operations in
            try operations.boot()
            return nil
        }
    }

    func reset(keepUserData: Bool) {
        perform(.reset(keepUserData: keepUserData)) { operations in
            try operations.reset(keepUserData)
        }
    }

    func restoreBackup() {
        guard store.running == nil else { return }
        guard let backup = store.retainedBackup else {
            store.outcome = .noBackup
            return
        }
        perform(.restore) { operations in
            try operations.restore(backup)
            return nil
        }
    }

    /// Runs one operation to completion off the main actor. The shared store
    /// is the in-flight guard, so a reopened screen can't start a second one;
    /// the work finishes even if every screen closes.
    private func perform(_ operation: Operation,
                         work: @escaping @Sendable (RootfsEnvironmentOperations) throws -> URL?) {
        let store = store
        guard store.running == nil else { return }
        store.running = operation
        store.outcome = nil
        let operations = operations
        Task {
            let result = await Self.offMain { Result { try work(operations) } }
            store.running = nil
            switch result {
            case .success(let backup):
                // A reset that wrote no backup leaves an older one usable.
                if let backup { store.retainedBackup = backup }
                store.outcome = .succeeded(operation)
            case .failure(let error):
                store.outcome = .failed(operation, reason: Self.reason(for: error))
            }
            store.finished.send()
        }
    }

    /// The result line's wording for a failure. RootfsManager's own messages
    /// are developer text (some name the guest system), so its known codes
    /// get Senko copy; anything else keeps the error's description.
    static func reason(for error: Error) -> String {
        let error = error as NSError
        guard error.domain == "RootfsManager" else { return error.localizedDescription }
        switch error.code {
        case 1: return AppLocalized("The built-in copy of the environment is missing. Reinstall Senko and try again.")
        case 3: return AppLocalized("Saved environment files couldn't be checked. They were kept; use Erase and reset to start fresh.")
        case 4: return AppLocalized("A fresh copy of the environment couldn't be prepared. Try again.")
        case 5: return AppLocalized("The built-in copy of the environment is out of date. Update Senko and try again.")
        default: return error.localizedDescription
        }
    }

    private nonisolated static func offMain<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: body()) }
        }
    }
}
