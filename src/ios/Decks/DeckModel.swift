import SwiftUI
import UIKit

@MainActor @Observable final class DeckModel {
    let worker = DeckWorker.shared
    let audio = DeckAudioOutput()
    var mediaState: DeckValue = .null
    private var mediaGeneration: UInt64 = 0
    var videoFrames: [DeckValue: Data] = [:]
    var projects: [DeckProject] = []
    var snapshot: DeckSnapshot?
    var title = "Presentations"
    var suspended = false
    var busy = false
    var error: String?
    /// The last mutating command or rename failed: the title says "Not saved" until the next one succeeds (UI-only; the engine is untouched).
    var saveFailed = false
    var exportURL: URL?
    var tableEditing = false
    var tableData: DeckValue = .null
    var textEditing = false
    var textDraft: DeckValue = .null
    private var textRequest: [String: DeckValue] = [:]
    var showSnapshot: DeckShowSnapshot?
    var presenting = false
    private var pendingShow: [(String, Int?, Int?, [String: DeckValue])] = []
    var presenterPen = false
    var showURL: URL?
    var rehearsalTimings: [DeckValue] = []
    private var noteDrafts: [String: String] = [:]
    var draft: String {
        get { noteDrafts[state["slide"]["id"].number.description] ?? state["slide"]["notes"].text }
        set { noteDrafts[state["slide"]["id"].number.description] = newValue }
    }
    var viewMode = "Normal"
    var outline: DeckValue = .null
    var preferences: DeckValue = .null
    var showingPreferences = false
    var showingAbout = false
    var gridlines = false
    var guides = false
    var ruler = false
    var grayscale = false
    var showNotes = false
    var showObjects = false
    var reading = false
    var gesturePreview: DeckGestureSnapshot?
    private var previewJob: Task<Void, Never>?
    private var previewPending: ([DeckValue], Double)?
    private var previewGeneration: UInt64 = 0
    var touchTool = "Select" {
        didSet { if touchTool != oldValue { previousTouchTool = oldValue } }
    }
    /// The tool before this one, for the Pencil's switches.
    private(set) var previousTouchTool: String?
    /// The Pencil asked for the tools.
    var showsPencilTools = false
    var drawPreset = "rect"
    var multiselect = false
    var slideMultiselect = false
    var reviewResult: DeckValue = .null
    var reviewKind = ""
    /// The engine asked for the format pane: DeckScreen opens the Format panel (phone) or Home (ribbon).
    var formatRequests = 0

    // MARK: The shell (SlidesShell)

    /// The tool panel's open group on phones and the folded screen; nil: closed.
    var openGroup: String? {
        didSet {
            guard oldValue != nil, openGroup == nil else { return }
            closedGroup = oldValue
            Task { closedGroup = nil }
        }
    }
    /// The group that closed in this same update: the shell closes the panel as the window turns wide, and the ribbon
    /// opens on its tab.
    @ObservationIgnored private(set) var closedGroup: String?
    /// The slide's zoom (1: fitted) and how far it is moved from the centre.
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    /// The zoom and "the slide isn't fitted" as the Document menu shows them: settled after a pinch or a pan, so the
    /// editor around the canvas isn't drawn again for each of their frames.
    var settledZoom: CGFloat = 1
    var isUnfitted = false
    /// The speaker notes have the keyboard (the bottom strip's field, or the notes page).
    var notesFocused = false
    /// A field of Find and Replace has the keyboard.
    var findFocused = false
    /// The rail tools the keyboard covers, for the notes' keyboard bar.
    var droppedRailTools: [OfficeShellRail.Tool] = []
    /// The editor has Duo's rail, which a sheet covers whole (`sheetRailTools`).
    var hasRailTools = false
    /// Ask Senko opens once the text editor's sheet, and the table's under it, have gone.
    var asksAfterSheets = false
    /// A new name waiting until the presentation is free (Ask Senko holds it); the title shows it meanwhile.
    var heldRename: String?
    /// What the Document menu asks the editor to present.
    var confirmingDelete = false
    var exportOptions = false
    var reviewRequest: String?
    var flowRequest: SlidesRouter.Flow?
    /// The engine's `format.state` for the selection (plan ruling 7): read after every change, so the ribbon and
    /// the tool panel never show a stale selection. A read-only query on a fork; `.null` when it fails.
    var formatState: DeckValue = .null
    /// The selection as the ribbon and the tool panel show it.
    var selectionFormat: SlideSelectionFormat { SlideSelectionFormat.of(state: state, format: formatState) }

