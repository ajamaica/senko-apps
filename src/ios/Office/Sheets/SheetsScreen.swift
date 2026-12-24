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
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel", action: onClose).accessibilityIdentifier("sheets.opening.cancel")
                    }
                }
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
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        // Ink, not the ember tint: the system moves this lone item into iPhone Duo's side rail, where
                        // every screen's ✕ is ink (as the editors').
                        Button(action: onClose) { Image(systemName: "xmark").foregroundStyle(SenkoColor.ink) }
                            .tint(SenkoColor.ink)
                            .accessibilityLabel("Close").accessibilityIdentifier("sheets.failed.done")
                    }
                }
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

/// The spreadsheet screen (R2 mockups): nav bar; the notice; the formula bar; the grid; sheet tabs.
/// U-3's prompt, the sheet tabs' rename and delete, and the edit menu (the grid's) live here.
struct SheetsEditorView: View {
    @Bindable var model: SheetsDocumentModel
    let claim: UUID?
    /// Tests: the Duo side rail as given instead of the window's (`WindowMetrics.hasSideRail`), for Ask's placement.
    var sideRailOverride: Bool? = nil
    let onClose: () -> Void
    let onOpenCopy: (URL) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.windowSize) private var windowSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// iPhone Duo's outer display: Ask Senko's panel is the sheet, with its ✕ and model in the side rail.
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// The keyboard's top with its input bar, for the folded rail and tool bar (OfficeFoldedChrome).
    @State private var keyboardTop = OfficeKeyboardTop()
    /// The folded tool bar's open tools sheet (Cells, Data, Insert).
    @State private var toolsSheet: SheetsToolsSheet.Kind?
    @FocusState private var formulaFocused: Bool
    @State private var sharing: SharedFile?
    @State private var renaming = false
    @State private var pendingTitle: String?
    @State private var confirmingDelete = false
    @State private var deleteFailure: String?
    /// The sheet whose name the rename field edits.
    @State private var renamingSheet: SheetIndex?
    /// The sheet Delete asks about.
    @State private var deletingSheet: SheetIndex?
    /// This screen's window, for waiting on an alert's dismissal.
    @State private var host = SheetsHostWindow()
    /// The ribbon's tab, kept while the window narrows and widens again.
    @State private var ribbonTab = SheetRibbon.Tab.home
    /// R5: the Fill Series dialog, and one waiting for the phone's format sheet to go.
    @State private var series: SheetsSeriesRequest?
    @State private var pendingSeries: SheetsSeriesRequest?

    struct SheetIndex: Identifiable {
        let index: Int
        let name: String
        var id: Int { index }
    }

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    /// R5: making the PDF for Export as PDF or Print.
    @State private var makingPDF = false
    /// The Share button's frame (an iPad's print panel points at it).
    @State private var shareFrame: CGRect?
    /// More's frame: on a narrow window Share is inside More, and the print panel points at it (M3).
    @State private var moreFrame: CGRect?
    /// The PDF this screen exported and is sharing, removed (alone) when its share sheet closes (M2).
    @State private var exportedPDF: URL?

    private var wide: Bool { horizontalSizeClass == .regular }

    /// Where Ask Senko's panel sits (the panel resolves the same): the phone's sheet, or a side column in an expanded
    /// window, where the editor makes room for it.
    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: hasSideRail)
    }

    private var hasSideRail: Bool { sideRailOverride ?? sideRail }
    /// iPhone Duo's outer display (the folded shell, OfficeFoldedChrome): ✕ and the tools on the rail, placed here, the
    /// title row on top, and the ribbon's tabs in the bottom tool bar.
    private var folded: Bool { hasSideRail && !wide }

    /// iPhone Duo's outer display with the panel open: the editor's bar and the panel's model and ✕ share the side rail
    /// as one column (`railDone`, the panel, `railTools`).
    private var askOnRail: Bool { model.askOpen && hasSideRail && askPlacement == .sheet }

    /// The side column's width while the panel is open there; 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen, case .side(let width) = askPlacement else { return 0 }
        return width
    }

    /// One rail item and the gap under it: the system's slot height plus 12 (WindowMetrics.sideRailSlot).
    private var railStep: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + 12
    }

    /// Phones at an accessibility text size: Redo and Share go into ⋯, so the bar keeps its five controls.
    private var compactBar: Bool { !wide && dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        navigation
        .onAppear {
            // The grid takes the keys, unless Ask Senko's composer has them.
            if !model.askOpen { model.grid.becomeFirstResponder() }
            model.formatInMenu = !wide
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
        .onChange(of: wide) { _, wide in
            model.formatInMenu = !wide
            // The ribbon replaces the phone sheet; its Custom… wait goes with whichever left.
            if wide { model.formatOpen = false }
            model.resetCustom()
        }
        // Phones: the format sheet over the grid, which stays usable above it; the selection is kept
        // above the sheet.
        .sheet(isPresented: Binding(get: { model.formatOpen && !wide && !model.closing }, set: { if !$0 { model.formatOpen = false } }),
               onDismiss: {
                   model.grid.setObscuredBottom(0)
                   if let request = pendingSeries {
                       pendingSeries = nil
                       series = request
                   }
               }) {
            SheetsFormatSheet(model: model) { await editCopy() }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                    let grid = model.grid
                    guard let window = grid.window else { return }
                    let bottom = grid.convert(grid.bounds, to: window).maxY
                    grid.setObscuredBottom(max(0, bottom - top))
                }
                .presentationDetents([.height(360), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(360)))
                .presentationContentInteraction(.scrolls)
        }
        .onChange(of: model.editing) { _, editing in formulaFocused = editing }
        .onChange(of: formulaFocused) { _, focused in
            // Tapping away from the formula bar keeps the edit, as Return does without moving.
            if !focused && model.editing { model.commitEditing(move: nil) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { saveInBackground() }
        }
        .sheet(item: $sharing, onDismiss: removeExportedPDFs) { file in DocumentExportView(fileURL: file.url) }
        // R5: Series… (the menu, the ribbon). U-3 has been answered; a phone's format sheet goes first.
        .onChange(of: model.seriesRequest) { _, request in
            guard let request else { return }
            model.seriesRequest = nil
            if model.formatOpen && !wide {
                pendingSeries = request
                model.formatOpen = false
            } else {
                SheetsPresentation.afterAlertDismissal(in: host.window) { series = request }
            }
        }
        .sheet(item: $series) { request in
            SheetsSeriesSheet(request: request) { target, options in model.fillSeries(target, options) }
        }
        .sheet(item: $renamingSheet) { target in
            SheetsRenameSheet(name: target.name) { name in await model.renameSheet(target.index, to: name) }
        }
        .alert(Text(String(format: AppLocalized("Delete the sheet “%@”?"), deletingSheet?.name ?? "")),
               isPresented: Binding(get: { deletingSheet != nil }, set: { if !$0 { deletingSheet = nil } }), presenting: deletingSheet) { target in
            Button("Delete", role: .destructive) { model.deleteSheet(target.index) }
                .accessibilityIdentifier("sheets.deleteSheet.confirm")
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You can undo this.")
        }
        // U-3's prompt, the merge question and refusals: here, unless a format sheet over the editor hosts them.
        .modifier(SheetsPrompts(model: model, active: model.promptHosts == 0) { await editCopy() })
        // The Analyze tools' sheets and prompts (the phone's tools sheet hosts them while it is up).
        .modifier(SheetsToolsPresentations(model: model, level: 0) { await editCopy() })
        // R5 wave 2: the chart type picker and title, PivotTables, the PDF options.
        .modifier(SheetsWave2Presentations(model: model, wide: wide, editCopy: { await editCopy() }) { action, options in
            if action == .export { exportPDF(options) } else { printPDF(options) }
        })
        // An .xls's first save moved the screen to its new .xlsx: the file's claim follows.
        .onChange(of: model.url) { _, url in
            if let claim { OfficeOpenDocuments.sheetMoved(claim, to: url) }
        }
        .sheet(isPresented: $renaming, onDismiss: {
            guard let title = pendingTitle else { return }
            pendingTitle = nil
            Task { await rename(to: title) }
        }) {
            OfficeRenameSheet(title: model.title) { pendingTitle = $0 }
        }
        .alert("Delete Spreadsheet?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(model.title)” will be deleted. This can't be undone.")
        }
        .alert("Couldn't Save", isPresented: Binding(get: { model.saveFailure != nil && !model.closing },
                                                    set: { if !$0 { model.saveFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.saveFailure ?? "")
        }
        .alert("About This Save", isPresented: Binding(get: { model.saveNote != nil && !model.closing },
                                                      set: { if !$0 { model.saveNote = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.saveNote ?? "")
        }
        .alert("Couldn't Save", isPresented: Binding(get: { model.closeFailure != nil },
                                                    set: { if !$0 { model.closeFailure = nil } })) {
            Button("Keep Editing", role: .cancel) {}
            Button("Close Without Saving", role: .destructive) {
                Task {
                    await model.close(discarding: true)
                    finish()
                }
            }
        } message: {
            Text(model.closeFailure ?? "")
        }
        .alert("Couldn't Delete", isPresented: Binding(get: { deleteFailure != nil }, set: { if !$0 { deleteFailure = nil } })) {
            Button("OK", role: .cancel) { finish() }
        } message: {
            Text(deleteFailure ?? "")
        }
    }

    /// The bar, the editor and Ask Senko's panel.
    private var navigation: some View {
        NavigationStack {
            ZStack {
                editorContent
                    // The toast belongs to the editor: Ask Senko's panel (and its composer) draws over it.
                    .overlay(alignment: .bottom) { toastView }
                    // "Senko edited this sheet" (another chat's `senko-sheets` edit; the panel's own carry its Undo)
                    // floats over the grid (as Android), so the grid never moves under the user's finger. With Ask
                    // Senko's panel up it sits at the grid's top instead (see `editorContent`).
                    .overlay(alignment: .bottom) {
                        if model.agentUpdate != nil && !model.askOpen { agentNote(top: false) }
                    }
                    .padding(.trailing, askSideWidth)
                    // While Ask Senko's panel has the keyboard the editor keeps its frame (the panel rides up on its
                    // own), as Slides' editor does: no relayout of the bar, grid and tabs under the panel.
                    .ignoresSafeArea(.keyboard, edges: model.askOpen ? .bottom : [])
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
            // The name is in the title row (the editors' shared shell), so the bar doesn't repeat it.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            // Wide windows: the header's paper runs up behind the bar (OfficeEditorHeader), so the bar has no fill of its own.
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbarBackground(wide ? .hidden : .visible, for: .navigationBar)
            .toolbar(folded ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if !askOnRail && !folded {
                    if wide {
                        ToolbarItem(placement: .topBarLeading) {
                            // iPhone Duo's rail: the same ink ✕ as every other screen's close there.
                            let done = doneButton(SenkoJoinedClose {
                                Image(systemName: hasSideRail ? "xmark" : "checkmark")
                                    .foregroundStyle(hasSideRail ? AnyShapeStyle(SenkoColor.ink) : AnyShapeStyle(.tint))
                                    .frame(minWidth: 44, minHeight: 44)
                            })
                                .tint(hasSideRail ? SenkoColor.ink : SenkoColor.ember)
                            if hasSideRail {
                                done
                            } else {
                                // Joined with the window button it is ✕, as every app's: the pair reads as a window's
                                // controls. Saved and closed before the window opens the sheet.
                                done.opensInWindow(.officeDocument(url: model.url), ownsSurface: false) {
                                    guard !model.closing, await model.close() else { return false }
                                    finish()
                                    return true
                                }
                            }
                        }
                    } else {
                        // Phones: ✕ in its circle, as Docs (the editors' shared shell).
                        ToolbarItem(placement: .topBarLeading) {
                            doneButton(SenkoCircleLabel(symbol: "xmark")).buttonStyle(.plain)
                        }.sharedBackgroundVisibility(.hidden)
                    }
                }
                if !askOnRail && !folded {
                    ToolbarItemGroup(placement: .topBarTrailing) { topBar }
                }
            }
            .tracksSideRail($sideRail)
            // Folded: ✕ on top, then Undo, Redo, Ask Senko, Share and ⋯, what the keyboard would cover inside ⋯.
            .sideRailActions(folded && !askOnRail) { railDone }
            .sideRailActions(folded && !askOnRail, topInset: railStep) { foldedRailTools }
            // Duo's rail while the panel is open (`askOnRail`): Done on top, the panel's model and Minimize next (its
            // `railTopInset`), then the editor's tools.
            .sideRailActions(askOnRail) { railDone }
            .sideRailActions(askOnRail, topInset: railStep * 3) { railTools }
            // Back is draining the lane and saving: nothing else may start.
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

    /// The title row over the ribbon (wide windows), as Docs' and Slides': the name and its save state; a tap renames.
    private var titleRow: some View {
        SenkoEditorTitle(app: .sheets, title: model.title, state: saveStateText, stateIsError: saveFailed) { renaming = true }
            .disabled(!model.acceptsInput)
            .accessibilityHint("Renames the spreadsheet")
            .accessibilityIdentifier("sheets.editor.title")
    }

    private var saveStateText: String {
        switch model.saveState {
        case .saved: AppLocalized("Saved")
        case .dirty: AppLocalized("Editing…")
        case .saving: AppLocalized("Saving…")
        case .failed: AppLocalized("Not saved")
        }
    }

    private var saveFailed: Bool {
        if case .failed = model.saveState { return true }
        return false
    }

    /// The editor: the notice, the ribbon (wide) or formula bar, the grid and the sheet tabs.
    private var editorContent: some View {
        VStack(spacing: 0) {
            if model.notice != nil && !model.noticeDismissed {
                notice
            }
            // R5 wave 2: an .xls says what saving does, until it has saved as .xlsx.
            if let note = model.xlsNote { SheetsXlsNote(text: note) }
            if !wide {
                // Phones: the title row on top (one tap renames), as in the editors' shared shell.
                titleRow.padding(.horizontal, SenkoSpace.s20).padding(.vertical, SenkoSpace.s8)
                Rectangle().fill(SenkoColor.line).frame(height: 1)
            }
            if wide {
                // The editors' shared shell (Docs, Slides, Sheets): the title row on top, then the ribbon (Ask Senko on
                // its tab row). The navigation bar shows no title of its own meanwhile.
                OfficeEditorHeader {
                    titleRow
                } ribbon: {
                    SheetsRibbon(model: model, tab: $ribbonTab, onDeleteSheet: { deleteShownSheet() }) { await editCopy() }
                }
                Rectangle().fill(SenkoColor.line).frame(height: 1)
            }
            SheetsFormulaBar(model: model, focused: $formulaFocused, wide: wide)
            Rectangle().fill(SenkoColor.line).frame(height: 1)
            HStack(spacing: 0) {
                SheetGridRepresentable(grid: model.grid).keepsLeftToRight() // columns A, B, C… left to right
                // Wide windows: the PivotTable field panel beside the grid.
                if wide && model.pivotPanelOpen {
                    Rectangle().fill(SenkoColor.line).frame(width: 1)
                    SheetsPivotPanelView(model: model).frame(width: 320)
                }
                // Duo: a hairline closes the cells on the right, against the rail.
                if hasSideRail { Rectangle().fill(SenkoColor.line).frame(width: 1) }
            }
            // With Ask Senko's panel open the note sits at the grid's top: under the formula bar (and the ribbon), clear
            // of the name box, the Ask button and the panel's composer (Android twin: SenkoEditNote at TopCenter).
            .overlay(alignment: .top) {
                if model.agentUpdate != nil && model.askOpen { agentNote(top: true) }
            }
            Rectangle().fill(SenkoColor.line).frame(height: 1)
            SheetsTabBar(model: model) { index in
                guard model.sheets.indices.contains(index) else { return }
                let target = SheetIndex(index: index, name: model.sheets[index].name)
                afterChangeAllowed { renamingSheet = target }
            } onDelete: { index in
                guard model.sheets.indices.contains(index) else { return }
                let target = SheetIndex(index: index, name: model.sheets[index].name)
                afterChangeAllowed { deletingSheet = target }
            }
            // Phones: the ribbon's tabs at the bottom. The keyboard covers them (they never ride up on it): hidden while
            // something is being typed (the keyboard's own bar is up, software or hardware keyboard), and under Ask Senko.
            if !wide && !model.askOpen && !model.editing && !formulaFocused { OfficeToolBar(items: toolBarItems) }
        }
        .sheet(item: $toolsSheet) { kind in
            SheetsToolsSheet(model: model, kind: kind, onDeleteSheet: { deleteShownSheet() }) { await editCopy() }
        }
    }

    /// Ask Senko's chat panel over the editor (the phone's sheet) or beside it (a side column; the editor moves over).
    @ViewBuilder private var askPanel: some View {
        if model.askOpen, let session = model.askSession, let ask = model.askHost {
            // On Duo's rail Done keeps the first slot; model and Minimize go under it (Minimize, not a second ✕: the
            // panel hides and Senko keeps working; Ask brings it back).
            EditorChatPanel(session: session, state: ask.state, idPrefix: "sheets.ask", sideRail: sideRailOverride,
                            railTopInset: askOnRail ? railStep : 0, onOpenSettings: openAISettings,
                            onMinimize: { model.minimizeAsk() }) {
                model.closeAsk()
            }
            .id(ObjectIdentifier(ask))
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// The bar's trailing controls. Wide: Undo, Redo, Share and More (Ask Senko is on the ribbon). Phones (the editors'
    /// shared shell, as Duo's rail): Undo, Redo, Ask Senko, Share and More; Format and the ribbon's tabs are in the
    /// bottom tool bar. Undo and Redo follow `SS_COMMANDS`.
    @ViewBuilder private var topBar: some View {
        Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
            .disabled(!model.canUndo || !model.acceptsInput)
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("sheets.undo")
        if !compactBar {
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo || !model.acceptsInput)
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("sheets.redo")
        }
        if !wide {
            // While Senko works with the panel minimized, the ember ring turns around the mark.
            Button { model.openAsk(withSelection: false) } label: {
                SenkoMark.image(size: .control).askSenkoWorkingRing(model.askMinimized && model.askWorking, inset: -7)
            }
            .foregroundStyle(SenkoColor.ember)
            .disabled(!model.isOpen)
            .accessibilityLabel(AppLocalized("Ask Senko"))
            .askSenkoWorkingValue(model.askMinimized && model.askWorking)
            .accessibilityIdentifier("sheets.ask")
        }
        if !compactBar {
            // R5: Share › the file, Export as PDF and Print.
            Menu { shareItems } label: { Image(systemName: "square.and.arrow.up") }
                .disabled(makingPDF)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("sheets.share")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { shareFrame = $0 }
        }
        moreMenu(Image(systemName: "ellipsis"), holdsRedoAndShare: compactBar)
    }

    /// More: Rename and Delete, and Redo and Share when the bar has no room for them. Renaming or deleting the file
    /// waits while Ask Senko holds the sheet.
    private func moreMenu(_ label: some View, holdsRedoAndShare: Bool,
                          railShows: [OfficeFoldedRail.Tool]? = nil) -> some View {
        Menu {
            if let railShows {
                // Folded: what the rail has no room for above the keyboard.
                if !railShows.contains(.undo) {
                    Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .disabled(!model.canUndo || !model.acceptsInput)
                }
                if !railShows.contains(.redo) {
                    Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                        .disabled(!model.canRedo || !model.acceptsInput)
                        .accessibilityIdentifier("sheets.more.redo")
                }
                if !railShows.contains(.ask) {
                    Button { model.openAsk(withSelection: false) } label: { OfficeFoldedRail.askLabel }
                        .disabled(!model.isOpen)
                }
                if !railShows.contains(.share) {
                    Menu { shareItems } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        .disabled(makingPDF)
                        .accessibilityIdentifier("sheets.more.share")
                }
            }
            if holdsRedoAndShare {
                Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!model.canRedo || !model.acceptsInput)
                    .accessibilityIdentifier("sheets.more.redo")
                Menu { shareItems } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .disabled(makingPDF)
                    .accessibilityIdentifier("sheets.more.share")
            }
            Button { renaming = true } label: { Label("Rename", systemImage: "pencil") }
                .disabled(!model.acceptsInput)
                .accessibilityIdentifier("sheets.more.rename")
            Divider()
            Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete", systemImage: "trash") }
                .disabled(!model.acceptsInput)
        } label: { label }
        .accessibilityLabel("More")
        .accessibilityIdentifier("sheets.more")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { moreFrame = $0 }
    }

    /// Done: every change is saved as the editor closes (checkmark and "Done", never a Close ✕, so it can't be taken
    /// for Ask Senko's ✕ beside it in Duo's rail). Usable while Ask Senko holds the sheet: the close stops the message,
    /// waits for it to settle, then saves and closes.
    private func doneButton(_ label: some View) -> some View {
        Button(action: close) { label }
            .disabled(model.closing)
            .accessibilityLabel("Done")
            .accessibilityIdentifier("sheets.back")
    }

    /// iPhone Duo's outer display with Ask Senko's panel open: the editor's bar moves into the side rail around the
    /// panel's own model and ✕ (the bar is empty meanwhile, so the system puts nothing there). Done keeps the first
    /// slot; Format, Undo and More (with Redo and Share) go under the panel's two.
    private var railDone: some View {
        // The same ✕ circle as every rail close (`sideRailCircle`).
        doneButton(Image(systemName: "xmark").sideRailCircle())
            .buttonStyle(.plain)
    }

    @ViewBuilder private var railTools: some View {
        if !wide {
            Button { model.formatOpen = true } label: { SenkoCircleLabel(symbol: "textformat") }
                .buttonStyle(.plain)
                .disabled(model.closing)
                .accessibilityLabel(AppLocalized("Format"))
                .accessibilityIdentifier("sheets.format")
        }
        Button { model.undo() } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
            .buttonStyle(.plain)
            .disabled(!model.canUndo || !model.acceptsInput)
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("sheets.undo")
        moreMenu(SenkoCircleLabel(symbol: "ellipsis"), holdsRedoAndShare: true)
            .menuStyle(.button)
            .buttonStyle(.plain)
    }

    /// The folded rail under ✕ (OfficeFoldedRail): Undo, Redo, Ask Senko and Share while they fit above the keyboard, then
    /// ⋯ holding the rest.
    @ViewBuilder private var foldedRailTools: some View {
        let toolsTop = (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).minY } ?? 0) + railStep
        let shown = OfficeFoldedRail.shown(toolsTop: toolsTop, step: railStep, keyboardTop: keyboardTop.top)
        if shown.contains(.undo) {
            Button { model.undo() } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
                .buttonStyle(.plain)
                .disabled(!model.canUndo || !model.acceptsInput)
                .accessibilityLabel("Undo")
                .accessibilityIdentifier("sheets.undo")
        }
        if shown.contains(.redo) {
            Button { model.redo() } label: { SenkoCircleLabel(symbol: "arrow.uturn.forward") }
                .buttonStyle(.plain)
                .disabled(!model.canRedo || !model.acceptsInput)
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("sheets.redo")
        }
        if shown.contains(.ask) {
            Button { model.openAsk(withSelection: false) } label: {
                SenkoMark.image(size: .control).askSenkoWorkingRing(model.askMinimized && model.askWorking, inset: -7)
                    .foregroundStyle(SenkoColor.ember).sideRailCircle()
            }
                .buttonStyle(.plain)
                .disabled(!model.isOpen)
                .accessibilityLabel(AppLocalized("Ask Senko"))
                .askSenkoWorkingValue(model.askMinimized && model.askWorking)
                .accessibilityIdentifier("sheets.ask")
        }
        if shown.contains(.share) {
            Menu { shareItems } label: { SenkoCircleLabel(symbol: "square.and.arrow.up") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .disabled(makingPDF)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("sheets.share")
        }
        moreMenu(SenkoCircleLabel(symbol: "ellipsis"), holdsRedoAndShare: false, railShows: shown)
            .menuStyle(.button)
            .buttonStyle(.plain)
    }

    /// The folded bottom tool bar: Format opens the format sheet; Cells, Data and Insert their ribbon tools; Function
    /// starts a formula in the active cell.
    private var toolBarItems: [OfficeToolBar.Item] {
        let input = model.acceptsInput
        return [
            .init(title: "Format", symbol: "textformat", id: "sheets.format", selected: model.formatOpen, enabled: !model.closing) {
                model.formatOpen = true
            },
            .init(title: "Cells", symbol: "tablecells", id: "sheets.tool.cells", selected: toolsSheet == .cells, enabled: input) {
                toolsSheet = .cells
            },
            .init(title: "Function", symbol: "function", id: "sheets.tool.function", enabled: input) {
                model.beginEditing(typing: "=")
            },
            .init(title: "Data", symbol: "arrow.up.arrow.down", id: "sheets.tool.data", selected: toolsSheet == .data, enabled: input) {
                toolsSheet = .data
            },
            .init(title: "Insert", symbol: "plus", id: "sheets.tool.insert", selected: toolsSheet == .insert, enabled: input) {
                toolsSheet = .insert
            },
        ]
    }

    /// Share's items: the spreadsheet file itself, a PDF of it, and Print.
    @ViewBuilder private var shareItems: some View {
        Button(action: share) { Label(AppLocalized("Share Spreadsheet"), systemImage: "tablecells") }
            .accessibilityIdentifier("sheets.share.file")
        Button { model.requestPDF(.export) } label: { Label(AppLocalized("Export as PDF…"), systemImage: "doc.richtext") }
            .accessibilityIdentifier("sheets.share.pdf")
        Button { model.requestPDF(.print) } label: { Label(AppLocalized("Print…"), systemImage: "printer") }
            .accessibilityIdentifier("sheets.share.print")
    }

    private var pdfOverlay: some View {
        HStack(spacing: SenkoSpace.s10) {
            SenkoSpinner(.small)
            Text(AppLocalized("Making PDF…")).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
        }
        .padding(.horizontal, SenkoSpace.s18)
        .padding(.vertical, SenkoSpace.s12)
        .background(SenkoColor.surface, in: Capsule())
        .overlay(Capsule().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sheets.makingPDF")
    }

    private var savingOverlay: some View {
        ZStack {
            SenkoColor.scrim.ignoresSafeArea()
            HStack(spacing: SenkoSpace.s10) {
                SenkoSpinner(.small)
                Text("Saving…").senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
            }
            .padding(.horizontal, SenkoSpace.s18)
            .padding(.vertical, SenkoSpace.s12)
            .background(SenkoColor.surface, in: Capsule())
            .overlay(Capsule().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sheets.saving")
    }

    /// A passing note in place over the grid's foot (its text clears after 4 seconds).
    private var toastView: some View {
        SenkoInPlacePassingNote(text: $model.toast, systemImage: "info.circle", duration: .seconds(4), identifier: "sheets.toast")
            .padding(.bottom, 56) // 64 under the capsule, less the note's own 8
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
        .padding(top ? .top : .bottom, top ? SenkoSpace.s8 : 64)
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

    /// Back: waits for the lane, commits the draft and saves; only then the engine closes. A failed
    /// save keeps the screen and asks.
    private func close() {
        guard !model.closing else { return }
        Task {
            if await model.close() { finish() }
        }
    }

    /// "Open AI Settings" (the panel's no-model route): the editor closes as Done does (Ask stops, every change is saved),
    /// then Settings › Providers opens, as Android's SheetsScreen does. A failed save keeps the screen and asks.
    private func openAISettings() {
        guard !model.closing else { return }
        Task {
            guard await model.close() else { return }
            finish()
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    private func finish() {
        if let claim { OfficeOpenDocuments.releaseSheet(claim) }
        onClose()
    }

    /// Share sends the file only once it holds every edit; a failed save shows its alert instead.
    private func share() {
        Task {
            guard await model.flush() else { return }
            sharing = SharedFile(url: model.url)
        }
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
            // The button Print was chosen under, where it is now: Share when wide, else More (M3).
            SheetsPDF.print(data, title: model.title, from: compactBar ? moreFrame : shareFrame, in: host.window) { message in
                model.errorMessage = message
            }
        }
    }

    /// The share sheet closed: this export's PDF goes, and only it (another window may be sharing its own).
    private func removeExportedPDFs() {
        guard let url = exportedPDF else { return }
        exportedPDF = nil
        SheetsPDF.remove(url)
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

    /// The ribbon's Delete Sheet: U-3, then the same question as the tab menu's Delete.
    private func deleteShownSheet() {
        let index = model.sheet
        guard model.sheets.indices.contains(index), model.canDeleteSheet(index) else { return }
        let target = SheetIndex(index: index, name: model.sheets[index].name)
        afterChangeAllowed { deletingSheet = target }
    }

    /// Shows a sheet operation's own dialog once U-3 allows changes. After the prompt, it waits
    /// until the alert has really gone (UIKit's dismissal), so the dialog isn't presented over it.
    private func afterChangeAllowed(_ present: @escaping @MainActor () -> Void) {
        let asked = !model.changesAllowed
        model.requestChange {
            guard asked else { return present() }
            SheetsPresentation.afterAlertDismissal(in: host.window, present)
        }
    }

    /// U-3's Edit a Copy: the copy opens here in place of the original, which stays as it was.
    private func editCopy() async {
        guard let copy = await model.editCopy(in: OfficeEnvironment.store) else { return }
        await model.close()
        onOpenCopy(copy)
    }

    private func rename(to title: String) async {
        guard await model.flush() else { return }
        do {
            let renamed = try OfficeEnvironment.store.rename(model.url, to: title)
            model.relocate(to: renamed)
            if let claim { OfficeOpenDocuments.sheetMoved(claim, to: renamed) }
        } catch {
            model.errorMessage = error.localizedDescription
        }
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

/// Name box · fx · content (a text field while editing) · zoom on wide windows.
struct SheetsFormulaBar: View {
    @Bindable var model: SheetsDocumentModel
    var focused: FocusState<Bool>.Binding
    /// Wide windows: the zoom controls at the bar's end.
    var wide: Bool

    var body: some View {
        // Ask Senko is on the ribbon (wide), in the bar (phones) or on Duo's rail, never here.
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
                SenkoIconButton("xmark.circle.fill", label: "Cancel", tone: .muted) { model.cancelEditing() }
                    .accessibilityIdentifier("sheets.formula.cancel")
                SenkoIconButton("checkmark.circle.fill", label: "Enter", tone: .ember) { model.commitEditing() }
                    .accessibilityIdentifier("sheets.formula.commit")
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
            if wide { zoomControls }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        // Its own bounds only, so Duo's rail beside it keeps the screen's one colour (the editors' shared shell).
        .background { SenkoColor.surface }
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            Button { model.setZoom(model.zoom - 0.1) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                .disabled(model.zoom <= SheetGridView.minZoom)
                .accessibilityLabel("Zoom Out")
                .accessibilityIdentifier("sheets.zoomOut")
            Text(model.zoom.formatted(.percent.precision(.fractionLength(0))))
                .senkoType(.body).monospacedDigit()
                .foregroundStyle(SenkoColor.ink)
                .frame(minWidth: 48)
                .accessibilityLabel("Zoom \(Int((model.zoom * 100).rounded())) percent")
            Button { model.setZoom(model.zoom + 0.1) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                .disabled(model.zoom >= SheetGridView.maxZoom)
                .accessibilityLabel("Zoom In")
                .accessibilityIdentifier("sheets.zoomIn")
        }
        .buttonStyle(.plain)
        .foregroundStyle(SenkoColor.secondary)
        .background(SenkoColor.raised, in: Capsule())
    }
}

/// Sheet tabs: a colour dot for a tab colour, the selected tab as a pill; hidden sheets behind a
/// button with their count; very hidden sheets never. A long press (or a secondary click) on a
/// tab opens Rename, Duplicate, Move Left, Move Right, Hide and Delete (a hidden sheet: Unhide);
/// + adds a sheet, and its menu unhides one. A CSV holds one sheet: Add, Duplicate and Unhide
/// are off there.
struct SheetsTabBar: View {
    @Bindable var model: SheetsDocumentModel
    let onRename: (Int) -> Void
    let onDelete: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs, id: \.index) { tab in
                        button(tab.index, tab.info)
                    }
                }
                .padding(.horizontal, 12)
            }
            if !model.hiddenSheets.isEmpty {
                Menu {
                    ForEach(model.hiddenSheets, id: \.index) { tab in
                        Button(tab.info.name) { model.show(sheet: tab.index) }
                    }
                } label: {
                    Label("\(model.hiddenSheets.count) Hidden", systemImage: "eye.slash")
                        .senkoType(.footnote, emphasis: true)
                        .foregroundStyle(SenkoColor.secondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("sheets.hiddenSheets")
            }
            addButton
                .padding(.trailing, 8)
        }
        .frame(minHeight: 52)
        .background(SenkoColor.paper)
    }

    /// The visible tabs, plus a hidden sheet while it shows.
    private var tabs: [(index: Int, info: SheetInfo)] {
        var tabs = model.visibleSheets
        if !tabs.contains(where: { $0.index == model.sheet }), model.sheets.indices.contains(model.sheet) {
            tabs.append((model.sheet, model.sheets[model.sheet]))
        }
        return tabs
    }

    /// + adds a sheet after the shown one; with hidden sheets, its menu offers Unhide › each.
    @ViewBuilder private var addButton: some View {
        let label = Image(systemName: "plus")
            .senkoIcon(SenkoIconSize.control, weight: .medium)
            .foregroundStyle(model.canAddSheets ? SenkoColor.ink : SenkoColor.secondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        if model.oneSheetOnly {
            Menu {
                Button {} label: {
                    Text("Add Sheet")
                    Text(SheetsOneSheetRule.note)
                }
                .disabled(true)
            } label: { label }
            .accessibilityLabel("Add Sheet")
            .accessibilityHint(SheetsOneSheetRule.note)
            .accessibilityIdentifier("sheets.addSheet")
        } else if model.hiddenSheets.isEmpty {
            Button { model.addSheet() } label: { label }
                .buttonStyle(.plain)
                .disabled(!model.canAddSheets)
                .accessibilityLabel("Add Sheet")
                .accessibilityIdentifier("sheets.addSheet")
        } else {
            Menu {
                Button { model.addSheet() } label: { Label("Add Sheet", systemImage: "plus") }
                    .disabled(!model.canAddSheets)
                Menu {
                    ForEach(model.hiddenSheets, id: \.index) { tab in
                        Button(tab.info.name) { model.unhideSheet(tab.index) }
                            .disabled(!model.canUnhideSheet(tab.index))
                    }
                } label: { Label("Unhide", systemImage: "eye") }
            } label: { label } primaryAction: {
                model.addSheet()
            }
            .accessibilityLabel("Add Sheet")
            .accessibilityHint("Hold for more, such as Unhide.")
            .accessibilityIdentifier("sheets.addSheet")
        }
    }

    private func button(_ index: Int, _ info: SheetInfo) -> some View {
        let selected = index == model.sheet
        return Button { model.show(sheet: index) } label: {
            HStack(spacing: 6) {
                if let color = info.tabColor {
                    Circle()
                        .fill(Color(uiColor: UIColor(sheet: color)))
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                Text(info.name)
                    .senkoType(.body, emphasis: selected)
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? SenkoColor.ink : SenkoColor.secondary)
            .padding(.horizontal, SenkoSpace.s14)
            .frame(minHeight: 36)
            .background {
                if selected {
                    Capsule().fill(SenkoColor.surface)
                        .overlay(Capsule().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { tabMenu(index, info) }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("sheets.tab.\(info.name)")
    }

    /// The tab's menu. A hidden sheet offers only Unhide (GridCraft won't delete or move it while
    /// it is the one other sheet).
    @ViewBuilder private func tabMenu(_ index: Int, _ info: SheetInfo) -> some View {
        if info.visibility != .visible {
            Button { model.unhideSheet(index) } label: { label("Unhide", "eye", note: model.oneSheetOnly) }
                .disabled(!model.canUnhideSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.unhide")
        } else {
            Button { onRename(index) } label: { Label("Rename", systemImage: "pencil") }
                .disabled(!model.acceptsInput)
                .accessibilityIdentifier("sheets.tabMenu.rename")
            Button { model.duplicateSheet(index) } label: { label("Duplicate", "plus.square.on.square", note: model.oneSheetOnly) }
                .disabled(!model.canDuplicateSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.duplicate")
            Button { model.moveSheet(index, by: -1) } label: { Label("Move Earlier", systemImage: "arrow.backward") }
                .disabled(model.moveTarget(index, by: -1) == nil)
                .accessibilityIdentifier("sheets.tabMenu.moveLeft")
            Button { model.moveSheet(index, by: 1) } label: { Label("Move Later", systemImage: "arrow.forward") }
                .disabled(model.moveTarget(index, by: 1) == nil)
                .accessibilityIdentifier("sheets.tabMenu.moveRight")
            Button { model.hideSheet(index) } label: { Label("Hide", systemImage: "eye.slash") }
                .disabled(!model.canHideSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.hide")
            Divider()
            Button(role: .destructive) { onDelete(index) } label: { Label("Delete", systemImage: "trash") }
                .disabled(!model.canDeleteSheet(index))
                .accessibilityIdentifier("sheets.tabMenu.delete")
        }
    }

    /// A menu item with the CSV note under it when the one-sheet rule turns it off.
    private func label(_ title: LocalizedStringKey, _ image: String, note: Bool) -> some View {
        Label {
            Text(title)
            if note { Text(SheetsOneSheetRule.note) }
        } icon: { Image(systemName: image) }
    }
}

/// Renames a sheet: the field starts with the name; the engine's refusal shows under it and the
/// sheet stays open. An empty field is refused here.
struct SheetsRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var problem: String?
    @State private var working = false
    @FocusState private var focused: Bool
    let onRename: (String) async -> String?

    init(name: String, onRename: @escaping (String) async -> String?) {
        _name = State(initialValue: name)
        self.onRename = onRename
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Sheet Name", text: $name)
                        .focused($focused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(save)
                        .onChange(of: name) { _, _ in problem = nil }
                        .accessibilityIdentifier("sheets.renameSheet.field")
                } footer: {
                    if let problem {
                        Text(problem)
                            .foregroundStyle(SenkoColor.ember)
                            .accessibilityIdentifier("sheets.renameSheet.problem")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text("Rename Sheet"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("sheets.renameSheet.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rename", action: save)
                        .disabled(name.isEmpty || working)
                        .accessibilityIdentifier("sheets.renameSheet.save")
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }

    private func save() {
        guard !working else { return }
        guard !name.isEmpty else {
            problem = AppLocalized("Enter a name for the sheet.")
            return
        }
        working = true
        Task {
            let refusal = await onRename(name)
            working = false
            if let refusal {
                problem = refusal
            } else {
                dismiss()
            }
        }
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
/// sheet over the editor (the phone's format sheet, the ribbon's Custom…) hosts them while it is up, since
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
                    model.formatOpen = false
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
