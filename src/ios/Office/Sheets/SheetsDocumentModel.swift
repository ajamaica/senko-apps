import Foundation
import Observation
import UIKit

/// One open spreadsheet (Sheets screen): the engine session, the selection, the formula bar's
/// edit, the grid's editing commands (clipboard, fill, insert and delete, sort and filter, the
/// sheet tabs), undo and redo, and autosave. Every ordered engine step (reading the selected cell,
/// mirroring the selection, edits, undo, redo, sheet switches, saves, close) goes through one
/// `SheetsLane`, so a close can't overtake a save and an edit always starts from the cell's real
/// content. Engine calls run on the Sheets queue; this model only awaits them on the main actor.
/// (The grid's viewport reads take no revision and stay outside the lane.)
///
/// U-3, "warn once, then edit": when a save of this file would remove something (`droppedList`),
/// the first content-changing action of the open asks first (`changePrompt`). Keep Editing runs
/// the action and never asks again during this open; Edit a Copy saves a copy and the screen
/// opens it instead; Cancel changes nothing. Nothing reaches the engine before that answer.
@MainActor
@Observable
final class SheetsDocumentModel {
    enum SaveState: Equatable {
        case saved
        case dirty
        case saving
        case failed(String)
    }

    /// A content-changing action waiting for U-3's answer.
    struct ChangePrompt: Identifiable {
        let id = UUID()
        let action: @MainActor () -> Void
    }

    /// After the last committed edit, how long autosave waits.
    static let autosaveDelay: TimeInterval = 1.0

    private(set) var url: URL
    let engine: SheetsEngine
    /// What the open kept, or what a save would drop or change (warnings.md).
    let openWarnings: [SheetWarning]
    /// U-3: what saving this file removes, as the prompt lists it. Empty: the file edits freely.
    let droppedList: [String]
    /// The warning codes behind `droppedList` (save notes skip them, whatever the language).
    let droppedCodes: Set<String>
    /// The open's warnings in one note (worded from `effect` and `summary`), or nil.
    let notice: String?
    var noticeDismissed = false
    /// U-3 was answered with Keep Editing (or there was nothing to ask): edits go ahead.
    private(set) var changesAllowed: Bool
    /// The action U-3 asks about.
    private(set) var changePrompt: ChangePrompt?
    private(set) var sheets: [SheetInfo] = []
    private(set) var sheet = 0
    private(set) var layout: SheetLayout?
    /// The active cell (a merge's top-left).
    private(set) var selection = SheetCell(row: 0, col: 0)
    /// The selected rectangle, holding `selection`; merges it meets are inside it whole.
    private(set) var selectionRange = SheetRange(row: 0, col: 0, rows: 1, cols: 1)
    /// The selected cell's raw content (`cell.get` input): text, a number or `=formula`; empty
    /// for a formula cell until its source is read.
    private(set) var selectedInput = ""
    private(set) var selectedFormula = false
    /// The cell `selectedInput` was read from with `cell.get`; nil while that read is on its way.
    @ObservationIgnored private(set) var confirmedInput: SheetCell?
    private(set) var editing = false
    /// The source is being read before the formula bar opens (a double tap, VoiceOver's activate).
    private(set) var loadingEdit = false
    var draft = ""
    /// What the draft started from (the cell's source); nil when typing replaced it.
    @ObservationIgnored private var draftOrigin: String?
    /// `SS_COMMANDS` after the last step: which commands are enabled.
    private(set) var commands = SheetsCommandState()
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// Fill mode (the menu's Fill): the selection's corner handle drags a fill.
    private(set) var filling = false
    /// What was cut or copied (the marching ants), on `copiedSheet`; nil once pasted or replaced.
    private(set) var copied: SheetRange?
    @ObservationIgnored private(set) var copiedSheet = 0
    private(set) var saveState: SaveState = .saved
    /// A short message for an alert (an edit the engine refused).
    var errorMessage: String?
    /// Why a save failed, for the "Couldn't Save" alert.
    var saveFailure: String?
    /// A passing note (the CSV formula note), shown for a few seconds.
    var toast: String?
    /// What a save removed or changed that the open (and U-3) didn't already say, for the
    /// "About This Save" alert. Each shows once per screen, as on Android.
    var saveNote: String?
    /// The zoom as a fraction (1 is 100%).
    private(set) var zoom = 1.0
    /// Closing: the lane is draining and the screen takes no input.
    private(set) var closing = false
    /// Back's save failed: why, for the screen's "Couldn't Save" choice (keep editing or close anyway).
    var closeFailure: String?

    // R3 Part 2: formatting (SheetsFormatModel.swift).

    /// The active cell's format from `cell.get` (its colours come from the viewport: `format`).
    var cellFormat = SheetCellFormat.plain
    /// The active cell's value from `cell.get`, for the Number examples; nil when it is empty.
    var cellValue: SheetCellValue?
    /// Bumped when the grid's cells arrive, so the colour controls follow the viewport.
    var cellsLoaded = 0
    /// The tool group whose panel is open (the dock, the menu's Format…): one of `shellGroups`' ids. Never on wide
    /// windows, which have the ribbon.
    var openGroup: String?
    /// The phone's PivotTable fields' sheet: the tool panel waits here until it has gone (`openPanel`).
    @ObservationIgnored let pivotSheet = OfficeFormatQueue()
    /// The name typed in the Document menu while Ask Senko holds the sheet: the title shows it, and the file takes it when
    /// Senko is done or the spreadsheet closes.
    var heldRename: String?
    /// The Document menu's Delete asks first.
    var confirmingDelete = false
    /// The find bar is up.
    var finding = false
    var findQuery = "" {
        didSet { if findQuery != oldValue { findStatus = "" } }
    }
    /// "2 of 7", or that nothing matched; empty before a search.
    var findStatus = ""
    /// Row Height… or Column Width…: the size field is up.
    var sizeRequest: SheetsSizeSheet.Kind?
    /// The ribbon's Custom… number format is up.
    var customOpen = false
    /// Phones show Format… in the context menu (wide windows have the ribbon). Set by the screen.
    var formatInMenu = false
    /// Ask Senko's chat panel shows (the formula bar's Senko mark, the ribbon, the cell menu, a document chat).
    private(set) var askOpen = false
    /// Ask Senko on this spreadsheet (phase 3): the chat engine's host, made when the panel first opens and dropped when
    /// the workbook closes. The host holds this model strongly.
    private(set) var askHost: SheetsEditorHost?
    /// The panel's hold on the spreadsheet's chat: open while the panel shows; closing it stops a running message.
    private(set) var askSession: EditorChatSession?
    /// The panel's Minimize: the panel is hidden (`askOpen` false) and its chat stays attached, so a running message goes
    /// on; Ask Senko brings it back (`openAsk`). Every other way the panel opens or goes clears it.
    private(set) var askMinimized = false
    /// The panel's chat is running a message (EditorAskWatch): the Ask button's ring while the panel is minimized.
    private(set) var askWorking = false
    @ObservationIgnored private var askWatch: EditorAskWatch?
    /// Tests: where the panel's chat comes from (nil: the spreadsheet's own chat, or the `-sheetsAskFake` scripted chat).
    @ObservationIgnored var askLoadVM: ((DocumentRef) async -> AIChatViewModel)?
    /// Tests: the host's `SS_AGENT` (nil: the engine's own).
    @ObservationIgnored var askAgent: SheetsAgentCall?
    /// How long a close waits for Ask to settle its message and let go of the sheet (tests shorten it).
    @ObservationIgnored var askStopBound: Duration = .seconds(10)
    /// The menu offers Ask Senko (the screen sets it; tests leave it off).
    var askInMenu = false
    /// Set when an agent edit lands: the note "Senko edited this sheet", with Undo, shows until it
    /// times out (`agentNoteSeconds`) or the next local edit.
    private(set) var agentUpdate: Date?
    /// "Merging keeps only the upper-left value.": the merge waits for Merge or Cancel.
    var merging = false
    /// R5: Series… was asked for and U-3 allows it: the screen shows the dialog on this range.
    var seriesRequest: SheetsSeriesRequest?
    /// The workbook's date system, read once per open for Series… (`workbookDateSystem`).
    @ObservationIgnored var dateSystem: SheetFillSeries.DateSystem?
    /// Each number category's example from the active cell (`SS_FORMAT`); empty for an empty cell.
    var numberExamples: [SheetNumberFormats.Category: String] = [:]
    /// A refused Custom code: the engine's words ("" when it gave none), shown under the field.
    var customError: String?
    /// How many Custom codes GridCraft has taken in this open: bumped only when the command
    /// succeeded, after U-3 and the lane, so the ribbon's Custom… dialog closes on the real result.
    var customApplied = 0
    /// The ribbon's Custom… dialog waits for a code it applied: `customApplied` as it was at Apply.
    var customAwaiting: Int?
    /// Sheets over the editor that present U-3's prompt and the alerts while they are up (SheetsPromptHost).
    var promptHosts = 0
    /// Custom code fields on screen: a refusal shows under them, else as an alert.
    @ObservationIgnored var customFields = 0
    @ObservationIgnored var examplesTask: Task<Void, Never>?
    /// The device locale, for the currency and accounting codes (tests set one).
    @ObservationIgnored var locale: () -> Locale = { Locale.current }
    /// The last delivery of each shortcut, for dropping a second delivery of one press.
    @ObservationIgnored var lastShortcut: (command: OfficeShortcuts.SheetCommand, time: TimeInterval)?

