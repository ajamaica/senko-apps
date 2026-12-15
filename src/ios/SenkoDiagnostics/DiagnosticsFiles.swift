import Foundation

/// On-disk locations shared by the diagnostics subsystem.
///
/// The names here are contracts with code outside this folder:
/// `LoggingManager` lists and prunes `Library/Logs/crash-*.log`, the DEBUG
/// hang tooling writes `last_hang_snapshot.txt` by name, and the debug RPC
/// reads `last_tool_exec.txt` through `debug.readFile`.
enum DiagnosticsFiles {
    static let launchMarkerName = "launch_marker"
    static let hangSnapshotName = "last_hang_snapshot.txt"
    static let toolBreadcrumbName = "last_tool_exec.txt"
    /// Written by builds that still had a POSIX signal handler. Nothing
    /// writes it any more; launch deletes a leftover copy.
    static let legacyCrashStackName = "last_crash_stack.txt"

    static var applicationSupport: URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var logsDirectory: URL {
        let fm = FileManager.default
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return library.appendingPathComponent("Logs", isDirectory: true)
    }

    static var launchMarker: URL { applicationSupport.appendingPathComponent(launchMarkerName) }
    static var hangSnapshot: URL { applicationSupport.appendingPathComponent(hangSnapshotName) }
    static var toolBreadcrumb: URL { applicationSupport.appendingPathComponent(toolBreadcrumbName) }
    static var legacyCrashStack: URL { applicationSupport.appendingPathComponent(legacyCrashStackName) }

    /// iOS moves the data container on every install or update, so the last
    /// path component of the home directory identifies one installation.
    static var containerId: String {
        URL(fileURLWithPath: NSHomeDirectory()).lastPathComponent
    }

    static var currentBuild: String {
        let info = Bundle.main.infoDictionary
        let marketing = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(marketing) (\(build))"
    }

    static var osDescription: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "iOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// Hardware model identifier such as `iPhone17,1`.
    static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
