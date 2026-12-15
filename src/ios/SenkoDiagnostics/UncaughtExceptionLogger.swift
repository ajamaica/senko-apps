import Foundation

/// Logs an uncaught Objective-C exception's name, reason and userInfo while
/// the process can still write, then hands over to whatever handler was
/// installed before. MetricKit delivers the stack on the next launch; this
/// line is what makes the reason visible in the daily log right away.
///
/// There is no signal handler and no stack file: the OS crash reporter and
/// MetricKit own the crash itself.
enum UncaughtExceptionLogger {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) fileprivate static var previous: NSUncaughtExceptionHandler?

    /// Safe to call more than once; only the first call installs, so the
    /// handler can never chain to itself.
    static func install() {
        lock.lock()
        defer { lock.unlock() }
        guard !installed else { return }
        installed = true
        previous = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler(senkoLogUncaughtException)
    }
}

private func senkoLogUncaughtException(_ exception: NSException) {
    NSLog("[UncaughtException] %@: %@ userInfo=%@",
          exception.name.rawValue,
          exception.reason ?? "(no reason)",
          String(describing: exception.userInfo ?? [:]))
    UncaughtExceptionLogger.previous?(exception)
}
