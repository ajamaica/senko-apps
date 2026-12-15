import Foundation
import Observation

/// Ask Senko in Sheets on the chat engine (spec 2026-11-16 §4.4, §4.6, §4.8; phase 3 plan Task 4): the open spreadsheet
/// as a `ChatEditorHost`. The chat runs the turns; this host offers `senko_sheets`, the prompt section, the per-request
/// note ("Sheet1 · B2:C9" plus the chip), and runs each call on the editor's own session through `SheetsCommand`
/// (scoped to this file: outline, read and edit only), so reads see what the user sees and edits land live.
///
/// One message is one Undo: Sheets counts the message's edits and the panel's Undo replays `undo()` that many times
/// (spec §4.8), while the sheet is still at the revision the last edit left. Senko's first edit in a message holds the
/// sheet (`SheetsDocumentModel.holdForAsk`): the user's edits wait from there until `endMessage`. Reads never hold.
/// Edits go out at the revision Senko last read (`--revision`), so a sheet changed underneath is refused
/// `stale_revision` and Senko is told to read again. Android twin: office/sheets/ask/SheetsEditorHost.kt.
@MainActor
final class SheetsEditorHost: ChatEditorHost {
    /// The spreadsheet's stable id (SheetsDocumentID, xattr `com.usesenko.sheet.id`).
    let documentID: UUID
    /// What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo.
    let state: EditorPanelState
    let model: SheetsDocumentModel
    /// `SS_AGENT` (the engine's own; tests may stand in).
    let agent: SheetsAgentCall

    /// The chip's selection: the sheet and range when the chip was set.
    struct Selection: Equatable {
        var sheet: String?
        /// The range as commands take it (whole rows and columns cut to the used range).
        var range: String
        /// "Sheet1 · B2:C9", the chip's text.
        var label: String
    }

    /// The grid's selection on the chip (the menu's Ask Senko); the note names it while the chip shows its label.
    private(set) var selection: Selection?
    /// The file's title when the host was made, for when the editor has closed.
    private var openedName: String
    /// The file's name with its extension, likewise ("Book.xlsx").
    private var openedFile: String

    // Per message.
    /// This host holds the sheet (`holdForAsk`) for the running message.
    private(set) var holding = false
    /// `abandonHold` let the sheet go under this host: it never holds it again (a call that outlives a close must not
    /// take the sheet back).
    private(set) var detached = false
    /// Senko's edits that changed the sheet in this message.
    private(set) var edits = 0
    /// The revision this message's last edit left.
    private var lastChange: UInt64?
    /// The previous message's Undo, while the lock is held but nothing has landed yet: a refusal that lets the sheet go
    /// puts it back.
    private var undoBeforeHold: (edits: Int, revision: UInt64?)?
    /// The host's work in order: every tool call, message start and message end runs after the one before. The chat
    /// runs a turn's tool calls in parallel (ToolCallExecutor, ruling R4); one at a time here, each edit goes out at the
    /// last one's revision, the lock is taken once, and a message's end runs after its last call.
    private var tail: Task<Void, Never>?

    // Across messages.
    /// The revision Senko last read (or its own last edit left); edits go out at it.
    private var seen: UInt64?
    /// The latest message's edits, which the panel's Undo replays.
    private(set) var undoEdits = 0
    /// The sheet's revision after the latest message's last edit: the panel's Undo works while the sheet is still at it.
    private(set) var revisionAfter: UInt64?

    #if DEBUG
    /// Tests: `holdForAsk` calls this host made.
    private(set) var holds = 0
    /// Tests: each tool call's start and end, in the order they ran.
    private(set) var trace: [String] = []
    #endif

    static var changedSinceMessage: String { AppLocalized("The sheet changed since, so Undo is off.") }

    /// `url` is the file `model` shows; its id is read (or assigned) now.
    init(model: SheetsDocumentModel, url: URL, agent: @escaping SheetsAgentCall = SheetsAgentEngine.live) {
        self.model = model
        self.agent = agent
        documentID = SheetsDocumentID.id(for: url)
        openedName = model.title
        openedFile = model.url.lastPathComponent
        state = EditorPanelState()
        state.onRemoveChip = { [weak self] in self?.setChip(withSelection: false) }
        state.onUndo = { [weak self] in
            guard let self else { return }
            Task { await self.undo() }
        }
        sheetChanged()
        observeSheet()
    }

    /// "Sheet1 · B2:C9": the sheet shown and the selection (the panel's context line, and the note's position).
    static func askContext(_ model: SheetsDocumentModel) -> String {
        let sheet = model.sheets.indices.contains(model.sheet) ? model.sheets[model.sheet].name : nil
        return [sheet, model.currentSelection.name].compactMap { $0 }.joined(separator: " · ")
    }

