import Foundation
nonisolated enum MountDeadlineError: Error, Equatable { case timedOut }

/// The lock protects both slots and the selected result. Exactly one result wins;
/// continuations are always resumed after unlocking, including completion before install.
private nonisolated final class MountCompletion<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var continuation: CheckedContinuation<Value, Error>?

    func install(_ continuation: CheckedContinuation<Value, Error>) {
        let selected = lock.withLock { () -> Result<Value, Error>? in
            if let result { return result }
            self.continuation = continuation
            return nil
        }
        if let selected { continuation.resume(with: selected) }
    }

    func finish(_ result: Result<Value, Error>) {
        let waiting = lock.withLock {
            guard self.result == nil else { return nil as CheckedContinuation<Value, Error>? }
            self.result = result
            let waiting = continuation
            continuation = nil
            return waiting
        }
        waiting?.resume(with: result)
    }
}

nonisolated enum MountDeadline {
    typealias Scheduler = @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

    static func schedule(seconds: TimeInterval, action: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds, execute: action)
    }

    /// `start` must enqueue native work and return promptly. Expiry releases the
    /// awaiter, but cannot kill an OS worker blocked inside a FileProvider call.
    static func run<Value: Sendable>(
        seconds: TimeInterval,
        schedule: Scheduler = MountDeadline.schedule,
        start: @Sendable (@escaping @Sendable (Result<Value, Error>) -> Void) -> Void
    ) async throws -> Value {
        let completion = MountCompletion<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                schedule(seconds) { completion.finish(.failure(MountDeadlineError.timedOut)) }
                start { completion.finish($0) }
                completion.install(continuation)
            }
        } onCancel: {
            completion.finish(.failure(CancellationError()))
        }
    }
}
