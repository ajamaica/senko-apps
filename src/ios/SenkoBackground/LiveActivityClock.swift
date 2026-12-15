import Foundation

/// Handle for work scheduled on a `LiveActivityClock`.
@MainActor
protocol LiveActivityScheduledWork: AnyObject {
    func cancel()
}

/// Time source for the Live Activity manager. The throttle window, the
/// deferred push, the renew spacing and the renew retry all read and schedule
/// through this, so tests can drive them with `ManualLiveActivityClock`
/// instead of sleeping.
@MainActor
protocol LiveActivityClock: AnyObject {
    var now: Date { get }
    /// Runs `action` once on the main actor after `delay` seconds unless the
    /// returned handle is cancelled first.
    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> LiveActivityScheduledWork
}

/// Wall clock backed by `Task.sleep`.
@MainActor
final class SystemLiveActivityClock: LiveActivityClock {
    private final class Work: LiveActivityScheduledWork {
        var task: Task<Void, Never>?
        func cancel() { task?.cancel() }
    }

    var now: Date { Date() }

    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> LiveActivityScheduledWork {
        let work = Work()
        let nanos = Self.nanoseconds(delay)
        work.task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            action()
        }
        return work
    }

    /// Longest delay honoured; anything above it (or non-finite) is clamped
    /// so the conversion to `UInt64` can never trap.
    static let maximumDelay: TimeInterval = 86_400

    static func nanoseconds(_ delay: TimeInterval) -> UInt64 {
        guard delay.isFinite, delay > 0 else { return 0 }
        return UInt64(min(delay, maximumDelay) * 1_000_000_000)
    }
}
