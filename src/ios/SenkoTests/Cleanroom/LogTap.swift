import Foundation
@testable import Senko

/// Collects every log line the app gives the crash reporter's ring from the moment it is made until `stop()`,
/// so a test reads its own lines however many other lines the ring keeps or drops.
final class LogTap: @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [String] = []

    init() {
        CrashReporter.shared.setLogTap { [weak self] line in self?.add(line) }
    }

    deinit { CrashReporter.shared.setLogTap(nil) }

    func stop() { CrashReporter.shared.setLogTap(nil) }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return collected
    }

    private func add(_ line: String) {
        lock.lock()
        collected.append(line)
        lock.unlock()
    }
}
