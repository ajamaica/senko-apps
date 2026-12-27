import SwiftUI
import UIKit

/// Opens a spreadsheet (`.xlsx`, `.xlsm`, `.csv`) in the Sheets screen, from Office's Sheets tab
/// or a chat link. U-3's Edit a Copy swaps in the copy, with U-3 already answered. One window at a
/// time holds a file (`OfficeOpenDocuments.claimSheet`); a second brings that window forward and
/// says it's open there.
struct SheetsScreen: View {
    let url: URL
    let onClose: () -> Void
    @State private var target: Target?
    @State private var opened: Result<SheetsDocumentModel, Error>?
    /// This screen's claim on its file.
    @State private var claim: UUID?
    /// This window's scene session.
    @State private var scene: String?

    private struct Target: Equatable {
        var url: URL
        /// U-3 is already answered (a copy made to edit).
        var changesAllowed: Bool
    }

    /// Another window has the file open.
    struct AlreadyOpen: LocalizedError {
        enum Raise { case notAsked, asked, failed }
        /// Whether that window was asked to come forward, and whether the system refused.
        var raise = Raise.notAsked
        var errorDescription: String? {
            switch raise {
            case .notAsked: AppLocalized("This spreadsheet is already open in another window.")
            case .asked: AppLocalized("This spreadsheet is open in another window. Senko asked that window to come forward.")
            case .failed: AppLocalized("This spreadsheet is open in another window, and Senko couldn't bring that window forward.")
            }
        }
    }

    var body: some View {
        content
            .background(SheetsSceneReader { window in
                guard let session = window.windowScene?.session.persistentIdentifier else { return }
                scene = session
                if let claim { OfficeOpenDocuments.sheetScene(claim, session: session) }
            })
            .task(id: target ?? Target(url: url, changesAllowed: false)) {
                let target = target ?? Target(url: url, changesAllowed: false)
                opened = nil
                if let claim { OfficeOpenDocuments.releaseSheet(claim) }
                guard let token = OfficeOpenDocuments.claimSheet(target.url) else {
                    claim = nil
                    let asked = OfficeOpenDocuments.raiseSheet(target.url, except: scene) { _ in
                        if case .failure(let error as AlreadyOpen)? = opened, error.raise == .asked {
                            opened = .failure(AlreadyOpen(raise: .failed))
                        }
                    }
                    opened = .failure(AlreadyOpen(raise: asked ? .asked : .notAsked))
                    return
                }
                claim = token
                if let scene { OfficeOpenDocuments.sheetScene(token, session: scene) }
                do {
                    let model = try await Self.openWorkbook(target.url, changesAllowed: target.changesAllowed, scheduler: Self.testScheduler)
                    // Cancel tapped (or the screen went) while it opened.
                    if Task.isCancelled {
                        await model.close()
                        OfficeOpenDocuments.releaseSheet(token)
                        return
                    }
                    opened = .success(model)
                    // `senko-sheets` now edits this file through this screen (R4).
                    OfficeOpenDocuments.registerSheetModel(model, claim: token)
                } catch is CancellationError {
                    // Cancel (or the screen went) while it waited: nothing opened; let go of the file.
                    OfficeOpenDocuments.releaseSheet(token)
                    if claim == token { claim = nil }
                } catch {
                    OfficeOpenDocuments.releaseSheet(token)
                    claim = nil
                    opened = .failure(error)
                }
            }
            .onDisappear {
                // A screen dismissed some other way still closes its workbook (saving first).
                if case .success(let model)? = opened, let claim {
                    Task {
                        await model.close()
                        OfficeOpenDocuments.releaseSheet(claim)
                    }
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch opened {
        case nil:
            NavigationStack {
                ZStack {
                    SenkoColor.paper.ignoresSafeArea()
                    SenkoSpinner()
                }
                .senkoNavigationTitle(Text((target?.url ?? url).deletingPathExtension().lastPathComponent))
                .senkoSheetClose("Cancel", accessibilityID: "sheets.opening.cancel", action: onClose)
            }
            .tint(SenkoColor.ember)
        case .success(let model)?:
            SheetsEditorView(model: model, claim: claim, onClose: onClose) { copy in
                if let claim { OfficeOpenDocuments.releaseSheet(claim) }
                claim = nil
                // The copy is checked again, as on Android: its own dropped list decides (GridCraft
                // saved it, so it is usually empty and the copy edits without asking).
                target = Target(url: copy, changesAllowed: false)
            }
            .id(ObjectIdentifier(model))
        case .failure(let error)?:
            NavigationStack {
                ContentUnavailableView {
                    Label(error is AlreadyOpen ? "Already Open" : "Can't Open This Spreadsheet", systemImage: "tablecells.badge.ellipsis")
                } description: {
                    Text(Self.message(for: error, url: target?.url ?? url))
                }
                .background(SenkoColor.paper.ignoresSafeArea())
                .senkoNavigationTitle(Text(url.deletingPathExtension().lastPathComponent))
                .senkoSheetClose(accessibilityID: "sheets.failed.done", action: onClose)
            }
            .tint(SenkoColor.ember)
        }
    }

    /// Opens the claimed file once no headless `senko-sheets` edit holds it (agent.md "The file's
    /// claim"): the opening spinner shows meanwhile, and the editor reads the edited bytes, so its
    /// saves never land over the agent's write. Android: `SheetsModel.load`.
    /// Cancel on the spinner ends the wait at once, and a headless edit that never finishes is given
    /// up on after `OfficeOpenDocuments.agentWriteWait`, with a message (R4f review M5).
    static func openWorkbook(_ url: URL, changesAllowed: Bool, scheduler: DocAutosaveScheduler?,
                             wait: Duration = OfficeOpenDocuments.agentWriteWait) async throws -> SheetsDocumentModel {
        try await OfficeOpenDocuments.waitForAgentWrites(url, timeout: wait)
        return try await SheetsDocumentModel.open(url, changesAllowed: changesAllowed, scheduler: scheduler)
    }

    static func message(for error: Error, url: URL? = nil) -> String {
        guard let error = error as? SheetsEngine.BridgeError else { return error.localizedDescription }
        // R5 wave 2: a refused .xls (the pre-scan's limits) says why, in the engine's words.
        if let url, SheetsXls.isXls(url), !error.message.isEmpty {
            return AppLocalized("Senko can't open this Excel 97-2003 file.") + " " + error.message
        }
        switch error.code {
        case "encrypted": return AppLocalized("This spreadsheet is password-protected. Open it in another app.")
        case "unsupported": return AppLocalized("This file type isn't supported here. Open it in another app.")
        case "limit": return AppLocalized("This spreadsheet is too large to open on this device.")
        default: return AppLocalized("This file isn't a spreadsheet Senko can open.")
        }
    }

    /// DEBUG `-officeTestHoldAutosave YES`: autosave never fires (closing still saves), as in Docs.
    private static var testScheduler: DocAutosaveScheduler? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-officeTestHoldAutosave"), flag + 1 < arguments.count, arguments[flag + 1] == "YES" {
            return HeldSheetsAutosave()
        }
        #endif
        return nil
    }
}

