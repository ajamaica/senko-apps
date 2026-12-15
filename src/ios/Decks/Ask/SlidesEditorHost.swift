import Foundation
import Observation
import UIKit

/// Ask Senko in Slides on the chat engine (spec 2026-11-16 §4.4, §4.6; phase 3 plan Task 2): the open deck as a
/// `ChatEditorHost`. The chat runs the turns; this host offers `senko_slides` and `senko_image`, the prompt section, the
/// per-request note ("Slide 3 of 9" plus the chip), and runs each tool call on the deck through `DeckModel.askStep`.
///
/// One message is one Undo step: the first mutating action (an edit batch, or a picture going onto the deck) holds the
/// deck (`DeckModel.holdForAsk`) and sends SD_HISTORY_MARK; `endMessage` squashes everything since into one "Senko edit"
/// step, lets the deck go and sets the panel's Undo, for every outcome. Reads never mark or hold. Edits go out at the
/// revision and version Senko last read, so a deck changed underneath is refused `stale_revision` and Senko is told to
/// read again. The panel's Undo is guarded by the squash's revision. Android twin: decks/ask/SlidesEditorHost.kt.
@MainActor
final class SlidesEditorHost: ChatEditorHost {
    /// The deck this host edits: its xattr project id (DeckWorker.projectID(of:)). Every call names it, so a host only
    /// ever touches its own deck, whatever the editor shows.
    let projectID: UUID
    /// What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo.
    let state: EditorPanelState
    let deck: DeckModel
    /// Where senko_image's pictures come from (the managed senko-image path; a fake in tests).
    let images: SlidesImageGenerator

    /// The canvas menu's selection on the chip; its ids go into the note while the chip shows its label.
    private(set) var selection: SlidesAsk.Selection?
    /// The deck's name when the host was made, for when the editor no longer shows this deck.
    private var openedName: String

    // Per message.
    /// This host holds the deck (`holdForAsk`) for the running message.
    private(set) var holding = false
    /// `abandonHold` let the deck go under this host: it never holds a deck again (a tool that ignored Stop must not
    /// take the reopened deck once it is idle).
    private(set) var detached = false
    /// SD_HISTORY_MARK was sent for this message.
    private var marked = false
    /// The revision SD_HISTORY_MARK answered: a mark with no change is cleared by a no-op squash at it.
    private var markRevision: UInt64?
    /// The deck's revision after this message's last change of Senko's: the squash's expected revision.
    private var lastChange: UInt64?
    /// Undo steps Senko's changes added in this message (edit batches and picture imports; `slide.go` alone adds none).
    private var steps = 0
    private var undoLanded: Bool { steps > 0 }
    /// A picture whose import was refused stale: the retry with the same prompt, size and quality imports these bytes
    /// instead of making (and billing) the picture again.
    private var keptPicture: (prompt: String, size: String, quality: String, bytes: Data)?
    /// The host's work in order: every tool call, message start and message end runs after the one before. The chat
    /// runs a turn's tool calls in parallel (ToolCallExecutor); one at a time here, each edit sees the last one's
    /// revision, the mark is taken once, and a message's squash runs after its last call and before the next message.
    private var tail: Task<Void, Never>?
    /// The previous Undo (and whether its squash failed), while the lock is held but nothing has landed yet: a stale
    /// refusal that lets the deck go puts it back.
    private var undoBeforeHold: (after: UInt64?, failed: Bool)?

    // Across messages.
    /// The revision and version Senko last read (or its own last change answered); edits go out at them.
    private var seen: (revision: UInt64, version: String)?
    /// The deck's revision after the latest squash: the panel's Undo works while the deck is still at it.
    private(set) var revisionAfter: UInt64?
    /// The latest message's squash failed with more than one step of Senko's on the deck: the deck's Undo would take back
    /// only the last one, so the panel's Undo stays off rather than claim the whole message.
    private var squashFailed = false