    // R5 wave 2 (SheetsWave2Model.swift): charts, PivotTables, `.xls`, PDF options.

    /// The shown sheet's charts (`SS_LAYOUT`), in drawing order.
    var charts: [SheetChart] { layout?.charts ?? [] }
    /// The selected chart (its `SheetChart.key`), or nil when cells are selected.
    var selectedChart: String?
    /// Insert › Chart or Change Type: the type picker is up.
    var chartTypeRequest: SheetsChartTypeRequest?
    /// The chart whose title is being edited.
    var chartTitleRequest: SheetsChartTitleRequest?
    /// Every PivotTable of the workbook (`pivot.list`), read again after each change.
    var pivots: [SheetPivots.Pivot] = []
    /// The field panel's PivotTable and its source fields (`pivot.fields`), while the panel is open.
    var pivotPanel: SheetPivotPanel?
    /// The field panel is open (a sheet on phones, a side panel on wide windows).
    var pivotPanelOpen = false
    /// The PivotTable whose panel the user closed: it stays closed until the selection leaves it.
    @ObservationIgnored var pivotPanelDismissed: String?
    /// A PivotTable command that would cover data: "Replace the data?" waits for the answer.
    var pivotReplace: SheetsPivotReplace?
    /// Change Source: its field is up.
    var pivotSourceRequest: SheetsPivotSourceRequest?
    /// Export as PDF or Print: the options sheet is up.
    var pdfRequest: SheetsPdfRequest?
    /// The Analyze tools' sheets, prompts and modes (SheetsToolsModel.swift).
    var tools = SheetsToolsState()
    /// A refused Custom code's `reason` (editing-commands.md "Checked codes").
    var customReason: String?
    /// Charts: their display lists, pictures and the renders in flight.
    @ObservationIgnored let chartRenderer = SheetChartRenderer()
    /// The revision charts are drawn for: the one the layout was last read at (an edit, an undo, an
    /// agent's edit, a sheet switch). Every change of it draws the charts again (review R5e, I1).
    @ObservationIgnored var chartsRevision: UInt64 = 0
    /// The cells each chart inserted in this session charts (Show Data); file charts have none.
    @ObservationIgnored var chartSources: [Int: (sheet: Int, range: SheetRange)] = [:]

    @ObservationIgnored var revision: UInt64 = 1 {
        didSet { if shownRevision != revision { shownRevision = revision } }
    }
    /// `revision`, observed: Ask Senko's panel re-checks its Undo when it moves.
    private(set) var shownRevision: UInt64 = 1
    /// Ask Senko holds the sheet from Senko's first change in a message until the message ends
    /// (phase 3 plan, editor lock): no user edit, undo, redo or formula-bar edit starts. Selecting,
    /// scrolling, zooming and switching sheets stay allowed; the holder's own steps go through
    /// `agentStep` and `applyAgentEdit`.
    private(set) var askHolding = false
    /// The Ask Senko host holding the sheet now: only it may let go.
    @ObservationIgnored private var askHolder: ObjectIdentifier?
    /// GridCraft's active sheet, as far as this model last set or read it.
    @ObservationIgnored private var engineActive: Int?
    @ObservationIgnored let grid = SheetGridView()
    @ObservationIgnored private(set) var cache: SheetCellCache!
    @ObservationIgnored let lane = SheetsLane()
    @ObservationIgnored var pasteboard: SheetsPasteboard = SystemSheetsPasteboard()
    @ObservationIgnored private let scheduler: DocAutosaveScheduler
    @ObservationIgnored private var pendingSave: DocScheduledWork?
    @ObservationIgnored private(set) var closed = false
    @ObservationIgnored private var csvNoteShown = false
    @ObservationIgnored private var shownSaveWarnings: Set<String> = []
    /// Undos and redos queued and not yet run (so a fast ⌘Z past the end stays quiet).
    @ObservationIgnored private var queuedUndos = 0
    /// `canUndo` and `canRedo` came from the engine after the last step (false: the read failed).
    @ObservationIgnored private var historyKnown = false
    @ObservationIgnored private var queuedRedos = 0
    /// Edits queued in the lane and not yet run.
    @ObservationIgnored private var queuedEdits = 0
    /// Counts the edits the engine has applied; `savedThrough` is the count the file holds. A save
    /// that started before an edit ran can't mark that edit saved.
    @ObservationIgnored private var appliedEdits = 0
    @ObservationIgnored private var savedThrough = 0

    var title: String { url.deletingPathExtension().lastPathComponent }

    /// The name box: the active cell (a merge's top-left).
    var selectionName: String { selection.a1 }

    var currentSelection: SheetSelection { SheetSelection(active: selection, range: selectionRange) }

    /// The format a save writes: the file's own (`.xlsm` keeps its macros, `.csv` stays CSV).
    var saveFormat: String { Self.saveFormat(of: url) }

    static func saveFormat(of url: URL) -> String { saveFormat(ofExtension: url.pathExtension) }

    nonisolated static func saveFormat(ofExtension ext: String) -> String {
        switch ext.lowercased() {
        case "csv": "csv"
        case "tsv": "tsv"
        case "xlsm": "xlsm"
        default: "xlsx"
        }
    }

    /// The tabs a user can pick: visible sheets, and hidden ones behind the hidden button.
    var visibleSheets: [(index: Int, info: SheetInfo)] {
        sheets.enumerated().filter { $0.element.visibility == .visible }.map { ($0.offset, $0.element) }
    }

    var hiddenSheets: [(index: Int, info: SheetInfo)] {
        sheets.enumerated().filter { $0.element.visibility == .hidden }.map { ($0.offset, $0.element) }
    }

    /// Opens `url` with the Sheets engine. `changesAllowed`: U-3 is already answered (a copy
    /// made to edit), so the first edit doesn't ask.
    static func open(_ url: URL, changesAllowed: Bool = false, scheduler: DocAutosaveScheduler? = nil) async throws -> SheetsDocumentModel {
        let data = try await Task.detached { try Data(contentsOf: url) }.value
        let engine = try await SheetsEngine(name: url.lastPathComponent, file: data)
        let model = SheetsDocumentModel(url: url, engine: engine, changesAllowed: changesAllowed, scheduler: scheduler ?? TaskAutosaveScheduler())
        try await model.load()
        return model
    }

    init(url: URL, engine: SheetsEngine, changesAllowed: Bool, scheduler: DocAutosaveScheduler) {
        self.url = url
        self.engine = engine
        self.scheduler = scheduler
        openWarnings = engine.openSheetWarnings
        droppedList = SheetsDroppedList.build(warnings: engine.openSheetWarnings, fileExtension: url.pathExtension)
        droppedCodes = SheetsDroppedList.codes(warnings: engine.openSheetWarnings, fileExtension: url.pathExtension)
        notice = SheetsDroppedList.notice(warnings: engine.openSheetWarnings, fileExtension: url.pathExtension)
        self.changesAllowed = changesAllowed || droppedList.isEmpty
        cache = SheetCellCache(sheet: 0) { [engine] request in try await engine.viewport(request) }
        grid.onSelect = { [weak self] cell in self?.select(cell) }
        grid.onSelectRange = { [weak self] range, active, settled in self?.select(range: range, active: active, settled: settled) }
        grid.onEdit = { [weak self] typed in self?.beginEditing(typing: typed) }
        grid.onShortcut = { [weak self] command in self?.shortcut(command) ?? false }
        grid.onZoom = { [weak self] zoom in
            self?.zoom = zoom
            self?.drawCharts()
        }
        grid.onFill = { [weak self] target, copy in self?.fill(to: target, copy: copy) }
        grid.onEndFill = { [weak self] in self?.endFill() }
        grid.onMove = { [weak self] source, cell in self?.move(source, to: cell) }
        grid.onEndMove = { [weak self] in self?.endMoving() }
        grid.menuEntries = { [weak self] in self?.menuEntries() ?? [] }
        grid.onAction = { [weak self] action in self?.perform(action) }
        grid.canPerform = { [weak self] action in self?.isEnabled(action) ?? false }
        grid.onExtend = { [weak self] cell in self?.extend(to: cell) }
        grid.onResize = { [weak self] line, points in self?.resize(line, points: points) }
        grid.onCellsLoaded = { [weak self] in self?.cellsLoaded += 1 }
        connectCharts()
    }

    private func load() async throws {
        try await engine.setLocale(SheetsLocale.json())
        let list = try await engine.sheets()
        sheets = list.sheets
        engineActive = list.active
        let first = list.sheets.indices.contains(list.active) && list.sheets[list.active].visibility == .visible
            ? list.active : (list.sheets.firstIndex { $0.visibility == .visible } ?? 0)
        revision = try await engine.commands().revision
        await refreshCommands()
        try await showNow(sheet: first, resetZoom: true)
        await lane.idle()
    }

    /// Whether the screen takes the user's edits now: open, and not held by Ask Senko.
    var acceptsInput: Bool { isOpen && !askHolding }

    /// The workbook is open and not closing (the agent's steps run then, held or not).
    var isOpen: Bool { !closing && !closed }

    /// A user edit (or undo) is queued in the lane and hasn't run yet.
    var hasQueuedEdits: Bool { queuedEdits > 0 }

