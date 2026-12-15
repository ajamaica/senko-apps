import UIKit

/// The adapters that connect app registries to the run context. This file is
/// the only place in the diagnostics folder that knows those types.
@MainActor
enum RunContextSources {
    static func registerDefaults(on collector: RunContextCollector) {
        collector.register(SessionsSource())
        collector.register(ShellSource())
        collector.register(KeepAliveSource())
        collector.register(BrowserTabsSource())
        collector.register(LastAPISource())
    }
}

@MainActor
private final class SessionsSource: RunContextSource {
    func contribute(to context: inout RunContext) {
        context.activeSessionCount = SessionActivityTracker.shared.activeSessions.count
    }
}

@MainActor
private final class ShellSource: RunContextSource {
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    func contribute(to context: inout RunContext) {
        context.runningShellCommand = ShellCommandRingBuffer.hasRunningCommand
        context.shellCommands = ShellCommandRingBuffer.syncSnapshot.map { entry in
            RunContext.ShellCommand(
                index: entry.index,
                startedAt: Self.clock.string(from: entry.startedAt),
                command: entry.command,
                sessionId: entry.sessionId,
                exitCode: entry.exitCode,
                duration: entry.duration,
                aborted: entry.exitedAt != nil && entry.exitCode == nil ? true : nil
            )
        }
    }
}

@MainActor
private final class KeepAliveSource: RunContextSource {
    func contribute(to context: inout RunContext) {
        let bka = BackgroundKeepAliveManager.shared
        context.bgKeepAliveIntent = bka.isActive
        context.bgTaskGrants = AIChatViewModel.liveBackgroundTaskCount
        context.bgSilentAudioLeg = bka.audioSessionIsActive
        let remaining = UIApplication.shared.backgroundTimeRemaining
        context.bgTaskRemaining = remaining >= Double.greatestFiniteMagnitude / 2 ? -1 : remaining
        context.bkaSilentAudioPlaying = bka.silentAudioIsPlaying
        context.bkaAudioSessionActive = bka.audioSessionIsActive
        context.bkaStopDebouncePending = bka.stopDebouncePending
        context.bkaLastEvent = Self.stamped(bka.lastBKAEvent, at: bka.lastBKAEventAt)
        context.bkaLastLifecycle = Self.stamped(bka.lastLifecycle, at: bka.lastLifecycleAt)
        if bka.lastAudioInterruption == "none" {
            context.bkaAudioInterruption = "none"
        } else {
            let at = bka.lastAudioInterruptionAt.map { RunContext.timestamp($0) } ?? "?"
            context.bkaAudioInterruption = "\(bka.lastAudioInterruption)(\(at))"
        }
    }

    private static func stamped(_ text: String?, at date: Date?) -> String? {
        guard let text else { return nil }
        let at = date.map { RunContext.timestamp($0) } ?? "?"
        return "[\(at)] \(text)"
    }
}

@MainActor
private final class BrowserTabsSource: RunContextSource {
    func contribute(to context: inout RunContext) {
        let registry = BrowserTabPoolRegistry.shared
        context.webViewTotalTabs = registry.totalLiveTabs()
        context.webViewGlobalCap = BrowserTabPoolRegistry.globalTabCap
        context.webViewTabs = registry.allTabSnapshots().map { tab in
            RunContext.WebViewTab(
                sessionId: tab.sessionId,
                tabId: tab.tabId,
                url: tab.url,
                title: tab.title,
                isLoading: tab.isLoading,
                inUse: tab.inUse,
                lastActivityAgo: (tab.lastActivityAgo * 10).rounded() / 10
            )
        }
    }
}

@MainActor
private final class LastAPISource: RunContextSource {
    func contribute(to context: inout RunContext) {
        guard let api = CrashReporter.shared.lastAPI else { return }
        context.lastAPIProvider = api.provider
        context.lastAPIModel = api.model
    }
}
