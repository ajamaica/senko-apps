import Foundation

/// Spreads deferred formula renders over main-queue turns.
///
/// Rendering hundreds of formulas in one go used to block the main thread for seconds. The
/// scheduler renders at most `batchSize` attachments per main-queue turn and yields between
/// batches with a fresh async dispatch, so touches and scrolling interleave. Attachments are
/// held weakly; one released before its turn is skipped.
final class MathRenderScheduler: @unchecked Sendable {
    static let shared = MathRenderScheduler()

    /// Renders per main-queue turn (about 30 ms of work, under the 50 ms hang threshold).
    static let batchSize = 4

    private struct Entry {
        weak var attachment: MathAttachment?
    }

    // Main-thread state only.
    private var queue: [Entry] = []
    private var head = 0
    private var drainScheduled = false

    private init() {}

    /// Queues `attachment` for `performRender()`. Safe from any thread.
    func enqueue(_ attachment: MathAttachment) {
        let entry = Entry(attachment: attachment)
        if Thread.isMainThread {
            append(entry)
        } else {
            DispatchQueue.main.async { self.append(entry) }
        }
    }

    private func append(_ entry: Entry) {
        queue.append(entry)
        scheduleDrain()
    }

    private func scheduleDrain() {
        guard !drainScheduled else { return }
        drainScheduled = true
        DispatchQueue.main.async { self.drain() }
    }

    private func drain() {
        drainScheduled = false
        var rendered = 0
        while rendered < Self.batchSize, head < queue.count {
            let attachment = queue[head].attachment
            head += 1
            guard let attachment else { continue }
            attachment.performRender()
            rendered += 1
        }
        if head >= queue.count {
            queue.removeAll(keepingCapacity: true)
            head = 0
        } else {
            scheduleDrain()
        }
    }
}
