import CoreGraphics
import Foundation

/// A title layer: one text layer of a graphic clip (the layer index counts the clip's layers, as the engine does).
struct VideoTitleTarget: Hashable {
    let clip: Int64
    let layer: Int
}

/// One typing session on a title's text (the inline field on the preview or the Title panel's Text field). Each change
/// is sent as `graphics.setText` 0.4 s after the last keystroke and once more when the session ends; the session's first
/// command starts a new "Edit Text" undo step and the rest merge into it, so one session is one undo step (the merge
/// rule: `VideosModel.sendTitleText`).
struct VideoTitleEditing: Equatable {
    let target: VideoTitleTarget
    /// Tells sessions apart (the merge rule, `VideosModel.sendTitleText`).
    let session: Int
    var text: String
    /// What the engine holds or will hold (the session's last `graphics.setText` asked, else the text it started with).
    var sent: String
    /// The field sits on the preview (else the Title panel's Text field types).
    var inline: Bool
    /// A new title: the field opens with its placeholder text selected, so typing replaces it.
    var selectAll = false
    /// The box the field covers (sequence px), kept while the overlays refresh under the typing.
    var quad: [CGPoint] = []
}

// MARK: - Titles (V3): add a title, type it on the preview, the Title panel's commands

extension VideosModel {
    /// Typing is sent this long after the last change.
    static let titleDebounce = 0.4
    /// The Title panel opens in the form host as this pseudo-command (it has no engine command of its own).
    static let titlePanelCommand = VideoCommand(id: "videos.title", label: "Title", supported: true, enabled: true, reason: nil, fields: []) // l10n-ok: an id, never shown
    /// Text layers are `graphic_text` effects; shapes are `graphic_shape`. Both count as layers.
    static let textLayerEffect = "graphic_text"
    static let layerEffects: Set<String> = ["graphic_text", "graphic_shape"]
    /// The inline field never goes below this size, so it stays legible on a small preview.
    static let titleFieldMinimumSize = 12.0

    var titlePanelOpen: Bool { selectedCommand?.id == Self.titlePanelCommand.id }

    /// A text layer (shapes have no text).
    static func isTitle(_ item: VideoOverlayItem) -> Bool { item.isLayer && item.text != nil }

    // MARK: Snapshot

    /// The effect index of `target`'s layer in its clip (nil when the clip or the layer is gone).
    func titleEffectIndex(_ target: VideoTitleTarget) -> Int? {
        let effects = snapshotClip(target.clip)["effects"].array
        let layers = effects.indices.filter { Self.layerEffects.contains(effects[$0]["effect"].text) }
        guard layers.indices.contains(target.layer), effects[layers[target.layer]]["effect"].text == Self.textLayerEffect else { return nil }
        return layers[target.layer]
    }

    /// The layer's parameter `key` as the snapshot holds it (`.null` when it was never set: the engine default applies).
    func titleParam(_ target: VideoTitleTarget, _ key: String) -> VideoJSON {
        guard let index = titleEffectIndex(target) else { return .null }
        return snapshotClip(target.clip)["effects"].array[index]["params"][key]["value"]
    }

    /// The first text layer of a graphic clip (the Clip panel's Title row); nil for any other clip.
    func firstTitle(in clip: VideoJSON) -> VideoTitleTarget? {
        let effects = clip["effects"].array.filter { Self.layerEffects.contains($0["effect"].text) }
        guard let layer = effects.firstIndex(where: { $0["effect"].text == Self.textLayerEffect }) else { return nil }
        return VideoTitleTarget(clip: clip["clip"].int, layer: layer)
    }

    // MARK: Add a title, open the panel

    /// Media ▸ Title: a 5 s title reading "Title" (96 px) at the frame's centre at the playhead; the new layer is selected,
    /// the Title panel opens and the text is typed on the preview, its placeholder selected. A title still being typed is
    /// written first (it keeps its own text and undo step).
    func addTitle() {
        afterSettlingTitle { [weak self] in self?.insertTitle() }
    }

