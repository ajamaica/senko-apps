import Foundation
import SwiftUI
import UIKit
import UserNotifications

/// Owns deferred foreground work so a newer phase can invalidate it before any
/// streaming, authentication, or sync effect is applied.
@MainActor final class SceneLifecycle {
    static let shared = SceneLifecycle()
    private let log = AppLogger(category: "Scene lifecycle")
    private(set) var backgroundEntryDate: Date?
    private(set) var foregroundTask: Task<Void, Never>?
    private(set) var shortcutTask: Task<Void, Never>?
    private(set) var syncTask: Task<Void, Never>?
    private var epoch = 0

    func handle(_ phase: ScenePhase, share: ShareCoordinator,
                debugRefresh: @escaping @MainActor () -> Void = {}) {
        epoch += 1
        foregroundTask?.cancel()
        foregroundTask = nil
        shortcutTask?.cancel()
        shortcutTask = nil
        syncTask?.cancel()
        syncTask = nil
        switch phase {
        case .active:
            if let backgroundEntryDate {
                log.info("Foreground after \(Date().timeIntervalSince(backgroundEntryDate)) seconds")
            }
            backgroundEntryDate = nil
            ProviderCredentialCache.shared.invalidateAll()
            ProviderRowCredentialCache.shared.invalidateAll()
            AudioSessionCoordinator.shared.reassertForForeground()
            let current = epoch
            foregroundTask = Task { @MainActor [self] in
                defer { if epoch == current { foregroundTask = nil } }
                await Task.yield()
                guard canRun(current) else { return }
                guard await enterForeground(share: share, debugRefresh: debugRefresh, current: current) else { return }
                shortcutTask = Task { @MainActor [self] in
                    defer { if epoch == current { shortcutTask = nil } }
                    guard canRun(current) else { return }
                    await ShortcutRunTracker.checkPendingOnForeground()
                }
                // These async operations remain outside the synchronous SwiftUI
                // phase callback, and each suspension is followed by a phase check.
                try? await UNUserNotificationCenter.current().setBadgeCount(0)
                guard canRun(current) else { return }
                await WaitScheduler.shared.tick()
                guard canRun(current) else { return }
                await SuggestionScheduler.replan()
            }
            if #available(iOS 17.0, *), SyncV2Bootstrap.isEnabled {
                syncTask = Task { @MainActor [self] in
                    defer { if epoch == current { syncTask = nil } }
                    await Task.yield()
                    guard canRun(current) else { return }
                    await SyncCore.shared.fetchNow(trigger: .foregroundTimer)
                    guard canRun(current) else { return }
                    await SyncCore.shared.sendNow(trigger: .foregroundTimer)
                }
            }
        case .inactive:
            log.info("Inactive; remaining background time: \(Self.remainingTime(UIApplication.shared.backgroundTimeRemaining))")
            CrashReporter.shared.updateMarkerPhase(phase: "inactive")
            ViewModelCache.shared.suspendAllStreamingUI()
        case .background:
            backgroundEntryDate = Date()
            log.info("Background; remaining time: \(Self.remainingTime(UIApplication.shared.backgroundTimeRemaining))")
            CrashReporter.shared.updateMarkerPhase(phase: "background")
            share.clearBufferIfStale()
            BackgroundKeepAliveManager.shared.refreshActiveTaskBadge()
            if #available(iOS 17.0, *) { SkillFilesystemNotifier.shared.drainIfDirtyAsync(reason: "background") }
            ConfigAuditLog.shared.checkpoint()
            let locks = SessionLockStore.shared
            locks.noteSceneBackgrounded()
            IncomingURLGate.shared.wentToBackground()
            if locks.idleTimeoutSeconds < 0 { locks.clearAllUnlocks() }
            if locks.appLockIdleSeconds < 0 { locks.noteAppBackgrounded() }
        @unknown default:
            break
        }
    }

    private func canRun(_ current: Int) -> Bool {
        epoch == current && !Task.isCancelled && UIApplication.shared.applicationState == .active
    }

    private func enterForeground(share: ShareCoordinator, debugRefresh: @MainActor () -> Void, current: Int) async -> Bool {
        ViewModelCache.shared.resumeAllStreamingUI()
        if SessionLockStore.shared.appLockEnabled { SessionLockStore.shared.evaluateAppLock() }
        CrashReporter.shared.onAppLaunch()
        CrashReporter.shared.updateMarkerPhase(phase: "active")
        let interrupted = await ChatStore.shared.interruptedSessionsWithTailDate()
        guard canRun(current) else { return false }
        let running = SessionActivityTracker.shared.activeSessions
        let paused = interrupted.filter { !running.contains($0.key) }
        SessionBadgeStore.shared.repairPollutedPausedStamps(entryDates: paused)
        SessionBadgeStore.shared.reconcileInterruptedSessions(Set(paused.keys), entryDates: paused, trigger: "foreground")
        SandboxKernel.shared.refreshDNS()
        #if DEBUG
        debugRefresh()
        #endif
        BackgroundInterruptionTracker.shared.checkOnForeground()
        share.checkForPendingShare()
        AgentLiveActivityManager.shared.cleanupStaleActivities(source: "SceneLifecycle.foreground")
        AgentLiveActivityManager.shared.dismissFinishedActivityOnForeground()
        if #available(iOS 17.0, *) {
            SkillStore.shared.reload()
            SkillFilesystemNotifier.shared.drainIfDirtyAsync(reason: "foreground")
        }
        FileProviderLifecycle.signal()
        MountedFoldersManager.shared.refreshAllWritability()
        logCredentialPresence()
        return true
    }

    private func logCredentialPresence() {
        let providers = ProviderConfigStore.shared.instances.map { ($0.id, $0.providerType.rawValue) }
        let logger = log
        Task.detached(priority: .utility) {
            for (id, type) in providers {
                let apiKeyPresent = ProviderKeychainHelper.loadAPIKey(instanceId: id) != nil
                let oauthPresent = ProviderKeychainHelper.loadRawOAuthToken(instanceId: id) != nil
                logger.debug("Provider \(id) (\(type)): API key present=\(apiKeyPresent), OAuth record present=\(oauthPresent)")
            }
        }
    }

    static func remainingTime(_ seconds: TimeInterval) -> String {
        seconds > 99_999 ? "unlimited" : String(format: "%.1f seconds", seconds)
    }
}