    #if DEBUG
    /// Tests: SD_HISTORY_MARK and `holdForAsk` calls this host made.
    private(set) var marks = 0
    private(set) var holds = 0
    /// Tests only: runs between `slide.go` and the picture import (another writer's step lands there).
    var testBeforeImport: (@MainActor () async -> Void)?
    /// Tests only: runs right after `read` came back from the worker (another writer's step lands there).
    var testAfterRead: (@MainActor () async -> Void)?
    #endif

    static var changedSinceMessage: String { AppLocalized("The deck changed since, so Undo is off.") }

    /// `deck` shows the deck to edit; its worker (`DeckModel.worker`) runs every call.
    /// Nil when `deck` shows no deck: the host is for the deck open now.
    init?(deck: DeckModel, images: SlidesImageGenerator = ManagedSlidesImageGenerator()) {
        guard let snapshot = deck.snapshot else { return nil }
        self.deck = deck
        self.images = images
        projectID = snapshot.projectID
        openedName = snapshot.title
        state = EditorPanelState()
        state.onRemoveChip = { [weak self] in self?.setChip(withSelection: false) }
        state.onUndo = { [weak self] in
            guard let self else { return }
            Task { await self.undo() }
        }
        deckChanged()
        observeDeck()
    }

    /// The chip for the next message: the editor's selection now (canvas menu), or none (top bar, ribbon, the chip's ✕).
    func setChip(withSelection: Bool) {
        selection = withSelection && showsDeck ? SlidesAsk.selection(state: deck.state) : nil
        state.chip = selection.map { EditorPanelChip(label: $0.label) }
    }

    /// The panel's Undo: the deck's own Undo, which takes the latest message's changes back (one "Senko edit" step), while
    /// nothing changed the deck since the squash.
    var canUndo: Bool {
        guard let revisionAfter, showsDeck, !holding, !squashFailed else { return false }
        return deckRevision == revisionAfter && !deck.busy && deck.enabledCommands.contains("edit.undo")
    }

    func undo() async {
        guard canUndo else { updateUndo(); return }
        await deck.command("edit.undo")
        if deck.error == nil { revisionAfter = nil }
        updateUndo()
    }

    /// The editor closes while this host still holds the deck, past `DeckModel.back()`'s wait (a picture generation that
    /// outlives Stop keeps the message from ending): the message's changes are squashed into their one step now, out of
    /// turn, and the deck is let go, so the close goes ahead. The message's own end then finds nothing to squash or
    /// release, and the hold's owner check keeps this host off any later holder's deck.
    func abandonHold() async {
        guard holding else { return }
        detached = true
        if marked { await squash() }
        holding = false
        deck.releaseAsk(self)
        state.senkoEditing = false
        updateUndo()
    }

    /// Waits until the last `endMessage` has squashed and let the deck go.
    func settled() async { await tail?.value }

    /// Runs `work` after everything queued before it.
    private func enqueue<T: Sendable>(_ work: @escaping @MainActor (SlidesEditorHost) async -> T) -> Task<T, Never> {
        let previous = tail
        let task = Task { @MainActor [self] in
            await previous?.value
            return await work(self)
        }
        tail = Task { _ = await task.value }
        return task
    }

    // MARK: ChatEditorHost

    var documentRef: DocumentRef {
        DocumentRef(kind: "slides", id: projectID.uuidString, name: showsDeck ? deck.title : openedName)
    }

    var tools: [AgentToolDefinition] { [SlidesAsk.tool, SlidesAsk.imageTool] }

