import Foundation
#if DEBUG
import os

/// Optional synchronous span recording. Configuration is safe to read from any queue.
enum PerfTrace {
    private struct Sample {
        let duration: Double
        let stack: [String]
    }
    private static let lock = NSLock()
    private static var enabled = false
    private static var threshold = 16.0
    private static var window = 0.5
    private static var pending: [String: Sample] = [:]
    private static var generation: UInt64 = 0
    private static let logger = AppLogger(category: "PerfTrace")
    private static let signposts = OSLog(subsystem: "com.usesenko.app", category: .pointsOfInterest)

    static var isEnabled: Bool { lock.withLock { enabled } }
    static var thresholdMs: Double { lock.withLock { threshold } }
    static var throttleWindow: Double { lock.withLock { window } }

    static func start(thresholdMs: Double? = nil, throttleWindow: Double? = nil) {
        lock.withLock {
            if let value = thresholdMs, value.isFinite { threshold = min(5000, max(1, value)) }
            if let value = throttleWindow, value.isFinite { window = max(0, value) }
            enabled = true
        }
    }

    static func stop() {
        lock.withLock { enabled = false }
        flushAll()
    }

    static func flushAll() {
        let samples = lock.withLock {
            let samples = pending
            pending.removeAll(keepingCapacity: true)
            generation &+= 1
            return samples
        }
        for label in samples.keys.sorted() {
            guard let sample = samples[label] else { continue }
            logger.info("[JANK] \(label) \(String(format: "%.2f", sample.duration))ms\n" + sample.stack.joined(separator: "\n"))
        }
    }

    /// Runs the closure exactly once, forwarding its value or thrown error.
    static func measure<T>(_ label: String, _ operation: () throws -> T) rethrows -> T {
        guard isEnabled else { return try operation() }
        let id = OSSignpostID(log: signposts)
        let began = ProcessInfo.processInfo.systemUptime
        os_signpost(.begin, log: signposts, name: "Debug span", signpostID: id, "%{public}@", label as NSString)
        defer {
            os_signpost(.end, log: signposts, name: "Debug span", signpostID: id)
            let duration = (ProcessInfo.processInfo.systemUptime - began) * 1000
            if duration >= thresholdMs {
                record(label, duration: duration, stack: Array(Thread.callStackSymbols.dropFirst(2).prefix(16)))
            }
        }
        return try operation()
    }

    private static func record(_ label: String, duration: Double, stack: [String]) {
        let schedule: (UInt64, Double)? = lock.withLock {
            guard enabled else { return nil }
            let first = pending.isEmpty
            if duration > (pending[label]?.duration ?? -1) { pending[label] = Sample(duration: duration, stack: stack) }
            return first ? (generation, window) : nil
        }
        guard let (ticket, delay) = schedule else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + min(delay, 86400)) {
            let samples: [String: Sample] = lock.withLock {
                guard generation == ticket else { return [:] }
                let result = pending
                pending.removeAll(keepingCapacity: true)
                generation &+= 1
                return result
            }
            for label in samples.keys.sorted() {
                guard let sample = samples[label] else { continue }
                logger.info("[JANK] \(label) \(String(format: "%.2f", sample.duration))ms\n" + sample.stack.joined(separator: "\n"))
            }
        }
    }
}
#else
/// Release callers retain the closure API without instrumentation or stored text.
enum PerfTrace {
    static var isEnabled: Bool { false }
    static var thresholdMs: Double { 16 }
    static var throttleWindow: Double { 0.5 }
    static func start(thresholdMs: Double? = nil, throttleWindow: Double? = nil) {}
    static func stop() {}
    static func flushAll() {}
    static func measure<T>(_ label: String, _ operation: () throws -> T) rethrows -> T { try operation() }
}
#endif
