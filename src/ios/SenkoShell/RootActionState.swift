import SwiftUI

@MainActor final class RootActionState: ObservableObject {
    @Published var isSelecting = false
    @Published var selectedIds: Set<String> = []
    @Published var forceSyncToast: String?
    @Published var forceSyncInFlight = false
    private let log = AppLogger(category: "Root actions")
    private var toastTask: Task<Void, Never>?

    func receiveShare(_ pending: Bool, navigation: RootNavigationState, share: ShareCoordinator) {
        guard pending else { return }
        guard stagePendingShare(share: share) else { return }
        // "Ask Senko" starts a new chat; the Senko icon adds to the one on screen.
        let asks = share.pendingShareBuffer?.action == .ask
        let current = asks ? nil : navigation.isWideLayout ? navigation.selectedSessionId
            : (navigation.navigationPath.isEmpty ? nil : navigation.currentStackSessionId)
        if let current {
            share.setBufferTarget(current)
        } else {
            let draft = DraftSessionID.make()
            share.setBufferTarget(draft)
            if navigation.isWideLayout { navigation.openSession(draft) }
            else {
                navigation.currentStackSessionId = draft
                navigation.commitNavigationPath(NavigationPath([draft]), animated: false)
            }
        }
    }

    @discardableResult
    func stagePendingShare(share: ShareCoordinator) -> Bool {
        QuickActionWorkflow.shared.resetIfStale(olderThan: 10, reason: "incoming share")
        guard let record = SharedContainerStore.loadPendingShare() else {
            log.info("Share signal without a record; buffer staged=\(share.pendingShareBuffer != nil)")
            share.hasPendingShare = false
            return false
        }
        SharedContainerStore.clearPendingShare()
        share.hasPendingShare = false
        share.storeBuffer(record)
        log.info("Staged share with \(record.items.count) items")
        return true
    }

    func runForceSyncOnSelection(singleSession: String? = nil) {
        guard !forceSyncInFlight else { return }
        let ids = singleSession.map { Set([$0]) } ?? selectedIds
        guard !ids.isEmpty else { return }
        forceSyncInFlight = true
        toastTask?.cancel()
        forceSyncToast = nil
        Task {
            var records = 0
            for id in ids { records += await ChatStore.shared.forceSyncSession(id) }
            if #available(iOS 17.0, *) { SyncCore.shared.scheduleSend(delay: 0.5) }
            if singleSession == nil { isSelecting = false; selectedIds = [] }
            forceSyncInFlight = false
            showToast(SyncToastText.marked(sessions: ids.count, records: records))
        }
    }

    func runForcePullOnSession(_ sessionId: String, refresh: @escaping @MainActor () -> Void) {
        guard !forceSyncInFlight else { return }
        forceSyncInFlight = true
        toastTask?.cancel()
        forceSyncToast = SyncToastText.pulling
        Task {
            let outcome = await ChatStore.shared.forcePullSession(sessionId: sessionId)
            refresh()
            forceSyncInFlight = false
            showToast(SyncToastText.pulled(outcome))
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        forceSyncToast = message
        toastTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 4_000_000_000) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.forceSyncToast = nil
        }
    }

    deinit { toastTask?.cancel() }
}
