import Foundation

/// Coordinates one store's JSON commits and ordered database operations.
/// Local saves finish their JSON write before returning; inbound encoding stays
/// off the main actor and may discard a snapshot superseded before its commit.
@MainActor
final class ProviderConfigPersistence {
    private final class Epoch {}
    private let file: FileWriter
    private var epoch = Epoch()
    private var fileTask: Task<Void, Never>?
    private var databaseTask: Task<Void, Never>?

    init(url: URL, encode: @escaping @Sendable (ProviderConfig) throws -> Data = { try JSONEncoder().encode($0) }) {
        file = FileWriter(url: url, encode: encode)
    }

    func writeLocal(_ snapshot: ProviderConfig) throws {
        let ticket = file.reserve()
        epoch = Epoch()
        fileTask = nil
        try file.write(snapshot, ticket: ticket)
    }

    @discardableResult
    func writeInbound(_ snapshot: ProviderConfig, onError: @escaping @Sendable (Error) -> Void) -> Task<Void, Never> {
        let ticket = file.reserve()
        let file = self.file
        let task = Task.detached(priority: .utility) {
            do { try file.write(snapshot, ticket: ticket) }
            catch { onError(error) }
        }
        epoch = Epoch()
        fileTask = task
        return task
    }

    /// A whole replace/prune/notification operation finishes before the next
    /// begins, even when its database actor or notification sink suspends.
    @discardableResult
    func enqueueDatabase(_ operation: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        let previous = databaseTask
        let task = Task.detached {
            await previous?.value
            await operation()
        }
        epoch = Epoch()
        databaseTask = task
        return task
    }

    /// Include work submitted while a read is waiting, not only the first tail.
    func waitForWrites() async {
        while true {
            let checkpoint = epoch
            await fileTask?.value
            await databaseTask?.value
            if epoch === checkpoint {
                fileTask = nil
                databaseTask = nil
                return
            }
        }
    }

    /// Only the ticket and commit are protected by the lock. Encoding can be
    /// slow and concurrent, so it must not hold up a newer synchronous save.
    /// All mutable state is lock-protected; URL and encoder are immutable.
    private final class FileWriter: @unchecked Sendable {
        final class Ticket: Sendable {}
        private let lock = NSLock()
        private var latest: Ticket?
        private let url: URL
        private let encode: @Sendable (ProviderConfig) throws -> Data

        init(url: URL, encode: @escaping @Sendable (ProviderConfig) throws -> Data) {
            self.url = url
            self.encode = encode
        }

        func reserve() -> Ticket {
            lock.lock()
            defer { lock.unlock() }
            let ticket = Ticket()
            latest = ticket
            return ticket
        }

        func write(_ snapshot: ProviderConfig, ticket: Ticket) throws {
            let data = try encode(snapshot)
            lock.lock()
            defer { lock.unlock() }
            guard latest === ticket else { return }
            try data.write(to: url, options: .atomic)
        }
    }
}
