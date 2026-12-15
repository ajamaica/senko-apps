import Foundation

final class LLMSessionRegistry: @unchecked Sendable {
    static let shared = LLMSessionRegistry()
    private let lock = NSLock()
    private var sessions: [URLSession] = []
    private let logger = AppLogger(category: "StreamingSessionPool")

    private init() {}

    func register(_ session: URLSession) {
        lock.lock()
        defer { lock.unlock() }
        if !sessions.contains(where: { $0 === session }) { sessions.append(session) }
    }

    func evictAllConnections(reason: String) {
        lock.lock()
        let snapshot = sessions
        lock.unlock()
        for session in snapshot { session.reset {} }
        logger.info("Reset \(snapshot.count) streaming sessions: \(reason)")
    }
}
