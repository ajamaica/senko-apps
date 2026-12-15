import SwiftUI
import UIKit

#if DEBUG
// Reconstructed from the frozen public logging contract. A batch ends when its
// queued main-thread callback executes, independently of the supplied timings.
private final class MarkdownWatchdogBatch: @unchecked Sendable {
    private let lock = NSLock()
    private var sizingMilliseconds = 0.0
    private var updateMilliseconds = 0.0
    private var sizingCalls = 0
    private var updateCalls = 0
    private var messages = Set<UUID>()
    private var flushQueued = false
    private var warned = false

    private func milliseconds(_ value: Double) -> String {
        String(format: "%.0f", value)
    }

    func append(sizing: Bool, elapsed: Double, message: UUID?, length: Int) {
        lock.lock()
        if sizing {
            sizingMilliseconds += elapsed
            sizingCalls += 1
        } else {
            updateMilliseconds += elapsed
            updateCalls += 1
        }
        if let message { messages.insert(message) }
        let total = sizingMilliseconds + updateMilliseconds
        var warning: String?
        if !warned && total >= 2_000 {
            warned = true
            let identifier = message.map { String($0.uuidString.prefix(8)) } ?? "—"
            let trigger = sizing ? "stf" : "upd"
            warning = "[WatchdogProbe][window] 🚨 cumulative=\(milliseconds(total))ms (stf=\(milliseconds(sizingMilliseconds)) upd=\(milliseconds(updateMilliseconds))) sttCalls=\(sizingCalls) updCalls=\(updateCalls) distinctMsgs=\(messages.count) trigger=\(trigger) lastMsgId=\(identifier) lastLen=\(length) — main runloop is heading toward 0x8BADF00D (10s watchdog)"
        }
        let shouldQueue = !flushQueued
        flushQueued = true
        lock.unlock()

        if let warning { SelectableMarkdownView.watchdogProbe.warning(warning) }
        if shouldQueue { DispatchQueue.main.async { self.flush() } }
    }

    private func flush() {
        lock.lock()
        let total = sizingMilliseconds + updateMilliseconds
        let summary: String? = total >= 500
            ? "[WatchdogProbe][hop] cumulative=\(milliseconds(total))ms stf=\(milliseconds(sizingMilliseconds)) upd=\(milliseconds(updateMilliseconds)) stfCalls=\(sizingCalls) updCalls=\(updateCalls) distinctMsgs=\(messages.count)"
            : nil
        sizingMilliseconds = 0
        updateMilliseconds = 0
        sizingCalls = 0
        updateCalls = 0
        messages.removeAll(keepingCapacity: true)
        warned = false
        flushQueued = false
        lock.unlock()
        if let summary { SelectableMarkdownView.watchdogProbe.info(summary) }
    }
}

#endif

extension SelectableMarkdownView {
#if DEBUG
    static let watchdogProbe = AppLogger(category: "WatchdogProbe")
    private static let watchdogBatch = MarkdownWatchdogBatch()

    static func recordSTF(elapsedMs: Double, msgId: UUID?, attrLen: Int) {
        watchdogBatch.append(sizing: true, elapsed: elapsedMs, message: msgId, length: attrLen)
    }

    static func recordUpdateUIView(elapsedMs: Double, attrLen: Int, msgId: UUID?) {
        watchdogBatch.append(sizing: false, elapsed: elapsedMs, message: msgId, length: attrLen)
    }
#endif
}
