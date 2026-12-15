import Foundation

/// The one serial lane every ordered engine step of an open spreadsheet goes through (Android: the
/// session's mutex): reading the selected cell's source, commits, undo and redo, sheet switches,
/// saves and the final close. A step starts only when the one before it has finished, awaits
/// included, so each sees the revision the last one left and a close can't overtake a save.
///
/// Steps run on the main actor (they only await the engine, whose calls run on the Sheets queue).
/// A step must never wait on the lane itself: that would wait on its own tail.
@MainActor
final class SheetsLane {
    private var tail: Task<Void, Never>?
    /// Steps submitted and not yet finished.
    private(set) var pending = 0

    /// Queues `work` behind every step submitted before it and returns its task.
    @discardableResult
    func submit<T: Sendable>(_ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let previous = tail
        pending += 1
        let task = Task { @MainActor [weak self] in
            await previous?.value
            let result = await work()
            self?.pending -= 1
            return result
        }
        tail = Task { _ = await task.value }
        return task
    }

    /// Runs `work` in the lane and waits for it.
    func run<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        await submit(work).value
    }

    /// Waits until every step submitted so far (and any they submitted) has finished.
    func idle() async {
        while let tail {
            await tail.value
            if self.tail == tail { return }
        }
    }
}
