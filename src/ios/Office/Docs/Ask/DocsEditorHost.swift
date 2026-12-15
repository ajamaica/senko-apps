import Foundation
import Observation

/// Ask Senko in Docs on the chat engine (spec 2026-11-16 §4.4, §4.6, §4.8; phase 5 plan Task 2): the open document as a
/// `ChatEditorHost`. The chat runs the turns; this host offers `senko_docs_edit`, the prompt section, the per-request note
/// (name, word count, the cursor's block and the chip), and runs each call on the editor's own WordCraft session (the
/// surface `senko-docs` uses on an open document: read, outline, edit, append), so reads see what the user sees and
/// edits land live.
///
/// One message is one Undo step: Senko's first change (an edit, an append, or the chat's own `senko-docs` write to this
/// document) holds the document (`OfficeEditorModel.holdForAsk`: the editor lock, the autosave held) and sends
/// `WD_HISTORY_MARK`; `endMessage` squashes everything since into one "Senko Edit" step (`WD_HISTORY_SQUASH`), saves once,
/// lets the document go and sets the panel's Undo, for every outcome. A message that marked but changed nothing unmarks.
/// Reads never mark or hold. The user's typing before the first change lands ahead of the mark; an edit at ids read
/// before it is refused `stale_ids` and Senko is told to read again. The panel's Undo is guarded by the squash's revision.
/// Android twin: office/docs/ask/DocsEditorHost.kt.
@MainActor
final class DocsEditorHost: ChatEditorHost {
    /// The document's stable id (DocsDocumentID, xattr `com.usesenko.doc.id`), as a UUID string.
    let documentID: String
    /// What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo.
    let state: EditorPanelState
    let editor: OfficeEditorModel
    /// The editor's WordCraft session when the host was made: the host only ever edits it.
    let canvas: DocsCanvasSession
    /// The chat session this host's panel is attached to: the chat's `senko-docs` writes to this document are routed
    /// here only when they come from it (`messageHost(for:session:)`).
    var chatSessionID: () -> String? = { nil }
    /// `abandonHold` let the document go under this host (the editor closed mid-message): it never holds it again, and
    /// the chat's writes no longer come here.
    private(set) var detached = false

    /// The chip's selection (an entry point with a text selection); the note names it while the chip shows its label.
    private(set) var selection: DocsSelectionChip?
    /// The document's name when the host was made, for when the editor has closed.
    private var openedName: String

    // Per message.
    /// A user message is running (between `beginMessage` and `endMessage`), as the chat sees it: `messageHost` routes by it.
    private var inMessage = false
    /// A message is running as the host's queue sees it (from its start to its end in the queue). Senko's first change
    /// takes the lock only then (review Important 1): a routed write that found the host while the message ran but reached
    /// the queue after its end would otherwise hold the document with nothing left to let go.
    private var messageActive = false
    /// This host holds the document (`holdForAsk`) for the running message.
    private(set) var holding = false
    /// `WD_HISTORY_MARK` was sent for this message.
    private var marked = false
    /// Senko's changes that added an undo step in this message (its edits and appends, routed `senko-docs` writes).
    private var steps = 0
    /// The previous message's Undo, while the lock is held but nothing has landed yet: a refusal that lets the document
    /// go puts it back.
    private var undoBeforeHold: (after: UInt64?, failed: Bool)?
    /// The host's work in order: every tool call, routed write, message start and message end runs after the one
    /// before. The chat runs a turn's tool calls in parallel (ToolCallExecutor); one at a time here, the mark is taken
    /// once and a message's squash runs after its last call.
    private var tail: Task<Void, Never>?

    // Across messages.
    /// The document's revision after the latest squash: the panel's Undo works while the document is still at it.
    private(set) var revisionAfter: UInt64?
    /// The latest message's squash failed with more than one step of Senko's: WordCraft's Undo would take back only the
    /// last one, so the panel's Undo stays off rather than claim the whole message.
    private var squashFailed = false
    /// The canvas's reload count `revisionAfter` belongs to (final review I1). A reload starts the revision over at 1, so
    /// the user's typing after it can bring the revision back to `revisionAfter`: the panel's Undo would then undo that
    /// typing. Any reload since drops the message's Undo (`forgetUndoAfterReload`).
    private var undoReloads = 0

    #if DEBUG
    /// Tests: `WD_HISTORY_MARK`, `holdForAsk`, `WD_HISTORY_SQUASH` (landed) and `WD_HISTORY_UNMARK` calls this host made.
    private(set) var marks = 0
    private(set) var holds = 0
    private(set) var squashes = 0
    private(set) var unmarks = 0
    #endif

