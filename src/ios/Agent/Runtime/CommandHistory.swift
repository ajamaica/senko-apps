import Foundation

struct ShellCommandEntry: Sendable {
    let index: Int
    let startedAt: Date
    let command: String
    let sessionId: String
    var exitCode: Int?
    var duration: TimeInterval?
    var exitedAt: Date?
}

actor ShellCommandRingBuffer {
    static let shared = ShellCommandRingBuffer()
    private final class PublishedHistory: @unchecked Sendable {
        let lock = NSLock()
        var rows: [ShellCommandEntry] = []
        var active: Set<Int> = []
    }
    private static let published = PublishedHistory()
    private var nextIndex = 0

    nonisolated static var hasRunningCommand: Bool {
        published.lock.lock(); defer { published.lock.unlock() }
        return !published.active.isEmpty
    }
    nonisolated static var syncSnapshot: [ShellCommandEntry] {
        published.lock.lock(); defer { published.lock.unlock() }
        return published.rows
    }
    func didStart(command: String, sessionId: String) -> Int {
        let index = nextIndex
        nextIndex += 1
        let row = ShellCommandEntry(index: index, startedAt: Date(), command: String(command.prefix(500)), sessionId: sessionId)
        Self.published.lock.lock(); defer { Self.published.lock.unlock() }
        Self.published.active.insert(index)
        Self.published.rows.append(row)
        if Self.published.rows.count > 10 { Self.published.rows.removeFirst(Self.published.rows.count - 10) }
        return index
    }
    func didExit(index: Int, exitCode: Int) { finish(index, code: exitCode) }
    func didAbort(index: Int) { finish(index, code: nil) }
    private func finish(_ index: Int, code: Int?) {
        Self.published.lock.lock(); defer { Self.published.lock.unlock() }
        guard Self.published.active.remove(index) != nil,
              let position = Self.published.rows.firstIndex(where: { $0.index == index }) else { return }
        let now = Date()
        Self.published.rows[position].exitCode = code
        Self.published.rows[position].exitedAt = now
        Self.published.rows[position].duration = now.timeIntervalSince(Self.published.rows[position].startedAt)
    }
}