#if DEBUG
private struct HeldSheetsAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}
#endif

/// The spreadsheet's editor: the Office app shell (`OfficeShell`) with the formula bar and the find bar on top, the grid
/// and the sheet tabs. U-3's prompt, the sheet tabs' rename and delete, and Ask Senko's panel live here.
struct SheetsEditorView: View {
    @Bindable var model: SheetsDocumentModel
    let claim: UUID?
    /// Tests: the Duo side rail as given instead of the window's (`WindowMetrics.hasSideRail`), for the shell and Ask.
    var sideRailOverride: Bool? = nil
    let onClose: () -> Void
    let onOpenCopy: (URL) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowSize) private var windowSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The shell's layout, as its slots see it (`SheetsLayoutReader`).
    @State private var layout = OfficeShellLayout.phone
    /// What the editor presents (a sheet, an alert) may show: the tool panel's sheet is out of the way.
    @State private var panelGone = false
    @FocusState private var formulaFocused: Bool
    @FocusState private var findFocused: Bool
    @State private var sharing: SharedFile?
    @State private var deleteFailure: String?
    /// The sheet whose name the rename field edits.
    @State private var renamingSheet: SheetIndex?
    /// The sheet Delete asks about.
    @State private var deletingSheet: SheetIndex?
    /// This screen's window, for waiting on an alert's dismissal.
    @State private var host = SheetsHostWindow()
    /// The ribbon's tab, kept while the window narrows and widens again.
    @State private var ribbonTab = SheetRibbon.Tab.home
    /// R5: the Fill Series dialog.
    @State private var series: SheetsSeriesRequest?
    /// R5: making the PDF for Export or Print.
    @State private var makingPDF = false
    /// The PDF this screen exported and is sharing, removed (alone) when its share sheet closes (M2).
    @State private var exportedPDF: URL?

    struct SheetIndex: Identifiable {
        let index: Int
        let name: String
        var id: Int { index }
    }

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    /// The ribbon's layout: the PivotTable fields go beside the grid, and the menu has no Format….
    private var wide: Bool { layout == .wide }

    /// The tool panel goes beside the grid, not over it (the shell's own rule).
    private var panelIsSide: Bool {
        OfficeShellRules.panelIsSide(layout: layout, width: windowSize.orKeyWindowSize.width)
    }

    /// A cell or the find field has the keyboard.
    private var editingText: Bool { model.editing || formulaFocused || findFocused }

    /// The side column's width while Ask Senko's panel is open in one (an expanded window; the panel resolves the same);
    /// 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen else { return 0 }
        let placement = EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize,
                                                         idiom: UIDevice.current.userInterfaceIdiom,
                                                         hasSideRail: sideRailOverride ?? (layout == .folded))
        guard case .side(let width) = placement else { return 0 }
        return width
    }

    /// Something of the editor's own is to be presented: the tool panel's sheet goes first (`panelGone`).
    private var presents: Bool {
        model.requestsPresentation(wide: wide) || series != nil || sharing != nil || renamingSheet != nil || deletingSheet != nil
            || deleteFailure != nil
    }

    /// `value` once the tool panel's sheet has gone.
    private func afterPanel<T>(_ value: Binding<T?>) -> Binding<T?> {
        Binding(get: { panelGone ? value.wrappedValue : nil }, set: { if panelGone { value.wrappedValue = $0 } })
    }

    /// Whether `value` has a value, once the tool panel's sheet has gone; closing clears it.
    private func isPresented<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { panelGone && value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    var body: some View {
        editor
        .onAppear {
            // The grid takes the keys, unless Ask Senko's composer has them.
            if !model.askOpen { model.grid.becomeFirstResponder() }
            model.askInMenu = true
            // A document chat tapped in the chat list opens the spreadsheet with Ask Senko's panel.
            if SheetsEditorDocuments.takeAskRequest(for: model.url) { model.openAsk(withSelection: false) }
        }
        // "Senko edited this sheet" shows for a few seconds; a newer agent edit starts it again.
        .task(id: model.agentUpdate) {
            guard let update = model.agentUpdate else { return }
            try? await Task.sleep(for: .seconds(SheetsDocumentModel.agentNoteSeconds))
            model.agentUpdateExpired(update)
        }
        .onChange(of: wide, initial: true) { old, wide in
            model.formatInMenu = !wide
            // The ribbon replaces the panel; its Custom… wait goes with whichever left.
            if old != wide { model.resetCustom() }
        }
        .onChange(of: model.editing && !panelIsSide) { _, covered in
            // The tool panel's sheet would cover the keyboard bar; beside the grid the panel stays.
            if covered { model.openGroup = nil }
        }
        .onChange(of: model.editing) { _, editing in formulaFocused = editing }
        .onChange(of: formulaFocused) { _, focused in
            // Tapping away from the formula bar keeps the edit, as Return does without moving.
            if !focused && model.editing { model.commitEditing(move: nil) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { saveInBackground() }
        }
        .sheet(item: afterPanel($sharing), onDismiss: removeExportedPDFs) { file in DocumentExportView(fileURL: file.url) }
        // R5: Series… (the menu, the panel, the ribbon). U-3 has been answered.
        .onChange(of: model.seriesRequest) { _, request in
            guard let request else { return }
            model.seriesRequest = nil
            SheetsPresentation.afterAlertDismissal(in: host.window) { series = request }
        }
        .sheet(item: afterPanel($series)) { request in
            SheetsSeriesSheet(request: request) { target, options in model.fillSeries(target, options) }
        }
        .sheet(item: afterPanel($renamingSheet)) { target in
            SheetsRenameSheet(name: target.name) { name in await model.renameSheet(target.index, to: name) }
        }
        .alert(Text(String(format: AppLocalized("Delete the sheet “%@”?"), deletingSheet?.name ?? "")),
               isPresented: isPresented($deletingSheet), presenting: deletingSheet) { target in
            Button("Delete", role: .destructive) { model.deleteSheet(target.index) }
                .accessibilityIdentifier("sheets.deleteSheet.confirm")
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can undo this.")
        }
        // U-3's prompt, the merge question and refusals: here, unless a sheet over the editor hosts them.
        .modifier(SheetsPrompts(model: model, active: panelGone && model.promptHosts == 0) { await editCopy() })
        // Row Height…, Column Width… and the ribbon's Custom… number format.
        .modifier(SheetsToolSheets(model: model, active: panelGone) { await editCopy() })
        // The Analyze tools' sheets and prompts.
        .modifier(SheetsToolsPresentations(model: model, active: panelGone && !model.closing) { await editCopy() })
        // R5 wave 2: the chart type picker and title, PivotTables, the PDF options.
        .modifier(SheetsWave2Presentations(model: model, wide: wide, active: panelGone, editCopy: { await editCopy() }) { action, options in
            if action == .export { exportPDF(options) } else { printPDF(options) }
        })
        // A rename, or an .xls's first save as a new .xlsx, moved the file: its claim follows.
        .onChange(of: model.url) { _, url in
            if let claim { OfficeOpenDocuments.sheetMoved(claim, to: url) }
        }
        .modifier(fileAlerts)
    }

    /// The alerts about the file itself: deleting it, and saves that failed or changed something.
    private var fileAlerts: SheetsFileAlerts {
        SheetsFileAlerts(model: model, active: panelGone, deleteFailure: isPresented($deleteFailure), deleteFailureText: deleteFailure ?? "",
                         onDelete: { Task { await delete() } }, onFinish: finish)
    }

    // MARK: The shell

    /// The shell and Ask Senko's panel over it, or beside it (the shell makes room).
    private var editor: some View {
        NavigationStack {
            ZStack {
                shell.padding(.trailing, askSideWidth)
                askPanel
            }
            #if DEBUG
            // Screenshot tours: a hidden Next that scrolls to the next chart page.
            .overlay(alignment: .topTrailing) {
                if UserDefaults.standard.bool(forKey: "sheetsTestChartTour") {
                    Button { model.chartTourNext() } label: { SenkoColor.paper.opacity(0.02).frame(width: 30, height: 30) }
                        .accessibilityLabel("Next chart page")
                        .accessibilityValue("\(model.tourRemaining)")
                        .accessibilityIdentifier("sheets.debug.tourNext")
                }
            }
            #endif
            .background(SheetsSceneReader { host.window = $0 })
            .background(SenkoColor.paper.ignoresSafeArea())
            // Close is draining the lane and saving: nothing else may start.
            .disabled(model.closing)
            .overlay { if model.closing { savingOverlay } }
            .overlay { if makingPDF && !model.closing { pdfOverlay } }
        }
        .tint(SenkoColor.ember)
        .onReceive(NotificationCenter.default.publisher(for: .senkoSheetsOpenAsk)) { note in
            // This spreadsheet was already open here when its chat was tapped.
            guard let url = note.object as? URL, SheetsCommand.key(url) == SheetsCommand.key(model.url),
                  SheetsEditorDocuments.takeAskRequest(for: url) else { return }
            model.openAsk(withSelection: false)
        }
        .onChange(of: model.askOpen) { _, open in
            // The PivotTable field panel and Ask's column never share the room beside the grid: the column opening
            // closes the field panel (and the field panel opening hides the column, below).
            if open, wide, model.pivotPanelOpen, askSideWidth > 0 { model.closePivotPanel() }
            if !open { model.grid.becomeFirstResponder() }
        }
        .onChange(of: model.pivotPanelOpen) { _, open in
            guard open, wide, askSideWidth > 0 else { return }
            if model.askHolding || model.askSession?.vm?.isProcessing == true {
                // Mid-message the column stays, so the locked editor always shows why, with Stop: the field panel
                // waits until the message is over.
                model.closePivotPanel()
            } else {
                // The chat stays as it is, so Ask reopens on it.
                model.hideAsk()
            }
        }
    }

    private var shell: some View {
        OfficeShell(document: model.shellDocument, commands: commands,
                    menu: model.shellMenu(share: share, exportPDF: { requestPDF(.export) }, print: { requestPDF(.print) }),
                    groups: model.shellToolGroups, action: model.shellAction,
                    selectedGroup: openGroup, isEditingText: editingText,
                    openInWindow: OfficeShellWindow(route: { await model.fileForNewWindow().map { .officeDocument(url: $0) } }, leave: leave),
                    sideRailOverride: sideRailOverride) {
            topStrip
        } canvas: {
            canvas
        } bottomStrip: {
            SheetsTabBar(model: model) { index in
                afterChangeAllowed(onSheet: index) { renamingSheet = $0 }
            } onDelete: { index in
                afterChangeAllowed(onSheet: index) { deletingSheet = $0 }
            }
            if editingText { SheetsKeyboardBar(commands: commands, hide: hideKeyboard) }
        } ribbon: {
            SheetsRibbon(model: model, tab: $ribbonTab, onDeleteSheet: deleteShownSheet)
        } panel: { group in
            SheetsPanel(model: model, group: group, onDeleteSheet: deleteShownSheet)
        }
    }

    /// The open tool group; opening one goes through `openPanel`, after the PivotTable fields' sheet.
    private var openGroup: Binding<String?> {
        Binding(get: { model.openGroup }, set: { group in
            if let group { model.openPanel(group) } else { model.openGroup = nil }
        })
    }

    private var commands: OfficeShellCommands { model.shellCommands(close: close) }

    /// The notices, the find bar while it is up, and the formula bar.
    @ViewBuilder private var topStrip: some View {
        if model.notice != nil && !model.noticeDismissed { notice }
        // R5 wave 2: an .xls says what saving does, until it has saved as .xlsx.
        if let note = model.xlsNote { SheetsXlsNote(text: note) }
        if model.finding { SheetsFindBar(model: model, focused: $findFocused) }
        SheetsFormulaBar(model: model, focused: $formulaFocused)
    }

    private var canvas: some View {
        HStack(spacing: 0) {
            SheetGridRepresentable(grid: model.grid).keepsLeftToRight() // columns A, B, C… left to right
            // Wide windows: the PivotTable field panel beside the grid.
            if wide && model.pivotPanelOpen {
                Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular)
                SheetsPivotPanelView(model: model).frame(width: OfficeLayout.sidePanelWidth)
            }
            // Duo: a hairline closes the cells on the right, against the rail.
            if layout == .folded { Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular) }
        }
        .modifier(SheetsLayoutReader(layout: $layout))
        .modifier(SheetsPanelGate(wanted: presents, open: $panelGone))
        // Both float over the grid (as Android), so it never moves under the user's finger. With Ask Senko's panel up
        // the note is at the grid's top, clear of the panel (Android twin: SenkoEditNote at TopCenter).
        .overlay(alignment: .bottom) {
            VStack(spacing: SenkoSpace.s0) {
                toastView
                if model.agentUpdate != nil && !model.askOpen { agentNote(top: false) }
            }
        }
        .overlay(alignment: .top) {
            if model.agentUpdate != nil && model.askOpen { agentNote(top: true) }
        }
    }

    /// Ask Senko's chat panel over the editor (the phone's sheet) or beside it (a side column; the editor moves over).
    @ViewBuilder private var askPanel: some View {
        if model.askOpen, let session = model.askSession, let ask = model.askHost {
            // On Duo's rail Close keeps the first slot; model and Minimize go under it (Minimize, not a second ✕: the
            // panel hides and Senko keeps working; Ask brings it back).
            EditorChatPanel(session: session, state: ask.state, idPrefix: "sheets.ask", sideRail: sideRailOverride,
                            railTopInset: OfficeShellRail.askPanelTopInset(layout: layout), onOpenSettings: openAISettings,
                            onMinimize: { model.minimizeAsk() }) {
                model.closeAsk()
            }
            .id(ObjectIdentifier(ask))
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var pdfOverlay: some View { workingNote(AppLocalized("Making PDF…"), id: "sheets.makingPDF") }

    private var savingOverlay: some View {
        ZStack {
            SenkoColor.scrim.ignoresSafeArea()
            workingNote(AppLocalized("Saving…"), id: "sheets.saving")
        }
    }

    private func workingNote(_ text: String, id: String) -> some View {
        HStack(spacing: SenkoSpace.s10) {
            SenkoSpinner(.small)
            Text(text).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
        }
        .padding(.horizontal, SenkoSpace.s18)
        .padding(.vertical, SenkoSpace.s12)
        .background(SenkoColor.surface, in: Capsule())
        .overlay(Capsule().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    /// A passing note in place over the grid's foot (its text clears after 4 seconds).
    private var toastView: some View {
        SenkoInPlacePassingNote(text: $model.toast, systemImage: "info.circle", duration: .seconds(4), identifier: "sheets.toast")
            .padding(.horizontal, SenkoSpace.s8)
    }

    /// "Senko edited this sheet", with Undo: the agent's edit just landed (R4). Undo is the editor's
    /// own (`edit.undo`), which then autosaves.
    private func agentNote(top: Bool) -> some View {
        SenkoBanner(text: Text(AppLocalized("Senko edited this sheet")), symbol: nil, floating: true, textIdentifier: "sheets.agentNote.text") {
            Button { model.undoAgentEdit() } label: { Label(AppLocalized("Undo"), systemImage: "arrow.uturn.backward") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .fixedSize()
                .disabled(!model.canUndoAgentEdit)
                .accessibilityIdentifier("sheets.agentNote.undo")
            SenkoIconButton("xmark", label: "Dismiss", tone: .muted) { model.dismissAgentNote() }
                .accessibilityIdentifier("sheets.agentNote.dismiss")
        }
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).stroke(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.dialog, y: 2)
        .frame(maxWidth: 480)
        .padding(.horizontal, SenkoSpace.s16)
        .padding(top ? .top : .bottom, SenkoSpace.s8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheets.agentNote")
    }

    /// The open's warnings, once: what saving removes or changes, and what is kept but not active.
    private var notice: some View {
        SenkoBanner(text: Text(model.notice ?? ""), symbol: model.droppedList.isEmpty ? "info.circle.fill" : "exclamationmark.triangle.fill",
                    floating: true, lines: .all, severity: model.droppedList.isEmpty ? nil : .warning,
                    textIdentifier: "sheets.notice.text") {
            SenkoIconButton("xmark", label: "Dismiss", tone: .muted) { model.noticeDismissed = true }
                .accessibilityIdentifier("sheets.notice.dismiss")
        }
        .background(SenkoColor.raised)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheets.notice")
    }

    // MARK: Leaving

    /// Close: waits for the lane, commits the draft and saves; only then the engine closes. A failed save keeps the
    /// screen and asks. Usable while Ask Senko holds the sheet: the close stops the message and waits for it to settle.
    private func close() { Task { await leave() } }

    /// Saves, closes and leaves the screen; false when a save failed and the editor stays.
    @discardableResult
    private func leave() async -> Bool {
        guard !model.closing, await model.close() else { return false }
        finish()
        return true
    }

    /// "Open AI Settings" (the panel's no-model route): the editor closes as Close does (Ask stops, every change is saved),
    /// then Settings › Providers opens, as Android's SheetsScreen does. A failed save keeps the screen and asks.
    private func openAISettings() {
        Task {
            guard await leave() else { return }
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    private func finish() {
        if let claim { OfficeOpenDocuments.releaseSheet(claim) }
        onClose()
    }

    /// Going to the background: flush inside a background task, so the app isn't suspended mid-save.
    private func saveInBackground() {
        // Ask Senko stops (its chat closes itself too); the host settles the message's Undo and lets go of the sheet.
        model.closeAsk()
        let application = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        task = application.beginBackgroundTask(withName: "Save spreadsheet") {
            if task != .invalid { application.endBackgroundTask(task) }
            task = .invalid
        }
        Task {
            await model.flush()
            if task != .invalid { application.endBackgroundTask(task) }
            task = .invalid
        }
    }

    // MARK: Share, Export and Print

    /// Share sends the file only once it holds every edit; a failed save shows its alert instead.
    private func share() {
        guard !makingPDF else { return }
        Task {
            guard await model.flush() else { return }
            sharing = SharedFile(url: model.url)
        }
    }

    private func requestPDF(_ action: SheetsPdfRequest.Action) {
        guard !makingPDF else { return }
        model.requestPDF(action)
    }

    /// Export as PDF: GridCraft's PDF with the chosen options, shared as "‹title›.pdf".
    private func exportPDF(_ options: SheetPdfOptions) {
        guard !makingPDF else { return }
        makingPDF = true
        let format = model.pdfOptionsJSON(options)
        Task {
            defer { makingPDF = false }
            guard let data = await model.makePDF(format: format) else { return }
            do {
                SheetsPDF.sweepStale()
                let url = try SheetsPDF.write(data, title: model.title)
                exportedPDF = url
                sharing = SharedFile(url: url)
            } catch {
                model.errorMessage = SheetsPDF.failed(error.localizedDescription)
            }
        }
    }

    /// Print: the PDF with the chosen options, in the system's print panel.
    private func printPDF(_ options: SheetPdfOptions) {
        guard !makingPDF else { return }
        makingPDF = true
        let format = model.pdfOptionsJSON(options)
        Task {
            defer { makingPDF = false }
            // The options sheet has gone already (SheetsWave2Presentations runs this on its dismissal).
            guard let data = await model.makePDF(format: format) else { return }
            SheetsPDF.print(data, title: model.title, from: titleFrame, in: host.window) { message in
                model.errorMessage = message
            }
        }
    }

    /// The document bar's leading end, where the title is: an iPad's print panel points at it, as the Document menu does.
    private var titleFrame: CGRect? {
        host.window.map { window in
            let area = window.bounds.inset(by: window.safeAreaInsets)
            return CGRect(x: area.minX, y: area.minY, width: min(area.width, OfficeLayout.sidePanelWidth), height: OfficeShellMetrics.bar)
        }
    }

    /// The share sheet closed: this export's PDF goes, and only it (another window may be sharing its own).
    private func removeExportedPDFs() {
        guard let url = exportedPDF else { return }
        exportedPDF = nil
        SheetsPDF.remove(url)
    }

    // MARK: Editing

    /// The keyboard bar's Hide Keyboard keeps the edit, as a tap elsewhere does.
    private func hideKeyboard() {
        findFocused = false
        formulaFocused = false
        if model.editing { model.commitEditing(move: nil) }
    }

    /// The panel's and the ribbon's Delete Sheet: U-3, then the same question as the tab menu's Delete.
    private func deleteShownSheet() {
        guard model.canDeleteSheet(model.sheet) else { return }
        afterChangeAllowed(onSheet: model.sheet) { deletingSheet = $0 }
    }

    /// Shows a sheet operation's own dialog once U-3 allows changes. After the prompt, it waits
    /// until the alert has really gone (UIKit's dismissal), so the dialog isn't presented over it.
    private func afterChangeAllowed(onSheet index: Int, _ present: @escaping @MainActor (SheetIndex) -> Void) {
        guard model.sheets.indices.contains(index) else { return }
        let target = SheetIndex(index: index, name: model.sheets[index].name)
        let asked = !model.changesAllowed
        model.requestChange {
            guard asked else { return present(target) }
            SheetsPresentation.afterAlertDismissal(in: host.window) { present(target) }
        }
    }

    /// U-3's Edit a Copy: the copy opens here in place of the original, which stays as it was.
    private func editCopy() async {
        guard let copy = await model.editCopy(in: OfficeEnvironment.store) else { return }
        await model.close()
        onOpenCopy(copy)
    }

    /// Delete: any save writing the file finishes first (so it can't bring the file back), then
    /// the engine closes and the file goes; a failure says so.
    private func delete() async {
        await model.discard()
        do {
            try OfficeEnvironment.store.delete(model.url)
            finish()
        } catch {
            deleteFailure = error.localizedDescription
        }
    }
}

/// The alerts about the spreadsheet's file: Delete's question and failure, a failed save (while editing or on Close) and
/// what a save changed.
private struct SheetsFileAlerts: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    let active: Bool
    @Binding var deleteFailure: Bool
    let deleteFailureText: String
    let onDelete: () -> Void
    let onFinish: () -> Void

    private func shows(_ keyPath: ReferenceWritableKeyPath<SheetsDocumentModel, String?>, whileClosing: Bool = false) -> Binding<Bool> {
        Binding(get: { active && model[keyPath: keyPath] != nil && (whileClosing || !model.closing) },
                set: { if !$0 { model[keyPath: keyPath] = nil } })
    }

    func body(content: Content) -> some View {
        content
            .alert("Delete Spreadsheet?", isPresented: Binding(get: { active && model.confirmingDelete },
                                                               set: { if !$0 { model.confirmingDelete = false } })) {
                Button("Delete", role: .destructive, action: onDelete)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("“\(model.title)” will be deleted. This can't be undone.")
            }
            .alert("Couldn't Save", isPresented: shows(\.saveFailure)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.saveFailure ?? "")
            }
            .alert("About This Save", isPresented: shows(\.saveNote)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.saveNote ?? "")
            }
            .alert("Couldn't Save", isPresented: shows(\.closeFailure, whileClosing: true)) {
                Button("Keep Editing", role: .cancel) {}
                Button("Close Without Saving", role: .destructive) {
                    Task {
                        await model.close(discarding: true)
                        onFinish()
                    }
                }
            } message: {
                Text(model.closeFailure ?? "")
            }
            .alert("Couldn't Delete", isPresented: $deleteFailure) {
                Button("OK", role: .cancel, action: onFinish)
            } message: {
                Text(deleteFailureText)
            }
    }
}

/// Copies the shell's layout from a slot, where the environment has it, to the editor around the shell. The shell's
/// preference (`OfficeShellLayoutKey`) could be missed when the layout settled while the editor was opening.
private struct SheetsLayoutReader: ViewModifier {
    @Binding var layout: OfficeShellLayout
    @Environment(\.officeShellLayout) private var shown

    func body(content: Content) -> some View {
        content.onChange(of: shown, initial: true) { _, shown in layout = shown }
    }
}

/// Opens once the tool panel's sheet is out of the way of what the editor presents (`wanted`), and shuts after it. In
/// the shell's canvas, where the shell's `officeShellAfterPanel` can be read.
private struct SheetsPanelGate: ViewModifier {
    let wanted: Bool
    @Binding var open: Bool
    @Environment(\.officeShellAfterPanel) private var afterPanel
    @State private var latest = Latest()

    /// What is wanted when the panel has gone, not when it was asked to go.
    private final class Latest { var wanted = false }

    func body(content: Content) -> some View {
        content.onChange(of: wanted, initial: true) { _, wanted in
            latest.wanted = wanted
            guard wanted else {
                open = false
                return
            }
            afterPanel { open = latest.wanted }
        }
    }
}

/// The keyboard bar while a cell or the find field is edited: Sheets has no buttons of its own there, only the shell's
/// (what the rail has no room for, and Hide Keyboard).
private struct SheetsKeyboardBar: View {
    let commands: OfficeShellCommands
    let hide: () -> Void
    @Environment(\.officeShellDroppedRailTools) private var dropped

    var body: some View {
        OfficeKeyboardBar(dropped: dropped, commands: commands, hide: hide) {}
    }
}

/// Name box · fx · content (a text field while editing): the shell's top strip.
struct SheetsFormulaBar: View {
    @Bindable var model: SheetsDocumentModel
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Text(model.selectionName)
                .senkoType(.body, emphasis: true).monospaced()
                .foregroundStyle(SenkoColor.ink)
                .lineLimit(1)
                .padding(.horizontal, SenkoSpace.s8)
                .frame(minWidth: 56, minHeight: 32)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                .accessibilityLabel("Cell \(model.selectionName)")
                .accessibilityValue(model.currentSelection.isSingleCell ? "" : model.currentSelection.name)
                .accessibilityIdentifier("sheets.nameBox")
                .keepsLeftToRight() // a cell reference: B3, A1:C4
            // The formula mark leans as it did at base (serif italic): Manrope has no italic face, so the body
            // emphasis text is slanted by a shear, about 11°.
            Text(verbatim: "fx")
                .senkoType(.body, emphasis: true)
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.2, d: 1, tx: 4, ty: 0))
                .foregroundStyle(SenkoColor.secondary)
                .accessibilityHidden(true)
            if model.editing {
                TextField("Content", text: $model.draft)
                    .senkoType(.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused(focused)
                    .submitLabel(.return)
                    .onSubmit { model.commitEditing() }
                    .onKeyPress(.escape) {
                        model.cancelEditing()
                        return .handled
                    }
                    .onKeyPress(.tab) {
                        model.commitEditing(move: (0, 1))
                        return .handled
                    }
                    .accessibilityIdentifier("sheets.formula.field")
                    .keepsLeftToRight() // a formula reads left to right, as the grid does
                // The buttons' touch areas are taller than the bar: they reach past it, so the grid doesn't move.
                Group {
                    SenkoIconButton("xmark.circle.fill", label: "Cancel", tone: .muted) { model.cancelEditing() }
                        .accessibilityIdentifier("sheets.formula.cancel")
                    SenkoIconButton("checkmark.circle.fill", label: "Enter", tone: .ember) { model.commitEditing() }
                        .accessibilityIdentifier("sheets.formula.commit")
                }
                .padding(.vertical, -SenkoSpace.s2)
            } else if model.loadingEdit {
                // The cell's source is on its way (a double tap or VoiceOver's activate).
                HStack(spacing: SenkoSpace.s8) {
                    SenkoSpinner(.small)
                    Text(model.selectedInput).senkoType(.body).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading the cell")
                .accessibilityIdentifier("sheets.formula.loading")
                .keepsLeftToRight()
            } else {
                Text(model.selectedInput)
                    .senkoType(.body)
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { model.beginEditing() }
                    .accessibilityLabel("Content")
                    .accessibilityValue(model.selectedInput)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("sheets.formula.content")
                    .keepsLeftToRight()
            }
        }
        .padding(.horizontal, SenkoSpace.s12)
        .frame(minHeight: OfficeShellMetrics.strip)
        // Its own bounds only, so Duo's rail beside it keeps the screen's one colour (the editors' shared shell).
        .background { SenkoColor.surface }
    }
}

/// Reports the view's window (its scene session brings a window forward on iPad; its presented
/// controllers tell when an alert has gone).
struct SheetsSceneReader: UIViewRepresentable {
    let onWindow: (UIWindow) -> Void

    func makeUIView(context: Context) -> WindowView { WindowView(onWindow: onWindow) }
    func updateUIView(_ uiView: WindowView, context: Context) { uiView.onWindow = onWindow }

    final class WindowView: UIView {
        var onWindow: (UIWindow) -> Void
        init(onWindow: @escaping (UIWindow) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { onWindow(window) }
        }
    }
}

/// The editor's window, held weakly.
final class SheetsHostWindow {
    weak var window: UIWindow?
}

@MainActor
enum SheetsPresentation {
    /// Runs `action` once no alert is up or going away in `window`: at the end of the alert's
    /// dismissal transition, or at once when none is presented. Before the dismissal starts (an
    /// alert button's action runs first) it checks again on the next turns of the main queue.
    static func afterAlertDismissal(in window: UIWindow?, turns: Int = 300, _ action: @escaping @MainActor () -> Void) {
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top, top is UIAlertController || top.isBeingDismissed else { return action() }
        if top.isBeingDismissed, let coordinator = top.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in action() }
            return
        }
        guard turns > 0 else { return action() }
        DispatchQueue.main.async { afterAlertDismissal(in: window, turns: turns - 1, action) }
    }
}

