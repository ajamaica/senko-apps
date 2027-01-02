import Darwin
import Foundation
import os

struct AppLogger {
    private let category: String
    private let system: Logger

    init(subsystem: String = "com.usesenko.app", category: String) {
        self.category = category
        system = Logger(subsystem: subsystem, category: category)
    }

    func debug(_ message: @autoclosure () -> String) {
        #if DEBUG
        write(message(), level: "DEBUG", at: Date())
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
        let now = Date()
        write(message, level: level, at: now)
        CrashReporter.shared.appendLog("[\(Self.clock.string(from: now))] [\(category)] \(message)")
    }

    /// A line goes to the system log, and to standard error when something reads it: a terminal, or the pipe or
    /// file it was pointed at (the app's own log capture is such a pipe). `NSLog` does the same and was called
    /// here before, but it finds the image that called it and reads the time zone file again for every line,
    /// and the agent writes a dozen lines for each step of a run.
    ///
    /// The system log has the category apart from the text. Under Xcode it copies each line to standard error
    /// itself, category first, so the line is not written there a second time.
    private func write(_ message: String, level: String, at now: Date) {
        system.log("[\(level, privacy: .public)] \(message, privacy: .public)")
        guard !Self.systemLogCopiesToStandardError, Self.standardErrorIsRead else { return }
        var thread: UInt64 = 0
        pthread_threadid_np(nil, &thread)
        let line = Array("\(Self.stamp.string(from: now)) \(Self.process)[\(Self.pid):\(thread)] [\(category)] [\(level)] \(message)\n".utf8)
        // The whole line in one write, so lines from two threads do not mix.
        var sent = 0
        while sent < line.count {
            let count = line.withUnsafeBytes { Darwin.write(STDERR_FILENO, $0.baseAddress! + sent, $0.count - sent) }
            if count < 0 { if errno == EINTR { continue }; return }
            sent += count
        }
    }

    /// Asked for every line: the log capture points standard error at its pipe, and back, while the app runs.
    private static var standardErrorIsRead: Bool {
        var status = stat()
        guard fstat(STDERR_FILENO, &status) == 0 else { return false }
        switch status.st_mode & S_IFMT {
        case S_IFREG, S_IFIFO, S_IFSOCK: return true
        case S_IFCHR: return isatty(STDERR_FILENO) == 1
        default: return false
        }
    }

    private static let systemLogCopiesToStandardError = getenv("OS_ACTIVITY_DT_MODE") != nil
    private static let process = ProcessInfo.processInfo.processName
    private static let pid = getpid()
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return formatter
    }()
}