    /// Ask Senko on the open deck (phase 3): the chat engine's host for it, made when the panel first opens and dropped by
    /// `back()`, another deck opening in place and the editor going away. The host holds this model strongly.
    private(set) var askHost: SlidesEditorHost?
    /// The panel's hold on the deck's chat: open while the panel shows; closing it stops a running message.
    private(set) var askSession: EditorChatSession?
    /// Tests: where the panel's chat comes from (nil: the deck's own chat, or the `-slidesAskFake` scripted chat).
    @ObservationIgnored var askLoadVM: ((DocumentRef) async -> AIChatViewModel)?
    /// Tests: where senko_image's pictures come from (nil: SlidesAskLaunch.images()).
    @ObservationIgnored var askImages: SlidesImageGenerator?
    /// How long `back()` waits for Ask to squash and let go of the deck (tests shorten it).
    @ObservationIgnored var askStopBound: Duration = .seconds(10)
    /// Ask Senko holds the deck from Senko's first change in a message until the message ends (spec §4.6): `busy` stays
    /// set, so no stroke, key or menu command starts; Senko's own steps go through `askStep`.
    private(set) var askHolding = false
    /// `back()` is closing the deck: no Ask Senko request may take it now (a request still waiting for a save would
    /// otherwise hold, and edit, a deck that is closing).
    private(set) var closing = false

    /// The Ask Senko host holding the deck now: only it may step or let go, so a host that was made to let go (or one
    /// whose message ends late) can never act on a newer holder's deck.
    private var askHolder: ObjectIdentifier?

    /// `owner` (the Ask Senko host) holds the deck: false while another task runs or while the deck closes.
    func holdForAsk(_ owner: AnyObject) -> Bool {
        guard !busy, !closing else { return false }
        busy = true
        askHolding = true
        askHolder = ObjectIdentifier(owner)
        return true
    }

    /// `owner`'s hold is over (after its squash). Nothing when another host holds the deck.
    func releaseAsk(_ owner: AnyObject) {
        guard askHolding, askHolder == ObjectIdentifier(owner) else { return }
        askHolding = false
        askHolder = nil
        busy = false
        // A name typed while Senko worked.
        if heldRename != nil, !closing { Task { await applyHeldRename() } }
    }

    /// One Ask Senko step while `owner` holds the deck. `work` runs on the worker, and the snapshot it returns is published
    /// as a command's would be (`publish`: format state, media and audio, title, review). Errors go back to Ask, never to
    /// the banner; a step whose change landed isn't failed by a media flush or review read that didn't.
    func askStep<T: Sendable>(_ owner: AnyObject, _ work: @escaping @Sendable (DeckWorker) async throws -> (T, DeckSnapshot?)) async throws -> T {
        guard askHolding, askHolder == ObjectIdentifier(owner) else {
            throw DeckSession.Failure(message: "Ask Senko isn't holding this presentation.")
        }
        let (value, next) = try await work(worker)
        if let next {
            try? await publish(next)
            saveFailed = false
        }
        return value
    }

    /// Ask Senko's panel is open (spec §4).
    var askOpen = false
    /// The panel's Minimize: the panel is hidden (`askOpen` false) and its chat stays attached, so a running message goes
    /// on; Ask Senko brings it back (`openAsk`). Every other way the panel opens or goes clears it.
    private(set) var askMinimized = false
    /// The panel's chat is running a message (EditorAskWatch): the Ask button's ring while the panel is minimized.
    private(set) var askWorking = false
    @ObservationIgnored private var askWatch: EditorAskWatch?

    /// Opens Ask Senko's panel on the open deck. The top bar and the ribbon open it with no chip; the canvas menu
    /// (`withSelection`) puts the selection on its chip (plan ruling 8). One host and one chat per open deck.
    func openAsk(withSelection: Bool) {
        guard let projectID = snapshot?.projectID else { return }
        if askHost?.projectID != projectID {
            dropAsk()
            guard let host = SlidesEditorHost(deck: self, images: askImages ?? SlidesAskLaunch.images()) else { return }
            askHost = host
            let session: EditorChatSession
            if let load = askLoadVM ?? SlidesAskLaunch.loadVM() {
                session = EditorChatSession(ref: host.documentRef, host: host, loadVM: load)
            } else {
                session = EditorChatSession(ref: host.documentRef, host: host)
            }
            askSession = session
            askWatch = EditorAskWatch(session: session, working: { [weak self] in self?.askWorking = $0 },
                                      closed: { [weak self] in self?.askMinimized = false })
        }
        // The chip is for the next message: a message still running keeps the one it was sent with.
        if askSession?.vm?.isProcessing != true { askHost?.setChip(withSelection: withSelection) }
        askMinimized = false
        askOpen = true
    }