    static var changedSinceMessage: String { AppLocalized("The document changed since, so Undo is off.") }

    /// Nil when `editor` has no open WordCraft document: the host is for the document open now.
    init?(editor: OfficeEditorModel) {
        guard !editor.isClosed, let canvas = editor.wordcraft, canvas.isOpen else { return nil }
        self.editor = editor
        self.canvas = canvas
        documentID = DocsDocumentID.id(for: editor.session.url).uuidString
        openedName = editor.title
        undoReloads = canvas.reloads
        state = EditorPanelState()
        state.onRemoveChip = { [weak self] in self?.setChip(selection: nil) }
        state.onUndo = { [weak self] in
            guard let self else { return }
            Task { await self.undo() }
        }
        Self.register(self)
        documentChanged()
        observeDocument()
    }

    /// The chip for the next message: the text selection an entry point was opened with (`selectionChip(for:)`), or none
    /// (the top bar, the chip's ✕). The screen leaves it alone while a message runs: that message keeps its chip.
    func setChip(selection: DocsSelectionChip?) {
        self.selection = selection
        state.chip = selection.map { EditorPanelChip(label: $0.label) }
    }

    /// The editor's text selection as a chip: its text and the ids of the body blocks it touches; nil for a caret.
    static func selectionChip(for editor: OfficeEditorModel) async -> DocsSelectionChip? {
        guard let canvas = editor.wordcraft, canvas.isOpen else { return nil }
        await canvas.idle()
        guard !canvas.isCollapsed else { return nil }
        let start = canvas.selectionStart, end = canvas.selectionEnd
        let text = canvas.textIndex.text(from: start, to: end) ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let ids = (try? await outlineIDs(canvas)) ?? []
        let first = start.path.first ?? 0, last = max(first, end.path.first ?? first)
        let touched = ids.indices.contains(first) ? Array(ids[first...min(last, ids.count - 1)]) : []
        return DocsSelectionChip(text: text, blockIDs: touched)
    }

    /// The panel's Undo: WordCraft's Undo of the message's one step, while nothing changed the document since the squash
    /// and the user isn't in the middle of something Undo would cut short.
    var canUndo: Bool {
        forgetUndoAfterReload()
        guard let revisionAfter, showsDocument, !holding, !squashFailed else { return false }
        return canvas.revision == revisionAfter && canvas.canUndo && editor.acceptsInput && !editor.isComposing
    }

    func undo() async {
        guard canUndo, let at = revisionAfter else { updateUndo(); return }
        if (try? await canvas.undoSenkoStep(at: at)) == true { revisionAfter = nil }
        updateUndo()
    }

    /// The editor closes while this host still holds the document (a call that outlives Stop keeps the message from
    /// ending): the message's changes are squashed into their one step now, out of turn, saved, and the document is let
    /// go, so the close goes ahead. The message's own end then finds nothing to squash or release, and `detached` keeps
    /// this host off the document from now on.
    func abandonHold() async {
        guard holding else { return }
        detached = true
        await finishMessage()
    }

    /// Waits until the last queued call, start and end have run (the squash and the release included).
    func settled() async { await tail?.value }

    /// A host dropped while it holds the document (its panel's chat went away mid-message) lets go through the editor
    /// (review M3): `releaseOrphanedAsk` squashes what landed and ends the lock.
    isolated deinit {
        let editor = editor
        Task { await editor.releaseOrphanedAsk() }
    }

    /// Runs `work` after everything queued before it.
    private func enqueue<T: Sendable>(_ work: @escaping @MainActor (DocsEditorHost) async -> T) -> Task<T, Never> {
        let previous = tail
        let task = Task { @MainActor [self] in
            await previous?.value
            return await work(self)
        }
        tail = Task { _ = await task.value }
        return task
    }

    // MARK: The chat's senko-docs on this document

    private final class Attached {
        weak var host: DocsEditorHost?
        init(host: DocsEditorHost) { self.host = host }
    }
    /// The live hosts, oldest first. A host is added when it is made and dropped once it goes away.
    private static var attached: [Attached] = []

    private static func register(_ host: DocsEditorHost) {
        attached = attached.filter { $0.host != nil } + [Attached(host: host)]
    }

    private static func live(on url: URL) -> [DocsEditorHost] {
        attached.removeAll { $0.host == nil }
        let key = OfficeDocumentID.key(url)
        return attached.compactMap(\.host).filter { $0.showsDocument && OfficeDocumentID.key($0.editor.session.url) == key }
    }

