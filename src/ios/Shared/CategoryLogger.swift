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

    private func emit(_ message: String, level: String) {
        NSLog("[%@] [%@] %@", category, level, message)
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        CrashReporter.shared.appendLog("[\(time)] [\(category)] \(message)")
    }
}
