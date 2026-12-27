import SwiftUI

// Sheets in the Office app shell (docs/design/senko-style.md, "Office app shell"): what the spreadsheet puts in the
// shell's slots, and the commands that live in its Document menu.

extension SheetsDocumentModel {
    // MARK: The slots

    /// The document bar's title: the name and its save state.
    var shellDocument: OfficeShellDocument {
        let state: String, failed: Bool
        switch saveState {
        case .saved: (state, failed) = (AppLocalized("Saved"), false)
        case .dirty: (state, failed) = (AppLocalized("Editing…"), false)
        case .saving: (state, failed) = (AppLocalized("Saving…"), false)
        case .failed: (state, failed) = (AppLocalized("Not saved"), true)
        }
        return OfficeShellDocument(app: .sheets, name: heldRename ?? title, state: state, stateIsError: failed)
    }

    /// The dock's groups; the Data panel also holds the Analyze tools.
    static let shellGroups: [OfficeToolGroup] = [
        OfficeToolGroup(id: "format", title: "Format", symbol: "textformat"),
        OfficeToolGroup(id: "cells", title: "Cells", symbol: "tablecells"),
        OfficeToolGroup(id: "data", title: "Data", symbol: "arrow.up.arrow.down"),
        OfficeToolGroup(id: "insert", title: "Insert", symbol: "plus"),
    ]

    /// The groups as they are now: only Format can be looked at while Ask Senko holds the sheet (each of its controls
    /// is off then).
    var shellToolGroups: [OfficeToolGroup] {
        Self.shellGroups.map { group in
            var group = group
            group.enabled = group.id == "format" ? isOpen : acceptsInput
            return group
        }
    }

    /// Function: starts a formula in the active cell.
    var shellAction: OfficeShellAction {
        OfficeShellAction(id: "function", title: "Function", symbol: "function", enabled: acceptsInput,
                          action: { [weak self] in self?.beginEditing(typing: "=") })
    }

    /// Undo and Redo follow `SS_COMMANDS`; Close and Ask Senko work while Ask Senko holds the sheet.
    func shellCommands(close: @escaping () -> Void) -> OfficeShellCommands {
        OfficeShellCommands(close: close, undo: { [weak self] in self?.undo() }, redo: { [weak self] in self?.redo() },
                            canUndo: canUndo && acceptsInput, canRedo: canRedo && acceptsInput,
                            ask: { [weak self] in self?.openAsk(withSelection: false) },
                            askWorking: askMinimized && askWorking, askOpen: askOpen)
    }

    /// The Document menu. Its rows can't be disabled, so while Ask Senko holds the sheet what changes it says so instead,
    /// and a new name waits (`heldRename`).
    func shellMenu(share: @escaping () -> Void, exportPDF: @escaping () -> Void, print: @escaping () -> Void) -> OfficeDocumentMenu {
        let gridlines = layout?.showGridlines ?? true
        return OfficeDocumentMenu(
            rename: { [weak self] name in
                guard let self, isOpen else { return }
                if askHolding { return holdRename(name) }
                heldRename = nil
                Task { await self.renameDocument(to: name) }
            },
            share: { [weak self] in if self?.saysSenkoIsWorking() == false { share() } },
            export: [OfficeMenuRow(id: "sheets.menu.exportPDF", title: "PDF", symbol: "doc.richtext") { [weak self] in
                if self?.saysSenkoIsWorking() == false { exportPDF() }
            }],
            print: { [weak self] in if self?.saysSenkoIsWorking() == false { print() } },
            copy: { [weak self] in
                guard let self else { return }
                Task { await self.duplicateDocument() }
            },
            zoom: OfficeZoom(percent: Int((zoom * 100).rounded()),
                             canZoomOut: zoom > SheetGridView.minZoom, canZoomIn: zoom < SheetGridView.maxZoom,
                             zoomOut: { [weak self] in self?.stepZoom(-Self.zoomStep) },
                             zoomIn: { [weak self] in self?.stepZoom(Self.zoomStep) }),
            view: [OfficeMenuRow(id: "gridlines", title: "Gridlines", symbol: "grid", isOn: gridlines) { [weak self] in
                self?.setGridlines(!gridlines)
            }],
            find: { [weak self] in self?.openFind() },
            info: { [weak self] in self?.shellInfo ?? [] },
            delete: { [weak self] in
                guard let self, !saysSenkoIsWorking(), acceptsInput else { return }
                confirmingDelete = true
            })
    }

