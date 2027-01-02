import Foundation

struct AppLogger {
    private let category: String

    init(subsystem: String = "com.usesenko.app", category: String) {
        self.category = category
    }

    func debug(_ message: @autoclosure () -> String) {
        #if DEBUG
        NSLog("[%@] [DEBUG] %@", category, message())
        #endif
    }

    func info(_ message: String) { emit(message, level: "INFO") }
    func warning(_ message: String) { emit(message, level: "WARN") }
    func error(_ message: String) { emit(message, level: "ERROR") }

    /// Built once: `DateFormatter.localizedString` makes a formatter for every call, which cost more than the rest
    /// of a log line put together.
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()

    private func emit(_ message: String, level: String) {
        NSLog("[%@] [%@] %@", category, level, message)
        CrashReporter.shared.appendLog("[\(Self.clock.string(from: Date()))] [\(category)] \(message)")
    }
}
