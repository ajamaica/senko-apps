import UIKit

private let logger = AppLogger(category: "BrowserResourceMonitor")

/// Log-only evidence for `browser_use` actions that never return, mostly ones
/// issued while the app is in the background: was the WebContent process
/// suspended, killed, or is a continuation stranded?
///
/// Every action gets a start and end line with a resource snapshot, a one-shot
/// "stuck" check at 30 s, and periodic samples while anything is in flight.
/// Nothing is stored and nothing is shown in the UI.
@MainActor
final class BrowserResourceMonitor {
    static let shared = BrowserResourceMonitor()

    /// Whether a tab's web view still shows something. A killed WebContent
    /// process leaves the view with no URL and an empty title.
    struct WebContentLiveness: Equatable {
        var hasURL: Bool
        var hasTitle: Bool
        var looksBlank: Bool { !hasURL && !hasTitle }
    }

    /// One resource sample. `appAvailableMB` is this process's jetsam
    /// headroom; WebContent runs in its own process with its own budget,
    /// which the app cannot measure.
    struct Snapshot {
        var appState: String
        var appMemoryMB: Int
        var appAvailableMB: Int
        /// Summed over non-idle threads; 100 is one full core.
        var appCPUPercent: Double
        var thermal: String
        var lowPower: Bool
        /// Only set when backgrounded and finite.
        var backgroundTimeLeft: TimeInterval?

        var logText: String {
            var text = "app_state=\(appState) app_mem=\(appMemoryMB)MB app_avail_mem=\(appAvailableMB)MB "
                + "app_cpu=\(String(format: "%.0f", appCPUPercent))% thermal=\(thermal) low_power=\(lowPower)"
            if let left = backgroundTimeLeft { text += " bg_time_left=\(String(format: "%.1f", left))s" }
            return text
        }
    }

    /// Installed by the tab pool registry so the monitor can probe a tab
    /// without knowing the browser layer.
    var livenessProbe: ((Int) -> WebContentLiveness?)?

    static let stuckAfter: Duration = .seconds(30)
    static let sampleEvery: Duration = .seconds(8)

    private struct InFlight {
        var action: String
        var tabId: Int?
        var startedAt: ContinuousClock.Instant
        var startedInBackground: Bool
        var flaggedStuck = false
        var stuckCheck: Task<Void, Never>?
    }

    private var inFlight: [UUID: InFlight] = [:]
    private var sampler: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    private init() {
        observeLifecycle()
    }

    // MARK: - Actions

