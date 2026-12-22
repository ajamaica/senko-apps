import Foundation
import Observation

/// Ask Senko in Videos on the chat engine (spec 2026-11-16 §4.4, §4.6; phase 4 plan Task 3): the open video project as a
/// `ChatEditorHost`. The chat runs the turns; this host offers `senko_videos`, the prompt section, the per-request note
/// (the project, its format, the playhead, the scope line and the clips), and runs each tool call on the project through
/// `VideosModel.askStep`.
///
/// One message is one Undo step: the first mutating action (an edit batch, or the chat's own senko-videos `run` on this
/// project) holds the editor (`VideosModel.holdForAsk`) and marks History (`historyMark`); `endMessage` folds everything
/// since into one "Senko Edit" step (`historySquash`), lets the editor go and sets the panel's Undo, for every outcome.
/// Reads never mark or hold, and playback and the ruler stay live while Senko holds the editor (the playhead they leave
/// commits at the release). Edits go out at the revision Senko last read, so a project changed underneath is refused
/// `stale_revision` and Senko is told to read again (twice, then to stop).
///
/// Another writer: History's `Fingerprint` tells Senko's own steps from anyone else's. When History isn't where Senko's
/// own steps left it, Senko's next edit is refused, nothing is folded at the way out, and the panel's Undo is off. The
/// panel's Undo is guarded by the squash's fingerprint. Android twin: videos/ask/VideosEditorHost.kt.
@MainActor
final class VideosEditorHost: ChatEditorHost {
    /// History's fingerprint (plan 2026-10-21 V5 ruling 1 as amended in Task 1): the push counter, the newest step's label,
    /// and where History stands (`past` and `redo` counts). The serial never moves on an undo, a redo or a jump, and after
    /// two messages the row under the top one is also "Senko Edit": the counts tell those apart, so an undo, redo or jump
    /// since Senko's step turns the panel's Undo off (and, mid-message, reads as another writer). An undo then a redo is the
    /// same History again, and matches again.
    struct Fingerprint: Equatable {
        let serial: Int64
        let last: String?
        let past: Int
        let redo: Int

        init(serial: Int64, last: String?, past: Int = 0, redo: Int = 0) {
            self.serial = serial
            self.last = last
            self.past = past
            self.redo = redo
        }

        init(_ snapshot: VideoJSON) {
            serial = snapshot["history"]["serial"].int
            last = snapshot["history"]["past"].array.last?.text
            past = snapshot["history"]["past"].array.count
            redo = snapshot["history"]["redo"].array.count
        }

        /// History after a batch landed right on this one: a push is one serial, Senko's label, one more step (or the same
        /// count once the limit trims) and no redo; a batch that moved only editor state leaves it as it is.
        func afterBatch(_ next: Fingerprint, pushed: Bool) -> Bool {
            guard pushed else { return next == self }
            return next.serial == serial + 1 && next.last == VideosAsk.editLabel && afterPush(next)
        }

        /// One step of any label pushed right on this one (the chat's senko-videos `run`, labelled by its command).
        func afterPush(_ next: Fingerprint) -> Bool {
            next.serial == serial + 1 && next.redo == 0 && (next.past == past + 1 || next.past == past)
        }
    }

    /// The project this host edits (`VideoProject.id`, its folder's name).
    let projectID: UUID
    /// What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo.
    let state: EditorPanelState
    /// Strong, as ImagesEditorHost's editor: the editor drops its host when it goes away.
    let editor: VideosModel
    /// The chat session this host's panel is attached to: the chat's senko-videos writes are routed here only when they
    /// come from it (`messageHost(for:session:)`).
    var chatSessionID: () -> String? = { nil }
    /// `abandonHold` let the editor go under this host: it never holds the editor again.
    private(set) var detached = false
    /// What the chip says the next message is about; nil: no chip, the whole sequence. Removing it deselects nothing.
    private(set) var scope: VideosAskScope?
    /// What the editor's selection asked for when the chip last followed it (`followSelection`).
    private var followed: VideosAskScope = .sequence

    /// The project's name when the host was made, for when the editor no longer shows it.
    private var openedName: String