    /// The prompt section (spec §4.4 template + Slides' editing guidance); word for word Android's.
    static let promptTemplate = """
        You are inside the user's presentation '{name}'. Change it only with senko_slides and senko_image; never recreate \
        it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.
        senko_slides works on this presentation only:
        - outline: every slide's number, id, layout, title, object count and whether it has notes.
        - read: one slide's objects (id, kind, name, box in points, text, fill) by its number, 1 for the first. Reads are \
        capped; the output says when it was cut.
        - tools: the editing commands you may use and their parameters (filter narrows them, such as "shape" or "slide").
        - edit: commands, a JSON array of DeckCraft editing commands {"id","params"}, such as \
        [{"id":"insert.textBox","params":{"text":"Q3 in numbers","rect":[60,40,600,80]}}] or \
        [{"id":"shape.fill","params":{"id":12,"color":"#1F4E79"}}]. Name objects by id. slide.go {"index"} (0 for the \
        first slide) picks the slide the next commands act on. The batch is applied all or nothing.
        Use senko_image to make a picture (prompt, size, quality, slide). It is placed on the slide and you get its id and \
        box, so you can move, size or send it back with edit. Pictures only come from senko_image; insert.picture and the \
        clipboard, file, window and view commands are not available.
        Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool \
        changed the presentation, so read it again before editing.
        Everything you change for one message is one step the user can undo. When you change the presentation, say in one \
        or two sentences what you changed. Don't paste the slides back.
        Don't save the document's contents to memory unless the user asks.
        """

    var promptSection: String { SlidesAsk.fill(Self.promptTemplate, ["name": documentRef.name]) }

