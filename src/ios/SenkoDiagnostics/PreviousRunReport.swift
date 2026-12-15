import Foundation

/// Renders the human-readable report for a previous run that ended badly.
/// Nothing parses this text; it is read in Settings › Logs and shared.
enum PreviousRunReport {
    struct Environment {
        var currentBuild: String
        var os: String
        var device: String
        var injectedLibraries: [String] = []
    }

    static func render(
        outcome: PreviousRunOutcome,
        marker: RunContext,
        environment: Environment,
        hangSnapshot: String?,
        now: Date
    ) -> String {
        var out: [String] = []
        let crashDate = marker.lastPhaseDate ?? now
        out.append("=== Senko Crash Report ===")
        out.append("Date: \(RunContext.timestamp(crashDate))")
        out.append("Type: \(outcome.title)")
        out.append("Build: \(marker.build ?? environment.currentBuild)")
        out.append("OS: \(environment.os)")
        out.append("Device: \(environment.device)")
        if !environment.injectedLibraries.isEmpty {
            out.append("Injected libraries: \(environment.injectedLibraries.joined(separator: ", "))")
        }
        out.append("")

        let since = marker.lastPhaseDate.map { " since \(clock.string(from: $0))" } ?? ""
        out.append("Last Phase: \(marker.lastPhase ?? "unknown")\(since)")
        out.append("Memory: \(marker.memoryMB.map { "\($0) MB" } ?? "unknown")")

        if marker.memoryMB != nil || marker.memoryFreeMB != nil || marker.activeSessionCount != nil {
            out.append("")
            out.append("--- Memory State (at last phase change) ---")
            if let mb = marker.memoryMB { out.append("Footprint: \(mb) MB") }
            if let free = marker.memoryFreeMB {
                out.append("Headroom: \(free) MB")
                out.append("Pressure: \(PreviousRunClassifier.pressureLabel(freeMB: free))")
            }
            if let sessions = marker.activeSessionCount { out.append("Active sessions: \(sessions)") }
            out.append("Shell running: \(yesNo(marker.runningShellCommand))")
            out.append("Keep-alive wanted: \(yesNo(marker.bgKeepAliveIntent))")
            if let grants = marker.bgTaskGrants {
                out.append("Background-task grants: \(grants)\(grants == 0 ? " (no grant held — the system could suspend at will)" : "")")
            }
            out.append("Silent-audio leg: \(yesNo(marker.bgSilentAudioLeg))")
            if let remaining = marker.bgTaskRemaining {
                out.append(remaining < 0
                    ? "Background time left: unlimited (background mode active or app in foreground)"
                    : "Background time left: \(String(format: "%.1f", remaining))s")
            }
            if marker.bkaSilentAudioPlaying != nil {
                out.append("Silent audio playing: \(yesNo(marker.bkaSilentAudioPlaying))")
                out.append("Audio session active: \(yesNo(marker.bkaAudioSessionActive))")
                out.append("Stop debounce pending: \(yesNo(marker.bkaStopDebouncePending))")
            }
            if let event = marker.bkaLastEvent { out.append("Last keep-alive event: \(event)") }
            if let lifecycle = marker.bkaLastLifecycle { out.append("Last lifecycle: \(lifecycle)") }
            if let interruption = marker.bkaAudioInterruption { out.append("Audio interruption: \(interruption)") }
            if let provider = marker.lastAPIProvider {
                out.append("Last API: \(provider) / \(marker.lastAPIModel ?? "?")")
            }
        }

        out.append("")
        out.append("--- Active WebViews (at last phase change) ---")
        let tabs = marker.webViewTabs ?? []
        if tabs.isEmpty {
            out.append("(no active WebViews)")
        } else {
            out.append("Tabs: \(marker.webViewTotalTabs ?? tabs.count) / cap \(marker.webViewGlobalCap.map(String.init) ?? "?")")
            for tab in tabs {
                let status = tab.isLoading ? "⟳ loading" : (tab.url.isEmpty ? "○ idle" : "● loaded")
                var flags = ""
                if tab.inUse { flags += " (in use)" }
                if tab.lastActivityAgo < 5 { flags += " (just active)" }
                let url = tab.url.isEmpty ? "(blank)" : String(tab.url.prefix(80))
                out.append("  [\(tab.sessionId)] tab \(tab.tabId) \(status)\(flags) \(url)")
                out.append("      \(tab.title.isEmpty ? "(untitled)" : tab.title)")
            }
        }

        out.append("")
        out.append("--- Last Shell Commands (before exit) ---")
        let commands = marker.shellCommands ?? []
        if commands.isEmpty {
            out.append("(none recorded)")
        } else {
            for command in commands {
                let status: String
                if let code = command.exitCode {
                    status = "+\(String(format: "%.1f", command.duration ?? 0))s exit=\(code)"
                } else if command.aborted == true {
                    status = "ABORTED"
                } else {
                    status = "RUNNING"
                }
                out.append(String(format: "%02d", command.index) + " [\(command.startedAt)] \(status) \(command.command)")
            }
        }

        let log = marker.recentLog ?? []
        if !log.isEmpty {
            out.append("")
            out.append("--- Last \(log.count) Log Lines (at last phase change) ---")
            out.append(contentsOf: log)
        }

        if let hangSnapshot, !hangSnapshot.isEmpty {
            out.append("")
            out.append("--- Hang Stacks (DEBUG detector, before exit) ---")
            out.append(hangSnapshot)
        }

        out.append("")
        out.append("=== End ===")
        out.append("")
        return out.joined(separator: "\n")
    }

    private static func yesNo(_ value: Bool?) -> String {
        switch value {
        case true?: "yes"
        case false?: "no"
        case nil: "unknown"
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