    // Per message.
    /// A user message is running (between `beginMessage` and `endMessage`): the chat's senko-videos writes to this project
    /// come through the host (`messageHost`).
    private var inMessage = false
    /// This host holds the editor (`holdForAsk`) for the running message.
    private(set) var holding = false
    /// `historyMark` was sent for this message.
    private var marked = false
    /// History's fingerprint at the mark, then after each of Senko's own steps: what History must still show for Senko's
    /// steps to be the only ones since the mark.
    private var expected: Fingerprint?
    /// History steps Senko pushed since the mark (a batch that moved only editor state pushes none).
    private var ownSteps = 0
    /// Another writer's step landed while Senko held the mark: nothing is folded at the way out.
    private var foreign = false
    /// This message pushed a step of Senko's.
    private var changed = false
    private(set) var staleRefusals = 0
    /// The clips this message's batches start with (`VideosAsk.batchSelection`), as the selection was when it began.
    private var selection: [Int64]?
    /// The previous Undo, while the lock is held but nothing has landed yet: a way out with nothing of Senko's puts it back.
    private var undoBeforeHold: (after: Fingerprint?, changed: Bool)?
    /// The host's work in order: every tool call, senko-videos write, message start and message end runs after the one
    /// before (the chat runs a turn's tool calls in parallel).
    private var tail: Task<Void, Never>?

    // Across messages.
    /// The revision Senko last read (or its own last change answered); its steps go out at it.
    private var seen: UInt64?
    /// History's fingerprint at `seen`. A later revision with the same History moved only view state (a playhead the
    /// release committed, a selection): Senko's read still holds, and `seen` catches up (`catchUp`).
    private var seenHistory: Fingerprint?
    /// History's fingerprint after the latest squash: the panel's Undo works while History is still there.
    private(set) var fingerprintAfter: Fingerprint?
    /// The latest message that held the editor changed the project: the panel's Undo row shows.
    private var messageChanged = false

    #if DEBUG
    /// Tests: `historyMark` and `holdForAsk` calls this host made, and the batches it sent to the engine.
    private(set) var marks = 0
    private(set) var holds = 0
    private(set) var batchesSent = 0
    #endif

    static var changedSinceMessage: String { AppLocalized("The video changed since, so Undo is off.") }

    /// Nil when `editor` has no project open: the host is for the project open now. `scope`: the chip for the first
    /// message (a context-bar or menu target; `.sequence` or nil is no chip).
    init?(editor: VideosModel, scope: VideosAskScope?) {
        guard editor.open, let id = editor.projectID else { return nil }
        self.editor = editor
        projectID = id
        openedName = editor.projectTitle
        state = EditorPanelState()
        state.onRemoveChip = { [weak self] in self?.setScope(nil) }
        state.onUndo = { [weak self] in
            guard let self else { return }
            Task { await self.undo() }
        }
        Self.register(self)
        setScope(scope)
        observeProject()
    }

    /// The chip for the next message: a title, a clip, the in/out range; nil or `.sequence` is the whole sequence (no chip).
    func setScope(_ scope: VideosAskScope?) {
        followed = selectedScope
        self.scope = scope == .sequence ? nil : scope
        let rate = VideosAsk.nominalRate(editor.snapshot)
        state.chip = self.scope.map { EditorPanelChip(label: Self.chipLabel($0, rate: rate)) }
        updateContext()
    }

    /// What the editor's selection asks for now: a title, clips, the in/out range or the whole sequence.
    private var selectedScope: VideosAskScope {
        showsProject ? VideosAsk.scope(snapshot: editor.snapshot, previewTarget: editor.previewTarget, chipOn: true) : .sequence
    }

    /// A selection made, changed or dropped while the panel is open goes on the chip, so the next message works on it. The
    /// chip the user removed stays off until they select again; a running message keeps the chip it was sent with.
    private func followSelection() {
        guard !inMessage, !holding, showsProject else { return }
        let now = selectedScope
        // The same target under a new name (a title typed on) only renames its chip.
        if !now.isSameTarget(as: followed) || (now != followed && scope?.isSameTarget(as: now) == true) { setScope(now) }
    }

