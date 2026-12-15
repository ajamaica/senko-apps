import Foundation

/// One backup or restore at a time, process wide. A second request is refused
/// at once with a message naming what is already running; it is never queued.
final class BackupActivityLock: @unchecked Sendable {
    enum Activity: Sendable { case backup, restore }

    static let shared = BackupActivityLock()

    private let lock = NSLock()
    private var current: Activity?

    var activity: Activity? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// Takes the lock or throws `BackupError.busy`. Pair with `release()`.
    func acquire(_ activity: Activity) throws {
        lock.lock()
        defer { lock.unlock() }
        if let current { throw BackupError.busy(isRestore: current == .restore) }
        current = activity
    }

    func release() {
        lock.lock()
        current = nil
        lock.unlock()
    }
}
