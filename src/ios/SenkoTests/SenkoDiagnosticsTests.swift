import Foundation
import XCTest
@testable import Senko

// MARK: - Previous-run classifier

final class PreviousRunClassifierTests: XCTestCase {
    private let build = "2.0 (500)"
    private let container = "CONTAINER-A"

    private func marker(_ change: (inout RunContext) -> Void = { _ in }) -> RunContext {
        var m = RunContext()
        m.build = build
        m.containerId = container
        m.lastPhase = "active"
        m.memoryMB = 120
        m.memoryFreeMB = 1500
        change(&m)
        return m
    }

    private func classify(_ m: RunContext?) -> PreviousRunOutcome {
        PreviousRunClassifier.classify(marker: m, currentBuild: build, currentContainerId: container)
    }

    func testNoMarker() {
        XCTAssertEqual(classify(nil), .noMarker)
        XCTAssertFalse(PreviousRunOutcome.noMarker.writesReport)
    }

    func testContainerChangeIsInstallNotCrash() {
        let outcome = classify(marker { $0.containerId = "CONTAINER-B" })
        XCTAssertEqual(outcome, .installedOrUpdated)
        XCTAssertFalse(outcome.writesReport)
        XCTAssertFalse(outcome.isForegroundCrash)
    }

    func testBuildChangeIsUpdateEvenInForeground() {
        XCTAssertEqual(classify(marker { $0.build = "2.0 (499)" }), .installedOrUpdated)
    }

    func testMissingContainerIdDoesNotCountAsChanged() {
        XCTAssertEqual(classify(marker { $0.containerId = nil }), .foregroundKilled)
    }

    func testForegroundOutcomes() {
        XCTAssertEqual(classify(marker { $0.runningShellCommand = true; $0.memoryMB = 900 }), .foregroundDuringShell)
        XCTAssertEqual(classify(marker { $0.memoryMB = 350 }), .foregroundHighMemory(mb: 350))
        XCTAssertEqual(classify(marker { $0.memoryMB = 349 }), .foregroundKilled)
        XCTAssertEqual(classify(marker { $0.lastPhase = "inactive" }), .foregroundKilled)
        for outcome in [classify(marker()), classify(marker { $0.memoryMB = 400 })] {
            XCTAssertTrue(outcome.isForegroundCrash)
            XCTAssertTrue(outcome.writesReport)
        }
    }

    func testBackgroundTimeoutOnlyInsideWindow() {
        let bg: (Double) -> PreviousRunOutcome = { remaining in
            self.classify(self.marker { $0.lastPhase = "background"; $0.bgTaskRemaining = remaining })
        }
        XCTAssertEqual(bg(3), .backgroundTaskTimeout(remaining: 3))
        XCTAssertEqual(bg(0), .idleReclaim)
        XCTAssertEqual(bg(5), .idleReclaim)
        XCTAssertEqual(bg(-1), .idleReclaim)
    }

    func testBackgroundMemorySignals() {
        XCTAssertEqual(classify(marker { $0.lastPhase = "background"; $0.memoryMB = 300 }), .backgroundHighMemory(mb: 300))
        XCTAssertEqual(classify(marker { $0.lastPhase = "background"; $0.memoryFreeMB = 499 }), .backgroundSystemPressure(freeMB: 499))
        XCTAssertFalse(classify(marker { $0.lastPhase = "background"; $0.memoryMB = 300 }).isForegroundCrash)
    }

    func testBackgroundWithWorkIsDescriptiveOnly() {
        let outcome = classify(marker {
            $0.lastPhase = "background"
            $0.activeSessionCount = 2
            $0.bgTaskGrants = 1
            $0.bgSilentAudioLeg = true
        })
        guard case .backgroundWithWork(let detail) = outcome else {
            return XCTFail("expected backgroundWithWork, got \(outcome)")
        }
        XCTAssertTrue(detail.contains("2 active sessions"))
        XCTAssertTrue(detail.contains("audio + bgTask×1"))
        XCTAssertTrue(outcome.title.contains("cause undetermined"))
        XCTAssertFalse(outcome.title.localizedCaseInsensitiveContains("jetsam"))
        XCTAssertTrue(outcome.writesReport)
    }