    /// The chip's text: "Title · Hello", "Clip · beach.mov", "Clip · beach.mov +2", "In–Out · 0:01–0:03", "Whole sequence".
    static func chipLabel(_ scope: VideosAskScope, rate: Int64) -> String {
        switch scope {
        case .title(_, let text): return String(format: AppLocalized("Title · %@"), VideosAsk.title(text))
        case .clip(_, let name): return String(format: AppLocalized("Clip · %@"), VideosAsk.name(name))
        case .clips(let clips):
            let first = clips.first.map { VideosAsk.name($0.name) } ?? ""
            return String(format: AppLocalized("Clip · %@"), "\(first) +\(clips.count - 1)") // l10n-ok: a count
        case .range(let start, let end):
            func time(_ frame: Int64) -> String {
                let seconds = rate > 0 ? frame / rate : 0
                return "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)" // l10n-ok: a duration
            }
            return String(format: AppLocalized("In–Out · %@"), time(start) + "–" + time(end)) // l10n-ok: a range
        case .sequence: return AppLocalized("Whole sequence")
        }
    }

    /// The panel's Undo: one `edit.undo` that takes the latest message back, while History is still where the squash left
    /// it (a selection or a playhead move since doesn't count) and nothing else runs.
    var canUndo: Bool {
        guard messageChanged, !holding, let fingerprintAfter, showsProject else { return false }
        return Fingerprint(editor.snapshot) == fingerprintAfter && !editor.busy && editor.snapshot["canUndo"].flag
    }

    /// The editor's snapshot may be behind the engine (another writer, unseen yet), so History is read first and the undo
    /// goes out at that read's revision: a step that landed since refuses it, and Undo turns off. A title being typed is
    /// the user's own newer edit: it is written instead, and Undo then turns off.
    func undo() async {
        guard canUndo, let after = fingerprintAfter else { updateUndo(); return }
        if editor.settleTitle() { return }
        editor.cancelPreviewGesture()
        let worker = editor.worker
        var undone = false
        await editor.perform(edits: true) { [editor] in
            let latest = try await worker.inspect()
            guard Fingerprint(latest) == after else {
                editor.snapshot = latest
                try await editor.update()
                return
            }
            do {
                editor.snapshot = try await worker.execute("edit.undo", [:], expected: UInt64(clamping: latest["revision"].int))
                undone = true
            } catch where Self.isStale(error) {
                editor.snapshot = try await worker.inspect()
            }
            try await editor.update()
        }?.value
        if undone {
            fingerprintAfter = nil
            messageChanged = false
        }
        updateUndo()
    }

    /// Waits until the last queued call, start and end have run (the squash and the release included).
    func settled() async { await tail?.value }

    /// Runs `work` after everything queued before it.
    private func enqueue<T: Sendable>(_ work: @escaping @MainActor (VideosEditorHost) async -> T) -> Task<T, Never> {
        let previous = tail
        let task = Task { @MainActor [self] in
            await previous?.value
            return await work(self)
        }
        tail = Task { _ = await task.value }
        return task
    }

    // MARK: The chat's senko-videos on this project

    private final class Attached {
        weak var host: VideosEditorHost?
        init(host: VideosEditorHost) { self.host = host }
    }
    /// The live hosts on each project, oldest first. A host is added when it is made and dropped when it goes away.
    private static var attached: [UUID: [Attached]] = [:]

    private static func register(_ host: VideosEditorHost) {
        attached[host.projectID] = (attached[host.projectID] ?? []).filter { $0.host != nil } + [Attached(host: host)]
    }

    deinit {
        // Weak references to this host already read nil: the prune drops its entry (and any other dead one).
        let id = projectID
        Task { @MainActor in Self.prune(id) }
    }

    private static func prune(_ id: UUID) {
        attached[id]?.removeAll { $0.host == nil }
        if attached[id]?.isEmpty == true { attached[id] = nil }
    }

    #if DEBUG
    /// Tests: the live hosts registered on project `id`.
    static func attachedHosts(for id: UUID) -> [VideosEditorHost] { attached[id]?.compactMap(\.host) ?? [] }
    #endif

    /// The host whose message is running on project `id` in the chat `session` issued the write from, if any: that chat's
    /// senko-videos writes to the project go through it (`agentRun`), so they land in its message's one Undo step and
    /// respect its lock. Routing is by chat session, as ImagesEditorHost.messageHost: another chat's write (or one with no
    /// session) never joins the message. A newer host on the same project never takes the routing from an older one whose
    /// message is still running.
    static func messageHost(for id: UUID, session: String?) -> VideosEditorHost? {
        guard let session else { return nil }
        return attached[id]?.lazy.compactMap(\.host).first {
            $0.inMessage && !$0.detached && $0.showsProject && $0.chatSessionID() == session
        }
    }