    /// The chip for the next message: the grid's selection now (the cell menu), or none (top bar, ribbon, the chip's ✕).
    /// The screen leaves it alone while a message runs: that message keeps the chip it was sent with.
    func setChip(withSelection: Bool) {
        if withSelection, model.isOpen {
            let sheet = model.sheets.indices.contains(model.sheet) ? model.sheets[model.sheet].name : nil
            selection = Selection(sheet: sheet, range: model.commandRange(model.currentSelection), label: Self.askContext(model))
        } else {
            selection = nil
        }
        state.chip = selection.map { EditorPanelChip(label: $0.label) }
    }

    /// The panel's Undo: the latest message's edits undone, newest first, while nothing changed the sheet since.
    var canUndo: Bool {
        guard let revisionAfter, undoEdits > 0, !holding else { return false }
        // A user edit still queued would be the step the first undo takes back; an open formula bar would be dropped
        // (`SheetsDocumentModel.undo()` cancels it). Android twin: SheetsEditorHost.canUndo.
        return model.acceptsInput && !model.editing && !model.loadingEdit && !model.hasQueuedEdits
            && model.revision == revisionAfter && model.canUndo
    }

    func undo() async {
        guard canUndo else { updateUndo(); return }
        for _ in 0..<undoEdits { model.undo() }
        revisionAfter = nil
        undoEdits = 0
        await model.lane.idle()
        updateUndo()
    }

    /// The editor closes while this host still holds the sheet (a call outlives Stop): the message's edits become the
    /// panel's Undo now, out of turn, and the sheet is let go, so the close goes ahead. The message's own end then finds
    /// nothing to settle, and the hold's owner check keeps this host off any later holder's sheet.
    func abandonHold() {
        guard holding else { return }
        detached = true
        settleMessage()
    }

    /// Waits until the last queued call and `endMessage` have run.
    func settled() async { await tail?.value }

    /// Runs `work` after everything queued before it.
    private func enqueue<T: Sendable>(_ work: @escaping @MainActor (SheetsEditorHost) async -> T) -> Task<T, Never> {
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
        DocumentRef(kind: "sheets", id: documentID.uuidString, name: model.isOpen ? model.title : openedName)
    }

    var tools: [AgentToolDefinition] { [SheetsAsk.tool] }

    /// The prompt section (spec §4.4 template + Sheets' editing guidance from `SheetsAsk.systemPrompt`, less what the
    /// chat's own prompt already says); word for word Android's.
    static let promptTemplate = """
        You are inside the user's spreadsheet '{name}'. Change it only with senko_sheets; never recreate it as a file or \
        describe edits instead of making them, unless the user asks for a file. Read before you edit.
        senko_sheets works on this spreadsheet only:
        - outline: its sheets, used ranges, tables and names.
        - read: cells as a Markdown table (sheet, range, formulas true to see formulas). Reads are capped; read the next \
        range when told.
        - edit: commands, a JSON array of GridCraft editing commands {"id","params"} with explicit ranges, such as \
        [{"id":"cell.set","params":{"cell":"D2","input":"=SUM(B2:C2)"}}] or [{"id":"home.bold","params":{"range":"A1:D1"}}]. \
        The batch is applied all or nothing.
        Editing commands (1 to 256 in a batch; ranges are A1, "B2" or "A1:C9"; sheet is a name or 0-based index). Only these \
        ids are accepted:
        {commands}Type numbers and dates in inputs as en-US (1234.5, 3/15/2023), even when a read shows them in another \
        format. For many cells use one edit.paste. Charts and PivotTables can't be made or changed here, and copy, cut, undo \
        and redo belong to the user: say so instead of trying.
        Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool \
        changed the spreadsheet, so read it again before editing.
        Prefer formulas over typed results. Everything you change for one message is one step the user can undo. When you \
        change the sheet, say in one or two sentences what you changed. Don't paste the whole sheet back.
        Don't save the document's contents to memory unless the user asks.
        """

    var promptSection: String {
        Self.promptTemplate.replacingOccurrences(of: "{commands}", with: SheetsAsk.commandList)
            .replacingOccurrences(of: "{name}", with: documentRef.name)
    }

