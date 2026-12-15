import Foundation
import MetricKit

private let logger = AppLogger(category: "CrashReporter")

/// Entry point for crash and hang diagnostics.
///
/// Per launch it:
/// 1. reads the marker the previous run kept up to date, classifies how that
///    run ended, writes a report for anomalies only, and updates the
///    crash-loop guard;
/// 2. starts this run's marker and refreshes it on every scene-phase change;
/// 3. subscribes to MetricKit, whose crash and hang diagnostics become reports
///    of their own (or are appended to the matching previous-run report).
///
/// Reports live in `Library/Logs/crash-yyyyMMdd-HHmmss.log`, where Settings ›
/// Logs lists them under "Crash reports".
final class CrashReporter: @unchecked Sendable {
    static let shared = CrashReporter()

    /// The DEBUG hang tooling writes its last stacks here; the next launch
    /// folds them into its report and deletes the file.
    static var hangSnapshotURL: URL { DiagnosticsFiles.hangSnapshot }

    static let logRingCapacity = 20

    struct LastAPI: Equatable {
        var provider: String
        var model: String
    }

    /// The foreground report written this launch, kept so the MetricKit crash
    /// diagnostic for the same death can be appended to it.
    private struct PendingMerge {
        var url: URL
        var window: DateInterval
        var build: String?
    }

    private let lock = NSLock()
    private var logRing: [String] = []
    private var api: LastAPI?
    private var evaluated = false
    private var pendingMerge: PendingMerge?

    private let crashLoop = CrashLoopGuard(defaults: .standard)
    private let store = CrashReportStore(directory: DiagnosticsFiles.logsDirectory)

    @MainActor private static var collector: RunContextCollector?
    @MainActor private static var metricKit: MetricKitSubscriber?

    private init() {}

    // MARK: - Launch and lifecycle

    /// Called once the first scene is active. Safe to call again.
    @MainActor
    func onAppLaunch() {
        UncaughtExceptionLogger.install()
        _ = startRunIfNeeded()
        guard Self.metricKit == nil else { return }
        let subscriber = MetricKitSubscriber(store: store) { [weak self] rendered, window in
            self?.mergeIntoForegroundReport(rendered, window: window) ?? false
        }
        Self.metricKit = subscriber
        MXMetricManager.shared.add(subscriber)
    }

    /// Records a scene-phase change (`"active"`, `"inactive"`, `"background"`).
    @MainActor
    func updateMarkerPhase(phase: String) {
        let collector = startRunIfNeeded()
        collector.recordPhase(phase, recentLog: logRingSnapshot())
    }

    /// Evaluates the previous run before anything overwrites its marker, then
    /// starts this run's marker. Whichever lifecycle call comes first does it.
    @MainActor
    private func startRunIfNeeded() -> RunContextCollector {
        if let collector = Self.collector { return collector }
        evaluatePreviousRunIfNeeded()
        let collector = RunContextCollector(markerURL: DiagnosticsFiles.launchMarker)
        RunContextSources.registerDefaults(on: collector)
        collector.beginRun(build: DiagnosticsFiles.currentBuild, containerId: DiagnosticsFiles.containerId)
        Self.collector = collector
        let injected = InjectedLibraryScan.detected
        if !injected.isEmpty {
            logger.warning("Injected libraries detected: \(injected.joined(separator: ", "))")
        }
        return collector
    }

    // MARK: - Crash loop

    /// True when the last two foreground crashes were under a minute apart.
    /// Reading it forces the previous-run evaluation if it hasn't run yet.
    var shouldBypassSessionRestore: Bool {
        evaluatePreviousRunIfNeeded()
        return crashLoop.isTriggered
    }

    /// Called once the recovery destination has been taken. Keeps the crash
    /// timestamp so another quick crash trips the guard again.
    func clearCrashLoopFlag() {
        crashLoop.clearTrigger()
    }

    // MARK: - Context fed by the app

    /// Keeps the newest INFO/WARN/ERROR lines; they are saved in the marker
    /// at each phase change. Callable from any thread.
    func appendLog(_ line: String) {
        lock.lock()
        logRing.append(line)
        if logRing.count > Self.logRingCapacity {
            logRing.removeFirst(logRing.count - Self.logRingCapacity)
        }
        #if DEBUG
        let tap = logTap
        lock.unlock()
        tap?(line)
        #else
        lock.unlock()
        #endif
    }

    #if DEBUG
    /// Tests only: sees every line the ring is given, so a test reads its own lines however many others arrive.
    private var logTap: ((String) -> Void)?

    func setLogTap(_ tap: ((String) -> Void)?) {
        lock.lock()
        logTap = tap
        lock.unlock()
    }
    #endif

