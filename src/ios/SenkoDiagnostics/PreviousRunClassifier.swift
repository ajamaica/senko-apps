import Foundation

/// How the previous run ended, worked out from the marker it left behind.
enum PreviousRunOutcome: Equatable {
    /// First launch, or a marker that could not be read.
    case noMarker
    /// A new install or an update replaced the app. Not a crash.
    case installedOrUpdated
    case foregroundDuringShell
    case foregroundHighMemory(mb: Int)
    case foregroundKilled
    case backgroundTaskTimeout(remaining: Double)
    case backgroundHighMemory(mb: Int)
    case backgroundSystemPressure(freeMB: Int)
    /// Killed in the background with work in flight but no memory signal.
    /// The description must not assert a cause.
    case backgroundWithWork(detail: String)
    /// Suspended and reclaimed with nothing running: what iOS does every day.
    case idleReclaim
    case unknown(phase: String)

    /// The process was killed while the user could see it.
    var isForegroundCrash: Bool {
        switch self {
        case .foregroundDuringShell, .foregroundHighMemory, .foregroundKilled: true
        default: false
        }
    }

    /// Only anomalies get a file in "Crash reports"; normal endings are logged.
    var writesReport: Bool {
        switch self {
        case .noMarker, .installedOrUpdated, .idleReclaim: false
        default: true
        }
    }

    var title: String {
        switch self {
        case .noMarker: "No previous run recorded"
        case .installedOrUpdated: "App installed or updated (not a crash)"
        case .foregroundDuringShell: "FOREGROUND CRASH during shell execution"
        case .foregroundHighMemory(let mb): "FOREGROUND CRASH (high memory: \(mb) MB)"
        case .foregroundKilled: "FOREGROUND CRASH (SIGKILL — app was in use)"
        case .backgroundTaskTimeout(let remaining):
            "BACKGROUND TASK TIMEOUT (\(String(format: "%.1f", remaining))s of background time left)"
        case .backgroundHighMemory(let mb): "BACKGROUND JETSAM (high memory: \(mb) MB)"
        case .backgroundSystemPressure(let free): "BACKGROUND JETSAM (system pressure: \(free) MB headroom)"
        case .backgroundWithWork(let detail): "BACKGROUND TERMINATION (\(detail)) — cause undetermined"
        case .idleReclaim: "Background termination (idle app reclaimed — normal)"
        case .unknown(let phase): "UNKNOWN TERMINATION (last phase: \(phase))"
        }
    }
}

/// Applies the previous-run decision table. Pure, so it is unit-tested.
enum PreviousRunClassifier {
    static let foregroundHighMemoryMB = 350
    static let backgroundHighMemoryMB = 300
    static let lowHeadroomMB = 500
    static let criticalHeadroomMB = 200
    static let timeoutWindowSeconds = 5.0

    static func classify(marker: RunContext?, currentBuild: String, currentContainerId: String) -> PreviousRunOutcome {
        guard let marker else { return .noMarker }

        if let previousContainer = marker.containerId, previousContainer != currentContainerId {
            return .installedOrUpdated
        }
        if let previousBuild = marker.build, previousBuild != currentBuild {
            return .installedOrUpdated
        }

        let memory = marker.memoryMB ?? 0
        switch marker.lastPhase {
        case "active", "inactive":
            if marker.runningShellCommand == true { return .foregroundDuringShell }
            if memory >= foregroundHighMemoryMB { return .foregroundHighMemory(mb: memory) }
            return .foregroundKilled

        case "background":
            if let remaining = marker.bgTaskRemaining, remaining > 0, remaining < timeoutWindowSeconds {
                return .backgroundTaskTimeout(remaining: remaining)
            }
            if memory >= backgroundHighMemoryMB { return .backgroundHighMemory(mb: memory) }
            if let free = marker.memoryFreeMB, free < lowHeadroomMB {
                return .backgroundSystemPressure(freeMB: free)
            }
            let shell = marker.runningShellCommand == true
            let sessions = marker.activeSessionCount ?? 0
            if shell || sessions > 0 {
                return .backgroundWithWork(detail: workDescription(marker, shell: shell, sessions: sessions))
            }
            return .idleReclaim

        default:
            return .unknown(phase: marker.lastPhase ?? "none")
        }
    }

    static func pressureLabel(freeMB: Int) -> String {
        if freeMB < criticalHeadroomMB { return "critical" }
        if freeMB < lowHeadroomMB { return "warning" }
        return "normal"
    }

    private static func workDescription(_ marker: RunContext, shell: Bool, sessions: Int) -> String {
        var work: [String] = []
        if shell { work.append("shell command running") }
        if sessions > 0 { work.append("\(sessions) active session\(sessions == 1 ? "" : "s")") }
        var legs: [String] = []
        if marker.bgSilentAudioLeg == true { legs.append("audio") }
        if let grants = marker.bgTaskGrants, grants > 0 { legs.append("bgTask×\(grants)") }
        let legText = legs.isEmpty ? "none recorded" : legs.joined(separator: " + ")
        return "memory not tight; \(work.joined(separator: ", ")); keep-alive legs: \(legText)"
    }
}

/// Crash-loop bookkeeping: two foreground crashes less than a minute apart
/// make the next launch skip session restore.
///
/// The key names are shared with the UI tests, which force
/// `crashLoop_triggered` off through launch arguments.
struct CrashLoopGuard {
    static let lastCrashKey = "crashLoop_lastCrashAt"
    static let triggeredKey = "crashLoop_triggered"
    static let window: TimeInterval = 60

    let defaults: UserDefaults

    var isTriggered: Bool { defaults.bool(forKey: Self.triggeredKey) }

    /// Feeds one launch's verdict on the previous run into the counter.
    func record(previousRunWasForegroundCrash: Bool, now: Date = Date()) {
        guard previousRunWasForegroundCrash else {
            reset()
            return
        }
        let last = defaults.object(forKey: Self.lastCrashKey) as? Double
        if let last, now.timeIntervalSince1970 - last < Self.window {
            defaults.set(true, forKey: Self.triggeredKey)
        } else {
            defaults.removeObject(forKey: Self.triggeredKey)
        }
        defaults.set(now.timeIntervalSince1970, forKey: Self.lastCrashKey)
    }

    func reset() {
        defaults.removeObject(forKey: Self.lastCrashKey)
        defaults.removeObject(forKey: Self.triggeredKey)
    }

    /// Clears only the flag; the timestamp stays so a crash straight after
    /// recovery trips the guard again.
    func clearTrigger() {
        defaults.removeObject(forKey: Self.triggeredKey)
    }
}
