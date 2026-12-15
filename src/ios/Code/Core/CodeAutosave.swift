import Foundation

/// Saves a while after the last change: `touched` after every command restarts the wait, and `flush` saves at once
/// when something is pending (background, tab close, project close, before a project search). One save runs at a
/// time; a change made while a save runs is saved by the next one. Android twin: code/core/CodeAutosave.kt.
@MainActor
final class CodeAutosave {
    /// Starts a wait of `delay` from now: the deadline is taken when the key comes, not when the timer task runs.
    private let wait: () -> @Sendable () async throws -> Void
    private let save: @MainActor () async throws -> Void
    private var timer: Task<Void, Never>?
    private var pending = false
    private var running: Task<Void, Error>?

    /// The last timed save's failure (a flush throws its own).
    private(set) var lastError: Error?

    convenience init(delay: Duration = .seconds(2), save: @escaping @MainActor () async throws -> Void) {
        self.init(delay: delay, clock: ContinuousClock(), save: save)
    }

    init<C: Clock>(delay: Duration = .seconds(2), clock: C, save: @escaping @MainActor () async throws -> Void)
        where C.Duration == Duration {
        wait = {
            let deadline = clock.now.advanced(by: delay)
            return { try await clock.sleep(until: deadline, tolerance: nil) }
        }
        self.save = save
    }

    var hasPending: Bool { pending }

    /// A change was made: save `delay` after the last one.
    func touched() {
        pending = true
        timer?.cancel()
        let sleep = wait()
        timer = Task { [weak self] in
            do { try await sleep() } catch { return }
            guard let self, !Task.isCancelled else { return }
            do { try await self.flush() } catch { self.lastError = error }
        }
    }

    /// Saves now if anything is pending (and waits for a save already running); `force` saves even with nothing
    /// pending (⌘S, Try again). A save that throws stays pending, so the next flush tries again.
    func flush(force: Bool = false) async throws {
        if force { pending = true }
        timer?.cancel()
        timer = nil
        // Several flushes can wait on one save: each waits until no save runs, so a newer save is never overlapped.
        while let current = running {
            _ = try? await current.value
            if running == current { running = nil }
        }
        guard pending else { return }
        pending = false
        let task = Task { @MainActor in try await save() }
        running = task
        defer { if running == task { running = nil } }
        do {
            try await task.value
            lastError = nil
        } catch {
            pending = true
            throw error
        }
    }
}
