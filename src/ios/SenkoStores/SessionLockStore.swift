import Combine
import Foundation
import SwiftUI
import UIKit

enum SessionLockDefaultsKey {
    static let enabled = "faceIDProtectionEnabled"
    static let idleSeconds = "faceIDProtectionIdleSeconds"
    static let lockedSessionIds = "faceIDProtectionLockedSessionIds"
    static let appLockEnabled = "faceIDAppLockEnabled"
    static let appLockIdleSeconds = "faceIDAppLockIdleSeconds"
}

struct SessionLockIdleOption: Identifiable, Hashable {
    let seconds: Int
    let labelKey: LocalizedStringKey
    var id: Int { seconds }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.seconds == rhs.seconds }
    func hash(into hasher: inout Hasher) { hasher.combine(seconds) }

    static let allOptions: [SessionLockIdleOption] = [
        .init(seconds: -1, labelKey: "Lock on exit"),
        .init(seconds: 30, labelKey: "30 seconds"),
        .init(seconds: 60, labelKey: "1 minute"),
        .init(seconds: 300, labelKey: "5 minutes"),
        .init(seconds: 600, labelKey: "10 minutes"),
        .init(seconds: 900, labelKey: "15 minutes"),
        .init(seconds: 3600, labelKey: "1 hour"),
        .init(seconds: 0, labelKey: "Never"),
    ]
}