    func logRingSnapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return logRing
    }

    func setLastAPI(provider: String, model: String) {
        lock.lock()
        api = LastAPI(provider: provider, model: model)
        lock.unlock()
    }

    var lastAPI: LastAPI? {
        lock.lock()
        defer { lock.unlock() }
        return api
    }

    // MARK: - Previous run

    private func evaluatePreviousRunIfNeeded() {
        lock.lock()
        let alreadyDone = evaluated
        evaluated = true
        lock.unlock()
        guard !alreadyDone else { return }

        let now = Date()
        let fm = FileManager.default
        let marker = RunContext.load(from: DiagnosticsFiles.launchMarker)
        let outcome = PreviousRunClassifier.classify(
            marker: marker,
            currentBuild: DiagnosticsFiles.currentBuild,
            currentContainerId: DiagnosticsFiles.containerId
        )
        crashLoop.record(previousRunWasForegroundCrash: outcome.isForegroundCrash, now: now)

        let hangSnapshot = (try? String(contentsOf: DiagnosticsFiles.hangSnapshot, encoding: .utf8))
        try? fm.removeItem(at: DiagnosticsFiles.hangSnapshot)
        try? fm.removeItem(at: DiagnosticsFiles.legacyCrashStack)

        switch outcome {
        case .noMarker:
            logger.info("Previous run: no marker")
        case .installedOrUpdated:
            logger.info("Previous run: installed/updated, not a crash")
            try? fm.removeItem(at: DiagnosticsFiles.launchMarker)
        case .idleReclaim:
            logger.info("Previous run: \(outcome.title)")
        default:
            guard let marker else { return }
            logger.warning("Previous run: \(outcome.title)")
            let environment = PreviousRunReport.Environment(
                currentBuild: DiagnosticsFiles.currentBuild,
                os: DiagnosticsFiles.osDescription,
                device: DiagnosticsFiles.deviceModel,
                injectedLibraries: InjectedLibraryScan.detected
            )
            let text = PreviousRunReport.render(
                outcome: outcome, marker: marker, environment: environment,
                hangSnapshot: hangSnapshot, now: now
            )
            let reportDate = marker.lastPhaseDate ?? now
            guard let url = store.write(text, date: reportDate), outcome.isForegroundCrash else { return }
            let start = min(reportDate, now)
            lock.lock()
            pendingMerge = PendingMerge(url: url, window: DateInterval(start: start, end: now), build: marker.build)
            lock.unlock()
        }
    }

    /// Appends a MetricKit crash stack to this launch's foreground report when
    /// its time range overlaps the window in which the previous run died.
    private func mergeIntoForegroundReport(_ rendered: MetricKitReport.Rendered, window: DateInterval) -> Bool {
        lock.lock()
        guard let pending = pendingMerge,
              Self.windowsOverlap(pending.window, window, slack: 60),
              Self.buildMatches(marker: pending.build, metricKitBuild: rendered.appBuild)
        else {
            lock.unlock()
            return false
        }
        pendingMerge = nil
        lock.unlock()
        store.append("\n=== Matched MetricKit diagnostic ===\n\(rendered.title)\n\(rendered.stackSection)=== End ===\n", to: pending.url)
        return true
    }

    static func windowsOverlap(_ a: DateInterval, _ b: DateInterval, slack: TimeInterval) -> Bool {
        b.end >= a.start.addingTimeInterval(-slack) && b.start <= a.end.addingTimeInterval(slack)
    }

    /// The marker stores `"<marketing> (<build>)"`; MetricKit reports the
    /// build number alone. Unknown on either side counts as a match.
    static func buildMatches(marker: String?, metricKitBuild: String?) -> Bool {
        guard let marker, let metricKitBuild else { return true }
        return marker.hasSuffix("(\(metricKitBuild))")
    }
}

// MARK: - DEBUG tool-execution breadcrumb

#if DEBUG
extension CrashReporter {
    static let toolBreadcrumbKey = "debug.toolExec.breadcrumbEnabled"
    static let toolBreadcrumbMaxBytes = 256 * 1024
    private static let breadcrumbLock = NSLock()

    /// On unless explicitly switched off.
    static var toolBreadcrumbEnabled: Bool {
        get { UserDefaults.standard.object(forKey: toolBreadcrumbKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: toolBreadcrumbKey) }
    }

    /// Appends `[<ISO-8601>] line` and returns only once it is on disk
    /// (O_SYNC), so it survives a SIGKILL a moment later.
    static func writeToolBreadcrumb(_ line: String) {
        guard toolBreadcrumbEnabled else { return }
        let path = DiagnosticsFiles.toolBreadcrumb.path
        let text = "[\(ISO8601DateFormatter().string(from: Date()))] \(line)\n"
        breadcrumbLock.lock()
        defer { breadcrumbLock.unlock() }
        if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int,
           size > toolBreadcrumbMaxBytes {
            truncate(path, 0)
        }
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_SYNC, 0o644)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw in
                write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
            }
            if written <= 0 { break }
            offset += written
        }
    }

    static func toolBreadcrumbStatus() -> [String: Any] {
        let path = DiagnosticsFiles.toolBreadcrumb.path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let modified = (attributes?[.modificationDate] as? Date).map { ISO8601DateFormatter().string(from: $0) }
        return [
            "enabled": toolBreadcrumbEnabled,
            "path": path,
            "exists": attributes != nil,
            "size": attributes?[.size] as? Int ?? 0,
            "maxBytes": toolBreadcrumbMaxBytes,
            "modified": modified.map { $0 as Any } ?? NSNull(),
        ]
    }
}
#endif