    @discardableResult
    func actionWillStart(action: String, url: String?, tabId: Int?) -> UUID {
        let id = UUID()
        let sample = snapshot()
        let background = sample.appState == "background"
        logger.info("[BrowserToolDiag] start action=\(action) tab=\(Self.tab(tabId)) url=\(url ?? "-") \(sample.logText)")
        if background {
            logger.warning("[BrowserToolDiag] backgrounded-dispatch action=\(action) tab=\(Self.tab(tabId))")
        }
        var entry = InFlight(action: action, tabId: tabId, startedAt: .now, startedInBackground: background)
        entry.stuckCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.stuckAfter)
            guard !Task.isCancelled else { return }
            self?.flagStuck(id)
        }
        inFlight[id] = entry
        startSamplingIfNeeded()
        return id
    }

    func actionDidFinish(_ id: UUID, success: Bool, error: String?) {
        guard let entry = inFlight.removeValue(forKey: id) else { return }
        entry.stuckCheck?.cancel()
        let elapsed = Self.milliseconds(since: entry.startedAt)
        var line = "[BrowserToolDiag] end action=\(entry.action) tab=\(Self.tab(entry.tabId)) "
            + "result=\(success ? "ok" : "fail") elapsed_ms=\(elapsed)"
        if entry.startedInBackground { line += " started_in_background=true" }
        if let error { line += " error=\(error)" }
        logger.info(line + " " + snapshot().logText)
        if entry.flaggedStuck {
            logger.warning("[BrowserToolDiag] stuck-recovered action=\(entry.action) tab=\(Self.tab(entry.tabId)) elapsed_ms=\(elapsed)")
        }
        if inFlight.isEmpty {
            sampler?.cancel()
            sampler = nil
        }
    }

    func webContentProcessDidTerminate(tabId: Int?, url: String?) {
        logger.error("[BrowserToolDiag] webcontent-terminated tab=\(Self.tab(tabId)) url=\(url ?? "-") in_flight=\(inFlight.count)")
    }

    private func flagStuck(_ id: UUID) {
        guard var entry = inFlight[id], !entry.flaggedStuck else { return }
        entry.flaggedStuck = true
        inFlight[id] = entry
        let elapsed = Self.milliseconds(since: entry.startedAt)
        logger.warning("[BrowserToolDiag] STUCK action=\(entry.action) tab=\(Self.tab(entry.tabId)) "
            + "elapsed_ms=\(elapsed) started_in_background=\(entry.startedInBackground)")
        guard let tabId = entry.tabId, let probe = livenessProbe, let liveness = probe(tabId) else { return }
        if liveness.looksBlank {
            logger.error("[BrowserToolDiag] webcontent-presumed-dead tab=\(tabId) (blank view under a pending action)")
        } else {
            logger.warning("[BrowserToolDiag] webcontent-alive tab=\(tabId) (suspended, or a continuation was stranded)")
        }
    }

    // MARK: - Sampling

    private func startSamplingIfNeeded() {
        guard sampler == nil else { return }
        sampler = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.sampleEvery)
                guard !Task.isCancelled, let self, !self.inFlight.isEmpty else { return }
                self.logSample()
            }
        }
    }

    private func logSample() {
        let now = ContinuousClock.now
        let items = inFlight.values
            .map { "\($0.action)#\(Self.tab($0.tabId))@\(Int((now - $0.startedAt).components.seconds))s" }
            .sorted()
        logger.info("[BrowserResourceMonitor] in_flight=\(inFlight.count) [\(items.joined(separator: ", "))] \(snapshot().logText)")
    }

    // MARK: - Lifecycle

    private func observeLifecycle() {
        let center = NotificationCenter.default
        let events: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "didEnterBackground"),
            (UIApplication.willEnterForegroundNotification, "willEnterForeground"),
            (UIApplication.didBecomeActiveNotification, "didBecomeActive"),
            (UIApplication.willResignActiveNotification, "willResignActive"),
            (UIApplication.didReceiveMemoryWarningNotification, "memoryWarning"),
        ]
        for (name, label) in events {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    BrowserResourceMonitor.shared.logLifecycle(label)
                }
            })
        }
    }

    private func logLifecycle(_ event: String) {
        let line = "[BrowserResourceMonitor] \(event) in_flight=\(inFlight.count)"
        if event == "didEnterBackground" && !inFlight.isEmpty {
            logger.warning(line)
        } else {
            logger.info(line)
        }
    }

    // MARK: - Snapshot

    func snapshot() -> Snapshot {
        let app = UIApplication.shared
        let state: String
        switch app.applicationState {
        case .active: state = "active"
        case .inactive: state = "inactive"
        case .background: state = "background"
        @unknown default: state = "unknown"
        }
        var left: TimeInterval?
        if app.applicationState == .background, app.backgroundTimeRemaining < 24 * 3600 {
            left = app.backgroundTimeRemaining
        }
        let process = ProcessInfo.processInfo
        return Snapshot(
            appState: state,
            appMemoryMB: ProcessMemory.footprintMB,
            appAvailableMB: ProcessMemory.headroomMB,
            appCPUPercent: Self.processCPUPercent(),
            thermal: Self.thermalName(process.thermalState),
            lowPower: process.isLowPowerModeEnabled,
            backgroundTimeLeft: left
        )
    }

    private static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    private static func processCPUPercent() -> Double {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return 0 }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, threads[index]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var total = 0.0
        for index in 0..<Int(count) {
            var info = thread_basic_info()
            var infoCount = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
                    thread_info(threads[index], thread_flavor_t(THREAD_BASIC_INFO), $0, &infoCount)
                }
            }
            guard kr == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 else { continue }
            total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100
        }
        return total
    }

    // MARK: - Formatting

    private static func tab(_ id: Int?) -> String { id.map(String.init) ?? "-" }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let d = ContinuousClock.now - start
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }
}