    /// The host whose message is running on the document at `url` in the chat `session` the write came from, if any:
    /// that chat's `senko-docs` writes go through it (DocsOffloadBridge's `openDocument`), so they land in its message's
    /// one Undo step and respect its lock, and raise no "Updated by Senko" banner. Another chat's write (or one with no
    /// session) never joins the message: while the host holds the document it is refused busy (the editor's
    /// `coreSession`); before Senko's first change it goes to the editor as before and stays its own step. A newer host
    /// never takes the routing from an older one whose message is still running; a detached host never takes it.
    static func messageHost(for url: URL, session: String?) -> DocsEditorHost? {
        guard let session else { return nil }
        return live(on: url).first { $0.inMessage && !$0.detached && $0.chatSessionID() == session }
    }

    /// A host holds the document at `url` for its message.
    static func isHeld(_ url: URL) -> Bool { live(on: url).contains { $0.holding } }

    // MARK: ChatEditorHost

    var documentRef: DocumentRef { DocumentRef(kind: "docs", id: documentID, name: showsDocument ? editor.title : openedName) }

    var tools: [AgentToolDefinition] { [DocsAsk.tool] }

    var promptSection: String { DocsAsk.promptSection(name: documentRef.name) }

    /// "Document: Q3 Report", the word count, the cursor's block and style, and the chip. Said to the model in the
    /// agent-prompts.json wording, so not localized (the chip's label is the user's); built fresh for every request and
    /// never saved.
    func contextNote() async -> String {
        let name = documentRef.name
        let document = SlidesAsk.fill(DocsAsk.Note.document, ["name": name])
        guard showsDocument else { return document + "\n" + DocsAsk.Note.closed }
        await canvas.idle()
        var lines = [document, SlidesAsk.fill(DocsAsk.Note.words, ["words": String(editor.documentInfo().words)])]
        if let blocks = try? await Self.outline(canvas), canvas.focus.path.count >= 1, let index = canvas.focus.path.first,
           blocks.indices.contains(index), let id = blocks[index]["id"] as? String {
            let style = blocks[index]["style"] as? String ?? "Normal"
            lines.append(SlidesAsk.fill(DocsAsk.Note.cursor, ["id": id, "style": style]))
        }
        if let selection, state.chip?.label == selection.label {
            lines.append(SlidesAsk.fill(DocsAsk.Note.selection, ["label": selection.label, "ids": selection.blockIDs.joined(separator: ", "),
                                                                 "text": selection.text]))
        }
        return lines.joined(separator: "\n")
    }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        // In order after every call, start and end before it. A Stop cancels the caller; the queued call sees it.
        let task = enqueue { host in await host.run(name: name, argumentsJSON: argumentsJSON) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func run(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        guard name == DocsAsk.toolName else { return refuse("invalid", DocsAsk.Refusal.unknownTool) }
        guard showsDocument, !detached else { return refuse("closed", DocsAsk.Refusal.closed) }
        let args = (argumentsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        let request: DocsAsk.Request
        switch DocsAsk.request(args) {
        case .success(let value): request = value
        case .failure(let refusal): return refuse(refusal.code, refusal.message)
        }
        do {
            switch request {
            case .outline:
                return ok(["title": documentRef.name, "blocks": try await Self.outline(canvas)])
            case .read(let format, let blocks, let from):
                let read = try Self.object(try await canvas.queued { try await $0.readBlocks(format: format, blocks: blocks, from: from).bytes })
                var answer: [String: Any] = ["title": documentRef.name, "format": format == "json" ? "blocks" : "markdown",
                                             "content": read["content"] ?? ""]
                if let next = read["next"], !(next is NSNull) { answer["next"] = next }
                return ok(answer)
            case .edit(let ops):
                let summary = try await change { canvas, beforeWrite, write in
                    try await canvas.agentApply(ops: ops, owner: true, beforeWrite: beforeWrite, write: write)
                }
                return ok(Self.changed(summary))
            case .append(let markdown):
                let summary = try await change { canvas, beforeWrite, write in
                    try await canvas.agentAppend(markdown: markdown, owner: true, beforeWrite: beforeWrite, write: write)
                }
                return ok(Self.changed(summary))
            }
        } catch let error as DocsCoreError {
            return refuse(error.code, error.message)
        } catch {
            let core = Self.coreError(error)
            return refuse(core.code, core.message)
        }
    }

    /// Per-message state starts over, after the previous message's squash. The mark and the lock wait for the first change.
    func beginMessage() {
        inMessage = true
        _ = enqueue { host in host.resetMessage() }
    }

    private func resetMessage() {
        messageActive = true
        marked = false
        steps = 0
        undoBeforeHold = nil
    }

    /// Squashes the message's changes into one step, saves, lets the document go and sets the panel's Undo, for every
    /// outcome. Runs after the message's tool calls.
    func endMessage(_ outcome: EditorMessageOutcome) {
        inMessage = false
        _ = enqueue { host in await host.finishMessage() }
    }

    // MARK: Message lifecycle

    /// The editor still shows this host's document and hasn't closed it.
    private var showsDocument: Bool { !editor.isClosed && editor.wordcraft === canvas && canvas.isOpen }

    /// The way out of a message: the squash (or the unmark, with nothing of Senko's landed), the save, the release and the
    /// panel's Undo.
    private func finishMessage() async {
        messageActive = false
        let held = holding
        if marked {
            if steps > 0 { await squash() } else { await unmark() }
        }
        if holding {
            // The squash moved the revision: WordCraft hands its .docx over once its queue is done, then the hold's end
            // writes it, once.
            await canvas.idle()
            holding = false
            editor.releaseAsk(self)
        }
        state.senkoEditing = false
        // Nothing of Senko's landed: the previous message's Undo stands (off if the document moved since).
        if held, steps == 0, let previous = undoBeforeHold {
            revisionAfter = previous.after
            squashFailed = previous.failed
        }
        steps = 0
        undoBeforeHold = nil
        updateUndo()
    }

    /// Senko's first change in this message: the document is held (the user's edits are refused from here until
    /// `endMessage`; what they asked for before runs first, ahead of the mark), then the history is marked.
    private func takeDocument() async throws {
        if !holding {
            guard !detached, showsDocument else { throw DocsCoreError(code: "closed", message: DocsAsk.Refusal.closed) }
            // A reload since the last message: its Undo can't come back if this one changes nothing.
            forgetUndoAfterReload()
            // No message is running in the queue: nothing would squash or let go of the hold.
            guard messageActive else { throw DocsCoreError(code: "busy", message: DocsAsk.Refusal.busy) }
            guard editor.holdForAsk(self) else { throw DocsCoreError(code: "busy", message: DocsAsk.Refusal.busy) }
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
        do {
            try await editor.askStep(self) { canvas in try await canvas.historyMark() }
        } catch {
            letGoIfNothingLanded()
            throw Self.coreError(error)
        }
        marked = true
        #if DEBUG
        marks += 1
        #endif
    }

    /// The way out (spec §4.6): every change since the mark becomes one "Senko Edit" step, and its revision guards the
    /// panel's Undo. A refused squash leaves the steps apart: the panel's Undo then covers a lone step only.
    private func squash() async {
        marked = false
        do {
            // The engine's own label, "Senko Edit" (EDIT_LABEL), as every agent edit's step.
            revisionAfter = try await canvas.historySquash()
            #if DEBUG
            squashes += 1
            #endif
        } catch {
            try? await canvas.historyUnmark()
            if steps == 1 { revisionAfter = canvas.revision } else { squashFailed = true }
        }
    }

    private func unmark() async {
        marked = false
        try? await canvas.historyUnmark()
        #if DEBUG
        unmarks += 1
        #endif
    }

    /// A change refused before any of this message's changes landed: the mark goes and the document is let go, so the
    /// user isn't locked out by a change that never happened, and the previous message's Undo comes back.
    private func letGoIfNothingLanded() {
        guard holding, steps == 0 else { return }
        holding = false
        editor.releaseAsk(self)
        state.senkoEditing = false
        if let previous = undoBeforeHold {
            revisionAfter = previous.after
            squashFailed = previous.failed
        }
        undoBeforeHold = nil
        updateUndo()
    }

    private func dropUnlandedMark() async {
        guard steps == 0 else { return }
        if marked { await unmark() }
        letGoIfNothingLanded()
    }

    // MARK: Panel state

    /// Re-reads the panel's context line and Undo whenever the document, its revision or the lock moves.
    private func observeDocument() {
        withObservationTracking {
            _ = canvas.revision
            _ = canvas.reloads
            _ = canvas.canUndo
            _ = canvas.loading
            _ = editor.askHolding
            _ = editor.session.url
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.documentChanged()
                self.observeDocument()
            }
        }
    }

    private func documentChanged() {
        if showsDocument {
            state.contextLine = AppLocalized("\(editor.documentInfo().words) words")
            openedName = editor.title
        }
        updateUndo()
    }

    private func updateUndo() {
        guard !holding else { return }
        forgetUndoAfterReload()
        if squashFailed { state.undo = .unavailable(Self.changedSinceMessage); return }
        guard let revisionAfter else { state.undo = .none; return }
        state.undo = showsDocument && canvas.revision == revisionAfter ? .available : .unavailable(Self.changedSinceMessage)
    }

    /// The editor opened the file again since `revisionAfter` was taken: the message's Undo (and its failed squash) goes.
    private func forgetUndoAfterReload() {
        guard canvas.reloads != undoReloads else { return }
        undoReloads = canvas.reloads
        revisionAfter = nil
        squashFailed = false
    }

    // MARK: Changes

    private typealias Change = @MainActor (DocsCanvasSession, @escaping @MainActor () -> Void, @escaping (Data) throws -> Void) async throws -> Data

    /// One change of Senko's on the document (an edit batch or an append, the tool's or a routed `senko-docs` write's):
    /// the lock and the mark first, then the change on WordCraft's queue (prepare, `write` the prepared .docx, commit as
    /// one undo step). The editor takes the written file as saved; no banner (the panel's Undo covers it). `write` is
    /// the file write: the host's own (atomic, the id kept) unless the routed command brings its own.
    private func change(write: ((Data) throws -> Void)? = nil, _ work: Change) async throws -> Data {
        if Task.isCancelled { throw DocsCoreError(code: "stopped", message: "Stopped.") } // l10n-ok: said to the model
        if OffloadPermissionManager.shared.permissionLevel(for: DocsCommand.tool) == .notAllowed {
            throw DocsCoreError(code: "permission", message: DocsAsk.Refusal.permission)
        }
        // Review M1: another app wrote the file meanwhile. Writing now would replace its version without a word; the
        // conflict is the user's to resolve (it shows once the message ends).
        if editor.session.fileChangedOutside {
            // The editor checks the file (now, or once the hold below ends): a reload or the conflict banner, so the
            // refusal clears.
            editor.outsideChangeNoticed()
            await dropUnlandedMark()
            throw DocsCoreError(code: "conflict", message: DocsAsk.Refusal.changedOutside)
        }
        try await takeDocument()
        let url = editor.session.url
        let writeFile = write ?? { try DocsDocumentID.write($0, to: url) }
        let session = editor.session
        do {
            let summary = try await editor.askStep(self) { canvas in
                try await work(canvas, { session.holdAutosave() }, writeFile)
            }
            session.adoptWrittenFile()
            // A batch that changed nothing adds no undo step.
            if let changed = (try? Self.object(summary))?["changed"] as? [Any], changed.isEmpty {
                await dropUnlandedMark()
            } else {
                steps += 1
            }
            return summary
        } catch let error as DocsAgentWriteError {
            // A routed command's own write failed: it reports that itself (io_error).
            await dropUnlandedMark()
            throw error
        } catch {
            await dropUnlandedMark()
            throw Self.coreError(error)
        }
    }

    /// `senko-docs edit` from this host's chat during its message (DocsHostCore): in the message's step, under its lock.
    fileprivate func routedEdit(ops: Data, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        try await routed(write: write) { canvas, beforeWrite, write in
            try await canvas.agentApply(ops: ops, owner: true, beforeWrite: beforeWrite, write: write)
        }
    }

    /// `senko-docs append` from this host's chat during its message.
    fileprivate func routedAppend(markdown: String, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        try await routed(write: write) { canvas, beforeWrite, write in
            try await canvas.agentAppend(markdown: markdown, owner: true, beforeWrite: beforeWrite, write: write)
        }
    }

    private func routed(write: @escaping @Sendable (Data) throws -> Void, _ work: @escaping Change) async throws -> Data {
        let task = enqueue { host -> Result<Data, any Error> in
            guard host.showsDocument, !host.detached else { return .failure(DocsCoreError(code: "io_error", message: "The editor closed.")) } // l10n-ok: said to the model
            // The message it was routed to has ended (Stop) since `messageHost` found it: refused, nothing held.
            guard host.messageActive else { return .failure(DocsCoreError(code: "busy", message: DocsAsk.Refusal.busy)) }
            do {
                return .success(try await host.change(write: { data in
                    do { try write(data) } catch { throw DocsAgentWriteError() }
                }, work))
            } catch {
                return .failure(error)
            }
        }
        return try await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }.get()
    }

    // MARK: Tools

    private func refuse(_ code: String, _ message: String) -> EditorHostToolResult {
        EditorHostToolResult(text: DocsCommand.json(["code": code, "message": message], compact: true) ?? message, success: false, imagePNG: nil)
    }

    private func ok(_ object: [String: Any]) -> EditorHostToolResult {
        EditorHostToolResult(text: DocsCommand.json(object, compact: true) ?? "{}", success: true, imagePNG: nil)
    }

    /// An edit's answer: how many blocks the body has now and which changed.
    private static func changed(_ summary: Data) -> [String: Any] {
        let object = (try? object(summary)) ?? [:]
        return ["ok": true, "blocks": object["blocks"] ?? NSNull(), "changed": object["changed"] ?? []]
    }

    /// The engine's refusal as the tool's: `stale_ids` names the ids and says to read again; the rest keep their code.
    private static func coreError(_ error: Error) -> DocsCoreError {
        if let core = error as? DocsCoreError { return core }
        guard let bridge = error as? DocsEngine.BridgeError else {
            return DocsCoreError(code: "engine", message: error.localizedDescription)
        }
        if bridge.code == "stale_ids" {
            return DocsCoreError(code: "stale_ids", message: "\(bridge.message): \(bridge.ids.joined(separator: ", ")). \(DocsAsk.Refusal.staleIds)",
                                 ids: bridge.ids)
        }
        return DocsCoreError(code: bridge.code.isEmpty ? "engine" : bridge.code, message: bridge.message, ids: bridge.ids)
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        return object
    }

    /// WD_OUTLINE's blocks (`{id, type, style?, list?, text}`), after the queued edits.
    private static func outline(_ canvas: DocsCanvasSession) async throws -> [[String: Any]] {
        let outline = try object(try await canvas.queued { try await $0.outline().bytes })
        return outline["blocks"] as? [[String: Any]] ?? []
    }

    private static func outlineIDs(_ canvas: DocsCanvasSession) async throws -> [String] {
        try await outline(canvas).compactMap { $0["id"] as? String }
    }
}

// MARK: senko-docs through the host

extension DocsEditorHost: DocsOpenDocument {
    func prepareForAgent() { editor.prepareForAgent() }