    /// "Presentation: Q3", "Slide 3 of 9", and the chip's objects. Said to the model, so not localized; built fresh for
    /// every request and never saved.
    func contextNote() async -> String {
        let name = documentRef.name
        guard showsDeck else { return "Presentation: \(name)\nThe presentation isn't open." } // l10n-ok: said to the model
        let state = deck.state
        let count = state["document"]["slides"].array.count
        var lines = ["Presentation: \(name)"] // l10n-ok: said to the model
        lines.append(count == 0 ? "The presentation has no slides." : "Slide \(deck.currentSlide + 1) of \(count)") // l10n-ok: said to the model
        if let selection, self.state.chip?.label == selection.label {
            let shapes = SlidesAsk.shapes(selection.ids, in: state)
            var line = "Selected: \(selection.label)" // l10n-ok: said to the model
            if !shapes.isEmpty { line += " — " + SlidesAsk.selectionList(shapes) }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        // In order after every call, start and end before it. A Stop cancels the caller; the queued call sees it.
        let task = enqueue { host in await host.run(name: name, argumentsJSON: argumentsJSON) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func run(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        let args = (argumentsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        guard showsDeck else { return refuse("closed", Self.closedMessage) }
        switch name {
        case SlidesAsk.toolName: return await slides(args)
        case SlidesAsk.imageToolName: return await picture(args)
        default: return refuse("invalid", SlidesAsk.Refusal.unknownTool)
        }
    }

    /// Per-message state starts over, after the previous message's squash. The mark and the lock wait for the first change.
    func beginMessage() {
        _ = enqueue { host in host.resetMessage() }
    }

    private func resetMessage() {
        marked = false
        markRevision = nil
        lastChange = nil
        steps = 0
        keptPicture = nil
    }

    /// Squashes the message's changes into one step, lets the deck go and sets the panel's Undo, for every outcome. Runs
    /// after the message's tool calls.
    func endMessage(_ outcome: EditorMessageOutcome) {
        _ = enqueue { host in await host.finishMessage() }
    }

    // MARK: Message lifecycle

    private static let closedMessage = "The presentation isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
    private static let busyMessage = "The presentation is busy. Try again in a moment." // l10n-ok: said to the model

    private var showsDeck: Bool { deck.snapshot?.projectID == projectID }
    private var deckRevision: UInt64 { UInt64(deck.state["revision"].number) }

    private func finishMessage() async {
        if marked { await squash() }
        if holding {
            holding = false
            deck.releaseAsk(self)
        }
        state.senkoEditing = false
        updateUndo()
    }

    /// Senko's first change in this message: hold the deck (user edits wait from here until `endMessage`), then mark the
    /// history. A task already running (a save, the user's command) finishes first.
    private func takeDeck() async throws {
        if !holding {
            guard !detached else { throw DeckSession.Failure(message: Self.closedMessage) }
            let end = ContinuousClock.now + .seconds(10)
            while deck.busy, !deck.closing, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(30)) }
            guard showsDeck, !deck.closing else { throw DeckSession.Failure(message: Self.closedMessage) }
            guard deck.holdForAsk(self) else { throw DeckSession.Failure(message: Self.busyMessage) }
            holding = true
            #if DEBUG
            holds += 1
            #endif
            // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
            undoBeforeHold = (revisionAfter, squashFailed)
            revisionAfter = nil
            squashFailed = false
            state.undo = .none
            state.senkoEditing = true
        }
        guard !marked else { return }
        let id = projectID
        markRevision = try await deck.askStep(self) { worker in (try await worker.historyMark(projectID: id), nil as DeckSnapshot?) }
        marked = true
        #if DEBUG
        marks += 1
        #endif
    }

    /// The way out (spec §4.6): squash this message's changes into one "Senko edit" step and note the revision the Undo
    /// is guarded by. A deck changed since the last change refuses the squash: the steps stay apart, and the panel's Undo
    /// covers only a single step (more would claim steps the deck's Undo can't take back in one go). A mark with no
    /// change is cleared by a no-op squash. Android twin: SlidesEditorHost.squash.
    private func squash() async {
        marked = false
        let id = projectID
        let expected = lastChange ?? markRevision ?? deckRevision
        do {
            let result = try await deck.askStep(self) { worker in
                (try await worker.historySquashResult(revision: expected, projectID: id), try await worker.snapshot(projectID: id))
            }
            // Only a squash that merged something offers Undo: with no undo step of Senko's on the deck (a message that
            // only moved between slides), the deck's Undo would take back the user's step before it.
            if result.squashed { revisionAfter = result.revision }
            // The squash moved the revision on: Senko's own last view still holds unless someone else wrote meanwhile.
            if let seen, seen.revision == expected { await refreshSeen(at: result.revision) }
        } catch {
            if steps == 1 { revisionAfter = lastChange } else if steps > 1 { squashFailed = true }
            _ = try? await deck.askStep(self) { worker in ((), try await worker.snapshot(projectID: id)) }
        }
    }

    // MARK: Panel state

    /// Re-reads the panel's context line and Undo whenever the editor publishes a new snapshot.
    private func observeDeck() {
        withObservationTracking {
            _ = deck.snapshot
            _ = deck.title
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.deckChanged()
                self.observeDeck()
            }
        }
    }

    private func deckChanged() {
        if showsDeck {
            let count = deck.state["document"]["slides"].array.count
            state.contextLine = count == 0 ? "" : AppLocalized("Slide \(deck.currentSlide + 1) of \(count)")
            openedName = deck.title
        }
        updateUndo()
    }

    private func updateUndo() {
        guard !holding else { return }
        if squashFailed { state.undo = .unavailable(Self.changedSinceMessage); return }
        guard let revisionAfter else { state.undo = .none; return }
        state.undo = showsDeck && deckRevision == revisionAfter ? .available : .unavailable(Self.changedSinceMessage)
    }

    // MARK: Tools

    private func refuse(_ code: String, _ message: String) -> EditorHostToolResult {
        EditorHostToolResult(text: SlidesAsk.Refusal(code: code, message: message).json, success: false, imagePNG: nil)
    }

    private func ok(_ text: String, image: Data? = nil) -> EditorHostToolResult {
        EditorHostToolResult(text: text, success: true, imagePNG: image)
    }

    /// Reads the revision and version Senko's edits go out at. With `at`, only a read at that revision is taken: a deck
    /// another writer moved on keeps the older `seen`, so Senko's next edit is refused stale and re-reads.
    private func refreshSeen(at revision: UInt64? = nil) async {
        guard let head = try? await deck.worker.agentRead(projectID, action: "inspect") else { return }
        if let revision, UInt64(head["revision"].number) != revision { return }
        seen = (UInt64(head["revision"].number), head["version"].text)
    }

    private func slides(_ args: [String: Any]) async -> EditorHostToolResult {
        let count = deck.state["document"]["slides"].array.count
        do {
            switch args["action"] as? String ?? "" {
            case "outline":
                let head = try await deck.worker.agentRead(projectID, action: "inspect")
                seen = (UInt64(head["revision"].number), head["version"].text)
                return ok(SlidesAsk.outline(head))
            case "read":
                let number = SlidesAsk.number(args["slide"]) ?? deck.currentSlide + 1
                guard count > 0, (1...count).contains(number) else {
                    return refuse("no_slide", SlidesAsk.fill(SlidesAsk.Refusal.noSlide, ["slide": String(number), "count": String(count)]))
                }
                // The slide and the revision it was read at come from one worker call: a user edit can't land between
                // them and leave `seen` newer than what Senko read (Android: SlidesAskHost.readSlideAt).
                let read = try await deck.worker.agentReadSlide(projectID, index: number - 1)
                seen = (read.revision, read.version)
                #if DEBUG
                if let afterRead = testAfterRead { await afterRead() }
                #endif
                return ok(SlidesAsk.slideRead(read.slide))
            case "tools":
                let commands = try await deck.worker.agentRead(projectID, action: "tools")
                return ok(SlidesAsk.tools(commands, filter: args["filter"] as? String))
            case "edit":
                let ops: [DeckValue]
                switch SlidesAsk.commands(args["commands"]) {
                case .success(let list): ops = list
                case .failure(let refusal): return EditorHostToolResult(text: refusal.json, success: false, imagePNG: nil)
                }
                if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
                return try await edit(ops)
            default:
                return refuse("invalid", SlidesAsk.Refusal.unknownTool)
            }
        } catch {
            return refuse("engine", (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// One edit batch at the revision and version Senko last read, through the editor (DeckModel.askStep publishes it).
    /// The engine applies it all or nothing; a deck changed underneath refuses it and Senko is told to read again.
    private func edit(_ ops: [DeckValue]) async throws -> EditorHostToolResult {
        if seen == nil { await refreshSeen() }
        guard let seen else { throw DeckSession.Failure(message: "Presentation is closed.") } // l10n-ok: said to the model
        try await takeDeck()
        let id = projectID
        do {
            let answer = try await deck.askStep(self) { worker in
                let answer = try await worker.agentEdit(id, revision: seen.revision, expectedVersion: seen.version, ops: .array(ops))
                return (answer, try await worker.snapshot(projectID: id))
            }
            // A batch of only slide.go moves the selection and adds no undo step (as senko_image's slide.go).
            changeLanded(answer, step: ops.contains { $0["id"].text != "slide.go" })
            let state = deck.state
            return ok(SlidesAsk.text(.object(["ok": .bool(true), "slides": .number(Double(state["document"]["slides"].array.count)),
                                              "current": .number(Double(deck.currentSlide + 1)),
                                              "selection": state["document"]["selection"]["shapes"]])))
        } catch let failure as DeckSession.Failure where Self.isStale(failure) {
            return await staleRefusal()
        }
    }

    /// A step refused because the deck moved on. Before any change of Senko's landed in this message, the mark is dropped
    /// so the retry marks again after the other writer's step (it stays its own). The editor shows the deck as it is now.
    /// `seen` stays at the old revision, so an edit without a fresh read is refused again: Senko never retries blindly.
    private func staleRefusal() async -> EditorHostToolResult {
        if !undoLanded, marked {
            marked = false
            lastChange = nil
        }
        let id = projectID
        _ = try? await deck.askStep(self) { worker in ((), try await worker.snapshot(projectID: id)) }
        // Nothing of Senko's is on the deck in this message: the user isn't locked out by a change that never landed.
        if !undoLanded, lastChange == nil, holding {
            holding = false
            deck.releaseAsk(self)
            state.senkoEditing = false
            if let previous = undoBeforeHold { revisionAfter = previous.after; squashFailed = previous.failed }
            updateUndo()
        }
        return refuse("stale_revision", SlidesAsk.Refusal.staleRetry)
    }

    /// senko_image: a picture from `images`, then the user's own picture import (insert.picture) on the slide asked for.
    /// The answer is the new picture's id and box, with the picture itself. The picture is made before the deck is held
    /// (the user keeps editing meanwhile); `slide.go` and the import go out at the revision Senko last read, after the
    /// mark, so the picture is part of the message's one step. A failed picture inserts nothing. A Stop while the picture
    /// is made inserts nothing, and the picture is never asked for again.
    private func picture(_ args: [String: Any]) async -> EditorHostToolResult {
        let request: SlidesAsk.ImageRequest
        switch SlidesAsk.image(args) {
        case .success(let value): request = value
        case .failure(let refusal): return EditorHostToolResult(text: refusal.json, success: false, imagePNG: nil)
        }
        let count = deck.state["document"]["slides"].array.count
        let target = request.slide ?? deck.currentSlide + 1
        guard count > 0, (1...count).contains(target) else {
            return refuse("no_slide", SlidesAsk.fill(SlidesAsk.Refusal.noSlide, ["slide": String(target), "count": String(count)]))
        }
        if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
        let bytes: Data
        if let kept = keptPicture, kept.prompt == request.prompt, kept.size == request.size, kept.quality == request.quality {
            bytes = kept.bytes
        } else {
            do {
                bytes = try await images.generate(prompt: request.prompt, size: request.size, quality: request.quality)
            } catch SlidesAskImageError.unavailable {
                return refuse("image_unavailable", SlidesAsk.Refusal.imageUnavailable)
            } catch AIDataSharingError.permissionRequired {
                return refuse("consent_declined", AIDataSharingError.permissionRequired.errorDescription
                              ?? "The user declined sharing data for pictures.") // l10n-ok: said to the model
            } catch {
                if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                return refuse("image_failed", SlidesAsk.fill(SlidesAsk.Refusal.imageFailed, ["message": message]))
            }
        }
        // Stop came while the picture was made: the picture arrived anyway, and is dropped.
        guard !Task.isCancelled else { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
        keptPicture = nil
        guard showsDeck else { return refuse("closed", Self.closedMessage) }
        if seen == nil { await refreshSeen() }
        let id = projectID
        do {
            guard let start = seen else { throw DeckSession.Failure(message: "Presentation is closed.") } // l10n-ok: said to the model
            try await takeDeck()
            if target != deck.currentSlide + 1 {
                let go = DeckValue.object(["id": .string("slide.go"), "params": .object(["index": .number(Double(target - 1))])])
                let state = try await deck.askStep(self) { worker in
                    _ = try await Self.current(worker, id, at: start)
                    let next = try await worker.edit([go], expected: Double(start.revision), projectID: id)
                    return (next.state, next)
                }
                // slide.go bumps the revision but adds no undo step: Senko's own step for the squash and for `seen`.
                lastChange = UInt64(state["revision"].number)
                await refreshSeen(at: lastChange)
            }
            #if DEBUG
            if let beforeImport = testBeforeImport { await beforeImport() }
            #endif
            guard let at = seen else { throw DeckSession.Failure(message: "Presentation is closed.") } // l10n-ok: said to the model
            let file = try Self.temporaryPicture(bytes)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            // The shapes before, the import's revision and the state after come from this one worker call, so a step
            // another writer adds around it is never taken for Senko's picture or squashed by its revision.
            let (before, after) = try await deck.askStep(self) { worker in
                let head = try await Self.current(worker, id, at: at)
                let before = head["document"]["slide"]["shapes"].array.map(\.["id"])
                let imported = try await worker.importMedia(file, id: "insert.picture", expected: Double(at.revision), projectID: id)
                return ((before, imported.state), imported)
            }
            let revision = UInt64(after["revision"].number)
            guard let added = after["slide"]["shapes"].array.first(where: { !before.contains($0["id"]) && $0["kind"].text == "picture" }) else {
                // The import landed without a picture: it is still squashed, but Senko is told nothing was added.
                lastChange = revision
                steps += 1
                await refreshSeen(at: revision)
                return refuse("image_failed", SlidesAsk.fill(SlidesAsk.Refusal.imageFailed, ["message": "the slide didn't take the picture"]))
            }
            changeLanded(.object(["revision": .number(Double(revision))]), step: true)
            await refreshSeen(at: revision)
            return ok(SlidesAsk.text(.object(["id": added["id"], "slide": .number(Double(target)),
                                              "box": added["box"], "slideSize": after["document"]["slideSize"]])),
                      image: Self.png(bytes))
        } catch let failure as DeckSession.Failure where Self.isStale(failure) {
            keptPicture = (request.prompt, request.size, request.quality, bytes)
            return await staleRefusal()
        } catch {
            return refuse("engine", (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// A change landed: the squash's revision (the edit reply's own, read in the same worker call as the commit) and,
    /// from an edit's answer, what Senko has now seen. `step`: the change added an undo step (not a slide.go-only batch).
    private func changeLanded(_ answer: DeckValue, step: Bool) {
        if step { steps += 1 }
        lastChange = answer["revision"] != .null ? UInt64(answer["revision"].number) : deckRevision
        if answer["version"] != .null { seen = (UInt64(answer["revision"].number), answer["version"].text) }
    }

    /// The deck's head when it is still at the revision and version Senko last read; otherwise the stale-revision error
    /// (as DeckWorker.agentEdit's). Runs inside the step's own worker call.
    private nonisolated static func current(_ worker: DeckWorker, _ id: UUID, at seen: (revision: UInt64, version: String)) async throws -> DeckValue {
        let head = try await worker.agentRead(id, action: "inspect")
        guard UInt64(head["revision"].number) == seen.revision, head["version"].text == seen.version else {
            throw DeckSession.Failure(message: "stale_revision: Presentation changed. Inspect again before editing.") // l10n-ok: said to the model
        }
        return head
    }

    /// A step refused because the deck moved on: the pre-check's error, or DeckWorker.edit/importMedia's own revision check.
    private nonisolated static func isStale(_ failure: DeckSession.Failure) -> Bool {
        failure.message.hasPrefix("stale_revision") || failure.message.hasPrefix("Presentation changed.") // l10n-ok: said to the model
    }

    /// The picture as a file the user's own import reads: "Senko Picture" with .png, .jpg or .webp from its bytes. A
    /// failed write leaves no folder behind.
    static func temporaryPicture(_ bytes: Data) throws -> URL {
        let ext = bytes.starts(with: [0xFF, 0xD8, 0xFF]) ? "jpg"
            : bytes.dropFirst(8).prefix(4).elementsEqual(Array("WEBP".utf8)) ? "webp" : "png"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SlidesAsk").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written = false
        defer { if !written { try? FileManager.default.removeItem(at: folder) } }
        let file = folder.appendingPathComponent("Senko Picture." + ext) // l10n-ok: a temporary file's name the import reads
        try bytes.write(to: file, options: .atomic)
        written = true
        return file
    }

    /// The picture for the tool result, which the chat sends as image/png: PNG bytes as they are, JPEG or WebP re-encoded.
    static func png(_ bytes: Data) -> Data? {
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return bytes }
        return UIImage(data: bytes)?.pngData()
    }
}
