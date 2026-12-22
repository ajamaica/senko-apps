import Foundation
import Combine

@MainActor final class LockSettingsActions: ObservableObject {
    @Published private(set) var authenticating = false
    private var appRequest = UUID()
    private var chatRequest = UUID()
    private let store: SessionLockStore
    private let authenticate: @MainActor (String) async -> Bool
    init(store: SessionLockStore = .shared,authenticate: @escaping @MainActor (String) async -> Bool = BiometricAuth.authenticate) {
        self.store = store;self.authenticate = authenticate
    }
    func setAppLock(_ enabled: Bool) async -> Bool {
        if !enabled { appRequest = UUID();store.appLockEnabled = false;replanSuggestions();return false }
        guard !authenticating,!AppLockAuthentication.inFlight else { return store.appLockEnabled }
        authenticating = true;AppLockAuthentication.inFlight = true
        defer { authenticating = false;AppLockAuthentication.inFlight = false }
        appRequest = UUID();let request = appRequest
        guard await authenticate(AppLocalized("Unlock Senko")),appRequest == request else { return store.appLockEnabled }
        store.noteAppUnlock()
        store.appLockEnabled = true
        replanSuggestions()
        return true
    }
    /// Follow-up suggestions quote chats, so none waits while the app is locked.
    private func replanSuggestions() {
        guard store === SessionLockStore.shared else { return }
        Task { await SuggestionScheduler.replan() }
    }
    func setChatLock(_ enabled: Bool) async -> Bool {
        if !enabled { chatRequest = UUID();store.globalEnabled = false;return false }
        guard !authenticating,!AppLockAuthentication.inFlight else { return store.globalEnabled }
        authenticating = true;AppLockAuthentication.inFlight = true
        defer { authenticating = false;AppLockAuthentication.inFlight = false }
        chatRequest = UUID();let request = chatRequest
        guard await authenticate(AppLocalized("Unlock Senko")),chatRequest == request else { return store.globalEnabled }
        store.globalEnabled = true
        return true
    }
    func removeChatLocks() async {
        guard !authenticating,!AppLockAuthentication.inFlight else { return }
        authenticating = true;AppLockAuthentication.inFlight = true
        defer { authenticating = false;AppLockAuthentication.inFlight = false }
        guard await authenticate(AppLocalized("Unlock Senko")) else { return }
        for id in store.lockedSessionIds { store.unlockPermanently(id) }
    }
}
