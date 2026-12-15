import Foundation
import Observation

/// Runs autosave work later; injected so tests control time.
@MainActor
protocol DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork
}

@MainActor
protocol DocScheduledWork {
    func cancel()
}

/// The production scheduler: a main-actor task that sleeps, then runs the work.
@MainActor
final class TaskAutosaveScheduler: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork {
        TaskWork(task: Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            if !Task.isCancelled { work() }
        })
    }

    private struct TaskWork: DocScheduledWork {
        let task: Task<Void, Never>
        func cancel() { task.cancel() }
    }
}

/// One open document (design spec §9): WordCraft (the Docs editor's session) edits it and hands over
/// the `.docx` bytes after each change (`externalEdit`); this writes them atomically 1.5 s after the
/// last edit, on Done, on backgrounding and before a rename, and notices when the file changes on
/// disk. Observable, so the editor's title row follows `state`.
/// Android mirror: office/core/DocumentSession.kt.
@MainActor
@Observable
final class DocumentSession {
    enum SaveState: Equatable {
        case saved
        case dirty
        /// The file changed on disk since we last read or wrote it, so a save was
        /// refused; call `keepMine()` or `takeTheirs()`.
        case conflict
        case failed(String)
    }

    enum ExternalChange: Equatable {
        /// The file is as we last read or wrote it.
        case none
        /// It changed on disk and we had no unsaved edits: the editor opens it again.
        case reloaded
        /// It changed on disk while we had unsaved edits; call `keepMine()` or `takeTheirs()`.
        case conflict
    }

    static let autosaveDelay: TimeInterval = 1.5

    private(set) var url: URL
    private(set) var state: SaveState = .saved
    @ObservationIgnored private let scheduler: DocAutosaveScheduler
    @ObservationIgnored private var pending: DocScheduledWork?
    @ObservationIgnored private var knownModified: Date?
    /// The latest bytes WordCraft saved, written by the next save.
    @ObservationIgnored private var externalBytes: Data?
    /// Ask Senko holds the document (OfficeEditorModel.holdForAsk): WordCraft's saves are kept for the next save, but no
    /// autosave is scheduled; the hold's end saves once.
    @ObservationIgnored var holdsAutosave = false {
        didSet { if holdsAutosave { holdAutosave() } }
    }

    init(url: URL, scheduler: DocAutosaveScheduler) {
        self.url = url
        self.scheduler = scheduler
        knownModified = Self.modified(url)
    }

    /// Someone acting for the editor is about to write the file (the agent's edit on WordCraft's
    /// session): no autosave may race that write into a false conflict (D2 review I-2).
    func holdAutosave() {
        pending?.cancel()
        pending = nil
    }

    /// WordCraft couldn't save the edited document. The title row shows the failure, the bytes of the
    /// last good save stay, and Done waits (D2 review I-1).
    func externalSaveFailed(_ message: String) {
        pending?.cancel()
        pending = nil
        state = .failed(message)
    }

    /// WordCraft saved the edited document: write these bytes with the next save (autosave, Done,
    /// backgrounding, rename), with the conflict check. During a conflict the edit is kept but
    /// nothing is scheduled: the conflict stays until `keepMine()` or `takeTheirs()`.
    func externalEdit(_ bytes: Data) {
        externalBytes = bytes
        guard state != .conflict else { return }
        state = .dirty
        pending?.cancel()
        pending = nil
        guard !holdsAutosave else { return }
        pending = scheduler.schedule(after: Self.autosaveDelay) { [weak self] in
            self?.save()
        }
    }

    /// The file was just written with the document's current state by someone acting for the
    /// editor (the agent tool on the editor's session): take it as saved, so the next save isn't a conflict.
    func adoptWrittenFile() {
        externalBytes = nil
        pending?.cancel()
        pending = nil
        knownModified = Self.modified(url)
        state = .saved
    }

    /// Saves now if there is anything to save (call on Done and when the app
    /// goes to the background). A failed save keeps the edits for the next
    /// attempt. If the file changed on disk since we last read or wrote it,
    /// nothing is written and the state becomes `.conflict`.
    @discardableResult
    func save() -> Bool {
        write(overwritingExternalChanges: false)
    }

    private func write(overwritingExternalChanges: Bool) -> Bool {
        pending?.cancel()
        pending = nil
        guard state != .saved else { return true }
        if !overwritingExternalChanges, Self.modified(url) != knownModified {
            state = .conflict
            return false
        }
        guard let externalBytes else {
            state = .saved
            return true
        }
        do {
            // Atomic (a new file), with the document's stable id put back on it (DocsDocumentID).
            try OfficeDocumentID.docs.write(externalBytes, to: url)
            knownModified = Self.modified(url)
            state = .saved
            return true
        } catch {
            state = .failed(error.localizedDescription)
            return false
        }
    }

    /// The editor opens a reloaded file again itself (WordCraft); this only tells it apart.
    func checkForExternalChange() -> ExternalChange {
        let current = Self.modified(url)
        guard current != knownModified else { return .none }
        if state == .saved {
            knownModified = current
            return .reloaded
        }
        pending?.cancel()
        pending = nil
        state = .conflict
        return .conflict
    }

    /// The file changed on disk since we last read or wrote it (another app wrote it). Changes nothing.
    var fileChangedOutside: Bool { Self.modified(url) != knownModified }

    /// The file was renamed (by us): keep editing it at its new place.
    func relocate(to url: URL) {
        self.url = url
        knownModified = Self.modified(url)
    }

    /// Saves before the editor goes away. False when something is left unsaved
    /// (a conflict or a failed write), so the caller can ask the user.
    @discardableResult
    func close() -> Bool {
        state == .conflict ? false : save()
    }

    /// After a conflict: overwrite the file with our edits.
    @discardableResult
    func keepMine() -> Bool {
        state = .dirty
        return write(overwritingExternalChanges: true)
    }

    /// After a conflict: drop our edits and take the file's version (the editor opens it again).
    func takeTheirs() {
        pending?.cancel()
        pending = nil
        externalBytes = nil
        knownModified = Self.modified(url)
        state = .saved
    }

    /// The document is being deleted: drop pending edits so no autosave
    /// recreates the file.
    func discard() {
        pending?.cancel()
        pending = nil
        externalBytes = nil
        state = .saved
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
