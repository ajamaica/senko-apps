import Foundation

// A console-only `AppLogger` for the SenkoTests module.
//
// The test target compiles a few app sources straight into this module, and two of them
// log through the bare name `AppLogger`:
//   - Agent/ToolExecutionLoopGuard.swift (`ToolLoopDetector`, when it blocks a tool loop)
//   - SenkoStores/Voice/VoiceCorrectionDB.swift (`VoiceCorrectionDB`, when storage fails)
// The app's own logger (Shared/CategoryLogger.swift) also feeds `CrashReporter`, which would
// pull a large part of the app into the test module, so this module declares its own.
//
// Because it shadows the app's type here, tests that need the app's logger write
// `Senko.AppLogger(category:)`.
struct AppLogger {
    let category: String

    init(category: String) {
        self.category = category
    }

    func debug(_ message: String) { write("DEBUG", message) }
    func info(_ message: String) { write("INFO", message) }
    func warning(_ message: String) { write("WARN", message) }
    func error(_ message: String) { write("ERROR", message) }

    private func write(_ level: String, _ message: String) {
        NSLog("[%@] [%@] %@", category, level, message)
    }
}