    private func insertTitle() {
        let frame = frameSize, text = AppLocalized("Title (text clip)")
        let params: [String: VideoJSON] = [
            "text": .string(text), "position": .array([.number(Double(frame.width) / 2), .number(Double(frame.height) / 2)]),
            "size": .integer(96), "seconds": .integer(5), "time": snapshot["sequence"]["playhead"]]
        run("graphics.newText", params, onSuccess: { [weak self] in
            guard let self else { return }
            let output = self.snapshot["output"]
            if output["clip"] != .null {
                self.titleAdded(VideoTitleTarget(clip: output["clip"].int, layer: Int(output["layer"].int)), text: text)
                return
            }
            // No reply: the last layer of the clip on top at the playhead, once the overlays are read.
            Task { [weak self] in
                guard let self else { return }
                await self.refreshOverlays()
                if let item = self.overlays.first(where: Self.isTitle), let layer = item.layer {
                    self.titleAdded(VideoTitleTarget(clip: item.clip, layer: layer), text: item.text ?? text)
                }
            }
        })
    }

    private func titleAdded(_ target: VideoTitleTarget, text: String) {
        previewTarget = .layer(clip: target.clip, layer: target.layer)
        previewProperty = .position
        openTitlePanel(target)
        beginTitleTyping(target, text: text, inline: true, selectAll: true)
    }

    /// Opens the Title panel (in the form host) for `target`, which the preview selects too.
    func openTitlePanel(_ target: VideoTitleTarget) {
        titlePanelTarget = target
        if previewTarget?.isShape != true { previewTarget = .layer(clip: target.clip, layer: target.layer) }
        selectedCommand = Self.titlePanelCommand
    }

    // MARK: Typing

    /// What `target` reads as far as the title commands go: the text last sent (or queued) for it while the engine's
    /// refresh has not caught up (a command still queued, or no revision since it was asked), else the snapshot's. A new
    /// session starts from here, never from a stale snapshot or overlay.
    func titleText(_ target: VideoTitleTarget, fallback: String? = nil) -> String {
        if let seed = titleSeeds[target], titleQueue != nil || seed.revision == snapshot["revision"] { return seed.text }
        let param = titleParam(target, "text")
        return param == .null ? fallback ?? "" : param.text
    }

    /// Starts a typing session (ending another one first). `text`: what the caller saw, used only when neither the snapshot
    /// nor a text sent for the layer that has not reached the snapshot yet (`titleText`) knows better.
    func beginTitleTyping(_ target: VideoTitleTarget, text: String, inline: Bool, selectAll: Bool = false) {
        if let editing = titleEditing {
            if editing.target == target { titleEditing?.inline = inline; return }
            endTitleEditing()
        }
        previewEditTask?.cancel(); previewEditTask = nil
        cancelPreviewGesture()
        // The snapshot (or a text still on its way to it) over what the caller read: overlays refresh after the snapshot.
        let seeded = titleSeeds[target] != nil || titleEffectIndex(target) != nil ? titleText(target, fallback: text) : text
        let quad = overlays.first { $0.isLayer && $0.clip == target.clip && $0.layer == target.layer }?.quad ?? []
        titleSessionCount &+= 1
        titleEditing = VideoTitleEditing(target: target, session: titleSessionCount, text: seeded, sent: seeded, inline: inline,
                                         selectAll: selectAll, quad: quad)
    }

