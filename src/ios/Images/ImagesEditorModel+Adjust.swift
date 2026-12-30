import Foundation

// MARK: Adjust session

/// Adjust's dials and looks (spec §4): values stay pending, shown through the staged preview, until `commitAdjust`
/// lands them as one History step labelled "Adjust". Every exit that keeps the work commits them first (Done/Apply,
/// another tool, a layer selection or any other command, Add image, Share, close, Ask Senko); Undo clears them and Redo
/// waits. Going to the background, a fold or rotation, and an autosave commit nothing: the values stay pending.
/// Android twin: ImagesEditorModel's Adjust section (ImagesAdjustTests lists the rules).
extension ImagesEditorModel {
    /// Why the dials and looks are off for the active layer (nil: an unlocked pixel layer, they work).
    var adjustBlocked: ImagesAdjustBlock? {
        let layer = snapshot.document?.active
        return ImagesAdjustRules.blocked(kind: layer?.kind, locks: layer?.locks)
    }
    var adjustEligible: Bool { adjustBlocked == nil }
    /// Redo (buttons, menu and ⌘⇧Z): the engine has a step to redo and no Adjust values are pending. Both wait for a
    /// command's changed settings (`formChangeWaits`).
    var canRedoNow: Bool { !formChangeWaits && adjust.redoEnabled(canRedo: snapshot.canRedo) }
    /// Undo: the engine has a step, or Adjust's pending values are there to clear.
    var canUndoNow: Bool { !formChangeWaits && (snapshot.canUndo || adjust.isPending) }
    /// Values pending, or their commit still in flight: an edit has to wait for them to land first.
    var adjustUnsettled: Bool { adjust.isPending || adjustCommit != nil }

    /// A dial moved. `final` is a release (or a tap, a key): above 12 MP only those render. No-op on a blocked layer.
    func setAdjust(_ dial: ImagesAdjustDial, to value: Double, final: Bool) {
        guard adjustEligible else { return }
        changeAdjust { $0.set(dial, to: value) }
        stageAdjust(final: final)
    }
    /// A look picked (None clears it). No-op on a blocked layer.
    func setAdjustLook(_ look: ImagesAdjustLook) {
        guard adjustEligible else { return }
        changeAdjust { $0.setLook(look) }
        stageAdjust(final: true)
    }
    /// The dial the phone's large slider drives. No-op on a blocked layer.
    func setActiveAdjust(_ dial: ImagesAdjustDial) {
        guard adjustEligible else { return }
        changeAdjust { $0.active = dial }
    }
    /// Reset: everything back to neutral, nothing committed.
    func resetAdjust() {
        guard adjust.isPending else { return }
        changeAdjust { $0.reset() }
        stageAdjust(final: true)
    }

    /// Done / Apply, and every exit that keeps the work: the pending values as one "Adjust" step. True when they landed,
    /// or nothing was pending, or they were dropped because their layer can no longer take them. False on failure: the
    /// values are pending again and `error` says why. Runs once however many callers race: a call while one is in flight
    /// waits for it (and then commits anything set since).
    @discardableResult
    func commitAdjust() async -> Bool {
        while let running = adjustCommit {
            guard await running.value else { return false }
        }
        let layer = adjustLayer, values = adjust.values
        // Taken before the first suspension: no other caller can see these values again.
        guard let steps = changeAdjust({ $0.take() }) else { return true }
        let task = Task { await landAdjust(steps, values: values, layer: layer) }
        adjustCommit = task
        return await task.value
    }

    /// Share and export: what the canvas shows is what goes out (Move's open transform, Adjust's pending values).
    func prepareForExport() async -> Bool {
        await commitPending()
        return await commitAdjust()
    }

    /// Undo with values pending: they are cleared (Reset) and History is untouched. False when nothing was pending.
    func undoAdjust() -> Bool {
        guard changeAdjust({ $0.undo() }) else { return false }
        stageAdjust(final: true)
        return true
    }

    /// `receive` took a new revision (or another canvas) while values may be pending. Our own edits commit them before
    /// they run, so pending values here met a change from outside (an agent write, a sync), or were set while our own
    /// work ran. They stay only for the same, still-eligible layer: then, our own work landing keeps them pending
    /// (re-staged on the new pixels) and a change from outside gets them committed on top; otherwise they are dropped.
    func adjustRevisionMoved() {
        guard adjust.isPending else { return }
        guard let layer = adjustLayer, snapshot.document?.activeLayer == layer, adjustEligible else {
            changeAdjust { $0.reset() }
            stageAdjust(final: true)
            return
        }
        if busy {
            stageAdjust(final: true)
        } else {
            Task { await commitAdjust() }
        }
    }

    // MARK: Private

    /// The staged frame shows the pending values (or, with none, the live image). Nothing while Move's transform is
    /// open: its frame is the one shown.
    private func stageAdjust(final: Bool) {
        guard pending == nil else { return }
        guard adjust.isPending else { staged.cancel(); return }
        staged.request(ImagesAdjustRules.steps(adjust.values).map(\.stagedStep), revision: snapshot.version.revision,
                       pixels: snapshot.width * snapshot.height, final: final)
    }

    /// The commit itself (only ever one at a time: `commitAdjust`). Waits for other work, lands the steps at the current
    /// revision, and keeps the staged frame up until the committed snapshot replaces it.
    private func landAdjust(_ steps: [ImagesCommandRequest], values: ImagesAdjustValues, layer: UInt64?) async -> Bool {
        defer { adjustCommit = nil }
        if busy { await waitUntilIdle() }
        // Closed meanwhile: nothing is left to land on.
        guard !isEnded else { return false }
        guard !busy else {
            // Still busy after the wait (an Ask Senko message holding the image): kept pending for the next exit, and
            // said, so the action that waited on it (close, a command, Share) is not dropped silently.
            changeAdjust(layer: layer) { $0.restore(values) }
            stageAdjust(final: true)
            sayStillWorking()
            return false
        }
        // The layer went away or can't take them (an outside change between the take and now): dropped.
        guard let layer, snapshot.document?.activeLayer == layer, adjustEligible else {
            stageAdjust(final: true)
            return true
        }
        error = nil
        busy = true
        defer { finishWork() }
        do {
            receive(try await coordinator.commit(steps, label: ImagesAdjustRules.historyLabel, expected: snapshot.version))
            // Values set while the commit ran stay pending, staged on the new pixels.
            if adjust.isPending { stageAdjust(final: true) }
            return true
        } catch {
            self.error = Self.message(error)
            changeAdjust(layer: layer) { $0.restore(values) }
            stageAdjust(final: true)
            await refresh()
            return false
        }
    }
}
