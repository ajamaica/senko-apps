import Foundation
import Combine
import SwiftUI

@MainActor final class AppPresentationState: ObservableObject {
    struct WebApp: Identifiable {
        let shortcut: WebAppShortcut
        let resolved: WebAppPathResolver.Resolved
        var id: String { shortcut.id }
    }
    @Published var webApp: WebApp?
    /// A Home Screen shortcut whose file is gone: said out loud, or the tap looks like it did nothing.
    @Published var webAppMissing = false
    @Published var docsPrototypeClosed = false
    private var heldWebApp: WebAppShortcut?
    private var heldSearch: String?
    private var unlockTask: Task<Void, Never>?
    /// The lock as presentations see it. Replaced in tests.
    var isLocked: @MainActor () -> Bool = { SessionLockStore.shared.refreshedAppLock() }
    private let log = AppLogger(category: "App presentation")

    func openWebApp(_ shortcut: WebAppShortcut) {
        guard !isLocked() else {
            heldWebApp = shortcut
            return
        }
        do { webApp = WebApp(shortcut: shortcut, resolved: try WebAppPathResolver.resolve(shortcut)) }
        catch {
            log.warning("Web app could not open: \(error.localizedDescription)")
            webAppMissing = true
        }
    }

    @discardableResult
    func openSearch(_ identifier: String) -> Task<Void, Never>? {
        guard !isLocked() else {
            heldSearch = identifier
            return nil
        }
        return Task { @MainActor in
            guard !isLocked() else {
                heldSearch = identifier
                return
            }
            await SenkoSpotlightIndex.shared.open(identifier)
        }
    }

    @discardableResult
    func unlocked(share: ShareCoordinator) -> Task<Void, Never>? {
        guard !isLocked() else { return nil }
        if let unlockTask { return unlockTask }
        let task = Task { @MainActor in
            defer { unlockTask = nil }
            await Task.yield()
            guard !isLocked() else { return }
            if let identifier = heldSearch {
                heldSearch = nil
                await SenkoSpotlightIndex.shared.open(identifier)
            }
            await Task.yield()
            guard !isLocked() else { return }
            IncomingURLGate.shared.unlocked()
            share.releaseHeldShare()
            if let shortcut = heldWebApp {
                heldWebApp = nil
                openWebApp(shortcut)
            }
        }
        unlockTask = task
        return task
    }

    func backupBinding(router: BackupOpenRouter, locks: SessionLockStore) -> Binding<BackupOpenRouter.PendingPackage?> {
        Binding(get: { locks.isLockDueNow ? nil : router.pendingPackage }, set: { package in
            if !locks.isLockDueNow { router.pendingPackage = package }
        })
    }

    func dismissImmersive() {
        webApp = nil
        heldWebApp = nil
    }
}