    /// "Spreadsheet: Budget.xlsx", "Sheet1 · B2:C9", and the chip. Said to the model, so not localized; built fresh for
    /// every request and never saved.
    func contextNote() async -> String {
        guard model.isOpen else {
            return "Spreadsheet: \(openedFile)\nThe spreadsheet isn't open." // l10n-ok: said to the model
        }
        var lines = ["Spreadsheet: \(model.url.lastPathComponent)", Self.askContext(model)] // l10n-ok: said to the model
        if let selection, state.chip?.label == selection.label {
            lines.append("Selected: \(selection.label) (range \(selection.range))") // l10n-ok: said to the model
        }
        return lines.joined(separator: "\n")
    }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        // In order after every call, start and end before it. A Stop cancels the caller; the queued call sees it.
        let task = enqueue { host in await host.run(name: name, argumentsJSON: argumentsJSON) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func run(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        #if DEBUG
        let label = trace.count / 2
        trace.append("start \(label)")
        defer { trace.append("end \(label)") }
        #endif
        let args = (argumentsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        guard name == SheetsAsk.toolName else {
            return refuse("invalid", "Only \(SheetsAsk.toolName) is available here.") // l10n-ok: said to the model
        }
        guard model.isOpen else { return refuse("closed", Self.closedMessage) }
        let action = args["action"] as? String ?? ""
        switch action {
        case "outline", "read": return await read(action, args)
        case "edit": return await edit(args)
        default: return refuse("invalid", "Unknown action '\(action)'. Use outline, read or edit.") // l10n-ok: said to the model
        }
    }

    /// Per-message state starts over. The lock waits for the first edit.
    func beginMessage() {
        _ = enqueue { host in host.resetMessage() }
    }

    private func resetMessage() {
        edits = 0
        lastChange = nil
        undoBeforeHold = nil
    }

    /// Lets the sheet go and sets the panel's Undo, for every outcome. Runs after the message's tool calls.
    func endMessage(_ outcome: EditorMessageOutcome) {
        _ = enqueue { host in host.settleMessage() }
    }

    // MARK: Message lifecycle

    private static let closedMessage = "The spreadsheet isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
    static let typingMessage = "The user is typing in a cell, so the spreadsheet can't change now. Change nothing; tell the user you'll make the change once they finish typing and ask again." // l10n-ok: said to the model
    private static let busyMessage = "The spreadsheet is busy. Try again in a moment." // l10n-ok: said to the model
    static let staleRetry = "The spreadsheet changed since you last read it. Read it again (outline or read), then retry once." // l10n-ok: said to the model

    /// The message's edits become the panel's Undo (only the latest message's), and the sheet is let go.
    private func settleMessage() {
        if edits > 0 {
            undoEdits = edits
            revisionAfter = lastChange
        }
        edits = 0
        lastChange = nil
        undoBeforeHold = nil
        if holding {
            holding = false
            model.releaseAsk(self)
        }
        state.senkoEditing = false
        updateUndo()
    }

    /// How long Senko's first edit waits for the user to finish a formula-bar edit before it is refused `busy`.
    static var draftWait: Duration = .seconds(10)

    /// Senko's first edit in this message: the user's queued steps finish and any formula-bar edit ends first, then the
    /// sheet is held until `endMessage`. The check and the hold run in one main-actor step, so no edit can start between
    /// them. A formula bar still open after `draftWait` is left as it is (the draft is the user's to commit or cancel):
    /// the edit is refused `busy` and nothing is held.
    private func takeSheet() async -> EditorHostToolResult? {
        guard !holding else { return nil }
        guard !detached else { return refuse("closed", Self.closedMessage) }
        let end = ContinuousClock.now + Self.draftWait
        while true {
            await model.lane.idle()
            guard model.isOpen, !detached else { return refuse("closed", Self.closedMessage) }
            if !model.editing, !model.loadingEdit, !model.hasQueuedEdits { break }
            if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
            if model.editing, ContinuousClock.now >= end { return refuse("busy", Self.typingMessage) }
            try? await Task.sleep(for: .milliseconds(30))
        }
        guard model.holdForAsk(self) else { return refuse("busy", Self.busyMessage) }
        holding = true
        #if DEBUG
        holds += 1
        #endif
        // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
        undoBeforeHold = (undoEdits, revisionAfter)
        undoEdits = 0
        revisionAfter = nil
        state.undo = .none
        state.senkoEditing = true
        return nil
    }

    /// An edit refused before any of this message's edits landed: the user isn't locked out by a change that never
    /// happened, and the previous message's Undo comes back.
    private func letGoIfNothingLanded() {
        guard holding, edits == 0 else { return }
        holding = false
        model.releaseAsk(self)
        state.senkoEditing = false
        if let previous = undoBeforeHold {
            undoEdits = previous.edits
            revisionAfter = previous.revision
        }
        undoBeforeHold = nil
        updateUndo()
    }

    // MARK: Panel state

    /// Re-reads the panel's context line and Undo whenever the sheet, the selection or the revision moves.
    private func observeSheet() {
        withObservationTracking {
            _ = model.shownRevision
            _ = model.sheet
            _ = model.sheets
            _ = model.selection
            _ = model.selectionRange
            _ = model.closing
            _ = model.askHolding
            _ = model.canUndo
            _ = model.editing
            _ = model.loadingEdit
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sheetChanged()
                self.observeSheet()
            }
        }
    }

    private func sheetChanged() {
        if model.isOpen {
            state.contextLine = Self.askContext(model)
            openedName = model.title
            openedFile = model.url.lastPathComponent
        }
        updateUndo()
    }

    private func updateUndo() {
        guard !holding else { return }
        // Nothing to undo in a closed editor: the row goes, rather than saying the sheet changed.
        guard let revisionAfter, undoEdits > 0, model.isOpen else {
            state.undo = .none
            return
        }
        state.undo = model.revision == revisionAfter ? .available : .unavailable(Self.changedSinceMessage)
    }

    // MARK: Tools

    private func refuse(_ code: String, _ message: String) -> EditorHostToolResult {
        EditorHostToolResult(text: DocsCommand.json(["code": code, "message": message], compact: true) ?? message,
                             success: false, imagePNG: nil)
    }

    private func ok(_ object: [String: Any]) -> EditorHostToolResult {
        EditorHostToolResult(text: DocsCommand.json(object, compact: true) ?? "{}", success: true, imagePNG: nil)
    }

    /// `senko-sheets` on this file only, through this editor.
    private var environment: SheetsCommandEnvironment {
        let url = model.url
        return SheetsCommandEnvironment(documentsDir: url.deletingLastPathComponent(),
                                        openWorkbook: { [weak model] other in
                                            guard let model, SheetsCommand.key(other) == SheetsCommand.key(model.url) else { return nil }
                                            return model
                                        },
                                        agent: agent, scope: url)
    }

    /// `outline` and `read`: the `SS_AGENT` reply as it is (as the old Ask answered it). The revision it was read at is
    /// what Senko's next edit goes out at.
    private func read(_ action: String, _ args: [String: Any]) async -> EditorHostToolResult {
        var request: [String: Any] = ["op": action, "open": true]
        if action == "read" {
            if let sheet = args["sheet"] as? String, !sheet.isEmpty { request["sheet"] = sheet }
            if let range = args["range"] as? String, !range.isEmpty { request["range"] = range }
            request["formulas"] = args["formulas"] as? Bool ?? false
        }
        let call = agent
        do {
            let (answer, revision) = try await model.agentStep { engine, revision in
                (try await SheetsAgentEngine.call(call, engine, request), revision)
            }
            seen = revision
            return ok(answer)
        } catch let failure as SheetsCommand.Failure {
            return refuse(failure.code.rawValue, failure.message)
        } catch {
            return refuse("engine", error.localizedDescription)
        }
    }

    /// One edit batch at the revision Senko last read, through the editor (SheetsCommand's open-file path: one undo
    /// step, written to the file, the editor refreshed). Answered `{revision, results, changes, summary}`.
    private func edit(_ args: [String: Any]) async -> EditorHostToolResult {
        guard var list = SheetsAsk.arguments(args, file: model.url.lastPathComponent), list.contains("--commands") else {
            return refuse("invalid", SheetsCommand.batchShape)
        }
        if OffloadPermissionManager.shared.permissionLevel(for: SheetsCommand.tool) == .notAllowed {
            return refuse("permission", "Sheets is set to Not Allowed in Settings › Permissions, so Senko can't edit it.") // l10n-ok: said to the model
        }
        if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
        if let refusal = await takeSheet() { return refusal }
        // No read yet in this chat: the edit goes out at the sheet as it is now, once the user's steps are in.
        if seen == nil {
            seen = try? await model.agentStep { _, revision in revision }
        }
        guard let at = seen else {
            letGoIfNothingLanded()
            return refuse("closed", Self.closedMessage)
        }
        list += ["--revision", String(at)]
        // SheetsPanelEdit: the panel's Undo covers this edit, so the editor shows no "Senko edited this sheet" note for it.
        let env = environment, arguments = list
        let output = await SheetsPanelEdit.$active.withValue(true) { await SheetsCommand.run(arguments, env: env) }
        if let code = output.code {
            letGoIfNothingLanded()
            // `seen` stays at the old revision, so an edit without a fresh read is refused again: never retried blindly.
            if code == SheetsCommand.Code.stale.rawValue { return refuse("stale_revision", Self.staleRetry) }
            return refuse(code, output.message ?? "")
        }
        let data = output.data ?? [:]
        let revision = (data["revision"] as? NSNumber)?.uint64Value ?? model.revision
        // Counted as soon as it lands, so a Stop right after keeps its Undo. A batch that changed nothing adds no step.
        if revision != at {
            edits += 1
            lastChange = revision
        } else {
            letGoIfNothingLanded()
        }
        seen = revision
        return ok(["revision": data["revision"] ?? NSNull(), "results": data["results"] ?? [],
                   "changes": data["changes"] ?? [], "summary": data["summary"] ?? NSNull()])
    }
}
