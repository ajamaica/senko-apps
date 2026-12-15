import Foundation

/// An editor's engine undo history as UIKit sees it (Edit › Undo / Redo and ⌘Z / ⇧⌘Z on its key host): `enabled` reads
/// whether `edit.undo` / `edit.redo` can run and `perform` runs them through the host. It never records anything itself,
/// so the window's own undo stack (stale text-field actions) never reaches the editor. Slides' and Photos' key hosts
/// return one from `undoManager`.
final class EngineUndoManager: UndoManager {
    private let enabled: @MainActor (String) -> Bool
    private let perform: @MainActor (String) -> Bool

    init(enabled: @escaping @MainActor (String) -> Bool, perform: @escaping @MainActor (String) -> Bool) {
        self.enabled = enabled
        self.perform = perform
        super.init()
    }

    override var canUndo: Bool { MainActor.assumeIsolated { enabled("edit.undo") } }
    override var canRedo: Bool { MainActor.assumeIsolated { enabled("edit.redo") } }
    override func undo() { MainActor.assumeIsolated { _ = perform("edit.undo") } }
    override func redo() { MainActor.assumeIsolated { _ = perform("edit.redo") } }
}