    /// The panel's Minimize: the panel goes and its chat stays attached (a running message goes on, Senko keeps holding
    /// the deck); `openAsk` brings it back on the same chat, with Stop. No-op while closed.
    func minimizeAsk() {
        guard askOpen else { return }
        askOpen = false
        askMinimized = true
    }

    /// The panel's ✕ (or the panel closing itself): a running message stops (spec §6, same as Stop), and its changes are
    /// squashed into one step on the host's own way out.
    func closeAsk() {
        askSession?.close()
        askOpen = false
        askMinimized = false
    }

    /// Takes the panel off screen and leaves its chat as it is (attached, a running message going on): the tool panel needs
    /// the room beside the canvas. `openAsk` brings it back on the same chat.
    func hideAsk() {
        askOpen = false
        askMinimized = false
    }

    /// Lets go of Ask (a running message stops and still squashes on the host's own way out). The host holds this deck
    /// strongly, so the two keep each other alive until it is dropped: `back()`, another deck opening in place and the
    /// editor going away all come here.
    func dropAsk() {
        askSession?.close()
        askSession = nil
        askHost = nil
        askWatch = nil
        askOpen = false
        askMinimized = false
        askWorking = false
    }

    /// Stops Ask's running message (the chat detaches, so the message ends `.stopped`) and waits, up to `bound`, until the
    /// host has squashed it into one step and let go of the deck. The host lets go last in its `endMessage`, after the
    /// squash, so a deck no longer held has its one step. True when Ask no longer holds the deck.
    @discardableResult
    func stopAsk(bound: Duration = .seconds(10)) async -> Bool {
        askSession?.close()
        let end = ContinuousClock.now + bound
        while askHolding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        return !askHolding
    }

    /// The app went to the background (plan ruling 4): Ask stops, and what landed is squashed into one step before the
    /// host lets go of the deck; then playback suspends (it waits the message out).
    func enterBackground() async {
        await stopAsk()
        await suspendPlayback()
    }

