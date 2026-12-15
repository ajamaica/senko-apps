import Foundation

/// Apply backpressure to the worker while the UI catches up. Bytes remain in
/// order (including split UTF-8 and escape sequences); cancellation wakes within
/// one wait interval even when the main thread cannot drain its queue.
final class RuntimeTerminalOutput: @unchecked Sendable {
    private let condition = NSCondition()
    private var pending = Data()
    private var scheduled = false
    private let active: () -> Bool
    private let receive: (Data) -> Void
    private let capacity = 256 * 1024
    init(active: @escaping () -> Bool, receive: @escaping (Data) -> Void) {
        self.active = active; self.receive = receive
    }
    func append(_ data: Data) {
        var offset = 0
        while offset < data.count {
            condition.lock()
            while pending.count >= capacity && active() {
                _ = condition.wait(until: Date(timeIntervalSinceNow: 0.02))
            }
            guard active() else { condition.unlock(); return }
            let count = min(data.count - offset, capacity - pending.count)
            pending.append(data.subdata(in: offset..<(offset + count)))
            offset += count
            if !scheduled {
                scheduled = true
                DispatchQueue.main.async { self.drain() }
            }
            condition.unlock()
        }
    }
    private func drain() {
        condition.lock()
        guard active() else {
            pending.removeAll(); scheduled = false
            condition.broadcast(); condition.unlock(); return
        }
        let count = min(pending.count, 65536)
        let data = Data(pending.prefix(count))
        pending.removeFirst(count)
        scheduled = !pending.isEmpty
        if scheduled { DispatchQueue.main.async { self.drain() } }
        condition.broadcast()
        condition.unlock()
        if !data.isEmpty { receive(data) }
    }
}