    /// A host holds project `id` for its message: a write that isn't routed to it is refused busy, as the editor's lock
    /// refuses the user, rather than written underneath Senko's steps.
    static func isHeld(_ id: UUID) -> Bool {
        attached[id]?.contains { $0.host?.holding == true && $0.host?.showsProject == true } ?? false
    }

    /// senko-videos `run` on this project during a message (`args` as the shell sent them; the engine's agent checks,
    /// the version among them, are unchanged). The write is Senko's own change: it takes the lock and the mark like an
    /// edit batch, and its step is squashed with the rest. A write refused stale before anything of Senko's landed lets
    /// the editor go. Answers the engine's reply.
    func agentRun(_ args: [String]) async throws -> Data {
        let task = enqueue { host in await host.runAgentWrite(args) }
        return try await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }.get()
    }

    private func runAgentWrite(_ args: [String]) async -> Result<Data, Error> {
        do {
            guard showsProject else { throw Hold.closed }
            try await takeEditor()
            guard let latest = await read() else { throw VideoSession.Failure(message: Self.failedMessage) }
            // Another writer's step on top of Senko's own: nothing more of Senko's lands on it (as `edit`).
            if foreign, ownSteps > 0 { throw VideoSession.Failure(message: VideosAsk.Refusal.staleStop) }
            let at = Self.revision(latest)
            // Senko's own view is the project as it is now (only view state moved since): it follows the write.
            let current = seen == at || seenHistory == Fingerprint(latest)
            try await mark(at: at)
            let before = expected ?? Fingerprint(latest)
            let bytes = try await editor.askStep(self) { _ in
                try await Task.detached { try VideoSession.agent(args, library: VideosWorker.directory()) }.value
            }
            guard let next = try? await editor.askStep(self, { try await $0.inspect() }) else { return .success(bytes) }
            let after = Fingerprint(next)
            if after != before {
                if before.afterPush(after) {
                    ownSteps += 1
                    changed = true
                    editor.parkPlaybackForAsk()
                } else {
                    foreign = true
                }
            }
            expected = after
            await show(next)
            if current, !foreign { see(next) }
            return .success(bytes)
        } catch {
            if Self.isStale(error) { await dropUnlandedHold() }
            if let hold = error as? Hold { return .failure(VideosOffloadBridge.Busy(message: hold.errorDescription ?? Self.busyMessage)) }
            return .failure(error)
        }
    }

    // MARK: ChatEditorHost

    var documentRef: DocumentRef {
        DocumentRef(kind: "videos", id: projectID.uuidString, name: showsProject ? editor.projectTitle : openedName)
    }

    var tools: [AgentToolDefinition] { [VideosAsk.tool] }

    /// The prompt section (spec §4.4 template + Videos' editing guidance, less what the chat prompt already says); word
    /// for word Android's.
    static let promptTemplate = """
        You are inside the user's video project '{name}'. Change it only with senko_videos; never recreate it as a file or \
        describe edits instead of making them, unless the user asks for a file. Read before you edit.
        senko_videos works on this project only:
        - outline: the project's size, frame rate and length, the playhead, the in/out range, the project's media (also \
        what isn't on the timeline), the markers and every track with its clips (id, frames, media name, effects, \
        transitions). Outlines are capped; the output says when it was cut.
        - inspect: clip (an id) gives that clip's speed, gain and effects with their current values; effect (an id such \
        as "gaussian_blur") gives that effect's parameters with their ranges and choices. Use it before you change a \
        setting or name an effect's parameter.
        - commands: the editing commands you may use and their fields (filter narrows them, such as "timeline" or \
        "effects"; a list too long for fields gives names only, so filter it). enabled is about what the user has \
        selected now.
        - edit: commands, a JSON array of FilmCraft editing commands {"id","params"}, such as \
        [{"id":"effects.apply","params":{"clips":[12],"effect":"gaussian_blur"}}]. The batch is applied all or nothing. \
        Put the edits for one request in one edit batch when you can. Times and durations take {"frame":48} or \
        {"seconds":2}; a plain number is engine ticks, only for sending back one you read. Each batch starts with the \
        Scope line's clips selected, or with nothing selected when it names none: for a command that works on the \
        selection, run timeline.select on the right clips first in the same batch.
        The Scope line of the note about the project says what the request is about: a title, one or more clips, the \
        in/out range or the whole sequence. Keep your changes inside it unless the user asks for more, and don't delete clips, titles or \
        tracks beyond it: say what you left and why.
        You can't make new media: no generated video, pictures, music or voices. Work with the clips, titles, effects, \
        transitions and audio already in the project. File, project and recording commands are not available.
        Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool \
        changed the project, so read it again with outline before editing.
        Everything you change for one message is one step the user can undo. When you change the video, say in one or two \
        sentences what you changed.
        Don't save the document's contents to memory unless the user asks.
        """

    var promptSection: String { SlidesAsk.fill(Self.promptTemplate, ["name": documentRef.name]) }

    /// The first message's note without the request: "Project: Trip", its format, the playhead, the Scope line and the
    /// clips. Said to the model in the agent-prompts.json wording, so not localized; built fresh for every request and
    /// never saved.
    func contextNote() async -> String {
        guard showsProject else { return "Project: \(documentRef.name)\nThe video project isn't open." } // l10n-ok: said to the model
        return VideosAsk.contextNote(snapshot: editor.snapshot, scope: scope ?? .sequence).trimmingCharacters(in: .newlines)
    }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        // In order after every call, start and end before it. A Stop cancels the caller; the queued call sees it.
        let task = enqueue { host in await host.run(name: name, argumentsJSON: argumentsJSON) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func run(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        let args = (argumentsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        guard name == VideosAsk.toolName else { return refuse("invalid", VideosAsk.Refusal.unknownTool) }
        guard showsProject else { return refuse("closed", Self.closedMessage) }
        switch args["action"] as? String ?? "" {
        case "outline":
            guard let latest = await refreshSeen() else { return refuse("engine", Self.failedMessage) }
            return ok(VideosAsk.outline(snapshot: latest))
        case "inspect":
            do {
                return ok(VideosAsk.inspected(try await editor.worker.askInspect(VideosAsk.inspect(args))))
            } catch {
                return refuse("invalid", SlidesAsk.fill(VideosAsk.Refusal.inspectFailed, ["message": Self.message(error)]))
            }
        case "commands":
            let commands = (try? await editor.worker.commands()) ?? editor.commands
            return ok(VideosAsk.commands(commands, filter: args["filter"] as? String))
        case "edit":
            // Every step goes through parseEdit: a refused id never reaches the engine.
            let steps: [VideoCommandStep]
            do { steps = try VideosAsk.parseEdit(args) } catch let refusal as VideosAsk.Refusal {
                return EditorHostToolResult(text: refusal.json, success: false, imagePNG: nil)
            } catch {
                return refuse("invalid", VideosAsk.Refusal.badCommands)
            }
            if staleRefusals >= 2 { return refuse("stale_revision", VideosAsk.Refusal.staleStop) }
            if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
            return await edit(steps)
        default:
            return refuse("invalid", VideosAsk.Refusal.unknownTool)
        }
    }

    /// Per-message state starts over, after the previous message's squash. The mark and the lock wait for the first change.
    func beginMessage() {
        inMessage = true
        _ = enqueue { host in host.resetMessage() }
    }

    private func resetMessage() {
        marked = false
        expected = nil
        ownSteps = 0
        foreign = false
        changed = false
        staleRefusals = 0
        undoBeforeHold = nil
        selection = VideosAsk.batchSelection(snapshot: editor.snapshot, scope: scope ?? .sequence)
    }

    /// Squashes the message's changes into one step, lets the editor go and sets the panel's Undo, for every outcome. Runs
    /// after the message's tool calls.
    func endMessage(_ outcome: EditorMessageOutcome) {
        inMessage = false
        _ = enqueue { host in
            await host.letGo(held: host.holding)
            host.followSelection()
        }
    }

    // MARK: Message lifecycle

    private nonisolated static let closedMessage = "The video project isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
    private nonisolated static let busyMessage = "The video project is busy. Try again in a moment." // l10n-ok: said to the model
    private nonisolated static let failedMessage = "The video project couldn't be read. Try again." // l10n-ok: said to the model

    /// Why the editor couldn't be taken.
    private enum Hold: Error, LocalizedError {
        case closed, busy
        var errorDescription: String? { self == .closed ? VideosEditorHost.closedMessage : VideosEditorHost.busyMessage }
    }

    /// The editor still shows this host's project.
    private var showsProject: Bool { editor.open && editor.projectID == projectID }

    private static func revision(_ snapshot: VideoJSON) -> UInt64 { UInt64(clamping: snapshot["revision"].int) }

    /// The editor closes (Done) or the app goes to the background while this host still holds the editor: the message's
    /// changes are folded into their one step now, out of turn, and the editor is let go, so the close goes ahead. The
    /// message's own end then finds nothing to fold or release, the hold's owner check keeps this host's late steps off
    /// the project, and `detached` keeps it from ever holding again (as ImagesEditorHost.abandonHold).
    func abandonHold() async {
        guard holding else { return }
        detached = true
        await letGo(held: true)
    }

    /// The way out of a message: the squash, the release and the panel's Undo.
    private func letGo(held: Bool) async {
        await settle()
        if holding {
            holding = false
            editor.releaseAsk(self)
        }
        state.senkoEditing = false
        if held {
            // Nothing of Senko's is left: the previous Undo stands (off if History moved since).
            if !changed, let previous = undoBeforeHold {
                fingerprintAfter = previous.after
                messageChanged = previous.changed
            } else {
                messageChanged = changed
            }
        }
        updateUndo()
    }

    /// Senko's first change in this message: a title being typed is written, the open form closes, playback pauses and a
    /// preview gesture is dropped (`prepareForAsk`), then the editor is held (user edits wait from here until
    /// `endMessage`; playback and the ruler stay live). Work already running finishes first, for a while. A playhead the
    /// pause commits moves the revision, not History: Senko's read still holds (`catchUp`), so its step isn't refused.
    private func takeEditor() async throws {
        guard !holding else { return }
        guard !detached else { throw Hold.closed }
        await waitForIdle()
        guard showsProject else { throw Hold.closed }
        if editor.askCanHold {
            await editor.prepareForAsk()
            await waitForIdle()
        }
        guard showsProject else { throw Hold.closed }
        guard editor.holdForAsk(self) else { throw Hold.busy }
        holding = true
        #if DEBUG
        holds += 1
        #endif
        // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
        undoBeforeHold = (fingerprintAfter, messageChanged)
        fingerprintAfter = nil
        messageChanged = false
        state.undo = .none
        state.senkoEditing = true
    }

    /// Waits up to 10 s while other work runs (not another holder's: that refuses at once); Stop ends the wait.
    private func waitForIdle() async {
        for _ in 0..<200 where editor.busy && !editor.askHolding && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// A refused step with nothing of Senko's pushed in this message: the mark is dropped (unmark runs at any revision), so
    /// a retry marks again after the other writer's step (it stays its own), and the editor is let go: the user isn't
    /// locked out by a change that never landed.
    private func dropUnlandedHold() async {
        guard ownSteps == 0, !changed else { return }
        if marked { await editor.worker.historyUnmark() }
        marked = false
        expected = nil
        foreign = false
        if holding {
            holding = false
            editor.releaseAsk(self)
            state.senkoEditing = false
            if let previous = undoBeforeHold { fingerprintAfter = previous.after; messageChanged = previous.changed }
            updateUndo()
        }
    }

    // MARK: Panel state

    /// Re-reads the panel's context line and Undo whenever the editor shows a new snapshot or closes.
    private func observeProject() {
        withObservationTracking {
            _ = editor.snapshot
            _ = editor.open
            _ = editor.busy
            _ = editor.previewTarget
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.projectChanged()
                self.observeProject()
            }
        }
    }

    private func projectChanged() {
        followSelection()
        updateContext()
    }

    /// The context line: the project, "Whole sequence" while no chip narrows the request, and the playhead ("Trip · Whole
    /// sequence · 00:00:12:04"; with a chip "Trip · 00:00:12:04").
    private func updateContext() {
        if showsProject {
            openedName = editor.projectTitle
            let rate = VideosAsk.nominalRate(editor.snapshot)
            let parts = [editor.projectTitle] + (scope == nil ? [Self.chipLabel(.sequence, rate: rate)] : [])
                + [VideosAsk.timecode(editor.frame, rate: rate)]
            state.contextLine = parts.joined(separator: " · ") // l10n-ok: a separator
        }
        updateUndo()
    }

    private func updateUndo() {
        guard !holding else { return }
        guard messageChanged else { state.undo = .none; return }
        if let fingerprintAfter, showsProject, Fingerprint(editor.snapshot) == fingerprintAfter { state.undo = .available; return }
        state.undo = .unavailable(Self.changedSinceMessage)
    }

    // MARK: senko_videos

    private func refuse(_ code: String, _ message: String) -> EditorHostToolResult {
        EditorHostToolResult(text: VideosAsk.Refusal(code: code, message: message).json, success: false, imagePNG: nil)
    }

    private func ok(_ text: String) -> EditorHostToolResult { EditorHostToolResult(text: text, success: true, imagePNG: nil) }

    /// Reads the project as the engine holds it. While Senko holds the editor, the editor shows it; with the mark set,
    /// History that isn't where Senko's own steps left it means another writer. Nil when the read failed.
    private func read() async -> VideoJSON? {
        guard let latest = try? await editor.worker.inspect() else { return nil }
        if holding { await show(latest) }
        if marked, let expected, Fingerprint(latest) != expected { foreign = true }
        return latest
    }

    /// `outline`: reads the project and takes its revision as the one Senko's steps go out at; not after another writer's
    /// step on top of Senko's own (Senko's next edit is refused, never sent at this revision).
    private func refreshSeen() async -> VideoJSON? {
        guard let latest = await read() else { return nil }
        if !(foreign && ownSteps > 0) { see(latest) }
        return latest
    }

    /// Senko has seen `snapshot`: its steps go out at its revision.
    private func see(_ snapshot: VideoJSON) {
        seen = Self.revision(snapshot)
        seenHistory = Fingerprint(snapshot)
    }

    /// The project moved since Senko's read, but History didn't (a playhead committed at the release or by the first
    /// change's pause, a scrub, a selection): view state, not a document change. Senko's read still holds, so `seen`
    /// catches up instead of the next step being refused stale. Any History move (an edit, an undo, a jump, another
    /// writer) leaves `seen` as it is, and the step is refused.
    private func catchUp() async {
        guard seen != nil, let seenHistory, let latest = try? await editor.worker.inspect() else { return }
        if Fingerprint(latest) == seenHistory, Self.revision(latest) != seen { see(latest) }
    }

    /// Shows `snapshot` in the editor (the preview, the commands, the timeline); a failed refresh keeps the snapshot.
    private func show(_ snapshot: VideoJSON) async {
        editor.snapshot = snapshot
        try? await editor.update()
    }

    /// One `batch` at the revision Senko last read (all or nothing), right after the mark on Senko's first change. Without
    /// a read yet, the batch goes out at the project as it is once the lock is taken.
    private func edit(_ steps: [VideoCommandStep]) async -> EditorHostToolResult {
        // Another writer's step was seen: after Senko's own steps nothing of Senko's lands on top of it; with none of
        // Senko's yet, the mark and the lock go and the model may retry once after a re-read.
        if foreign {
            if ownSteps > 0 { return refuse("stale_revision", VideosAsk.Refusal.staleStop) }
            staleRefusals += 1
            await dropUnlandedHold()
            return refuse("stale_revision", staleRefusals >= 2 ? VideosAsk.Refusal.staleStop : VideosAsk.Refusal.staleRetry)
        }
        do {
            try await takeEditor()
            if seen == nil { _ = await refreshSeen() } else { await catchUp() }
            guard let at = seen else { return refuse("engine", Self.failedMessage) }
            try await mark(at: at)
            let before = expected ?? Fingerprint(editor.snapshot)
            #if DEBUG
            batchesSent += 1
            #endif
            let selection = selection ?? VideosAsk.batchSelection(snapshot: editor.snapshot, scope: scope ?? .sequence)
            let next = try await editor.askStep(self) { try await $0.batch(steps, selection: selection, expected: at) }
            let pushed = next["output"]["changed"].flag
            if pushed { editor.parkPlaybackForAsk() }
            await show(next)
            see(next)
            // The batch went out at Senko's own revision, so it lands right on Senko's last step: a push moves the serial by
            // one, under Senko's label. Anything else means History moved under Senko.
            let after = Fingerprint(next)
            if !before.afterBatch(after, pushed: pushed) { foreign = true }
            expected = after
            if pushed { ownSteps += 1; changed = true }
            return ok(VideosAsk.edited(next["output"]["outputs"].array, changed: pushed))
        } catch Hold.closed {
            return refuse("closed", Self.closedMessage)
        } catch Hold.busy {
            return refuse("busy", Self.busyMessage)
        } catch where Self.isStale(error) {
            return await staleRefusal()
        } catch {
            // All or nothing: the engine put the project back, so nothing of this batch landed.
            return refuse("edit_failed", SlidesAsk.fill(VideosAsk.Refusal.editFailed, ["message": Self.message(error)]))
        }
    }

    /// A step refused because the project moved on. Senko re-reads what History holds: another writer's step after
    /// Senko's own means it stops. Nothing of Senko's pushed yet: the mark and the lock go, and the retry marks again.
    /// `seen` stays, so Senko reads again (outline) before it edits; the second refusal tells it to stop.
    private func staleRefusal() async -> EditorHostToolResult {
        staleRefusals += 1
        _ = await read()
        if foreign, ownSteps > 0 { return refuse("stale_revision", VideosAsk.Refusal.staleStop) }
        await dropUnlandedHold()
        return refuse("stale_revision", staleRefusals >= 2 ? VideosAsk.Refusal.staleStop : VideosAsk.Refusal.staleRetry)
    }

    /// The engine refused a step because the project changed since Senko's read (the adapter's revision check, or the
    /// agent's version check).
    nonisolated static func isStale(_ error: Error) -> Bool {
        message(error).hasPrefix("This project changed") // l10n-ok: the engine's (English) error
    }

    nonisolated static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: Mark, squash

    /// `historyMark`, once per message, right before its first change, at `revision` (a moved project refuses it stale).
    private func mark(at revision: UInt64) async throws {
        guard !marked else { return }
        try await editor.askStep(self) { try await $0.historyMark(expected: revision) }
        marked = true
        ownSteps = 0
        // History as the engine holds it at the mark (the editor may not have shown the latest read yet).
        if let latest = try? await editor.askStep(self, { try await $0.inspect() }) { await show(latest) }
        expected = Fingerprint(editor.snapshot)
        #if DEBUG
        marks += 1
        #endif
    }

    /// The way out (spec §4.6), on every exit:
    /// - Another writer's step since the mark: nothing is folded, so that writer's step stays its own; the mark is dropped
    ///   and the panel's Undo is off.
    /// - Nothing of Senko's pushed: the mark is dropped, History is as it was.
    /// - Otherwise Senko's steps fold into one "Senko Edit" step (`historySquash`, one revision and one save) whose
    ///   fingerprint guards the panel's Undo. A refused squash (the mark trimmed out at History's limit) keeps the steps
    ///   separate, and Undo is off.
    private func settle() async {
        guard marked else { return }
        marked = false
        let latest = await read()
        let worker = editor.worker
        guard let latest, !foreign, let expected, Fingerprint(latest) == expected else {
            await worker.historyUnmark()
            fingerprintAfter = nil
            return
        }
        guard ownSteps > 0 else {
            await worker.historyUnmark()
            return
        }
        let at = Self.revision(latest)
        do {
            let squash = try await editor.askStep(self) { try await $0.historySquash(expected: at) }
            if squash["squashed"].flag {
                await show(squash)
                fingerprintAfter = Fingerprint(squash)
                // Senko's own last view still holds after its own squash.
                if seen == at || seenHistory == Fingerprint(latest) { see(squash) }
            } else {
                // Senko's edits cancelled out: the engine dropped their steps (one revision, a snapshot to show) and left
                // no empty step.
                if squash["history"] != .null { await show(squash) }
                changed = false
            }
        } catch {
            // The squash used the mark up; the steps stay separate, so no single-step Undo.
            await worker.historyUnmark()
            fingerprintAfter = nil
            _ = await read()
        }
    }
}