@MainActor
final class SessionLockStore: ObservableObject {
    static let shared = SessionLockStore()
    static let lockOnExitGraceSeconds: TimeInterval = 15
    static var uiTestLock: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "uiTestAppLock")
        #else
        return false
        #endif
    }

    @Published private(set) var lockedSessionIds: Set<String> = []
    @Published private(set) var appIsLocked: Bool
    private(set) var needsEvaluation = true
    var now: () -> Date = { Date() }
    var isForeground: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }

    private let preferences: UserDefaults
    private var sessionGrants: [String: Date] = [:]
    private var appGrant: Date?
    private var exitedAt: Date?
    private var defaultsSubscription: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        preferences = defaults
        appIsLocked = Self.uiTestLock || defaults.bool(forKey: SessionLockDefaultsKey.appLockEnabled)
        if let bytes = defaults.data(forKey: SessionLockDefaultsKey.lockedSessionIds),
           let names = try? JSONDecoder().decode([String].self, from: bytes) {
            lockedSessionIds = Set(names)
        }
        defaultsSubscription = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var globalEnabled: Bool {
        get { preferences.bool(forKey: SessionLockDefaultsKey.enabled) }
        set { preferences.set(newValue, forKey: SessionLockDefaultsKey.enabled) }
    }
    var idleTimeoutSeconds: Int {
        get { preferences.object(forKey: SessionLockDefaultsKey.idleSeconds) as? Int ?? 300 }
        set { preferences.set(newValue, forKey: SessionLockDefaultsKey.idleSeconds) }
    }
    var appLockEnabled: Bool {
        get { preferences.bool(forKey: SessionLockDefaultsKey.appLockEnabled) }
        set { preferences.set(newValue, forKey: SessionLockDefaultsKey.appLockEnabled) }
    }
    var appLockIdleSeconds: Int {
        get { preferences.object(forKey: SessionLockDefaultsKey.appLockIdleSeconds) as? Int ?? -1 }
        set { preferences.set(newValue, forKey: SessionLockDefaultsKey.appLockIdleSeconds) }
    }

    func isLocked(_ id: String) -> Bool { lockedSessionIds.contains(id) }

    func lock(_ id: String) {
        guard !id.isEmpty else { return }
        objectWillChange.send()
        if !lockedSessionIds.contains(id) {
            lockedSessionIds = lockedSessionIds.union([id])
            persistMembership()
        }
        sessionGrants.removeValue(forKey: id)
    }

    func unlockPermanently(_ id: String) {
        objectWillChange.send()
        let removed = lockedSessionIds.remove(id)
        sessionGrants.removeValue(forKey: id)
        if removed != nil { persistMembership() }
    }

    func noteUnlock(_ id: String) {
        guard lockedSessionIds.contains(id) else { return }
        objectWillChange.send()
        sessionGrants[id] = now()
    }

    func isCurrentlyUnlocked(_ id: String) -> Bool {
        guard lockedSessionIds.contains(id) else { return true }
        guard let grant = sessionGrants[id] else { return false }
        let seconds = idleTimeoutSeconds
        return seconds <= 0 || now().timeIntervalSince(grant) < TimeInterval(seconds)
    }

    func isVisuallyLocked(_ id: String) -> Bool {
        if globalEnabled && BiometricAuth.isAvailable {
            return !isCurrentlyUnlocked(id)
        }
        return false
    }

    func clearUnlock(_ id: String) {
        objectWillChange.send()
        sessionGrants.removeValue(forKey: id)
    }

    func clearAllUnlocks() {
        guard !sessionGrants.isEmpty else { return }
        objectWillChange.send()
        sessionGrants.removeAll()
    }

    func evictIdleExpired() {
        let seconds = idleTimeoutSeconds
        guard seconds > 0 else { return }
        let cutoff = now().addingTimeInterval(-TimeInterval(seconds))
        let expired = sessionGrants.filter { $0.value <= cutoff }.map(\.key)
        guard !expired.isEmpty else { return }
        objectWillChange.send()
        for id in expired { sessionGrants.removeValue(forKey: id) }
    }

    func relockIfIdleExpired(_ id: String) {
        guard sessionGrants[id] != nil, !isCurrentlyUnlocked(id) else { return }
        clearUnlock(id)
    }

    func evaluateAppLock() {
        needsEvaluation = false
        guard Self.uiTestLock || appLockEnabled else {
            publishAppLock(false)
            return
        }
        if appGrant != nil {
            if Self.uiTestLock {
                // The explicit test-background callback invalidates its grant.
            } else if appLockIdleSeconds < 0 {
                if let exit = exitedAt, now().timeIntervalSince(exit) >= Self.lockOnExitGraceSeconds {
                    appGrant = nil
                }
                exitedAt = nil
            } else if appLockIdleSeconds > 0, let granted = appGrant,
                      now().timeIntervalSince(granted) >= TimeInterval(appLockIdleSeconds) {
                appGrant = nil
            }
        }
        publishAppLock(appGrant == nil)
    }

    func noteAppUnlock() {
        needsEvaluation = false
        appGrant = now()
        exitedAt = nil
        publishAppLock(false)
    }

    func noteAppBackgrounded() {
        needsEvaluation = true
        if Self.uiTestLock {
            appGrant = nil
        } else if appLockEnabled && appLockIdleSeconds < 0 {
            exitedAt = now()
        }
    }

    func noteSceneBackgrounded() { needsEvaluation = true }

    func refreshedAppLock() -> Bool {
        if needsEvaluation && isForeground() { evaluateAppLock() }
        return isLockDueNow
    }

    var isLockDueNow: Bool {
        if appIsLocked { return true }
        guard needsEvaluation, Self.uiTestLock || appLockEnabled else { return false }
        guard let granted = appGrant else { return true }
        if Self.uiTestLock { return false }
        switch appLockIdleSeconds {
        case ..<0:
            guard let exit = exitedAt else { return false }
            return now().timeIntervalSince(exit) >= Self.lockOnExitGraceSeconds
        case 0: return false
        default: return now().timeIntervalSince(granted) >= TimeInterval(appLockIdleSeconds)
        }
    }

    private func persistMembership() {
        if let bytes = try? JSONEncoder().encode(lockedSessionIds.sorted()) {
            preferences.set(bytes, forKey: SessionLockDefaultsKey.lockedSessionIds)
        }
    }

    private func publishAppLock(_ locked: Bool) {
        if appIsLocked != locked { appIsLocked = locked }
    }
}