    /// A change in the field: kept, and sent once no other change follows within `titleDebounce`.
    func typeTitle(_ text: String) {
        guard titleEditing != nil, titleEditing?.text != text else { return }
        titleEditing?.text = text
        titleEditing?.selectAll = false
        titleDebounceTask?.cancel()
        titleDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.titleDebounce))
            guard let self, !Task.isCancelled else { return }
            self.titleDebounceTask = nil
            self.sendTitleText()
        }
    }

    /// Sends the session's text when the engine does not hold it yet. True when a command went out.
    ///
    /// The merge rule (FilmCraft's `graphics.setText` merge has no key: `merge:true` folds into whatever "Edit Text"
    /// step is on top of the undo stack), decided when the command runs, not when it is queued:
    /// 1. `merge:true` only when this session's own `setText` was applied and nothing changed the project since
    ///    (`titleStep` holds the session and the revision its refresh left). So a session's first send is `merge:false`
    ///    (one session never folds into the one before it), and a send that failed or was dropped never counts.
    /// 2. Any other title command (a Title panel property, the duration, a delete) or any other edit between two sends
    ///    clears that, so the next send is `merge:false` again (the session continues as a new undo step rather than
    ///    folding into the wrong one).
    @discardableResult private func sendTitleText() -> Bool {
        guard let editing = titleEditing, editing.text != editing.sent else { return false }
        titleEditing?.sent = editing.text
        let target = editing.target, session = editing.session, text = editing.text
        titleSeeds[target] = (text: text, revision: snapshot["revision"])
        enqueueTitle { [weak self] in
            guard let self else { return }
            let merge = self.titleStep?.session == session && self.titleStep?.revision == self.snapshot["revision"]
            let params: [String: VideoJSON] = ["clip": .integer(target.clip), "layer": .integer(Int64(target.layer)),
                                               "text": .string(text), "merge": .bool(merge)]
            if let calls = self.previewCalls {
                calls.run([(id: "graphics.setText", params: params)])
                self.titleStep = (session: session, revision: self.snapshot["revision"])
            } else {
                let before = self.snapshot["revision"]
                let work = self.run("graphics.setText", params, onSuccess: { [weak self] in
                    guard let self else { return }
                    self.titleStep = (session: session, revision: self.snapshot["revision"])
                    // The snapshot holds the text now.
                    if self.titleSeeds[target]?.text == text { self.titleSeeds[target] = nil }
                })
                // Refused or failed (the revision did not move): the engine never took this text, so a new session
                // starts from the snapshot's, not from it.
                Task { [weak self] in
                    await work?.value
                    guard let self, self.snapshot["revision"] == before, self.titleSeeds[target]?.text == text else { return }
                    self.titleSeeds[target] = nil
                }
            }
        }
        return true
    }

    /// Ends the session (Return, a tap outside the field, Done, Play, the panel closing): the pending text is sent once;
    /// an empty title deletes its layer (one more undo step). True when a command went out (callers that act next queue
    /// behind it with `afterTitleCommands`).
    @discardableResult func endTitleEditing() -> Bool {
        titleDebounceTask?.cancel(); titleDebounceTask = nil
        guard let editing = titleEditing else { return false }
        if editing.text.isEmpty {
            titleEditing = nil
            if previewTarget == .layer(clip: editing.target.clip, layer: editing.target.layer) { previewTarget = nil }
            if titlePanelTarget == editing.target, titlePanelOpen { selectedCommand = nil; titlePanelTarget = nil }
            titleSeeds[editing.target] = nil
            sendTitleSteps([(id: "graphics.deleteLayer", params: ["clip": .integer(editing.target.clip), "layer": .integer(Int64(editing.target.layer))])])
            return true
        }
        let sent = sendTitleText()
        titleEditing = nil
        return sent
    }

    /// The inline field lost the keyboard (another field took it, the field went away): its session ends.
    func titleFieldBlurred() {
        if titleEditing?.inline == true { endTitleEditing() }
    }

    /// Ends a typing session and writes a Title panel change still waiting (a color pick). True when either sent a
    /// command or title commands are still queued: act after them (`afterTitleCommands`).
    @discardableResult func settleTitle() -> Bool {
        let ended = endTitleEditing()
        let flushed = flushTitleWrite()
        return ended || flushed || (previewCalls == nil && titleQueue != nil)
    }

    /// `action` once the title work is settled: at once when nothing was waiting, else after the title commands land.
    /// Play, Done, Undo, Redo, the Senko banner's Undo and the frame steps go through here.
    func afterSettlingTitle(_ action: @escaping @MainActor () -> Void) {
        if settleTitle() { afterTitleCommands(action) } else { action() }
    }

    /// Runs `action` after the title commands sent so far have landed (at once when none are waiting).
    func afterTitleCommands(_ action: @escaping @MainActor () -> Void) {
        if previewCalls != nil || titleQueue == nil { action(); return }
        enqueueTitle(whenClosed: true, action)
    }

    /// Title commands run one after another in the order they were asked (a later text never lands before an earlier
    /// one), each when the model is free. The test seam records them at once.
    func sendTitleSteps(_ steps: [(id: String, params: [String: VideoJSON])]) {
        guard !steps.isEmpty else { return }
        // Another title command between two sends of a session: the next send opens a new step (rule 2).
        titleStep = nil
        enqueueTitle { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls { calls.run(steps); return }
            if steps.count == 1 { self.run(steps[0].id, steps[0].params) } else { self.runAll(steps) }
        }
    }

    /// A tool's setting, written when its control is let go or its tool closes. It takes its turn among the title commands, so
    /// what is asked for right after it (another tool's edit, Ask Senko, Close) waits for it.
    func writeSetting(_ id: String, _ params: [String: VideoJSON]) {
        settleTitle()
        sendTitleSteps([(id: id, params: params)])
    }

    /// A change that is worked out only when its turn comes (a step of the trim row), in the same turns. Not in a project opened
    /// since: there `work` gets false.
    func takeSettingTurn(_ work: @escaping @MainActor (Bool) -> Void) {
        settleTitle()
        titleStep = nil
        let project = projectGeneration
        enqueueTitle(whenClosed: true) { [weak self] in work(self.map { $0.open && $0.projectGeneration == project } ?? false) }
    }

    /// The title queue: `work` runs after the work queued before it, once the model is free (and the project still open,
    /// unless `whenClosed`). `run` marks the model busy at once, so the next item waits for this one's refresh.
    private func enqueueTitle(whenClosed: Bool = false, _ work: @escaping @MainActor () -> Void) {
        if previewCalls != nil { work(); return }
        let previous = titleQueue
        titleQueue = Task { [weak self] in
            await previous?.value
            while let self, self.busy, self.open { try? await Task.sleep(for: .milliseconds(30)) }
            guard let self, whenClosed || self.open else { return }
            work()
            self.titleQueueDone()
        }
    }

    private func titleQueueDone() {
        // The last task in the chain clears the queue, so later actions run at once again.
        let current = titleQueue
        Task { [weak self] in
            while let self, self.busy, self.open { try? await Task.sleep(for: .milliseconds(30)) }
            guard let self, self.titleQueue == current else { return }
            self.titleQueue = nil
        }
    }

    /// Undo in the header: a typing session ends first (its text is one step), then the step is taken back.
    func undo() { afterSettlingTitle { [weak self] in self?.stepHistory("edit.undo") } }
    /// Redo: the typing's own step clears the redo stack, so the redo runs only while there is still one to take.
    func redo() {
        afterSettlingTitle { [weak self] in
            guard let self, self.snapshot["canRedo"].flag else { return }
            self.stepHistory("edit.redo")
        }
    }
    /// A playhead on the trim row's edge stays on it.
    private func stepHistory(_ id: String) {
        let follows = isOnTrimEdge
        runOrRecord(id) { [weak self] in if follows { self?.showTrimEdge() } }
    }
    /// Previous / next frame: the typing ends before the playhead leaves the title.
    func stepFrame(_ frames: Int64) { afterSettlingTitle { [weak self] in self?.runOrRecord("playhead.step", ["frames": .integer(frames)]) } }
    /// `run`, or the test seam's recorder when one is set (`previewCalls`).
    private func runOrRecord(_ id: String, _ params: [String: VideoJSON] = [:], onSuccess: (@MainActor () -> Void)? = nil) {
        if let calls = previewCalls { calls.run([(id: id, params: params)]); return }
        run(id, params, onSuccess: onSuccess)
    }

    // MARK: Title panel commands

    /// One property of the title layer, one command (one undo step): `graphics.set {props:{key: value}}`.
    func setTitleProp(_ target: VideoTitleTarget, _ key: String, _ value: VideoJSON) {
        sendTitleSteps([(id: "graphics.set", params: [
            "clip": .integer(target.clip), "layer": .integer(Int64(target.layer)), "props": .object([key: value])])])
    }

    /// `setTitleProp` once the changes stop for `titleDebounce` (a color: the system picker changes it continuously).
    /// A different property's change still waiting is written first. Close, Play, Undo and the panel closing write it
    /// at once (`settleTitle`).
    func setTitlePropLater(_ target: VideoTitleTarget, _ key: String, _ value: VideoJSON) {
        if let pending = titlePendingWrite, pending.key != key || pending.target != target { flushTitleWrite() }
        titlePendingWrite?.task.cancel()
        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.titleDebounce))
            guard let self, !Task.isCancelled else { return }
            self.flushTitleWrite()
        }
        titlePendingWrite = (target: target, key: key, value: value, task: task)
    }

    /// Writes the Title panel change still waiting, if any. True when it did.
    @discardableResult func flushTitleWrite() -> Bool {
        guard let pending = titlePendingWrite else { return false }
        titlePendingWrite = nil
        pending.task.cancel()
        setTitleProp(pending.target, pending.key, pending.value)
        return true
    }

    /// The title clip's length, `seconds` long: its end moves (`timeline.trim`, regular), snapped to whole frames.
    func setTitleDuration(_ target: VideoTitleTarget, seconds: Double) {
        let clip = snapshotClip(target.clip)
        let frames = Int64((seconds * Double(nominalFPS)).rounded())
        let delta = (frames - clip["durationFrames"].int) * ticksPerFrame
        guard delta != 0 else { return }
        sendTitleSteps([(id: "timeline.trim", params: [
            "clip": .integer(target.clip), "edge": .string("out"), "mode": .string("regular"), "delta": .integer(delta)])])
    }
}