    func testIdleBackgroundReclaimIsNotAReport() {
        let outcome = classify(marker { $0.lastPhase = "background" })
        XCTAssertEqual(outcome, .idleReclaim)
        XCTAssertFalse(outcome.writesReport)
        XCTAssertFalse(outcome.isForegroundCrash)
    }

    func testUnknownPhase() {
        XCTAssertEqual(classify(marker { $0.lastPhase = nil }), .unknown(phase: "none"))
        XCTAssertEqual(classify(marker { $0.lastPhase = "suspended" }), .unknown(phase: "suspended"))
    }

    func testPressureLabels() {
        XCTAssertEqual(PreviousRunClassifier.pressureLabel(freeMB: 199), "critical")
        XCTAssertEqual(PreviousRunClassifier.pressureLabel(freeMB: 200), "warning")
        XCTAssertEqual(PreviousRunClassifier.pressureLabel(freeMB: 499), "warning")
        XCTAssertEqual(PreviousRunClassifier.pressureLabel(freeMB: 500), "normal")
    }
}

// MARK: - Marker decoding

final class RunContextDecodingTests: XCTestCase {
    private func decode(_ json: String) -> RunContext? {
        try? JSONDecoder().decode(RunContext.self, from: Data(json.utf8))
    }

    func testLegacyKeepAliveKeyIsRead() {
        XCTAssertEqual(decode(#"{"bgTaskActive": true}"#)?.bgKeepAliveIntent, true)
        XCTAssertEqual(decode(#"{"bgKeepAliveIntent": false, "bgTaskActive": true}"#)?.bgKeepAliveIntent, false)
    }

    func testWrongTypedFieldsDecodeAsMissing() {
        let m = decode(#"{"lastPhase": "background", "memoryMB": "lots", "pid": 42}"#)
        XCTAssertEqual(m?.lastPhase, "background")
        XCTAssertNil(m?.memoryMB)
        XCTAssertEqual(m?.pid, 42)
    }

    func testRoundTripThroughDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        var m = RunContext()
        m.build = "1 (2)"
        m.lastPhase = "inactive"
        m.lastPhaseAt = RunContext.timestamp(Date(timeIntervalSince1970: 1_800_000_000))
        m.shellCommands = [.init(index: 3, startedAt: "10:00:00", command: "ls", sessionId: "s", exitCode: nil, duration: nil, aborted: true)]
        m.recentLog = ["a", "b"]
        m.save(to: url)
        XCTAssertEqual(RunContext.load(from: url), m)
        XCTAssertEqual(RunContext.load(from: url)?.lastPhaseDate, Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testUnparseableMarkerIsNoMarker() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(RunContext.load(from: url))
    }
}

// MARK: - Crash-loop guard

final class CrashLoopGuardTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "CrashLoopGuardTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testKeyNamesAreStable() {
        XCTAssertEqual(CrashLoopGuard.lastCrashKey, "crashLoop_lastCrashAt")
        XCTAssertEqual(CrashLoopGuard.triggeredKey, "crashLoop_triggered")
    }

    func testTwoForegroundCrashesUnderAMinuteTrip() {
        let guardian = CrashLoopGuard(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        guardian.record(previousRunWasForegroundCrash: true, now: t0)
        XCTAssertFalse(guardian.isTriggered)
        guardian.record(previousRunWasForegroundCrash: true, now: t0.addingTimeInterval(59.9))
        XCTAssertTrue(guardian.isTriggered)
    }

    func testSixtySecondsOrMoreDoesNotTrip() {
        let guardian = CrashLoopGuard(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        guardian.record(previousRunWasForegroundCrash: true, now: t0)
        guardian.record(previousRunWasForegroundCrash: true, now: t0.addingTimeInterval(60))
        XCTAssertFalse(guardian.isTriggered)
        XCTAssertEqual(defaults.double(forKey: CrashLoopGuard.lastCrashKey), t0.addingTimeInterval(60).timeIntervalSince1970)
    }

    func testCleanLaunchResetsBothKeys() {
        let guardian = CrashLoopGuard(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        guardian.record(previousRunWasForegroundCrash: true, now: t0)
        guardian.record(previousRunWasForegroundCrash: true, now: t0.addingTimeInterval(10))
        guardian.record(previousRunWasForegroundCrash: false, now: t0.addingTimeInterval(20))
        XCTAssertFalse(guardian.isTriggered)
        XCTAssertNil(defaults.object(forKey: CrashLoopGuard.lastCrashKey))
        XCTAssertNil(defaults.object(forKey: CrashLoopGuard.triggeredKey))
    }

    func testClearTriggerKeepsTimestampSoTheNextQuickCrashTripsAgain() {
        let guardian = CrashLoopGuard(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        guardian.record(previousRunWasForegroundCrash: true, now: t0)
        guardian.record(previousRunWasForegroundCrash: true, now: t0.addingTimeInterval(5))
        guardian.clearTrigger()
        XCTAssertFalse(guardian.isTriggered)
        XCTAssertNotNil(defaults.object(forKey: CrashLoopGuard.lastCrashKey))
        guardian.record(previousRunWasForegroundCrash: true, now: t0.addingTimeInterval(30))
        XCTAssertTrue(guardian.isTriggered)
    }
}

// MARK: - Report naming and pruning

final class CrashReportStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("crash-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    private func localDate(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int) -> Date {
        DateComponents(calendar: .current, timeZone: .current, year: y, month: mo, day: d, hour: h, minute: mi, second: s).date!
    }

    func testFileNameUsesLocalTimeStamp() {
        let date = localDate(2026, 10, 21, 9, 5, 7)
        XCTAssertEqual(CrashReportStore.fileName(for: date), "crash-20261021-090507.log")
        XCTAssertEqual(CrashReportStore.date(fromFileName: "crash-20261021-090507.log"), date)
        XCTAssertNil(CrashReportStore.date(fromFileName: "senko-2026-10-21.log"))
    }

    func testSameSecondMovesForwardInsteadOfOverwriting() {
        let store = CrashReportStore(directory: directory)
        let date = localDate(2026, 10, 21, 9, 5, 7)
        let first = store.write("one", date: date)
        let second = store.write("two", date: date)
        XCTAssertEqual(first?.lastPathComponent, "crash-20261021-090507.log")
        XCTAssertEqual(second?.lastPathComponent, "crash-20261021-090508.log")
        XCTAssertEqual(try String(contentsOf: first!, encoding: .utf8), "one")
        XCTAssertNotNil(CrashReportStore.date(fromFileName: second!.lastPathComponent))
    }

    func testKeepsTwentyNewestAndLeavesOtherLogsAlone() throws {
        try Data("running".utf8).write(to: directory.appendingPathComponent("senko-2020-01-01.log"))
        let store = CrashReportStore(directory: directory)
        let base = localDate(2026, 10, 1, 12, 0, 0)
        for i in 0..<25 {
            store.write("report \(i)", date: base.addingTimeInterval(TimeInterval(i * 60)))
        }
        let reports = store.reports().map(\.lastPathComponent)
        XCTAssertEqual(reports.count, CrashReportStore.maxReports)
        XCTAssertEqual(reports.first, CrashReportStore.fileName(for: base.addingTimeInterval(5 * 60)))
        XCTAssertEqual(reports.last, CrashReportStore.fileName(for: base.addingTimeInterval(24 * 60)))
        XCTAssertTrue(names().contains("senko-2020-01-01.log"))
    }

    func testLoggingManagerAgesOutReportsByNameAfterFifteenDays() throws {
        let store = CrashReportStore(directory: directory)
        let old = store.write("old", date: Date().addingTimeInterval(-16 * 24 * 3600))!
        let recent = store.write("recent", date: Date().addingTimeInterval(-14 * 24 * 3600))!
        // Fresh mtimes: the decision must come from the date in the name.
        LoggingManager.pruneOldLogs(in: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path))
    }

    func testLoggingManagerTagsReportsAsCrash() throws {
        let logs = LoggingManager.shared.logDirectory
        // Written directly: the store would also prune the host's real reports.
        let url = logs.appendingPathComponent(CrashReportStore.fileName(for: localDate(2001, 1, 1, 0, 0, 0)))
        try Data("tag me".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let entry = LoggingManager.shared.logFiles().first { $0.name == url.lastPathComponent }
        XCTAssertEqual(entry?.type, "crash")
    }
}

// MARK: - Report rendering

final class DiagnosticsReportRenderingTests: XCTestCase {
    func testPreviousRunReportUsesTheDeadRunsContext() {
        var m = RunContext()
        m.build = "2.0 (500)"
        m.lastPhase = "active"
        m.lastPhaseAt = RunContext.timestamp(Date(timeIntervalSince1970: 1_800_000_000))
        m.memoryMB = 410
        m.memoryFreeMB = 150
        m.activeSessionCount = 1
        m.recentLog = ["[10:00:00] [Chat] previous run line"]
        m.shellCommands = [
            .init(index: 1, startedAt: "10:00:01", command: "make", sessionId: "s", exitCode: 0, duration: 2.5, aborted: nil),
            .init(index: 2, startedAt: "10:00:05", command: "sleep 100", sessionId: "s", exitCode: nil, duration: nil, aborted: true),
            .init(index: 3, startedAt: "10:00:06", command: "yes", sessionId: "s", exitCode: nil, duration: nil, aborted: nil),
        ]
        let text = PreviousRunReport.render(
            outcome: .foregroundHighMemory(mb: 410),
            marker: m,
            environment: .init(currentBuild: "9.9 (999)", os: "iOS 27.1.0", device: "iPhone17,1"),
            hangSnapshot: nil,
            now: Date(timeIntervalSince1970: 1_900_000_000)
        )
        XCTAssertTrue(text.hasPrefix("=== Senko Crash Report ==="))
        XCTAssertTrue(text.contains("Date: \(m.lastPhaseAt!)"))
        XCTAssertTrue(text.contains("Build: 2.0 (500)"))
        XCTAssertTrue(text.contains("Pressure: critical"))
        XCTAssertTrue(text.contains("previous run line"))
        XCTAssertTrue(text.contains("01 [10:00:01] +2.5s exit=0 make"))
        XCTAssertTrue(text.contains("02 [10:00:05] ABORTED sleep 100"))
        XCTAssertTrue(text.contains("03 [10:00:06] RUNNING yes"))
        XCTAssertTrue(text.contains("(no active WebViews)"))
        XCTAssertTrue(text.hasSuffix("=== End ===\n"))
    }

    /// Shape of `MXCrashDiagnostic.jsonRepresentation()`.
    private let crashFixture = #"""
    {
      "version": "1.0.0",
      "diagnosticMetaData": {
        "appVersion": "2.0",
        "appBuildVersion": "500",
        "osVersion": "iPhone OS 27.1 (25B5000)",
        "deviceType": "iPhone17,1",
        "platformArchitecture": "arm64e",
        "exceptionType": 1,
        "exceptionCode": 0,
        "signal": 11,
        "terminationReason": "Namespace SIGNAL, Code 11",
        "exceptionReason": {
          "exceptionName": "NSRangeException",
          "composedMessage": "index 3 beyond bounds [0 .. 1]",
          "exceptionType": "ObjectiveC"
        }
      },
      "callStackTree": {
        "callStackPerThread": true,
        "callStacks": [
          {
            "threadAttributed": true,
            "callStackRootFrames": [
              {
                "binaryName": "Senko",
                "binaryUUID": "11111111-2222-3333-4444-555555555555",
                "address": 4295000000,
                "offsetIntoBinaryTextSegment": 32768,
                "sampleCount": 1,
                "subFrames": [
                  {
                    "binaryName": "UIKitCore",
                    "binaryUUID": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
                    "address": 6000000000,
                    "offsetIntoBinaryTextSegment": 4096,
                    "sampleCount": 1
                  }
                ]
              }
            ]
          },
          { "threadAttributed": false, "callStackRootFrames": [] }
        ]
      }
    }
    """#

    func testMetricKitCrashUsesDiagnosticMetadataAndWindow() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(crashFixture.utf8)) as? [String: Any])
        let window = DateInterval(start: Date(timeIntervalSince1970: 1_800_000_000), end: Date(timeIntervalSince1970: 1_800_000_060))
        let rendered = MetricKitReport.render(diagnosticJSON: json, kind: .crash, window: window)

        XCTAssertEqual(rendered.date, window.end)
        XCTAssertEqual(rendered.appBuild, "500")
        XCTAssertTrue(rendered.title.contains("Exception: 1 / Signal: 11"))
        XCTAssertTrue(rendered.text.contains("Build: 2.0 (500)"))
        XCTAssertTrue(rendered.text.contains("OS: iPhone OS 27.1 (25B5000)"))
        XCTAssertTrue(rendered.text.contains("Device: iPhone17,1"))
        XCTAssertTrue(rendered.text.contains("Exception reason: NSRangeException — index 3 beyond bounds [0 .. 1]"))
        XCTAssertTrue(rendered.text.contains("Thread 0 (Crashed):"))
        XCTAssertTrue(rendered.text.contains("Thread 1:"))
        XCTAssertTrue(rendered.text.contains("Senko 0x" + String(4_295_000_000, radix: 16) + " +0x8000 [11111111-2222-3333-4444-555555555555]"))
        XCTAssertTrue(rendered.text.contains("UIKitCore"))
        // Current-run context is never attached.
        XCTAssertFalse(rendered.text.contains("Last Shell Commands"))
        XCTAssertFalse(rendered.text.contains("Log Lines"))
    }

    func testMetricKitHangMarksHungThread() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(crashFixture.utf8)) as? [String: Any])
        let window = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 1)
        let rendered = MetricKitReport.render(diagnosticJSON: json, kind: .hang(durationMs: 2500), window: window)
        XCTAssertTrue(rendered.title.contains("Hang: 2500ms"))
        XCTAssertTrue(rendered.text.contains("Thread 0 (Hung):"))
    }

    func testMergeMatchingRules() {
        let a = DateInterval(start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 2000))
        XCTAssertTrue(CrashReporter.windowsOverlap(a, DateInterval(start: Date(timeIntervalSince1970: 1500), duration: 10), slack: 60))
        XCTAssertTrue(CrashReporter.windowsOverlap(a, DateInterval(start: Date(timeIntervalSince1970: 2050), duration: 10), slack: 60))
        XCTAssertFalse(CrashReporter.windowsOverlap(a, DateInterval(start: Date(timeIntervalSince1970: 2100), duration: 10), slack: 60))
        XCTAssertTrue(CrashReporter.buildMatches(marker: "2.0 (500)", metricKitBuild: "500"))
        XCTAssertFalse(CrashReporter.buildMatches(marker: "2.0 (500)", metricKitBuild: "50"))
        XCTAssertTrue(CrashReporter.buildMatches(marker: nil, metricKitBuild: "500"))
    }

    func testInjectedLibraryScan() {
        let hits = InjectedLibraryScan.matches(
            in: ["/usr/lib/libSystem.B.dylib", "/var/jb/usr/lib/TweakInject.dylib"],
            bundledDylibs: { ["libfoo.dylib"] }
        )
        XCTAssertEqual(hits, ["TweakInject.dylib", "Frameworks/libfoo.dylib"])
        XCTAssertEqual(InjectedLibraryScan.matches(in: ["/usr/lib/libobjc.A.dylib"], bundledDylibs: { ["x.dylib"] }), [])
    }
}