/// U-3's prompt ("Editing will change this file"), the merge question and the "Can't Do That" alert. A
/// sheet over the editor (Outline, Solver, Custom…, the PivotTable fields) hosts them while it is up, since
/// the editor can't present over its own sheet; `active` says whether this host shows them now.
struct SheetsPrompts: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    let active: Bool
    let editCopy: () async -> Void

    func body(content: Content) -> some View {
        content
            // U-3: the first content-changing action of this open asks before anything changes.
            .alert("Editing will change this file", isPresented: Binding(get: { active && model.changePrompt != nil && !model.closing },
                                                                         set: { if !$0, active { model.cancelChange() } })) {
                Button("Keep Editing") { model.keepEditing() }
                    .accessibilityIdentifier("sheets.u3.keep")
                Button("Edit a Copy") {
                    model.openGroup = nil
                    Task { await editCopy() }
                }
                .accessibilityIdentifier("sheets.u3.copy")
                Button("Cancel", role: .cancel) { model.cancelChange() }
                    .accessibilityIdentifier("sheets.u3.cancel")
            } message: {
                Text(String(format: AppLocalized("Senko can't keep everything in %@. Saving will remove: %@."),
                            model.url.lastPathComponent, SheetsDroppedList.joined(model.droppedList)))
            }
            .alert(AppLocalized("Merge these cells?"), isPresented: Binding(get: { active && model.merging && !model.closing },
                                                                            set: { if !$0, active { model.cancelMerge() } })) {
                Button(AppLocalized("Merge")) { model.confirmMerge() }
                    .accessibilityIdentifier("sheets.merge.confirm")
                Button("Cancel", role: .cancel) { model.cancelMerge() }
                    .accessibilityIdentifier("sheets.merge.cancel")
            } message: {
                Text(AppLocalized("Merging keeps only the upper-left value."))
            }
            .alert("Can't Do That", isPresented: Binding(get: { active && model.errorMessage != nil && !model.closing },
                                                        set: { if !$0, active { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
    }
}

/// A sheet over the editor that hosts the prompts while it is up.
struct SheetsPromptHost: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    let editCopy: () async -> Void

    func body(content: Content) -> some View {
        content
            .modifier(SheetsPrompts(model: model, active: true, editCopy: editCopy))
            .onAppear { model.promptHosts += 1 }
            .onDisappear { model.promptHosts = max(0, model.promptHosts - 1) }
    }
}

/// Hosts the model's grid view.
struct SheetGridRepresentable: UIViewRepresentable {
    let grid: SheetGridView

    func makeUIView(context: Context) -> SheetGridView { grid }
    func updateUIView(_ uiView: SheetGridView, context: Context) {}
}