    /// Insert › Text Box (plan ruling 4): a box holding `text`, selected, not in edit mode.
    func insertTextBox(_ text: String) async {
        let rect = DeckPlacement.parameter(width: 480, height: 48, state: state)
        await command("insert.textBox", ["text": .string(text), "rect": rect])
    }
    /// Runs `work` on the worker unless a task is already running. `mutating`: it changes the deck (a command, gesture,
    /// batch, text save, import or rename), so its outcome sets "Not saved" (Android: `task(mutating = true)`; final
    /// review M1). Reads (open, refresh, queries) leave it alone.
    /// `panes` false leaves the engine's pane requests unanswered: the caller opens its own sheet (Compare).
    /// `last` runs while the model is still busy: what belongs to the task, for whoever waits for the model.
    func perform(mutating: Bool = false, panes: Bool = true, last: () async -> Void = {}, _ work: @escaping @Sendable (DeckWorker) async throws -> DeckSnapshot?) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let next = try await work(worker) { try await publish(next) }
            projects = try await worker.list()
            error = nil
            if let current=snapshot {
                let requests=current.state["requests"].array, warnings=current.state["warnings"].array
                if !requests.isEmpty || !warnings.isEmpty {Task {
                    while busy {try? await Task.sleep(for:.milliseconds(50))}
                    guard snapshot?.projectID==current.projectID else {return}
                    if !warnings.isEmpty {error=warnings.map(\.text).joined(separator:"\n")}
                    for request in requests {
                        if request["kind"].text=="startShow" {await show("start",from:Int(request["from"].number))}
                        else if request["kind"].text=="pane" { if panes { formatRequests += 1 } }
                        else if request["kind"].text=="message" {error=request["text"].text}
                    }
                }}
            }
        } catch { self.error = error.localizedDescription }
        if mutating { saveFailed = error != nil }
        await last()
    }
    /// Publishes a snapshot the editor got from the worker (`perform` and Ask Senko's `askStep`): its format state, media
    /// (flushing a reset and restarting audio as needed), title and the open review's result.
    private func publish(_ next: DeckSnapshot) async throws {
        // format.state is read before either is published, so selectionFormat never mixes new state with old format.
        let format = (try? await worker.query("format.state", projectID: next.projectID)) ?? .null
        snapshot = next; formatState = format; mediaState = next.state["media"];
        // Another deck opened in place (create, open, a chat's "open"): its Ask host goes with the old deck (ruling 19).
        if let askHost, askHost.projectID != next.projectID { dropAsk() }
        if mediaState["reset"].flag {audio.stop();mediaState=try await worker.media("flush",projectID:next.projectID)}
        updateAudio(); title = next.title; if !reviewKind.isEmpty { reviewResult = try await worker.query(reviewKind, projectID:next.projectID) }
    }
    func refresh() async { while busy { try? await Task.sleep(for: .milliseconds(50)) }; if snapshot != nil { let projectID = snapshot?.projectID; await perform { try await $0.snapshot(projectID: projectID) } } else { await load() } }
    func load() async { await perform { _ = try await $0.list(); return nil } }
    func create(_ title: String) async { noteDrafts = [:]; await perform { try await $0.create(title: title) } }
    func open(_ project: DeckProject) async { noteDrafts = [:]; saveFailed = false; await perform { try await $0.open(project) } }
    func command(_ id: String, _ params: [String: DeckValue] = [:], expected: Double? = nil) async {
        // A stale form: nothing ran and nothing failed to save, so the save state stays as it was.
        if let expected, expected != state["revision"].number { error = "Presentation changed. Reopen this tool."; return }
        let revision = expected ?? state["revision"].number, projectID = snapshot?.projectID
        var input = params
        if id == "edit.paste" || id == "edit.pasteText" {
            if id == "edit.paste", let bytes = UIPasteboard.general.data(forPasteboardType: "com.usesenko.deckcraft.clipboard") {
                do { try await worker.clipboardWrite(bytes, projectID: projectID) } catch { self.error = error.localizedDescription; return }
            } else if input["text"] == nil, let text = UIPasteboard.general.string { input["text"] = .string(text) }
        }
        let next = input
        await perform(mutating: true) { try await $0.edit([.object(["id": .string(id), "params": .object(next)])], expected: revision, projectID: projectID) }
        if error == nil && ["edit.copy", "edit.cut"].contains(id) {
            do { let (bytes, text) = try await worker.clipboardRead(projectID: projectID); UIPasteboard.general.setItems([["com.usesenko.deckcraft.clipboard": bytes, "public.utf8-plain-text": text]]) } catch { self.error = error.localizedDescription }
        }
    }
    private func updateAudio() {
        if mediaState["playing"].flag { let owner=worker, projectID=snapshot?.projectID; audio.start { try await owner.audioChunk(queuedFrames:$0, valid:$1, projectID:projectID) } }
        else { audio.stop() }
    }
    func media(_ action:String,id:DeckValue?=nil,ms:Double?=nil) async {
        guard !busy else {return};busy=true;defer {busy=false}
        mediaGeneration &+= 1
        do {audio.stop();mediaState=try await worker.media(action,id:id,ms:ms, projectID:snapshot?.projectID);updateAudio();error=nil}
        catch {self.error=error.localizedDescription}
    }
    func pollMedia() async {
        guard snapshot != nil, !busy, !presenting, !suspended, mediaState["playing"].flag || state["canvas"]["hasGifs"].flag else {return}
        do {
            let token = mediaGeneration
            if mediaState["playing"].flag || state["canvas"]["hasGifs"].flag, let current = snapshot {
                let bytes = try await worker.canvasFrame(projectID: current.projectID)
                if token == mediaGeneration {snapshot = DeckSnapshot(projectID: current.projectID, title: current.title, state: current.state, png: bytes, commands: current.commands, catalog: current.catalog)}
            }
            let next = try await worker.media("status", projectID:snapshot?.projectID)
            guard token == mediaGeneration else { return }
            mediaState = next
            updateAudio()
        } catch {self.error=error.localizedDescription;audio.stop()}
    }
    func beginTable() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { tableData = try await worker.query("ui.table", projectID:snapshot?.projectID); tableEditing = true } catch { self.error = error.localizedDescription }
    }
    func refreshTable() async { do { tableData = try await worker.query("ui.table", ["id": tableData["id"]], projectID:snapshot?.projectID) } catch { self.error = error.localizedDescription } }
    func beginText(_ request: [String: DeckValue] = [:]) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { textRequest = request; textDraft = try await worker.query("ui.textDraft", request, projectID:snapshot?.projectID); textEditing = true; error = nil }
        catch { self.error = error.localizedDescription }
    }
    func refreshText() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { textDraft = try await worker.query("ui.textDraft", textRequest, projectID:snapshot?.projectID); error = nil } catch { self.error = error.localizedDescription }
    }
    /// `on`: the format's explicit On/Off (the keyboard bar sends it, as the ribbon does); nil is the engine's own toggle.
    func saveText(_ text: String, selection: NSRange, format: String? = nil, on: Bool? = nil) async {
        var params: [String: DeckValue] = ["shape":textDraft["shape"], "oldText":textDraft["text"], "newText":.string(text), "selection":.array([.number(Double(selection.location)),.number(Double(selection.length))])]
        if let cell = textRequest["cell"] { params["cell"] = cell }
        if let format { params["format"] = .object(["id":.string(format),"params":.object(on.map { ["on": .bool($0)] } ?? [:])]) }
        let request = DeckValue.object(params), expected = textDraft["revision"].number, projectID=snapshot?.projectID
        // The draft is read before the model is free: the next save needs its revision.
        await perform(mutating: true, last: {
            guard self.error == nil else { return }
            do { self.textDraft = try await self.worker.query("ui.textDraft", self.textRequest, projectID: self.snapshot?.projectID) }
            catch { self.error = error.localizedDescription }
        }) { try await $0.nativeText(request, expected: expected, projectID:projectID) }
    }
    /// The text editor's caret crossed into another paragraph with no text change: send the selection, so `format.state`
    /// has that paragraph's Bullets and Numbering (B/I/U/S come from the text view itself, with no engine call). A save
    /// with the same text only moves the engine's text selection: no undo step, but it is a save (a revision and a file
    /// write), which is why the editor sends it per paragraph, not per caret move. A busy model is waited for, not
    /// skipped (the task's cancellation, a newer move, ends the wait). Nothing is sent when the engine already has this
    /// selection or while the text has unsaved typing (that save carries the selection).
    /// `sending` runs right before the save goes out (after any wait), so the editor records the selection it sent only
    /// when it really sent it.
    func syncTextSelection(_ text: String, _ selection: NSRange, sending: () -> Void = {}) async {
        while busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        guard !Task.isCancelled, !busy, textEditing, text == textDraft["text"].text else { return }
        let current = textDraft["nativeSelection"].array
        if current.count == 2, Int(current[0].number) == selection.location, Int(current[1].number) == selection.length { return }
        sending()
        await saveText(text, selection: selection)
    }
    func importMedia(_ url: URL, id: String, media: DeckValue? = nil, expected: Double, panes: Bool = true) async {
        let projectID=snapshot?.projectID; await perform(mutating: true, panes: panes) { try await $0.importMedia(url, id: id, media: media, expected: expected, projectID:projectID) }
    }
    /// A picked presentation's bytes sent as an import of their own (`slide.reuse`, `review.compare`, `design.browseTheme`).
    func importFile(_ bytes: Data, name: String, id: String, params: [String: DeckValue] = [:]) async {
        let projectID = snapshot?.projectID, expected = state["revision"].number
        await perform(mutating: true) { try await $0.importData(bytes, name: name, id: id, params: params, expected: expected, projectID: projectID) }
    }
    /// The comparison's open changes (`review.revisions`); none when no comparison is running or the read fails.
    func compareChanges() async -> [SlideCompare.Change] {
        SlideCompare.changes((try? await worker.query("review.revisions", projectID: snapshot?.projectID)) ?? .null)
    }
    /// Bumped by `endReview()`: a review that started earlier, waiting or in flight, never publishes (S2 final review N1).
    private var reviewToken = 0

    /// Runs a review query once the model is free (a busy model used to drop it; final review M6). The wait and the start
    /// are on the main actor with no suspension between them; a review ended meanwhile neither starts nor publishes.
    func review(_ id: String) async {
        reviewToken &+= 1
        let token = reviewToken
        while busy, !Task.isCancelled, token == reviewToken { try? await Task.sleep(for: .milliseconds(50)) }
        guard !busy, !Task.isCancelled, token == reviewToken else { return }
        busy = true; defer { busy = false }
        do {
            let result = try await worker.query(id, projectID: snapshot?.projectID)
            guard token == reviewToken else { return }
            reviewResult = result; reviewKind = id; error = nil
        } catch {
            guard token == reviewToken else { return }
            self.error = error.localizedDescription
        }
    }
    /// The review sheet closed: an earlier review never publishes (neither its result nor its error), and later snapshots
    /// stop re-running its query.
    /// The Pencil's double tap or squeeze. The eraser switch goes back to the tool it left.
    func pencil(_ action: CanvasPencilAction) {
        switch action {
        case .eraser: pencilSelect(touchTool == "Eraser" ? previousTouchTool ?? "Pen" : "Eraser") // l10n-ok: touch-tool ids, never shown
        case .previousTool: pencilSelect(previousTouchTool ?? (touchTool == "Select" ? "Pen" : "Select")) // l10n-ok: touch-tool ids, never shown
        case .palette: showsPencilTools = true
        }
    }
    private func pencilSelect(_ tool: String) {
        touchTool = tool
        if SlideCanvas.tool(touchTool: tool).isDraw { multiselect = false }
    }
    func endReview() { reviewToken &+= 1; reviewKind = ""; reviewResult = .null }
    func gestureOps(_ points: [CGPoint], tolerance: Double, complete: Bool, forceSelect: Bool = false) -> [DeckValue] {
        guard let first = points.first, let last = points.last else { return [] }
        let tool: DeckValue
        switch forceSelect ? "Select" : touchTool {
        case "Curve", "Freeform", "Scribble": tool = .object(["kind": .string("shape"), "preset": .string(touchTool == "Curve" ? "curve" : touchTool == "Freeform" ? "freeform" : "scribble")])
        case "Shape": tool = .object(["kind": .string("shape"), "preset": .string(drawPreset)])
        case "Text": tool = .object(["kind": .string("textBox")])
        case "Pen", "Highlighter", "Eraser": tool = .object(["kind": .string("ink"), "mode": .string(touchTool == "Eraser" ? "eraser" : touchTool == "Highlighter" ? "highlighter" : "pen"), "color": .object(["r": .number(194), "g": .number(103), "b": .number(66), "a": .number(255)]), "width": .number(touchTool == "Highlighter" ? 12 : 2)])
        default: tool = .object(["kind": .string("select")])
        }
        func pointer(_ kind: String, _ point: CGPoint) -> DeckValue { .object(["kind": .string("pointer"), "event": .object(["kind": .string(kind), "x": .number(Double(point.x)), "y": .number(Double(point.y)), "tol": .number(tolerance), "mods": .object(["shift": .bool(multiselect && !forceSelect)])])]) }
        let resume = ["curve", "freeform", "scribble"].contains(tool["preset"].text)
        var ops: [DeckValue] = [.object(["kind": .string("tool"), "tool": tool, "resume": .bool(resume)]), pointer("down", first)]
        if points.count > 2 {
            let count = min(96, points.count - 2)
            for i in 0..<count { ops.append(pointer("drag", points[1 + i * (points.count - 2) / count])) }
        }
        ops.append(pointer("drag", last)); if complete { ops.append(pointer("up", last)) }
        return ops
    }
    /// Whether DeckCanvas draws the raw finger trail under `touchTool`: only the ink tools, which get no engine preview (the
    /// ink tools of `previewGesture`'s guard, which also skips Pan). Every other tool shows the engine's live preview instead.
    nonisolated static func drawsTrail(_ touchTool: String) -> Bool { ["Pen", "Highlighter", "Eraser"].contains(touchTool) }
    func previewGesture(_ points: [CGPoint], tolerance: Double, expected: Double) {
        guard !busy, !points.isEmpty, !["Pan", "Eraser", "Pen", "Highlighter"].contains(touchTool) else { return }
        previewPending = (gestureOps(points, tolerance: tolerance, complete: false), expected)
        guard previewJob == nil else { return }
        let token = previewGeneration
        previewJob = Task {
            while let (ops, revision) = previewPending, !Task.isCancelled {
                previewPending = nil
                do { let next = try await worker.gesturePreview(ops, expected: revision, projectID:snapshot?.projectID); if token == previewGeneration { gesturePreview = next } } catch { if token == previewGeneration { self.error = error.localizedDescription } }
                try? await Task.sleep(for: .milliseconds(70))
            }
            if token == previewGeneration { previewJob = nil }
        }
    }
    func clearGesturePreview() { previewGeneration &+= 1; previewJob?.cancel(); previewJob = nil; previewPending = nil; gesturePreview = nil }
    /// A Pen or Highlighter stroke as one `ink` op: the gesture's events are capped below a long stroke's points, and only
    /// this op carries pressure. Nil for every other tool. `pressures` lines up with `points`; a nil means a finger.
    func inkOps(_ points: [CGPoint], pressures: [Double?], tolerance: Double) -> [DeckValue]? {
        guard ["Pen", "Highlighter"].contains(touchTool), let tool = gestureOps(points, tolerance: tolerance, complete: false).first else { return nil }
        let samples = zip(points, pressures + Array(repeating: nil, count: max(0, points.count - pressures.count))).prefix(DeckCanvas.maxStrokePoints)
        return [tool, .object(["kind": .string("ink"), "points": .array(samples.map { point, pressure in
            .array([.number(Double(point.x)), .number(Double(point.y))] + (pressure.map { [.number($0)] } ?? []))
        })])]
    }
    func gesture(_ points: [CGPoint], pressures: [Double?] = [], tolerance: Double, expected: Double? = nil) async {
        let changes = inkOps(points, pressures: pressures, tolerance: tolerance) ?? gestureOps(points, tolerance: tolerance, complete: true), revision = expected ?? state["revision"].number, projectID=snapshot?.projectID
        clearGesturePreview()
        await perform(mutating: true) { try await $0.edit(changes, expected: revision, projectID: projectID) }
        if error == nil && state["document"]["selection"]["text"] != .null && touchTool == "Select" { await beginText() }
    }
    /// A context-menu press selects what the engine's Select-tool tap would: pointer down and up at `point` with the Select
    /// tool and multiselect off. Unlike `gesture` it never begins text editing; `touchTool` is left alone.
    func selectAt(_ point: CGPoint, tolerance: Double) async {
        let changes = gestureOps([point], tolerance: tolerance, complete: true, forceSelect: true), revision = state["revision"].number, projectID = snapshot?.projectID
        clearGesturePreview()
        await perform(mutating: true) { try await $0.edit(changes, expected: revision, projectID: projectID) }
    }
    func finishPath(closed: Bool = false, cancel: Bool = false) async {
        clearGesturePreview()
        await batch([.object(["kind": .string("finish"), "closed": .bool(closed), "cancel": .bool(cancel)])])
        touchTool = "Select"
    }
    func batch(_ ops: [DeckValue]) async { let revision = state["revision"].number, projectID=snapshot?.projectID; await perform(mutating: true) { try await $0.edit(ops, expected: revision, projectID: projectID) } }
    func toggleSlide(_ id:DeckValue) async {
        var ids=state["document"]["selection"]["slides"].array
        if let index=ids.firstIndex(of:id) {ids.remove(at:index)} else {ids.append(id)}
        await command("slide.selectSlides",["ids":.array(ids)])
    }
    func setView(_ mode: String) async {
        viewMode = mode
        if mode == "Outline" { do { outline = try await worker.query("ui.outline", projectID:snapshot?.projectID) } catch { self.error = error.localizedDescription } }
        if mode == "Reading" { reading = true; await show("start", from: Int(state["document"]["selection"]["slide"].number)) }
    }
    func loadPreferences() async {
        do { preferences = try await worker.query("ui.prefs", projectID:snapshot?.projectID); showingPreferences = true } catch { self.error = error.localizedDescription }
    }
    func savePreferences(_ values: DeckValue) async {
        do { try await worker.preferences(values, projectID:snapshot?.projectID); preferences = values; showingPreferences = false } catch { self.error = error.localizedDescription }
    }
    func export(_ format: String, options: [String: DeckValue] = [:]) async {
        if let url = await exported(format, options: options) { exportURL = url }
    }
    /// The exported file; nil when a task runs or the export failed, which the banner says.
    func exported(_ format: String, options: [String: DeckValue] = [:]) async -> URL? {
        guard !busy else { return nil }; busy = true; defer { busy = false }
        do {
            let url = try await worker.export(format: format, options: options, projectID:snapshot?.projectID)
            error = nil
            return url
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
    func show(_ action: String, from: Int? = nil, slide: Int? = nil, params: [String: DeckValue] = [:]) async {
        if busy {
            if presenting && action != "tick" { pendingShow.append((action, from, slide, params)) }
            return
        }
        let request = action == "tick" && !pendingShow.isEmpty ? pendingShow.removeFirst() : (action, from, slide, params)
        busy = true; defer { busy = false }
        do {
            showSnapshot = try await worker.show(request.0, from: request.1, slide: request.2, params: request.3, projectID:snapshot?.projectID)
            presenting = showSnapshot?.state["active"].flag == true
            if let url = showSnapshot?.state["openUrl"].text, !url.isEmpty { showURL = URL(string: url) }
            if !presenting && showSnapshot?.state["rehearse"].flag == true { rehearsalTimings = showSnapshot?.state["timings"].array ?? [] }
            mediaState = showSnapshot?.state["media"] ?? .null; updateAudio()
            if !presenting {
                pendingShow = []; audio.stop()
                if reading { viewMode = "Normal" }; reading = false
                let after = try await worker.snapshot(projectID: snapshot?.projectID)
                formatState = (try? await worker.query("format.state", projectID: after.projectID)) ?? .null
                snapshot = after
            }
            error = nil
        } catch { self.error = error.localizedDescription; presenting = false }
    }
    /// Keeps the rehearsal's timings. They are taken at once: the question that asks for them clears `rehearsalTimings` as it
    /// closes, before the save starts.
    func keepRehearsal() {
        let timings = rehearsalTimings
        rehearsalTimings = []
        Task { if await whenFree() { await saveRehearsal(timings) } }
    }
    func saveRehearsal(_ timings: [DeckValue]) async {
        await batch(timings.map { .object(["id": .string("transition.timing"), "params": .object(["index": $0["index"], "after": $0["ms"], "onClick": .bool(true)])]) })
    }
    func interruptPlayback() async {
        audio.stop()
        guard let projectID=snapshot?.projectID else {return}
        while busy {try? await Task.sleep(for:.milliseconds(50))}
        guard projectID==snapshot?.projectID else {return}
        do {mediaState=try await worker.media("pauseAll",projectID:projectID)} catch {self.error=error.localizedDescription}
    }
    func suspendPlayback() async {
        suspended = true; audio.stop(); clearGesturePreview()
        guard let projectID=snapshot?.projectID else {return}
        while busy {try? await Task.sleep(for:.milliseconds(50))}
        if presenting {await show("end")}
        _ = try? await worker.media("stopAll",projectID:projectID)
        mediaState = .null
    }
    func back() async {
        closing = true
        defer { closing = false }
        // A live Ask Senko message stops (closing the panel's chat ends it `.stopped`), squashes and lets go first; then
        // the close waits out any task that took the deck in between (plan ruling 4; Review Focus 2). The wait is bounded
        // as SlidesCanvasMenu.waitIdle's (10 s, 30 ms polls). Past it, a host still holding the deck (a picture generation
        // that outlives Stop) is made to let go, so the close goes ahead; any other task keeps the deck open, as a Done
        // tapped mid-task always did.
        if askHost != nil || askHolding {
            if !(await stopAsk(bound: askStopBound)) { await askHost?.abandonHold() }
            let end = ContinuousClock.now + .seconds(10)
            while busy, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        }
        guard !busy else { return }
        await renameOnClose()
        audio.stop(); _ = try? await worker.media("stopAll", projectID:snapshot?.projectID); await worker.close(projectID:snapshot?.projectID); mediaState = .null;videoFrames = [:];snapshot = nil; formatState = .null; noteDrafts = [:]; await load()
        dropAsk()
    }
    var state: DeckValue { snapshot?.state ?? .null }
    var selected: [DeckValue] { state["document"]["selection"]["shapes"].array }
    func enabled(_ id: String) -> Bool { !busy && snapshot?.commands.array.first { $0["id"].text == id }?["enabled"].flag == true }
    /// The commands the engine enabled in the last snapshot, whether or not a task runs: the keys pass `busy` to
    /// SlideKeys.outcome themselves, so a key the editor would take is swallowed mid-task instead of leaking (ruling 22).
    /// `enabled(_:)` stays false while busy for buttons and menus.
    var enabledCommands: Set<String> {
        Set(snapshot?.commands.array.filter { $0["enabled"].flag }.map { $0["id"].text } ?? [])
    }
    /// The current slide's index (the selection's).
    var currentSlide: Int { Int(state["document"]["selection"]["slide"].number) }
}