    /// Info's lines: the number of sheets, when the file was modified and its size.
    private var shellInfo: [(label: LocalizedStringKey, value: String)] {
        let file = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = (file?[.modificationDate] as? Date)?.formatted(date: .abbreviated, time: .shortened)
        let size = (file?[.size] as? Int64)?.formatted(.byteCount(style: .file))
        return [("Sheets (count)", sheets.count.formatted()), ("Modified", modified ?? "–"), ("Size", size ?? "–")]
    }

    /// While Ask Senko holds the sheet: a note says so, for a command that can't be shown as off.
    private func saysSenkoIsWorking() -> Bool {
        guard isOpen, askHolding else { return false }
        SenkoPassingNote.show(OfficeEditorModel.askBusyMessage, systemImage: "hourglass", duration: .seconds(4))
        return true
    }

    // MARK: Presentations

    /// Opens a group of the tool panel. The phone's PivotTable fields are a sheet over the grid too: they close first, and
    /// the panel is asked for once they have gone.
    func openPanel(_ group: String) {
        pivotSheet.run(sheetOpen: pivotPanelOpen && formatInMenu, leave: { closePivotPanel() },
                       sheetWanted: { [weak self] in self?.pivotPanelOpen == true }) { [weak self] in self?.openGroup = group }
    }

    /// Something asks for a sheet or an alert of the editor's: it shows once the tool panel's sheet has gone.
    func requestsPresentation(wide: Bool) -> Bool {
        changePrompt != nil || merging || errorMessage != nil || saveFailure != nil || saveNote != nil || closeFailure != nil
            || confirmingDelete || sizeRequest != nil || customOpen || seriesRequest != nil || pdfRequest != nil
            || chartTypeRequest != nil || chartTitleRequest != nil || pivotSourceRequest != nil || pivotReplace != nil
            || (pivotPanelOpen && !wide) || tools.requestsPresentation
    }

    // MARK: View

    static let zoomStep = 0.1

    private func stepZoom(_ step: Double) { setZoom(zoom + step) }

    /// Gridlines are the sheet's own setting: saved with it, and one undo step.
    func setGridlines(_ on: Bool) {
        guard !saysSenkoIsWorking() else { return }
        let selection = currentSelection, sheet = self.sheet
        requestChange { [weak self] in
            guard let self else { return }
            enqueueEdit([Self.step("view.gridlines", ["on": on])], prelude: [selectHere(selection, sheet: sheet, range: selection.a1)], keepsCopy: true)
        }
    }

    // MARK: The file