    /// `owner` (the Ask Senko host) holds the sheet: false while it closes or another host holds it.
    func holdForAsk(_ owner: AnyObject) -> Bool {
        guard isOpen, !askHolding else { return false }
        askHolding = true
        askHolder = ObjectIdentifier(owner)
        return true
    }

    /// `owner`'s hold is over. Nothing when another host holds the sheet.
    func releaseAsk(_ owner: AnyObject) {
        guard askHolding, askHolder == ObjectIdentifier(owner) else { return }
        askHolding = false
        askHolder = nil
        guard isOpen, let name = heldRename else { return }
        Task { await renameDocument(to: name) }
    }

    // MARK: Ask Senko's panel

    /// Opens Ask Senko's panel on this spreadsheet. The formula bar and the ribbon open it with no chip; the cell menu
    /// (`withSelection`) puts the selection on its chip. One host and one chat per open workbook.
    func openAsk(withSelection: Bool) {
        guard isOpen else { return }
        if askHost == nil {
            let host = SheetsEditorHost(model: self, url: url, agent: askAgent ?? SheetsAgentEngine.live)
            askHost = host
            let session: EditorChatSession
            if let load = askLoadVM ?? SheetsAskLaunch.loadVM() {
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
        // A formula-bar edit the user was making is theirs: it lands before the panel takes the keyboard.
        if editing { commitEditing(move: nil) }
        askMinimized = false
        askOpen = true
    }

    /// The panel's Minimize: the panel goes and its chat stays attached (a running message goes on, Senko keeps holding
    /// the sheet); `openAsk` brings it back on the same chat, with Stop. No-op while closed.
    func minimizeAsk() {
        guard askOpen else { return }
        askOpen = false
        askMinimized = true
    }

    /// The panel's ✕ (or the panel closing itself): a running message stops (spec §6, same as Stop), and the host
    /// settles its Undo and lets go of the sheet on its own way out.
    func closeAsk() {
        askSession?.close()
        askOpen = false
        askMinimized = false
    }

    /// Takes the panel off screen and leaves its chat as it is (attached, a running message going on): the PivotTable
    /// field panel needs the room beside the grid. `openAsk` brings it back on the same chat.
    func hideAsk() {
        askOpen = false
        askMinimized = false
    }

    /// Stops Ask's running message (the chat detaches, so the message ends `.stopped`) and waits, up to `bound`, until
    /// the host has settled it and let go of the sheet. Past the bound a host still holding (a call that outlives Stop)
    /// is made to let go, so a close goes ahead. True when Ask no longer holds the sheet.
    @discardableResult
    func stopAsk(bound: Duration? = nil) async -> Bool {
        closeAsk()
        let end = ContinuousClock.now + (bound ?? askStopBound)
        while askHolding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        if askHolding { askHost?.abandonHold() }
        return !askHolding
    }

    /// Lets go of Ask for good: the workbook closed. The host holds this model strongly, so the two keep each other
    /// alive until it is dropped.
    func dropAsk() {
        askSession?.close()
        askSession = nil
        askHost = nil
        askWatch = nil
        askOpen = false
        askMinimized = false
        askWorking = false
    }

    // MARK: U-3

    /// Runs a content-changing action now, or, before U-3 is answered, asks first.
    func requestChange(_ action: @escaping @MainActor () -> Void) {
        guard acceptsInput else { return }
        if changesAllowed {
            action()
        } else if changePrompt == nil {
            changePrompt = ChangePrompt(action: action)
        }
    }

    /// Keep Editing: the action goes ahead, and this open doesn't ask again.
    func keepEditing() {
        let prompt = changePrompt
        changePrompt = nil
        changesAllowed = true
        prompt?.action()
    }

    /// Cancel: nothing changes.
    func cancelChange() {
        changePrompt = nil
    }

    /// Edit a Copy: the workbook saved by the engine beside the file as "‹name› copy" in the
    /// file's own format (a macro workbook named `.xlsx` as `.xlsm`). The original is untouched,
    /// and the action that asked is not applied. Nil (with an alert) when it fails.
    func editCopy(in store: DocumentStore) async -> URL? {
        changePrompt = nil
        let title = self.title
        let format = SheetsDroppedList.copyFormat(fileExtension: url.pathExtension, warnings: openWarnings)
        return await lane.run { [weak self] () -> URL? in
            guard let self else { return nil }
            do {
                let saved = try await self.engine.save(as: format)
                return try store.create(title: title + " copy", template: saved.bytes, extension: format)
            } catch let error as SheetsEngine.BridgeError {
                self.errorMessage = Self.message(for: error)
            } catch {
                self.errorMessage = error.localizedDescription
            }
            return nil
        }
    }

    // MARK: Sheets and zoom

    func show(sheet index: Int) {
        // Switching sheets is looking, not editing: allowed while Ask Senko holds the sheet.
        guard isOpen, index != sheet, sheets.indices.contains(index) else { return }
        if editing { commitEditing(move: nil) }
        endFill()
        lane.submit { [weak self] in
            do {
                try await self?.showNow(sheet: index, resetZoom: true)
            } catch {
                self?.errorMessage = AppLocalized("Senko couldn't switch to that sheet.")
            }
        }
    }

    /// Lane step (or the open): reads the sheet's layout and shows it.
    func showNow(sheet index: Int, resetZoom: Bool) async throws {
        // A draft typed while this switch waited belongs to the sheet it was typed on: commit it
        // there (the edit carries this sheet's index) before the sheet changes.
        if editing { commitEditing(move: nil) }
        let layout = try await engine.layout(sheet: index)
        let changed = index != sheet || self.layout == nil
        sheet = index
        self.layout = layout
        await activate(index)
        if changed { cache.reset(sheet: index) }
        if resetZoom { zoom = min(SheetGridView.maxZoom, max(SheetGridView.minZoom, Double(layout.zoom) / 100)) }
        grid.configure(layout: layout, cache: cache, zoom: zoom, keepOffset: !changed)
        grid.setCopyMarker(copied != nil && copiedSheet == index ? copied : nil)
        if changed {
            selectedChart = nil
            select(SheetCell(row: 0, col: 0))
        }
        layoutRead()
        await refreshPivots()
    }

    /// Lane step: GridCraft's range commands (copy, paste, fill, insert and delete, clear, sort
    /// and filter) act on its active sheet, so the shown sheet is made active (`sheet.activate`).
    /// That is view state, as on Android: its revision is followed, but it is not an edit, so it
    /// never schedules a save, never counts for U-3 and never marks the file unsaved.
    /// A failure is shown (the commands that read the active sheet also carry `sheet`).
    private func activate(_ index: Int) async {
        guard !closed, engineActive != index else { return }
        #if DEBUG
        let target = failActivationForTesting ? 9_999 : index
        #else
        let target = index
        #endif
        do {
            let output = try await engine.run(Self.command("sheet.activate", ["sheet": target]), revision: revision)
            revision = output.revision
            engineActive = index
        } catch {
            engineActive = nil
            errorMessage = AppLocalized("Senko couldn't switch to that sheet.")
        }
    }

    func setZoom(_ zoom: Double) {
        let clamped = min(SheetGridView.maxZoom, max(SheetGridView.minZoom, (zoom * 10).rounded() / 10))
        self.zoom = clamped
        grid.setZoom(clamped)
        drawCharts()
    }

    // MARK: Selection

    /// Selects one cell (the whole merge holding it).
    func select(_ cell: SheetCell, scroll: Bool = false) {
        guard !closed else { return }
        let merge = cache.merge(at: cell.row, cell.col)
        apply(SheetSelection(cell: cell, merge: merge), scroll: scroll, settled: true)
    }

    /// Selects a rectangle (handles, headers): grown to cover the merges it meets. `settled` at
    /// the end of a drag: the engine's selection follows then.
    func select(range: SheetRange, active: SheetCell, settled: Bool = true) {
        guard !closed else { return }
        let covered = SheetSelection.covering(range, merges: cache.merges)
        var anchor = active
        if let merge = cache.merge(at: active.row, active.col) { anchor = SheetCell(row: merge.row, col: merge.col) }
        apply(SheetSelection(active: anchor, range: covered), scroll: false, settled: settled)
    }

    private func apply(_ next: SheetSelection, scroll: Bool, settled: Bool) {
        if editing { commitEditing(move: nil) }
        if selectedChart != nil { selectChart(nil) }
        let activeChanged = next.active != selection
        selection = next.active
        selectionRange = next.range
        grid.setSelection(next, scroll: scroll)
        if activeChanged || confirmedInput != selection { readSelectedInput() }
        if settled { mirrorSelection() }
        if activeChanged { pivotSelectionChanged() }
    }

    /// The engine's own selection follows the screen's (for the agent and range-less commands).
    private func mirrorSelection() {
        let range = currentSelection.a1, active = selection.a1, sheet = self.sheet
        lane.submit { [weak self] in
            guard let self, !self.closed, self.sheet == sheet else { return }
            // A pure mirror: a failure is only logged (the commands carry their own ranges and sheet).
            let command = Self.command("selection.set", ["range": range, "active": active, "sheet": sheet])
            if let output = try? await self.engine.run(command, revision: self.revision) {
                self.revision = output.revision
                self.engineActive = sheet
            }
        }
    }

    /// The formula bar shows the cell's raw content, read with `cell.get` in the lane. Until it
    /// answers: a value cell's shown text, and nothing for a formula (never another cell's source).
    private func readSelectedInput() {
        let cell = selection
        confirmedInput = nil
        let drawn = cache.cell(cell.row, cell.col)
        selectedFormula = drawn?.formula == true
        selectedInput = drawn?.formula == true ? "" : (drawn?.hasValue == true ? drawn?.text ?? "" : "")
        lane.submit { [weak self] in await self?.readSource(of: cell) }
    }

    /// Lane step: the cell's source, if it is still the selected one.
    @discardableResult
    private func readSource(of cell: SheetCell) async -> String? {
        guard !closed, selection == cell else { return nil }
        let request = Self.command("cell.get", ["sheet": sheet, "cell": cell.a1])
        guard let output = try? await engine.run(request, revision: revision),
              let json = try? JSONSerialization.jsonObject(with: output.bytes) as? [String: Any],
              let result = json["result"] as? [String: Any], selection == cell else { return nil }
        let source = (result["formula"] as? String) ?? (result["input"] as? String) ?? (result["text"] as? String) ?? ""
        selectedFormula = result["formula"] is String
        selectedInput = source
        confirmedInput = cell
        // R3 Part 2: the controls show the active cell's style, and the Number tab its value.
        cellFormat = SheetCellFormat.of(result)
        cellValue = SheetCellValue(result["value"])
        return source
    }

    func move(rows: Int, cols: Int) {
        let maxRow = SheetLimits.rows - 1, maxCol = SheetLimits.cols - 1
        // Step off a merge from its far edge.
        let range = cache.merge(at: selection.row, selection.col) ?? SheetRange(row: selection.row, col: selection.col, rows: 1, cols: 1)
        let row = rows > 0 ? range.row + range.rows - 1 + rows : selection.row + rows
        let col = cols > 0 ? range.col + range.cols - 1 + cols : selection.col + cols
        var next = SheetCell(row: min(maxRow, max(0, row)), col: min(maxCol, max(0, col)))
        if let merge = cache.merge(at: next.row, next.col) { next = SheetCell(row: merge.row, col: merge.col) }
        select(next, scroll: true)
    }


    // MARK: Editing

    /// Starts the formula bar's edit (U-3 asks first, before any text is typed). Typing replaces
    /// the content and opens at once; otherwise the field opens with the cell's real source, read
    /// in the lane when it isn't known yet (a double tap or VoiceOver's activate right after
    /// selecting), never with shown or stale text.
    func beginEditing(typing: String? = nil) {
        guard acceptsInput, !editing else { return }
        requestChange { [weak self] in self?.startEditing(typing: typing) }
    }

    private func startEditing(typing: String?) {
        guard acceptsInput, !editing else { return }
        endFill()
        if let typing {
            draft = typing
            draftOrigin = nil
            editing = true
            return
        }
        let cell = selection
        if confirmedInput == cell {
            open(with: selectedInput)
            return
        }
        loadingEdit = true
        lane.submit { [weak self] in
            guard let self else { return }
            let source = await self.readSource(of: cell)
            self.loadingEdit = false
            // Another cell was picked, or the screen is closing: no edit.
            guard self.selection == cell, self.acceptsInput, !self.editing else { return }
            guard let source else {
                self.errorMessage = AppLocalized("Senko couldn't read this cell, so it can't be edited right now.")
                return
            }
            self.open(with: source)
        }
    }

    private func open(with source: String) {
        draft = source
        draftOrigin = source
        editing = true
    }

    func cancelEditing() {
        editing = false
        draft = ""
        draftOrigin = nil
        grid.becomeFirstResponder()
    }

    /// Return (down), Tab (right) or a tap elsewhere (`nil`: stay). A draft left as it started
    /// writes nothing.
    func commitEditing(move: (rows: Int, cols: Int)? = (1, 0)) {
        guard editing else { return }
        editing = false
        let input = draft, origin = draftOrigin, cell = selection, sheet = self.sheet
        draft = ""
        draftOrigin = nil
        if origin == nil || input != origin {
            selectedInput = input
            enqueueEdit([Self.step("cell.set", ["sheet": sheet, "cell": cell.a1, "input": input])])
            if SheetsOneSheetRule.applies(to: saveFormat), input.hasPrefix("="), !csvNoteShown {
                csvNoteShown = true
                toast = AppLocalized("Formulas are saved as values in CSV.")
            }
        }
        if let move, acceptsInput { self.move(rows: move.rows, cols: move.cols) }
        grid.becomeFirstResponder()
    }

    /// Sets a cell's content (text, a number or `=formula`) and waits for it, with the steps
    /// before it. Like every edit, it does nothing before U-3 is answered.
    func setCell(_ cell: SheetCell, sheet: Int, input: String) async {
        enqueueEdit([Self.step("cell.set", ["sheet": sheet, "cell": cell.a1, "input": input])])
        await lane.idle()
    }

    // MARK: Grid actions (the menu, VoiceOver's cell actions; Part 2's ribbon and shortcuts)

    /// The grid's menu for the current selection.
    func menuEntries() -> [SheetsMenuEntry] {
        SheetsMenu.entries(selection: currentSelection, commands: commands, canPaste: pasteboard.hasText, format: formatInMenu, ask: askInMenu,
                           pivot: pivotAtSelection != nil)
    }

    func isEnabled(_ action: SheetsAction) -> Bool {
        guard allows(action) else { return false }
        return menuEntries().flatMap(\.leaves).first { $0.action == action }?.enabled ?? false
    }

    /// Whether `action` may run now: Copy and Ask Senko only need the workbook open (they read, and
    /// stay available while Ask Senko holds the sheet); everything else is the user's input.
    func allows(_ action: SheetsAction) -> Bool {
        switch action {
        case .copy, .askSenko: isOpen
        default: acceptsInput
        }
    }

    /// Runs a menu action; one that changes content asks U-3 first. Paste reads the clipboard
    /// before asking, inside the system paste the user started, so one paste never shows two
    /// questions (U-3, then the system's "Allow Paste").
    func perform(_ action: SheetsAction) {
        guard allows(action) else { return }
        if editing { commitEditing(move: nil) }
        if action == .format {
            // Format…: the panel opens; each format in it asks U-3 itself.
            openPanel("format")
            return
        }
        if action == .askSenko {
            // The cell menu: the selection goes on the panel's chip.
            openAsk(withSelection: true)
            return
        }
        if action == .fillSeries {
            // Series…: U-3 asks before the dialog opens; the dialog's Fill sends the command.
            requestFillSeries()
            return
        }
        // R5 wave 2: each asks U-3 itself (Insert Chart before its picker opens).
        switch action {
        case .insertChart: return requestInsertChart()
        case .insertPivot: return insertPivotTable()
        case .pivotFields: return openPivotPanel()
        default: break
        }
        guard action.changesContent else {
            run(action, clipboard: nil)
            return
        }
        let clipboard = action == .paste ? pasteboard.read() : nil
        let selection = currentSelection, sheet = self.sheet
        requestChange { [weak self] in self?.run(action, clipboard: clipboard, selection: selection, sheet: sheet) }
    }

    /// `selection` and `sheet` are what the user saw when they asked.
    private func run(_ action: SheetsAction, clipboard: (text: String?, html: String?)?, selection given: SheetSelection? = nil, sheet shown: Int? = nil) {
        let selection = given ?? currentSelection, sheet = shown ?? self.sheet
        if action != .fill { endFill() }
        switch action {
        case .copy: copy(cut: false)
        case .cut: copy(cut: true)
        case .paste: paste(clipboard ?? pasteboard.read(), at: selection.active, sheet: sheet)
        case .pasteValues:
            // GridCraft's paste special reads its active sheet: select the cell on the shown sheet first.
            enqueueEdit([Self.step("edit.pasteSpecial", ["what": "values", "at": selection.active.a1, "sheet": sheet])],
                        prelude: [selectHere(selection, sheet: sheet)], keepsCopy: true)
        case .fill: startFill()
        case .fillSeries: break // perform(_:) opens the dialog instead
        case .format: openPanel("format")
        case .askSenko: openAsk(withSelection: true)
        case .insertChart, .insertPivot, .pivotFields: break // perform(_:) runs them
        case .fillDown: enqueueEdit([Self.step("edit.fillDown", ["range": commandRange(selection), "sheet": sheet])])
        case .fillRight: enqueueEdit([Self.step("edit.fillRight", ["range": commandRange(selection), "sheet": sheet])])
        case .clearContents: enqueueEdit([Self.step("edit.clearContents", ["range": commandRange(selection), "sheet": sheet])])
        case .insertRows: enqueueEdit([Self.step("home.insertRows", ["rows": selection.rowsA1, "sheet": sheet])])
        case .insertColumns: enqueueEdit([Self.step("home.insertColumns", ["cols": selection.columnsA1, "sheet": sheet])])
        case .deleteRows:
            enqueueEdit([Self.step("home.deleteRows", ["rows": selection.rowsA1, "sheet": sheet])], then: { [weak self] outcome in
                if case .done = outcome { self?.collapseAfterDelete() }
            })
        case .deleteColumns:
            enqueueEdit([Self.step("home.deleteColumns", ["cols": selection.columnsA1, "sheet": sheet])], then: { [weak self] outcome in
                if case .done = outcome { self?.collapseAfterDelete() }
            })
        case .sortAscending, .sortDescending:
            let id = action == .sortAscending ? "data.sortAscending" : "data.sortDescending"
            let column = SheetCell.columnName(selection.active.col)
            if selection.isSingleCell {
                // From one cell GridCraft picks the data around it from its own selection: set it
                // and sort in the same lane step, never relying on the mirror.
                enqueueEdit([Self.step(id, ["column": column, "sheet": sheet])], prelude: [selectHere(selection, sheet: sheet)])
            } else {
                // Sort reads GridCraft's active sheet: the shown sheet's selection goes first.
                let range = sortRange(selection)
                enqueueEdit([Self.step(id, ["range": range, "column": column, "sheet": sheet])],
                            prelude: [selectHere(selection, sheet: sheet, range: range)])
            }
        case .filter:
            if selection.isSingleCell {
                enqueueEdit([Self.step("data.filter", ["sheet": sheet])], prelude: [selectHere(selection, sheet: sheet)])
            } else {
                let range = sortRange(selection)
                enqueueEdit([Self.step("data.filter", ["range": range, "sheet": sheet])], prelude: [selectHere(selection, sheet: sheet, range: range)])
            }
        }
    }

    /// `selection.set` on the sheet the user saw (one cell, or `range`), sent in the same lane step
    /// just before a command that reads GridCraft's active sheet or selection. With `sheet`,
    /// GridCraft also makes that sheet active, so the command can't land on another one.
    func selectHere(_ selection: SheetSelection, sheet: Int, range: String? = nil) -> Step {
        Self.step("selection.set", ["range": range ?? selection.active.a1, "active": selection.active.a1, "sheet": sheet])
    }

    /// The selection as a command's range. Whole rows and columns keep their start and end at the
    /// sheet's data (its used range), so a column copied from C pastes at row 1 of E, and Fill
    /// Down on columns starts from row 1.
    func commandRange(_ selection: SheetSelection) -> String {
        guard selection.wholeRows || selection.wholeColumns else { return selection.a1 }
        var range = selection.range
        let used = layout?.used
        if selection.wholeColumns {
            let end = used.map { $0.row + $0.rows } ?? 1
            range = SheetRange(row: 0, col: range.col, rows: max(1, end), cols: range.cols)
        }
        if selection.wholeRows {
            let end = used.map { $0.col + $0.cols } ?? 1
            range = SheetRange(row: range.row, col: 0, rows: range.rows, cols: max(1, end))
        }
        return SheetSelection.a1(range)
    }

    /// The selection as Sort's and Filter's range: whole rows and columns are cut to the used range
    /// at both ends, so the first used row is the header and no blank rows lead.
    func sortRange(_ selection: SheetSelection) -> String {
        guard selection.wholeRows || selection.wholeColumns, let used = layout?.used else { return commandRange(selection) }
        let range = selection.range
        let top = max(range.row, used.row), left = max(range.col, used.col)
        let bottom = min(range.row + range.rows, used.row + used.rows), right = min(range.col + range.cols, used.col + used.cols)
        guard bottom > top, right > left else { return commandRange(selection) }
        return SheetSelection.a1(SheetRange(row: top, col: left, rows: bottom - top, cols: right - left))
    }

    /// A deleted selection moves to the nearest remaining cell: its top-left, alone.
    private func collapseAfterDelete() {
        select(selection)
    }

    // MARK: Clipboard

    /// Copy or Cut: GridCraft's copy (`text` and `html`) goes on the system clipboard as one item,
    /// and the marching ants show until the paste or the next edit.
    func copy(cut: Bool) {
        // Copy reads (allowed while Ask Senko holds the sheet); Cut is an edit.
        guard cut ? acceptsInput : isOpen else { return }
        let range = commandRange(currentSelection), sheet = self.sheet, selected = selectionRange
        lane.submit { [weak self] in
            guard let self, !self.closed else { return }
            let command = Self.command(cut ? "edit.cut" : "edit.copy", ["range": range, "html": true, "sheet": sheet])
            do {
                let output = try await self.engine.run(command, revision: self.revision)
                self.revision = output.revision
                let result = Self.result(of: output)
                guard let text = result?["text"] as? String else {
                    self.errorMessage = AppLocalized("Senko couldn't copy the cells.")
                    return
                }
                self.pasteboard.write(text: text, html: result?["html"] as? String)
                self.copied = selected
                self.copiedSheet = sheet
                self.grid.setCopyMarker(self.sheet == sheet ? selected : nil)
                await self.refreshCommands()
            } catch let error as SheetsEngine.BridgeError {
                self.errorMessage = Self.message(for: error)
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    /// Paste: the clipboard's text (and HTML), read when the user asked, at the active cell; the
    /// pasted range is then selected. Text equal to GridCraft's own copy pastes that copy, with
    /// its formats.
    func paste(_ clipboard: (text: String?, html: String?), at: SheetCell, sheet: Int) {
        guard acceptsInput else { return }
        let (text, html) = clipboard
        guard text != nil || copied != nil else { return }
        enqueueEdit([Self.step("edit.paste", SheetsClipboard.pasteParams(at: at, text: text, html: html, sheet: sheet))], then: { [weak self] outcome in
            guard let self, case .done(let result) = outcome, let range = SheetsClipboard.pastedRange(result, at: at) else { return }
            self.select(range: range, active: at)
        })
    }

    func clearCopyMarker() {
        copied = nil
        grid.setCopyMarker(nil)
    }

    // MARK: Fill

    /// Fill mode: the corner handle becomes a fill handle, until one fill or a tap elsewhere.
    func startFill() {
        guard acceptsInput else { return }
        filling = true
        grid.setFilling(true)
    }

    func endFill() {
        guard filling else { return }
        filling = false
        grid.setFilling(false)
    }

    /// The fill handle let go over `target` (the selection grown down or right): a series fill, or
    /// a copy (`copy`: the pointer's square handle dragged with ⌥ or ⌃ held). The touch handle
    /// works in fill mode; the pointer's square handle is always there.
    func fill(to target: SheetRange, copy: Bool = false) {
        endFill()
        guard acceptsInput, target != selectionRange else { return }
        let source = commandRange(currentSelection), sheet = self.sheet, active = selection
        requestChange { [weak self] in
            self?.enqueueEdit([Self.step("edit.autoFill", ["source": source, "target": SheetSelection.a1(target), "mode": copy ? "copy" : "series", "sheet": sheet])], then: { outcome in
                if case .done = outcome { self?.select(range: target, active: active) }
            })
        }
    }

    // MARK: Sheet tabs

    var oneSheetOnly: Bool { SheetsOneSheetRule.applies(to: saveFormat) }

    /// Add Sheet, Duplicate and Unhide: never in a CSV, whose save writes the active sheet only.
    var canAddSheets: Bool { acceptsInput && !oneSheetOnly && commands.isEnabled("home.insertSheet") }

    func canDuplicateSheet(_ index: Int) -> Bool {
        acceptsInput && !oneSheetOnly && sheets.indices.contains(index) && commands.isEnabled("sheet.move")
    }

    func canUnhideSheet(_ index: Int) -> Bool {
        acceptsInput && !oneSheetOnly && sheets.indices.contains(index) && sheets[index].visibility == .hidden
            && commands.isEnabled("sheet.unhide")
    }

    /// Delete and Hide: not on the last visible sheet (a workbook keeps one), and never on a
    /// hidden sheet (GridCraft refuses to delete one while only one sheet is visible).
    func canDeleteSheet(_ index: Int) -> Bool {
        acceptsInput && sheets.indices.contains(index) && sheets[index].visibility == .visible && visibleSheets.count > 1
            && commands.isEnabled("home.deleteSheet")
    }

    func canHideSheet(_ index: Int) -> Bool {
        acceptsInput && sheets.indices.contains(index) && sheets[index].visibility == .visible && visibleSheets.count > 1
            && commands.isEnabled("sheet.hide")
    }

    /// The visible tab before (`-1`) or after (`1`) this one, where Move Left or Right puts it.
    func moveTarget(_ index: Int, by step: Int) -> Int? {
        let visible = visibleSheets.map(\.index)
        guard acceptsInput, let at = visible.firstIndex(of: index), visible.indices.contains(at + step),
              commands.isEnabled("sheet.move") else { return nil }
        return visible[at + step]
    }

    func addSheet() {
        guard canAddSheets else { return }
        requestChange { [weak self] in
            guard let self else { return }
            self.enqueueEdit([Self.step("home.insertSheet", ["before": self.sheet + 1])], sheetOps: true, then: { [weak self] outcome in
                if case .done(let result) = outcome, let index = result?["index"] as? Int { self?.showAfterSheetOp(index) }
            })
        }
    }

    /// Renames a sheet and waits. Nil when done; otherwise the reason, for the rename field.
    /// U-3 is asked before the field opens (`requestChange`).
    func renameSheet(_ index: Int, to name: String) async -> String? {
        guard sheets.indices.contains(index) else { return nil }
        guard !name.isEmpty else { return AppLocalized("Enter a name for the sheet.") }
        guard name != sheets[index].name else { return nil }
        let task = enqueueEdit([Self.step("sheet.rename", ["sheet": index, "name": name])], sheetOps: true, alert: false)
        guard let outcome = await task?.value else { return AppLocalized("Senko couldn't rename the sheet.") }
        switch outcome {
        case .done, .skipped: return nil
        case .failed(let error): return SheetNameReason.message(for: error)
        }
    }

    func duplicateSheet(_ index: Int) {
        guard canDuplicateSheet(index) else { return }
        requestChange { [weak self] in
            self?.enqueueEdit([Self.step("sheet.move", ["sheet": index, "to": index + 1, "copy": true])], sheetOps: true, then: { outcome in
                if case .done = outcome { self?.showAfterSheetOp(index + 1) }
            })
        }
    }

    func moveSheet(_ index: Int, by step: Int) {
        guard let target = moveTarget(index, by: step) else { return }
        requestChange { [weak self] in
            self?.enqueueEdit([Self.step("sheet.move", ["sheet": index, "to": target])], sheetOps: true, then: { outcome in
                if case .done = outcome { self?.showAfterSheetOp(target) }
            })
        }
    }

    func hideSheet(_ index: Int) {
        guard canHideSheet(index) else { return }
        requestChange { [weak self] in
            self?.enqueueEdit([Self.step("sheet.hide", ["sheet": index])], sheetOps: true)
        }
    }

    func unhideSheet(_ index: Int) {
        guard canUnhideSheet(index) else { return }
        requestChange { [weak self] in
            self?.enqueueEdit([Self.step("sheet.unhide", ["sheet": index])], sheetOps: true, then: { outcome in
                if case .done = outcome { self?.showAfterSheetOp(index) }
            })
        }
    }

    /// Deletes a sheet (the screen confirmed first; U-3 is asked before that confirmation).
    func deleteSheet(_ index: Int) {
        guard canDeleteSheet(index) else { return }
        requestChange { [weak self] in
            self?.enqueueEdit([Self.step("home.deleteSheet", ["sheet": index])], sheetOps: true)
        }
    }

    /// After a sheet operation: show the sheet it made or moved.
    private func showAfterSheetOp(_ index: Int) {
        guard sheets.indices.contains(index), index != sheet else { return }
        lane.submit { [weak self] in try? await self?.showNow(sheet: index, resetZoom: false) }
    }

    // MARK: History

    /// Undo and redo decide "nothing left" at the start of their lane step, from the history state
    /// the step before them refreshed (`SS_COMMANDS`), so extra ⌘Z presses past the end are silent
    /// whatever GridCraft's wording. Only when that state couldn't be read does the message decide.
    func undo() {
        guard acceptsInput, canUndo || queuedUndos > 0 else { return }
        if editing { cancelEditing() }
        endFill()
        queuedUndos += 1
        enqueueEdit([Self.step("edit.undo", [:])], quietWhenEmpty: true, sheetOps: true, runIf: { [weak self] in
            guard let self else { return false }
            self.queuedUndos -= 1
            return !self.historyKnown || self.canUndo
        })
    }

    func redo() {
        guard acceptsInput, canRedo || queuedRedos > 0 else { return }
        if editing { cancelEditing() }
        endFill()
        queuedRedos += 1
        enqueueEdit([Self.step("edit.redo", [:])], quietWhenEmpty: true, sheetOps: true, runIf: { [weak self] in
            guard let self else { return false }
            self.queuedRedos -= 1
            return !self.historyKnown || self.canRedo
        })
    }

    // MARK: The edit lane

    /// How a queued edit ended.
    enum Outcome: @unchecked Sendable {
        /// The command's `result` (nil when it has none).
        case done([String: Any]?)
        case failed(SheetsEngine.BridgeError)
        /// Its `runIf` said no, or the screen closed.
        case skipped
    }

    /// One command, `{"id","params"}`.
    typealias Step = [String: Any]

    static func step(_ id: String, _ params: [String: Any]) -> Step { ["id": id, "params": params] }

    /// An edit joins the lane: one command runs with `SS_RUN`, several with `SS_EDIT` as one undo
    /// step. The workbook counts as unsaved from now, so a Share or a close tapped before the edit
    /// runs still waits for it and saves it. Nothing runs before U-3 is answered.
    /// `runIf` is checked when the step starts (undo and redo: is there history left?); a step
    /// whose check fails does nothing and says nothing. `sheetOps`: the sheet list may change.
    /// `alert`: a refusal shows the "Can't Do That" alert (rename shows it in its field instead).
    /// `then` runs in the step, after the refresh.
    @discardableResult
    func enqueueEdit(_ steps: [Step], prelude: [Step] = [], quietWhenEmpty: Bool = false, sheetOps: Bool = false, alert: Bool = true,
                             keepsCopy: Bool = false, runIf: (@MainActor () -> Bool)? = nil,
                             then: (@MainActor (Outcome) -> Void)? = nil) -> Task<Outcome, Never>? {
        guard changesAllowed, !closed, !askHolding else { return nil }
        // A local edit (undo included) ends the agent's note.
        agentUpdate = nil
        saveState = .dirty
        queuedEdits += 1
        pendingSave?.cancel()
        return lane.submit { [weak self] () -> Outcome in
            guard let self else { return .skipped }
            var outcome = Outcome.skipped
            if runIf?() ?? true {
                outcome = await self.perform(steps, prelude: prelude, quietWhenEmpty: quietWhenEmpty, sheetOps: sheetOps, alert: alert,
                                             keepsCopy: keepsCopy)
            } else {
                #if DEBUG
                self.skippedHistorySteps += 1
                #endif
            }
            self.queuedEdits -= 1
            self.scheduleSave()
            then?(outcome)
            return outcome
        }
    }

    /// Lane step: runs the commands at the current revision; on success the grid refreshes and a
    /// save is scheduled. A refused edit (`limit`, `engine`, `invalid`) shows an alert (the engine
    /// rolled it back); undo or redo with an empty history does nothing, quietly.
    /// `prelude`: view-state commands (a `selection.set`) sent first, in this step; when one fails
    /// the edit isn't sent and the failure is shown.
    private func perform(_ steps: [Step], prelude: [Step], quietWhenEmpty: Bool, sheetOps: Bool, alert: Bool, keepsCopy: Bool) async -> Outcome {
        guard !closed, !steps.isEmpty else { return .skipped }
        // A new edit ends the marching ants (and GridCraft's copy with them); a paste ends them after.
        let pasting = steps.first?["id"] as? String == "edit.paste"
        if copied != nil, !pasting, !keepsCopy {
            clearCopyMarker()
            if let output = try? await engine.run(Self.command("edit.clearClipboard", [:]), revision: revision) { revision = output.revision }
        }
        do {
            for step in prelude {
                let output = try await engine.run(try JSONSerialization.data(withJSONObject: step), revision: revision)
                revision = output.revision
                if let shown = (step["params"] as? [String: Any])?["sheet"] as? Int { engineActive = shown }
            }
            let input = try JSONSerialization.data(withJSONObject: steps.count == 1 ? steps[0] : steps)
            let output = steps.count == 1 ? try await engine.run(input, revision: revision) : try await engine.edit(input, revision: revision)
            if output.revision != revision { appliedEdits += 1 }
            revision = output.revision
            if pasting { clearCopyMarker() }
            await refreshAfterEdit(sheetOps: sheetOps)
            return .done(Self.result(of: output))
        } catch let error as SheetsEngine.BridgeError {
            if error.code == "stale", let current = try? await engine.commands().revision { revision = current }
            let empty = error.message.contains("nothing to undo") || error.message.contains("nothing to redo")
            if alert, !(quietWhenEmpty && empty) { errorMessage = Self.message(for: error) }
            await refreshAfterEdit(sheetOps: sheetOps)
            return .failed(error)
        } catch {
            if alert { errorMessage = error.localizedDescription }
            return .failed(SheetsEngine.BridgeError(status: 0, code: "", message: error.localizedDescription))
        }
    }

    func refreshAfterEdit(sheetOps: Bool) async {
        if sheetOps, await reloadSheets() {
            await refreshPivots()
            return
        }
        if let layout = try? await engine.layout(sheet: sheet) {
            self.layout = layout
            grid.configure(layout: layout, cache: cache, zoom: zoom, keepOffset: true)
        }
        layoutRead()
        await refreshPivots()
        grid.cellsChanged()
        grid.setSelection(currentSelection, scroll: false)
        // Re-read the selected source now, in this step (a queued read would come after later steps).
        let cell = selection
        if confirmedInput != cell || !editing { await readSource(of: cell) }
        await refreshCommands()
    }

    /// Reads the sheet list again; when the shown sheet went away, moved or was hidden, shows the
    /// engine's active sheet (or the first visible one). True when it switched sheets.
    private func reloadSheets() async -> Bool {
        guard let list = try? await engine.sheets() else {
            if !closed { errorMessage = AppLocalized("Senko couldn't read the sheet tabs again.") }
            return false
        }
        let name = sheets.indices.contains(sheet) ? sheets[sheet].name : nil
        let oldCount = sheets.count
        sheets = list.sheets
        engineActive = list.active
        let visible = list.sheets.indices.filter { list.sheets[$0].visibility == .visible }
        let target: Int
        if let name, let found = visible.first(where: { list.sheets[$0].name == name }) {
            target = found
        } else if list.sheets.count == oldCount, visible.contains(sheet) {
            // A rename (or its undo): the same sheet under another name.
            target = sheet
        } else {
            target = visible.contains(list.active) ? list.active : visible.first ?? 0
        }
        guard target != sheet else {
            // The same sheet stays shown; the operation may have made another one active.
            await activate(sheet)
            return false
        }
        // The index changed but it is the same sheet (a move): keep the view.
        if let name, list.sheets.indices.contains(target), list.sheets[target].name == name {
            sheet = target
            await activate(target)
            cache.reset(sheet: target)
            if let layout = try? await engine.layout(sheet: target) {
                self.layout = layout
                grid.configure(layout: layout, cache: cache, zoom: zoom, keepOffset: true)
            }
            layoutRead()
            grid.setSelection(currentSelection, scroll: false)
            await refreshCommands()
            return true
        }
        try? await showNow(sheet: target, resetZoom: false)
        await refreshCommands()
        return true
    }

    /// A failed read is shown; the menu keeps its last states until the next step reads them.
    func refreshCommands() async {
        guard !closed else { return }
        let output = try? await engine.commands()
        let state: SheetsCommandState?
        if let output {
            state = await Task.detached { SheetsCommandState(json: output.bytes) }.value
        } else {
            state = nil
        }
        guard let state else {
            historyKnown = false
            errorMessage = AppLocalized("Senko couldn't update the available actions.")
            return
        }
        historyKnown = true
        commands = state
        canUndo = state.isEnabled("edit.undo")
        canRedo = state.isEnabled("edit.redo")
    }

    /// Lane step: one read (or view-state command) on the shown sheet, which is made GridCraft's active sheet
    /// first. Nothing joins the undo history, and U-3 isn't asked.
    func readOnShownSheet(_ id: String, _ params: [String: Any]) async -> (result: Any?, error: SheetsEngine.BridgeError?) {
        guard !closed else { return (nil, SheetsEngine.BridgeError(status: 0, code: "", message: "")) }
        do {
            let active = try await engine.run(Self.command("selection.set", ["range": selection.a1, "active": selection.a1, "sheet": sheet]),
                                              revision: revision)
            revision = active.revision
            engineActive = sheet
            let output = try await engine.run(Self.command(id, params), revision: revision)
            revision = output.revision
            return (((try? JSONSerialization.jsonObject(with: output.bytes)) as? [String: Any])?["result"], nil)
        } catch let error as SheetsEngine.BridgeError {
            if error.code == "stale", let current = try? await engine.commands().revision { revision = current }
            return (nil, error)
        } catch {
            return (nil, SheetsEngine.BridgeError(status: 0, code: "", message: error.localizedDescription))
        }
    }

    static func command(_ id: String, _ params: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: step(id, params))) ?? Data()
    }

    /// `SS_RUN`'s `result`, when it is an object.
    static func result(of output: SheetsEngine.Output) -> [String: Any]? {
        ((try? JSONSerialization.jsonObject(with: output.bytes)) as? [String: Any])?["result"] as? [String: Any]
    }

    static func message(for error: SheetsEngine.BridgeError) -> String {
        switch error.code {
        case "limit": AppLocalized("That's more than a spreadsheet can hold here, so nothing changed.")
        case "blocked": AppLocalized("Senko can't do that in a spreadsheet yet.")
        default: error.message.isEmpty ? AppLocalized("Senko couldn't make that change.") : error.message
        }
    }

    // MARK: Saving

    /// Debounced: a burst of edits saves once, a second after the last. The save itself runs in
    /// the lane, so it never overlaps another save, an edit or the close.
    private func scheduleSave() {
        guard !closed else { return }
        guard appliedEdits != savedThrough else {
            // Nothing changed (a refused edit, an empty undo): saved again unless more is queued.
            if queuedEdits == 0, saveState == .dirty { saveState = .saved }
            return
        }
        pendingSave?.cancel()
        pendingSave = scheduler.schedule(after: Self.autosaveDelay) { [weak self] in
            guard let self, !self.closed else { return }
            self.lane.submit { [weak self] in _ = await self?.saveNow() }
        }
    }

    /// Lane step: writes the workbook over its file, atomically, if anything is unsaved. A failure
    /// shows an alert and leaves the edits for the next attempt.
    @discardableResult
    private func saveNow() async -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard !closed else { return true }
        let through = appliedEdits
        guard through != savedThrough || isFailed else {
            if queuedEdits == 0 { saveState = .saved }
            return true
        }
        saveState = .saving
        do {
            let saved = try await engine.save(as: saveFormat)
            let url = self.url
            if let target = xlsxTarget {
                // R5 wave 2: an .xls is never written. Its first save makes the .xlsx the note named,
                // beside it (a fresh name if that one was taken meanwhile), and from then on the
                // screen edits that file (warnings.md `xls_saved_as_xlsx`).
                let store = DocumentStore(root: url.deletingLastPathComponent())
                let created = try await Task.detached { () throws -> URL in
                    let free = !FileManager.default.fileExists(atPath: target.path)
                    if free { try saved.bytes.write(to: target, options: .withoutOverwriting); return target }
                    return try store.create(title: target.deletingPathExtension().lastPathComponent, template: saved.bytes, extension: "xlsx")
                }.value
                // The chat's id moves with the workbook to the file it now edits.
                SheetsDocumentID.transfer(from: url, to: created)
                relocate(to: created)
            } else {
                // The file's Ask Senko id goes back on the new file (SheetsDocumentID).
                try await Task.detached { try SheetsDocumentID.write(saved.bytes, to: url) }.value
            }
            savedThrough = through
            saveState = savedThrough == appliedEdits && queuedEdits == 0 ? .saved : .dirty
            noteSaveWarnings(saved.sheetWarnings)
            return true
        } catch {
            let reason = (error as? SheetsEngine.BridgeError).map(Self.message(for:)) ?? error.localizedDescription
            saveState = .failed(reason)
            saveFailure = String(format: AppLocalized("Senko couldn't save “%@”: %@"), title, reason)
            return false
        }
    }

    /// What the save removed or changed beyond the open's warnings and U-3's list, each once
    /// (Android: `SheetsModel.noteSaveWarnings`). The CSV formula note has its own toast.
    private func noteSaveWarnings(_ saveWarnings: [SheetWarning]) {
        var removed: [String] = [], changed: [String] = []
        // xls_saved_as_xlsx: the .xls note already says so (R5 wave 2).
        for warning in saveWarnings where warning.effect != .kept && warning.code != SheetWarning.csvFormulasAsValues
            && warning.code != SheetsXls.savedAsXlsx {
            let summary = SheetsDroppedList.summary(of: warning)
            guard !openWarnings.contains(warning), !droppedCodes.contains(warning.code),
                  shownSaveWarnings.insert(warning.code + "\u{1}" + (warning.part ?? "")).inserted else { continue }
            if warning.effect == .dropped {
                if !removed.contains(summary) { removed.append(summary) }
            } else if !changed.contains(summary) {
                changed.append(summary)
            }
        }
        var lines: [String] = []
        if !removed.isEmpty { lines.append(String(format: AppLocalized("This save removed: %@."), SheetsDroppedList.joined(removed))) }
        if !changed.isEmpty { lines.append(String(format: AppLocalized("This save changed: %@."), SheetsDroppedList.joined(changed))) }
        guard !lines.isEmpty else { return }
        saveNote = ((saveNote.map { [$0] } ?? []) + lines).joined(separator: "\n")
    }

    private var isFailed: Bool {
        if case .failed = saveState { return true }
        return false
    }

    /// Commits any open edit, waits for every step before it and saves. True when the file on disk
    /// holds the workbook (Share, Rename, going to the background, and `close()` use it).
    @discardableResult
    func flush() async -> Bool {
        if editing { commitEditing(move: nil) }
        // Wait for the source read a pending edit needs, then save behind everything.
        return await lane.run { [weak self] in await self?.saveNow() ?? false }
    }

    /// Back: commits the draft, waits in the lane, saves, and only then closes the engine. While
    /// it runs, `closing` blocks input. False (engine left open, input back) when the save failed;
    /// the caller asks the user, then `close(discarding: true)` or keeps editing.
    @discardableResult
    func close(discarding: Bool = false) async -> Bool {
        guard !closed else { return true }
        // A running Ask Senko message stops and settles first (its edits become the panel's one Undo) and the sheet is
        // let go, so the draft below commits and the save waits for nothing of Senko's. `closing` is set meanwhile:
        // no input, and Senko's calls still queued are refused as for a closed editor.
        if askHost != nil {
            closing = true
            await stopAsk()
        }
        if editing { commitEditing(move: nil) }
        changePrompt = nil
        closing = true
        if !discarding {
            let saved = await flush()
            guard saved else {
                // One alert: the close's choice, not the save's own.
                closeFailure = saveFailure ?? AppLocalized("Your latest changes aren't saved yet.")
                saveFailure = nil
                closing = false
                return false
            }
        }
        await lane.run { [weak self] in
            guard let self else { return }
            self.pendingSave?.cancel()
            self.pendingSave = nil
            self.closed = true
            try? await self.engine.close()
        }
        renameOnClose()
        dropAsk()
        return true
    }

    /// The file is being deleted: any save already running finishes first (so its write can't
    /// bring the file back), nothing more is saved, and the engine closes.
    func discard() async {
        closing = true
        heldRename = nil
        if askHost != nil { await stopAsk() }
        changePrompt = nil
        if editing { cancelEditing() }
        pendingSave?.cancel()
        pendingSave = nil
        await lane.run { [weak self] in
            guard let self else { return }
            self.saveState = .saved
            self.closed = true
            try? await self.engine.close()
        }
        dropAsk()
    }

    func relocate(to url: URL) {
        self.url = url
    }

    /// Shows the sheet named `name` (a card's Open), if there is one.
    func show(sheetNamed name: String) {
        guard let index = sheets.firstIndex(where: { $0.name == name }) else { return }
        show(sheet: index)
    }

    // MARK: Agent edits (R4 "Live editor coordination"; spec ruling 13)

    /// How long "Senko edited this sheet" shows (as Android: 10 s). DEBUG UI tests may pass
    /// `-sheetsAgentNoteSeconds N`, so a slow simulator can still reach its Undo.
    static var agentNoteSeconds: TimeInterval {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-sheetsAgentNoteSeconds"), flag + 1 < arguments.count,
           let seconds = TimeInterval(arguments[flag + 1]) { return seconds }
        #endif
        return 10
    }

    /// The note's timer ran out: it ends only the update it was started for.
    func agentUpdateExpired(_ update: Date) {
        if agentUpdate == update { agentUpdate = nil }
    }

    /// The note's ✕.
    func dismissAgentNote() { agentUpdate = nil }

    /// The revision the agent's last edit left; the note's Undo runs only while it is still the
    /// sheet's (the user's own change ends the note, as on Android).
    @ObservationIgnored private(set) var agentRevision: UInt64?

    /// Whether the note's Undo can run: nothing changed the sheet since Senko's edit.
    var canUndoAgentEdit: Bool { agentUpdate != nil && agentRevision == revision && canUndo }

    /// The note's Undo: the agent's step is the latest one while it shows, so this is the editor's
    /// Undo (`edit.undo`), which then autosaves.
    func undoAgentEdit() {
        guard canUndoAgentEdit else { return }
        agentUpdate = nil
        undo()
    }

    /// Lane step: the agent's batch at the editor's revision. `SS_PREPARE_EDIT` applies it and hands
    /// back the workbook; `write` puts it in the file (in the file's own format: `.xlsm` and `.csv`
    /// are saved again while the edit waits); `SS_COMMIT_EDIT` keeps it as one undo step. A failed
    /// write runs `SS_CANCEL_EDIT` and the workbook is as it was. On success the editor refreshes
    /// and shows its note; the file then holds every edit made so far.
    fileprivate func performAgentEdit(_ commands: Data, expected: UInt64?, panel: Bool,
                                      write: @escaping (Data) throws -> Void) async -> Result<SheetsAgentEditResult, Error> {
        guard !closed else { return .failure(SheetsCommand.Failure(code: .engine, message: SheetsCommand.closedMessage)) }
        // An .xls is never written in place (agent.md "Excel 97-2003 files"); the command refuses first.
        guard !SheetsCommand.isXls(url) else { return .failure(SheetsCommand.Failure(code: .permission, message: SheetsCommand.xlsMessage)) }
        if let expected, expected != revision {
            return .failure(SheetsCommand.Failure(code: .stale, message: SheetsCommand.staleMessage(expected, revision)))
        }
        // The user's copy or cut (and its marching ants) is never touched: the engine sets its
        // clipboard aside around the agent's batch (agent.md, ruling I3).
        let before = revision
        let name = url.lastPathComponent
        var bytes: Data
        do {
            bytes = try await engine.prepareEdit(commands, revision: before).bytes
        } catch let error as SheetsEngine.BridgeError {
            if error.code == "stale", let current = try? await engine.commands().revision {
                revision = current
                return .failure(SheetsCommand.Failure(code: .stale, message: SheetsCommand.staleMessage(expected ?? before, current)))
            }
            await refreshAfterEdit(sheetOps: true)
            return .failure(SheetsCommand.Failure(error))
        } catch {
            return .failure(SheetsCommand.Failure(code: .engine, message: error.localizedDescription))
        }
        // The file's bytes now, kept to put back if the commit is refused after the write.
        let target = url
        let kept = try? await Task.detached { try Data(contentsOf: target) }.value
        do {
            if saveFormat != "xlsx" { bytes = try await engine.save(as: saveFormat).bytes }
            try await Task.detached { [bytes] in try write(bytes) }.value
        } catch {
            try? await engine.cancelEdit()
            return .failure(SheetsCommand.Failure(code: .engine, message: SheetsCommand.writeFailed(name)))
        }
        var answer: [String: Any]?
        do {
            let committed = try await engine.commitEdit(revision: before)
            answer = (try? JSONSerialization.jsonObject(with: committed.bytes)) as? [String: Any]
            revision = (answer?["revision"] as? NSNumber)?.uint64Value ?? committed.revision
        } catch {
            // Refused after the write (agent.md): the kept bytes go back, the edit is cancelled, and
            // the file and the editor are as they were.
            var restored = kept != nil
            if let kept {
                do { try await Task.detached { try write(kept) }.value } catch { restored = false }
            }
            try? await engine.cancelEdit()
            await refreshAfterEdit(sheetOps: true)
            // A restore that failed says so: the file may hold the edit the session no longer has.
            return .failure(SheetsCommand.Failure(code: .engine, message: restored ? SheetsCommand.commitRefused(name)
                                                  : SheetsCommand.restoreFailed(name)))
        }
        if revision != before { appliedEdits += 1 }
        // The bytes written are the whole workbook: every edit so far is in the file.
        savedThrough = appliedEdits
        if isFailed { saveState = .dirty }
        await refreshAfterEdit(sheetOps: true)
        // Ask Senko's panel's own edits (`SheetsPanelEdit`) carry the panel's one Undo per message: no note for them.
        // Every other chat's `senko-sheets` edit gets the note, also while the panel's message holds the sheet.
        if revision != before, !panel {
            agentRevision = revision
            agentUpdate = Date()
        }
        return .success(SheetsAgentEditResult(before: before, revision: revision, results: answer?["results"]))
    }

    #if DEBUG
    /// Screenshot tours (`-sheetsTestChartTour YES`): the charts a page of the tour already showed whole.
    @ObservationIgnored var tourShown: Set<String> = []
    /// The charts the tour hasn't shown whole yet (the hidden Next button's value).
    var tourRemaining = -1

    /// Test hook: the next `sheet.activate` asks for a sheet that doesn't exist, so the engine refuses it.
    @ObservationIgnored var failActivationForTesting = false

    /// Test hook: formats go to this range instead of the selection (a range GridCraft refuses).
    @ObservationIgnored var formatRangeForTesting: String?

    /// Test hook: one command through the edit lane, as an action would send it.
    @discardableResult
    func applyForTesting(_ id: String, _ params: [String: Any]) async -> Outcome {
        await enqueueEdit([Self.step(id, params)])?.value ?? .skipped
    }

    /// Test hook: undo and redo steps dropped because the history had nothing left.
    @ObservationIgnored var skippedHistorySteps = 0
    /// Test hook: the debounced save's pending work.
    var hasPendingSave: Bool { pendingSave != nil }
    #endif
}

/// `senko-sheets` reaches an open spreadsheet through its editor (OfficeOpenDocuments).
extension SheetsDocumentModel: SheetsOpenWorkbook {
    var workbookURL: URL { url }

    /// U-3 unanswered: the agent's edits are refused (it never asks the user).
    var agentNeedsCopy: Bool { !changesAllowed }

    private final class Box<T>: @unchecked Sendable {
        var value: Result<T, Error>?
    }

    func agentStep<T>(_ work: @escaping @MainActor (SheetsEngine, UInt64) async throws -> T) async throws -> T {
        guard isOpen else { throw SheetsCommand.Failure(code: .engine, message: SheetsCommand.closedMessage) }
        let box = Box<T>()
        await lane.run { [weak self] in
            guard let self, self.isOpen else {
                box.value = .failure(SheetsCommand.Failure(code: .engine, message: SheetsCommand.closedMessage))
                return
            }
            do {
                box.value = .success(try await work(self.engine, self.revision))
            } catch let error as SheetsEngine.BridgeError {
                box.value = .failure(SheetsCommand.Failure(error))
            } catch {
                box.value = .failure(error)
            }
        }
        return try box.value!.get()
    }

    /// The agent's edit joins the lane like the user's: a draft in the formula bar is committed first
    /// (never lost; an edit that names the revision before it is then refused as stale), and the
    /// workbook counts as unsaved until the step ends.
    func applyAgentEdit(_ commands: Data, expected: UInt64?, write: @escaping (Data) throws -> Void) async throws -> SheetsAgentEditResult {
        guard isOpen else { throw SheetsCommand.Failure(code: .engine, message: SheetsCommand.closedMessage) }
        guard changesAllowed else { throw SheetsCommand.Failure(code: .permission, message: SheetsCommand.u3Message) }
        if editing { commitEditing(move: nil) }
        endFill()
        saveState = .dirty
        queuedEdits += 1
        pendingSave?.cancel()
        // Read here, in the caller's task: the lane runs the step in its own task.
        let panel = SheetsPanelEdit.active
        let box = Box<SheetsAgentEditResult>()
        await lane.run { [weak self] in
            guard let self else {
                box.value = .failure(SheetsCommand.Failure(code: .engine, message: SheetsCommand.closedMessage))
                return
            }
            box.value = await self.performAgentEdit(commands, expected: expected, panel: panel, write: write)
            self.queuedEdits -= 1
            self.scheduleSave()
        }
        return try box.value!.get()
    }
}

/// Marks an edit as Ask Senko's panel's own: SheetsEditorHost runs its `senko-sheets` edits with `active` set. The
/// "Senko edited this sheet" note is for other chats' edits, since the panel offers the message's Undo itself; another
/// chat's edit while the panel's message runs still gets the note. Android twin: SheetsModel.PanelEdit.
enum SheetsPanelEdit {
    @TaskLocal static var active = false
}
