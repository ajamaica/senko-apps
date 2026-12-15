import Foundation
import XCTest
@testable import Senko

/// File-level diagnostics formats (diagnostics spec §2.1–§2.5): the launch
/// marker JSON the next launch reads back, the last-gasp file locations, and
/// the DEBUG tool breadcrumb line and status shapes.
@MainActor
final class DiagnosticsFormatCharacterizationTests: XCTestCase {

    private var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    private let timestamp = #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{4}$"#

    func testFileLocations() {
        XCTAssertEqual(CrashReporter.hangSnapshotURL.path, support.appendingPathComponent("last_hang_snapshot.txt").path)
        XCTAssertEqual(DiagnosticsFiles.legacyCrashStack.path, support.appendingPathComponent("last_crash_stack.txt").path)
        XCTAssertEqual(DiagnosticsFiles.toolBreadcrumb.path, support.appendingPathComponent("last_tool_exec.txt").path)
        XCTAssertEqual(DiagnosticsFiles.containerId, URL(fileURLWithPath: NSHomeDirectory()).lastPathComponent)
    }

    func testLaunchMarkerShapeAndPhaseMerge() throws {
        let url = support.appendingPathComponent("launch_marker")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("the test host did not write a launch marker this run")
        }
        let marker = try XCTUnwrap(CharJSON.object(try Data(contentsOf: url)))
        for key in ["build", "pid", "launchedAt", "lastPhase", "lastPhaseAt", "memoryMB", "memoryFreeMB", "containerId"] {
            XCTAssertNotNil(marker[key], "missing \(key)")
        }
        XCTAssertEqual(marker["pid"] as? Int, Int(getpid()))
        XCTAssertEqual(marker["containerId"] as? String, URL(fileURLWithPath: NSHomeDirectory()).lastPathComponent)
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertEqual(marker["build"] as? String,
                       "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))")
        XCTAssertNotNil((marker["launchedAt"] as? String)?.range(of: timestamp, options: .regularExpression),
                        "\(marker["launchedAt"] ?? "nil")")

        CrashReporter.shared.updateMarkerPhase(phase: "inactive")
        defer { CrashReporter.shared.updateMarkerPhase(phase: "active") }
        let merged = try XCTUnwrap(CharJSON.object(try Data(contentsOf: url)))
        XCTAssertEqual(merged["lastPhase"] as? String, "inactive")
        XCTAssertEqual(merged["launchedAt"] as? String, marker["launchedAt"] as? String, "launch fields are kept")
        XCTAssertNotNil((merged["lastPhaseAt"] as? String)?.range(of: timestamp, options: .regularExpression))
        for key in ["activeSessionCount", "runningShellCommand", "bgKeepAliveIntent", "bgTaskGrants",
                    "bgSilentAudioLeg", "bgTaskRemaining", "bkaSilentAudioPlaying", "bkaAudioSessionActive",
                    "bkaStopDebouncePending", "bkaAudioInterruption", "webViewTotalTabs", "webViewGlobalCap"] {
            XCTAssertNotNil(merged[key], "phase merge is missing \(key)")
        }
    }

    func testToolBreadcrumbLineAndStatus() throws {
        let saved = UserDefaults.standard.object(forKey: "debug.toolExec.breadcrumbEnabled")
        defer { UserDefaults.standard.set(saved, forKey: "debug.toolExec.breadcrumbEnabled") }
        UserDefaults.standard.removeObject(forKey: "debug.toolExec.breadcrumbEnabled")
        XCTAssertTrue(CrashReporter.toolBreadcrumbEnabled, "absent key means ON")

        let url = DiagnosticsFiles.toolBreadcrumb
        try? FileManager.default.removeItem(at: url)
        CrashReporter.writeToolBreadcrumb("STARTING shell_execute char-probe")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertNotNil(text.range(of: #"^\[\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})\] STARTING shell_execute char-probe\n$"#,
                                   options: .regularExpression), text)

        let status = CrashReporter.toolBreadcrumbStatus()
        XCTAssertEqual(status.keys.sorted(), ["enabled", "exists", "maxBytes", "modified", "path", "size"])
        XCTAssertEqual(status["maxBytes"] as? Int, 262_144)
        XCTAssertEqual(status["exists"] as? Bool, true)
        XCTAssertEqual(status["path"] as? String, url.path)

        // Over 256 KiB: truncated to empty before the next line is written.
        try Data(repeating: 0x41, count: 262_145).write(to: url)
        CrashReporter.writeToolBreadcrumb("FINISHED char-probe exit=0")
        let after = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(after.hasSuffix("] FINISHED char-probe exit=0\n"))
        XCTAssertLessThan(after.utf8.count, 200)

        CrashReporter.toolBreadcrumbEnabled = false
        CrashReporter.writeToolBreadcrumb("ignored")
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("ignored"))
    }
}
