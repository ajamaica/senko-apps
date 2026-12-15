import Foundation
import SwiftUI

/// Every URL that enters the app ("Open in Senko", a file from Files or AirDrop, a `senko://` link)
/// goes through this one gate, from SwiftUI's `onOpenURL` and from the scene delegate alike (R5b fix
/// round 1, I3). While App Lock is on, the URL is held, and it is routed exactly once after unlock;
/// nothing it opens can show above the lock. The lock is read through
/// `SessionLockStore.refreshedAppLock()`, which evaluates it first right after a return to the
/// foreground, when the stored flag is still the one from before the background spell (fix round 2, N1).
///
/// iOS hands one opening to both paths. A second arrival of the same opening is dropped (fix round 2,
/// N3): for a file, the same URL with the same modification date while the app hasn't left the
/// foreground since (a slow cold launch's two deliveries can be seconds apart; reopening a file
/// means going back to Files, or the file changed); for any other URL, the same URL within
/// `arrivalWindow`.
@MainActor
final class IncomingURLGate {
    static let shared = IncomingURLGate()

    /// Two deliveries of one non-file URL arrive within this many seconds of each other.
    static let arrivalWindow: TimeInterval = 2

    /// The URLs held while the app is locked, in arrival order.
    private(set) var held: [URL] = []
    /// Files that arrived in this foreground spell, by URL and modification date.
    private var fileArrivals: Set<String> = []
    /// Other URLs that arrived lately, with when.
    private var linkArrivals: [String: Date] = [:]

    /// Whether App Lock is on now (evaluated first after a return to the foreground).
    var isLocked: @MainActor () -> Bool = { SessionLockStore.shared.refreshedAppLock() }
    /// Where an admitted URL goes (`route(_:)` in the app; tests record).
    var route: @MainActor (URL) -> Void = { IncomingURLGate.route($0) }
    /// The clock (tests move it).
    var now: @MainActor () -> Date = { Date() }
    /// A file's modification date, part of its arrival's key ("" when it can't be read).
    var stamp: @MainActor (URL) -> String = { IncomingURLGate.modificationStamp($0) }

    /// A URL arrived. Routed now, held while locked, or dropped as the second delivery of one opening.
    func deliver(_ url: URL) {
        guard isNewArrival(url) else { return }
        if isLocked() {
            if !held.contains(url) { held.append(url) }
            return
        }
        route(url)
    }

    /// The app left the foreground: a file opened again after this is a new opening.
    func wentToBackground() {
        fileArrivals = []
    }

    /// App Lock went off: each held URL is routed once, in the order it came.
    func unlocked() {
        guard !isLocked() else { return }
        let urls = held
        held = []
        for url in urls { route(url) }
    }

    private func isNewArrival(_ url: URL) -> Bool {
        if url.isFileURL {
            return fileArrivals.insert(url.standardizedFileURL.absoluteString + "|" + stamp(url)).inserted
        }
        let time = now()
        linkArrivals = linkArrivals.filter { time.timeIntervalSince($0.value) < Self.arrivalWindow }
        let key = url.absoluteString
        guard linkArrivals[key] == nil else { return false }
        linkArrivals[key] = time
        return true
    }

    /// The file's modification date and size, read inside its security scope.
    nonisolated static func modificationStamp(_ url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Read afresh: a URL keeps the resource values it read once.
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try? fresh.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let date = values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
        return "\(date)|\(values?.fileSize ?? -1)"
    }

    /// The app's routes for a URL: a backup package, a spreadsheet (imported into Documents and shown
    /// in Sheets), any other file (the chat's attachment pipeline), else a deep link.
    static func route(_ url: URL) {
        let coordinator = ShareCoordinator.shared
        if BackupOpenRouter.handle(url) { return }
        if OfficeOpenWith.handle(url) { return }
        if ExternalFileImporter.canIngest(url) {
            ExternalFileImporter.ingest(url, into: coordinator)
            return
        }
        DeepLinkRouter.handle(url: url, shareCoordinator: coordinator)
    }
}

/// What lets an editor or Documents show (R5b fix round 2, ruling): while App Lock is on nothing is
/// presented; the last request is held and presented once after unlock. Office's presenter puts every
/// presentation through one of these (one per window): `senko-docs open`, chat links and cards,
/// "Open in Senko" imports and Home › Office.
@MainActor
final class OfficePresentationGate {
    var isLocked: @MainActor () -> Bool = { SessionLockStore.shared.refreshedAppLock() }
    /// Held presentations, by kind: a later request of the same kind replaces the earlier one.
    private(set) var held: [(kind: String, action: @MainActor () -> Void)] = []

    /// Runs `action` now, or, while locked, holds it (replacing a held one of the same `kind`).
    func run(_ kind: String, _ action: @escaping @MainActor () -> Void) {
        guard isLocked() else { return action() }
        held.removeAll { $0.kind == kind }
        held.append((kind, action))
    }

    /// App Lock went off: the held presentations run once, in order.
    func unlocked() {
        guard !isLocked() else { return }
        let actions = held
        held = []
        for item in actions { item.action() }
    }
}

/// Shortcuts actions that send files into a chat (Send Prompt, Quick Task, Follow Up, Retry Run) run
/// in the background and answer the shortcut, so they can't wait for an unlock. While App Lock is on
/// they refuse the files (R5b fix round 2, ruling); Share to Senko holds its share for the unlock
/// (`ShareCoordinator.raisePendingShare`).
enum IntentLockGate {
    struct Locked: LocalizedError {
        var errorDescription: String? {
            AppLocalized("Senko is locked. Open Senko and unlock it, then run the shortcut again to send these files.")
        }
    }

    /// Throws `Locked` when the action carries files and the app is locked now.
    @MainActor
    static func admit(fileCount: Int, isLocked: @MainActor () -> Bool = { SessionLockStore.shared.refreshedAppLock() }) throws {
        guard fileCount > 0, isLocked() else { return }
        throw Locked()
    }
}

extension View {
    /// Runs `gate`'s held presentations once App Lock goes off (one main-actor turn after the
    /// published change, when the stored value reads false).
    func releasesHeldPresentations(_ gate: OfficePresentationGate) -> some View {
        onReceive(SessionLockStore.shared.$appIsLocked) { locked in
            guard !locked else { return }
            Task { @MainActor in gate.unlocked() }
        }
    }
}