    /// Copy: the saved file duplicated beside the original as "‹name› copy". The original stays open. While Ask Senko holds
    /// the sheet it is between two states, so the copy waits.
    @discardableResult
    func duplicateDocument() async -> URL? {
        guard isOpen, !saysSenkoIsWorking(), await flush() else { return nil }
        do {
            let copy = try OfficeEnvironment.store.duplicate(url)
            SenkoPassingNote.show(String(format: AppLocalized("Saved a copy: %@"), copy.deletingPathExtension().lastPathComponent),
                                  systemImage: "plus.square.on.square")
            return copy
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// A rename while Ask Senko holds the sheet waits until it is done; the title shows the new name meanwhile.
    private func holdRename(_ name: String) {
        heldRename = name == title ? nil : name
        guard heldRename != nil else { return }
        SenkoPassingNote.show(AppLocalized("Senko is changing this document. It will be renamed when it's done."),
                              systemImage: "hourglass", duration: .seconds(4))
    }

    /// The file "Open in new window" opens, read before the editor closes: a waiting rename goes first (Senko stops, as it
    /// does for the close), so closing doesn't move the file. Nil when the save it needs failed, which says so: nothing
    /// opens and the editor stays.
    func fileForNewWindow() async -> URL? {
        if let name = heldRename {
            if askHost != nil { await stopAsk() }
            await renameDocument(to: name)
        }
        return heldRename == nil ? url : nil
    }

    /// The spreadsheet closed with a rename still waiting: the file takes the name now.
    func renameOnClose() {
        guard let name = heldRename else { return }
        heldRename = nil
        do {
            relocate(to: try OfficeEnvironment.store.rename(url, to: name))
        } catch {
            SenkoPassingNote.show(error.localizedDescription, systemImage: "exclamationmark.triangle", duration: .seconds(4))
        }
    }

    /// Renames the file once it holds every edit; the screen's claim follows `url`. A failed save says so and leaves a
    /// waiting name for the close.
    func renameDocument(to title: String) async {
        guard await flush(), !closed else { return }
        // A name typed during the save stays.
        if heldRename == title { heldRename = nil }
        // Letting go of the sheet and a new window can both ask for the same waiting rename.
        guard title != self.title else { return }
        do {
            relocate(to: try OfficeEnvironment.store.rename(url, to: title))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Find

    func openFind() {
        guard isOpen else { return }
        if editing { commitEditing(move: nil) }
        finding = true
    }

    /// The find bar's Done: the grid takes the keys back.
    func closeFind() {
        finding = false
        findQuery = ""
        grid.becomeFirstResponder()
    }

    /// Goes to the next or the previous match in the workbook, sheet by sheet and row by row, around the ends. The
    /// search runs again for each step, so it always finds what the cells show now.
    func find(forward: Bool) async {
        let query = findQuery
        guard isOpen, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if editing { commitEditing(move: nil) }
        await lane.run { [weak self] in await self?.findStep(query, forward: forward) }
    }

    /// How GridCraft's error for a search that matches nothing starts; every other error is a search that couldn't run.
    private static let nothingFound = "We couldn't find what you were looking for"

    /// Lane step. GridCraft answers an error when nothing matches too.
    private func findStep(_ query: String, forward: Bool) async {
        let answer = await readOnShownSheet("edit.find", ["what": query, "all": true, "within": "workbook", "lookIn": "values"])
        guard isOpen, findQuery == query else { return }
        if let error = answer.error, !error.message.hasPrefix(Self.nothingFound) {
            findStatus = ""
            errorMessage = Self.message(for: error)
            return
        }
        let results = ((answer.result as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        let hits = results.compactMap { hit -> SheetFindHit? in
            guard let name = hit["sheet"] as? String, let cell = (hit["cell"] as? String).flatMap(SheetRange.init(a1:)),
                  let index = sheets.firstIndex(where: { $0.name == name }), sheets[index].visibility != .veryHidden else { return nil }
            return SheetFindHit(sheet: index, row: cell.row, col: cell.col)
        }.sorted()
        let here = SheetFindHit(sheet: sheet, row: selection.row, col: selection.col)
        guard let next = SheetFindHit.step(hits, from: here, forward: forward, first: findStatus.isEmpty) else {
            let none = 0
            findStatus = AppLocalized("\(none) matches")
            return
        }
        let hit = hits[next]
        if hit.sheet != sheet {
            do {
                try await showNow(sheet: hit.sheet, resetZoom: true)
            } catch {
                errorMessage = AppLocalized("Senko couldn't switch to that sheet.")
                return
            }
        }
        select(SheetCell(row: hit.row, col: hit.col), scroll: true)
        let index = next + 1, count = hits.count
        findStatus = AppLocalized("\(index) of \(count)")
    }
}

/// A cell Find matched, in the workbook's reading order.
struct SheetFindHit: Comparable {
    var sheet: Int
    var row: Int
    var col: Int

    static func < (a: SheetFindHit, b: SheetFindHit) -> Bool { (a.sheet, a.row, a.col) < (b.sheet, b.row, b.col) }

    /// The index in `hits` (in order) of the match after or before `here`, around the ends; nil with none. The search's
    /// `first` step stays on the selected cell when it matches.
    static func step(_ hits: [SheetFindHit], from here: SheetFindHit, forward: Bool, first: Bool) -> Int? {
        guard !hits.isEmpty else { return nil }
        if first, let on = hits.firstIndex(of: here) { return on }
        return forward ? hits.firstIndex { $0 > here } ?? 0 : hits.lastIndex { $0 < here } ?? hits.count - 1
    }
}

/// The find bar in the shell's top strip, above the formula bar.
struct SheetsFindBar: View {
    @Bindable var model: SheetsDocumentModel
    var focused: FocusState<Bool>.Binding

    var body: some View {
        SenkoFindBar(query: $model.findQuery, placeholder: "Find", count: model.findStatus, focus: focused,
                     ids: .init(field: "sheets.find.field", count: "sheets.find.status",
                                previous: "sheets.find.previous", next: "sheets.find.next"),
                     // Return steps to the next match and the field keeps the keyboard.
                     onSubmit: {
                         step(forward: true)
                         focused.wrappedValue = true
                     },
                     onPrevious: { step(forward: false) }, onNext: { step(forward: true) }) {
            // An icon, so the bar keeps to one row on Duo's outer display, where the keyboard leaves the grid little room.
            SenkoIconButton("checkmark", label: "Done", tone: .ember) { model.closeFind() }
                .accessibilityIdentifier("sheets.find.done")
        } below: {}
        .padding(.horizontal, SenkoSpace.s12)
        .padding(.vertical, SenkoSpace.s4)
        .onAppear { focused.wrappedValue = true }
    }

    private func step(forward: Bool) {
        Task { await model.find(forward: forward) }
    }
}