    /// What `senko-docs` from this host's chat runs on while its message is going: reads on the editor's session as
    /// usual, writes through the host (DocsHostCore).
    var coreSession: (any DocsCoreSession)? {
        guard let base = editor.coreSession else { return nil }
        return DocsHostCore(host: self, reads: base)
    }
}

/// `senko-docs` on a document whose Ask Senko message is running in the same chat: reads go to the editor's own session,
/// `edit` and `append` become the message's own changes (`DocsEditorHost.routedEdit`/`routedAppend`).
private final class DocsHostCore: DocsCoreSession, @unchecked Sendable {
    private weak var host: DocsEditorHost?
    private let reads: any DocsCoreSession

    init(host: DocsEditorHost, reads: any DocsCoreSession) {
        self.host = host
        self.reads = reads
    }

    @MainActor private func current() throws -> DocsEditorHost {
        guard let host else { throw DocsCoreError(code: "io_error", message: "The editor closed.") } // l10n-ok: said to the model
        return host
    }

    func applyAgentEdit(ops: Data, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        try await current().routedEdit(ops: ops, write: write)
    }

    func appendAgentMarkdown(_ markdown: String, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        try await current().routedAppend(markdown: markdown, write: write)
    }

    func readBlocks(format: String, blocks: [String]?, from: String?) async throws -> Data {
        try await reads.readBlocks(format: format, blocks: blocks, from: from)
    }

    func outline() async throws -> Data { try await reads.outline() }

    /// Never on its own: `applyAgentEdit` keeps prepare, write and commit in one step.
    func prepareAgentEdit(ops: Data) async throws -> (summary: Data, docx: Data) {
        throw DocsCoreError(code: "unsupported", message: "Edit through applyAgentEdit.") // l10n-ok: said to the model
    }

    func commitEdit() async throws { throw DocsCoreError(code: "unsupported", message: "Edit through applyAgentEdit.") } // l10n-ok: said to the model
    func cancelEdit() async {}
    func markdown() async throws -> String { try await reads.markdown() }
    func setMarkdown(_ markdown: String) async throws { try await reads.setMarkdown(markdown) }
    func docx() async throws -> Data { try await reads.docx() }
    func pdf() async throws -> Data { try await reads.pdf() }
    func close() async {}
}
