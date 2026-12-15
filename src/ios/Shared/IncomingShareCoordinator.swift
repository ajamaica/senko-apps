import Foundation
import Combine
import UIKit

final class ShareCoordinator: ObservableObject {
    static let shared = ShareCoordinator()
    @Published var hasPendingShare = false
    @Published private(set) var bufferVersion = 0
    private(set) var heldWhileLocked = false
    private(set) var pendingShareBuffer: PendingShare?
    private var destination: String?
    private var bufferedAt: Date?
    @MainActor private var opening = false

    @MainActor func raisePendingShare() {
        guard !SessionLockStore.shared.refreshedAppLock() else { heldWhileLocked = true; return }
        guard !hasPendingShare, !opening else { return }
        // "Open in Senko": the item goes to its editor, not to a chat.
        if let share = SharedContainerStore.loadPendingShare(), share.action == .open {
            SharedContainerStore.clearPendingShare()
            ShareOpenRouter.open(share, coordinator: self)
            return
        }
        opening = true
        NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            opening = false
            guard !SessionLockStore.shared.refreshedAppLock() else { heldWhileLocked = true; return }
            hasPendingShare = true
        }
    }

    @MainActor func releaseHeldShare() {
        guard heldWhileLocked, !SessionLockStore.shared.refreshedAppLock() else { return }
        heldWhileLocked = false
        raisePendingShare()
    }

    func checkForPendingShare() {
        // "Save to Senko Files" left these while the app was away.
        SavedFilesInbox.drain()
        guard let share = SharedContainerStore.loadPendingShare() else { return }
        if Date().timeIntervalSince(share.timestamp) < 300 {
            Task { @MainActor in raisePendingShare() }
        } else {
            SharedContainerStore.clearPendingShare()
            SharedContainerStore.cleanSharedFiles()
        }
    }

    func storeBuffer(_ share: PendingShare) {
        let now = Date()
        // Only the Senko icon's shares join one another; "Ask Senko" is a message of its own.
        if let previous = pendingShareBuffer, previous.action == nil, share.action == nil {
            var known = Set(previous.items)
            let additions = share.items.filter { known.insert($0).inserted }
            pendingShareBuffer = PendingShare(items: previous.items + additions, timestamp: now)
        } else {
            pendingShareBuffer = share
            destination = nil
        }
        bufferedAt = now
        bufferVersion &+= 1
    }

    func setBufferTarget(_ id: String) {
        if pendingShareBuffer != nil { destination = id }
    }

    func bufferTargets(_ sessionId: String?, draftId: String?) -> Bool {
        guard pendingShareBuffer != nil, let destination else { return true }
        return destination == sessionId || destination == draftId
    }

    func consumeBuffer() -> PendingShare? {
        guard let share = pendingShareBuffer else { return nil }
        let expired = bufferedAt.map { Date().timeIntervalSince($0) >= 300 } ?? false
        discardBuffer()
        guard !expired else {
            SharedContainerStore.cleanSharedFiles()
            Task { @MainActor in
                SenkoPassingNote.show(AppLocalized("Shared content expired. Please share again."),
                                      systemImage: "exclamationmark.circle", duration: .seconds(3))
            }
            return nil
        }
        return share
    }

    func clearBufferIfStale() {
        guard pendingShareBuffer != nil, let bufferedAt, Date().timeIntervalSince(bufferedAt) >= 300 else { return }
        discardBuffer()
        SharedContainerStore.cleanSharedFiles()
    }

    private func discardBuffer() {
        pendingShareBuffer = nil
        bufferedAt = nil
        destination = nil
    }
}
