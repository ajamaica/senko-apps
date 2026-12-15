import Foundation

/// Keychain probes stay outside the mutex. A write or foreground invalidation
/// also cancels admission of any probe that started against the previous state.
final class ProviderCredentialCache: @unchecked Sendable {
    static let shared = ProviderCredentialCache()

    private struct Cached {
        let value: Bool
        let expiresAt: Date
    }

    private let lock = NSLock()
    private var generation: UInt = 0
    private var values: [String: Cached] = [:]
    private let lifetime: TimeInterval
    private let now: () -> Date

    init(lifetime: TimeInterval = 15, now: @escaping () -> Date = Date.init) {
        self.lifetime = lifetime
        self.now = now
    }

    func value(for id: String, probe: () -> Bool) -> Bool {
        let timestamp = now()
        let snapshot = lock.withLock { (values[id], generation) }
        if let hit = snapshot.0, timestamp < hit.expiresAt { return hit.value }
        let answer = probe()
        lock.withLock {
            guard generation == snapshot.1 else { return }
            values[id] = Cached(value: answer, expiresAt: timestamp.addingTimeInterval(lifetime))
        }
        return answer
    }

    func invalidate(_ id: String) {
        lock.withLock {
            generation &+= 1
            _ = values.removeValue(forKey: id)
        }
    }

    func invalidateAll() {
        lock.withLock {
            generation &+= 1
            values.removeAll()
        }
    }
}
