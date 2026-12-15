import Foundation

/// Shared admission control for all interpreted processes. The sensor measures
/// the whole app, including native workers; only guest slices are throttled.
/// Limits mirror the existing background policy, not an OS budget guarantee.
final class RuntimeCPUGovernor: @unchecked Sendable {
    struct Policy {
        private var samples: [(wall: Double, cpu: Double)] = []
        private var began = 0.0
        private var red = false
        private var yellow = false
        mutating func reset(wall: Double, cpu: Double) {
            samples = [(wall, cpu)]; began = wall; red = false; yellow = false
        }
        mutating func duty(wall: Double, cpu: Double) -> Double {
            guard cpu.isFinite, cpu > 0 else { return 0.15 }
            if samples.isEmpty { reset(wall: wall, cpu: cpu) }
            // Retain the sample just before the window boundary. Wall time,
            // rather than sample count, handles app suspension correctly.
            while samples.count > 1 && samples[1].wall <= wall - 60 { samples.removeFirst() }
            let base = samples[0]
            let recent = samples.last(where: { $0.wall <= wall - 1 }) ?? base
            let used = max(0, cpu - base.cpu)
            let rate = max(0, cpu - recent.cpu) / max(0.001, wall - recent.wall)
            let predicted = used + rate
            if red { red = used >= 32 } else { red = predicted >= 38 }
            yellow = predicted >= (yellow ? 29 : 30)
            if wall - (samples.last?.wall ?? 0) >= 0.1 { samples.append((wall, cpu)) }
            // The sample cadence bounds memory even when many guests contend.
            if samples.count > 602 { samples.removeFirst(samples.count - 602) }
            let duty = red ? 0.03 : (yellow ? max(0.15, 1 - (predicted - 30) / 8 * 0.85) : 1)
            return wall - began < 2 ? min(0.5, duty) : duty
        }
    }
    private let condition = NSCondition()
    private let readCPU: () -> Double
    private var policy = Policy()
    private var enabled = false
    private var nextSlice = 0.0
    init(readCPU: @escaping () -> Double) { self.readCPU = readCPU }

    func begin() {
        condition.lock(); defer { condition.unlock() }
        guard !enabled else { return }
        enabled = true
        nextSlice = 0
        policy.reset(wall: ProcessInfo.processInfo.systemUptime, cpu: readCPU())
        condition.broadcast()
    }
    func end() {
        condition.lock(); enabled = false; nextSlice = 0
        condition.broadcast(); condition.unlock()
    }

    /// Serialize admission and accounting so simultaneous chats cannot each
    /// spend the full allowance. Waits release the lock and check cancellation
    /// every 20ms; foregrounding wakes all sleepers immediately.
    func slice<T>(cancelled: () -> Bool, _ body: () throws -> T) rethrows -> T? {
        condition.lock(); defer { condition.unlock() }
        while !cancelled() {
            let now = ProcessInfo.processInfo.systemUptime
            if enabled && now < nextSlice {
                _ = condition.wait(until: Date(timeIntervalSinceNow: min(0.02, nextSlice - now)))
                continue
            }
            let before = enabled ? readCPU() : 0
            let duty = enabled ? policy.duty(wall: now, cpu: before) : 1
            defer {
                if enabled {
                    let elapsed = ProcessInfo.processInfo.systemUptime - now
                    let after = readCPU()
                    let spent = before > 0 && after >= before ? after - before : elapsed
                    nextSlice = ProcessInfo.processInfo.systemUptime + min(2, spent * (1 / duty - 1))
                }
                condition.broadcast()
            }
            return try body()
        }
        return nil
    }
}
