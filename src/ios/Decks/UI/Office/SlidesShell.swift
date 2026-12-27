import SwiftUI

// Slides in the Office app shell (docs/design/senko-style.md, "Office app shell"): what the presentation puts in the
// shell's slots, and the commands that live in its Document menu and in Play.

extension DeckModel {
    // MARK: The slots

    /// The document bar's title: the name (a new one still waiting included) and its save state.
    var shellDocument: OfficeShellDocument {
        let state = saveFailed ? AppLocalized("Not saved") : busy ? AppLocalized("Editing…") : AppLocalized("Saved")
        return OfficeShellDocument(app: .slides, name: heldRename ?? title, state: state, stateIsError: saveFailed)
    }

    /// The dock's groups.
    static let shellGroups: [OfficeToolGroup] = [
        OfficeToolGroup(id: "format", title: "Format", symbol: "textformat"),
        OfficeToolGroup(id: "insert", title: "Insert", symbol: "plus"),
        OfficeToolGroup(id: "design", title: "Design (Slides tab)", symbol: "paintpalette"),
        OfficeToolGroup(id: "animate", title: "Animate", symbol: "circle.dashed.inset.filled"),
    ]

    /// The groups as they are now: only Format can be looked at while Ask Senko holds the presentation (each of its
    /// controls is off then).
    var shellToolGroups: [OfficeToolGroup] {
        Self.shellGroups.map { group in
            var group = group
            group.enabled = group.id == "format" || !askHolding
            return group
        }
    }

    /// Play: a tap plays from the current slide; holding it offers the start, rehearsing and the custom shows.
    var shellAction: OfficeShellAction {
        var menu = [
            OfficeMenuRow(id: "playFromStart", title: "Play from Start", symbol: "backward.end") { [weak self] in self?.play() },
            OfficeMenuRow(id: "rehearse", title: "Rehearse Timings", symbol: "stopwatch") { [weak self] in
                self?.play(params: ["rehearse": .bool(true)])
            },
        ]
        for (index, show) in state["document"]["customShows"].array.enumerated() {
            menu.append(OfficeMenuRow(id: "customShow.\(index)", title: "\(show["name"].text)", symbol: "play.rectangle") { [weak self] in
                self?.play(params: ["customShow": show["name"]])
            })
        }
        return OfficeShellAction(id: "play", title: "Play", symbol: "play.fill", enabled: !askHolding, action: { [weak self] in
            guard let self else { return }
            play(from: currentSlide)
        }, menu: menu)
    }

    /// Undo and Redo follow the engine's commands; Close and Ask Senko work while Ask Senko holds the presentation.
    func shellCommands(close: @escaping () -> Void) -> OfficeShellCommands {
        OfficeShellCommands(close: close, undo: { [weak self] in self?.runCommand("edit.undo") }, redo: { [weak self] in self?.runCommand("edit.redo") },
                            canUndo: enabled("edit.undo"), canRedo: enabled("edit.redo"),
                            ask: { [weak self] in self?.openAsk(withSelection: false) },
                            askWorking: askMinimized && askWorking, askOpen: askOpen)
    }

    private func runCommand(_ id: String) { Task { await command(id) } }

    /// The Document menu. Its rows can't be disabled, so while Ask Senko holds the presentation what needs it says so
    /// instead, and a new name waits (`heldRename`). `print` puts up the system's print panel.
    func shellMenu(print: @escaping () -> Void) -> OfficeDocumentMenu {
        OfficeDocumentMenu(
            rename: { [weak self] in self?.renameFromMenu(to: $0) },
            share: { [weak self] in self?.share("pptx") },
            export: exportRows,
            print: { [weak self] in self?.whenAvailable(print) },
            copy: { [weak self] in self?.whenAvailable { await self?.duplicateDocument() } },
            zoom: shellZoom,
            view: viewRows,
            find: { [weak self] in self?.flowRequest = .find },
            appSection: OfficeMenuSection(title: "Review", rows: reviewRows),
            info: shellInfo,
            preferences: { [weak self] in self?.whenAvailable { await self?.loadPreferences() } },
            about: { [weak self] in self?.showingAbout = true },
            delete: { [weak self] in self?.whenAvailable { self?.confirmingDelete = true } })
    }

    /// PowerPoint is Share's own format; the rest are here, and Export Options has their pages and sizes.
    private var exportRows: [OfficeMenuRow] {
        let formats: [(String, LocalizedStringKey, String)] = [
            ("pdf", "PDF", "doc.richtext"), ("png", "Images", "photo.on.rectangle"),
            ("potx", "PowerPoint Template (.potx)", "rectangle.on.rectangle"), ("ppsx", "PowerPoint Show (.ppsx)", "play.rectangle"),
            ("deckcraft", "Slides File (.deckcraft)", "doc"), ("jpeg", "JPEG Images", "photo"), ("outline", "Text Outline", "list.bullet.indent"),
        ]
        return formats.map { format, title, symbol in
            OfficeMenuRow(id: format, title: title, symbol: symbol) { [weak self] in self?.share(format) }
        } + [OfficeMenuRow(id: "exportOptions", title: "Export Options and Print…", symbol: "slider.horizontal.3") { [weak self] in
            self?.whenAvailable { self?.exportOptions = true }
        }]
    }

    private var reviewRows: [OfficeMenuRow] {
        func row(_ id: String, _ title: LocalizedStringKey, _ tool: SlideRibbon.Tool, _ run: @escaping @MainActor (DeckModel) -> Void) -> OfficeMenuRow {
            OfficeMenuRow(id: id, title: title, symbol: SlidesSymbols.tool(tool)) { [weak self] in
                self?.whenAvailable { if let self { run(self) } }
            }
        }
        return [
            row("comments", "Comments", .showComments) { $0.reviewRequest = SlideRibbon.Tool.showComments.native[0] },
            row("spelling", "Spelling", .spelling) { $0.reviewRequest = SlideRibbon.Tool.spelling.native[0] },
            row("accessibility", "Accessibility", .accessibility) { $0.reviewRequest = SlideRibbon.Tool.accessibility.native[0] },
            row("compare", "Compare", .compare) { $0.flowRequest = .compare },
        ]
    }

    /// The view modes, then what the canvas shows; Fit to Window while the slide isn't fitted.
    private var viewRows: [OfficeMenuRow] {
        func mode(_ id: String, _ title: LocalizedStringKey, _ symbol: String, _ mode: String) -> OfficeMenuRow {
            OfficeMenuRow(id: id, title: title, symbol: symbol, isOn: viewMode == mode) { [weak self] in self?.chooseView(mode) }
        }
        func toggle(_ id: String, _ title: LocalizedStringKey, _ symbol: String, _ value: ReferenceWritableKeyPath<DeckModel, Bool>) -> OfficeMenuRow {
            OfficeMenuRow(id: id, title: title, symbol: symbol, isOn: self[keyPath: value]) { [weak self] in self?[keyPath: value].toggle() }
        }
        let fit = isUnfitted && showsCanvas
            ? [OfficeMenuRow(id: "fit", title: "Fit to Window", symbol: "arrow.down.right.and.arrow.up.left") { [weak self] in self?.fitSlide() }] : []
        return fit + [
            mode("normal", "Normal (view)", "rectangle", "Normal"),
            mode("outlineView", "Outline", "list.bullet.indent", "Outline"),
            mode("sorter", "Sorter", "square.grid.2x2", "Sorter"),
            mode("notesPage", "Notes page", "note.text", "Notes page"), // l10n-ok: view-mode id
            mode("reading", "Reading", "book", "Reading"),
            toggle("gridlines", "Gridlines", "grid", \.gridlines),
            toggle("guides", "Guides", "ruler", \.guides),
            toggle("ruler", "Ruler", "pencil.and.ruler", \.ruler),
            toggle("grayscale", "Grayscale slides", "circle.lefthalf.filled", \.grayscale),
            toggle("notes", "Speaker notes", "text.bubble", \.showNotes),
            toggle("objects", "Object list", "square.3.layers.3d", \.showObjects),
        ]
    }

    /// The presentation's file in Documents.
    var currentProject: DeckProject? { projects.first { $0.id == snapshot?.projectID } }

    /// Info's lines: the number of slides, when the file was modified and its size.
    private var shellInfo: [(label: LocalizedStringKey, value: String)] {
        let project = currentProject
        let size = project.flatMap { try? $0.url.resourceValues(forKeys: [.fileSizeKey]).fileSize }
        return [("Slides", state["document"]["slides"].array.count.formatted()),
                ("Modified", project?.modified.formatted(date: .abbreviated, time: .shortened) ?? "–"),
                ("Size", size.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "–")]
    }

    // MARK: Waiting for the presentation

    /// While Ask Senko holds the presentation: a note says so, for a command that can't be shown as off.
    private func saysSenkoIsWorking() -> Bool {
        guard askHolding else { return false }
        SenkoPassingNote.show(OfficeEditorModel.askBusyMessage, systemImage: "hourglass", duration: .seconds(4))
        return true
    }

    /// Waits for a running task, up to `bound`: true once the presentation is open and free. Never waits for Ask Senko.
    func whenFree(bound: Duration = .seconds(10)) async -> Bool {
        let end = ContinuousClock.now + bound
        while busy, !askHolding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        return !busy && !closing && snapshot != nil
    }

    /// Runs a command that needs the presentation: after the task running now, or not at all, with a note, while Ask
    /// Senko holds it.
    func whenAvailable(_ command: @escaping @MainActor () async -> Void) {
        guard snapshot != nil, !closing, !saysSenkoIsWorking() else { return }
        Task {
            guard await whenFree() else {
                _ = saysSenkoIsWorking()
                return
            }
            await command()
        }
    }

    // MARK: Commands

    private func play(from: Int? = nil, params: [String: DeckValue] = [:]) {
        whenAvailable { [weak self] in await self?.show("start", from: from, params: params) }
    }

    private func share(_ format: String) { whenAvailable { [weak self] in await self?.export(format) } }

    /// Reading plays the presentation, so it needs it free; the other views are the editor's own.
    private func chooseView(_ mode: String) {
        if mode == "Reading" { return whenAvailable { [weak self] in await self?.setView(mode) } }
        Task { await setView(mode) }
    }

    /// The presentation as a PDF, for the print panel; nil when it failed, which the banner says.
    func printablePDF() async -> Data? {
        guard let url = await exported("pdf") else { return nil }
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        do {
            let data = try Data(contentsOf: url)
            guard UIPrintInteractionController.isPrintingAvailable else {
                error = AppLocalized("Printing isn't available on this device.")
                return nil
            }
            guard UIPrintInteractionController.canPrint(data) else {
                error = AppLocalized("The PDF can't be printed.")
                return nil
            }
            return data
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    // MARK: Zoom

    /// The canvas is on screen: the other view modes have no zoom.
    var showsCanvas: Bool { !["Sorter", "Outline", "Notes page"].contains(viewMode) } // l10n-ok: view-mode ids

    private var shellZoom: OfficeZoom? {
        guard showsCanvas else { return nil }
        let zoom = Double(settledZoom)
        return OfficeZoom(percent: Int((zoom * 100).rounded()),
                          canZoomOut: SlideCanvas.canZoom(.zoomOut, from: zoom), canZoomIn: SlideCanvas.canZoom(.zoomIn, from: zoom),
                          zoomOut: { [weak self] in self?.stepZoom(.zoomOut) }, zoomIn: { [weak self] in self?.stepZoom(.zoomIn) })
    }

    private func stepZoom(_ step: SlideCanvas.Zoom) { setZoom(SlideCanvas.zoom(step, from: Double(zoom))) }

    func setZoom(_ value: Double) {
        zoom = CGFloat(min(SlideCanvas.maxZoom, max(SlideCanvas.minZoom, value)))
        settleZoom()
    }

    /// The whole slide, in the middle.
    func fitSlide() {
        pan = .zero
        setZoom(1)
    }

    /// The zoom and the pan as a gesture left them.
    func settleZoom() {
        if settledZoom != zoom { settledZoom = zoom }
        let unfitted = abs(zoom - 1) > 0.001 || pan != .zero
        if isUnfitted != unfitted { isUnfitted = unfitted }
    }

    // MARK: The file

    /// Copy: the saved file duplicated as "‹name› copy", with its own identity. The original stays open.
    func duplicateDocument() async {
        guard let project = currentProject, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let copy = try await worker.duplicate(project)
            projects = try await worker.list()
            SenkoPassingNote.show(String(format: AppLocalized("Saved a copy: %@"), copy.title), systemImage: "plus.square.on.square")
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The title shows the new name at once; the file takes it when the presentation is free.
    private func renameFromMenu(to name: String) {
        guard snapshot != nil, !closing else { return }
        heldRename = name == title ? nil : name
        guard heldRename != nil else { return }
        if askHolding {
            SenkoPassingNote.show(AppLocalized("Senko is changing this document. It will be renamed when it's done."),
                                  systemImage: "hourglass", duration: .seconds(4))
        } else {
            Task { await applyHeldRename() }
        }
    }

    /// Gives the file the waiting name. While Ask Senko holds the presentation the name keeps waiting (`releaseAsk`).
    func applyHeldRename() async {
        guard heldRename != nil, await whenFree() else { return }
        await renameNow()
    }

    /// The file's new name, and the snapshot that has it; a refusal is in the banner and the old name shows again.
    private func renameNow() async {
        guard let name = heldRename, let project = currentProject else { return }
        await perform(mutating: true) {
            try await $0.rename(project, title: name)
            return try await $0.snapshot(projectID: project.id)
        }
        // A name typed meanwhile stays.
        if heldRename == name { heldRename = nil } else { await applyHeldRename() }
    }

    /// The presentation is closing with a name still waiting: the file takes it now.
    func renameOnClose() async {
        guard heldRename != nil, snapshot != nil else { return }
        await renameNow()
        heldRename = nil
        if let error { SenkoPassingNote.show(error, systemImage: "exclamationmark.triangle", duration: .seconds(4)) }
    }

    /// The presentation "Open in new window" opens, read before the editor closes: a waiting name goes first (Senko stops,
    /// as it does for the close). Nil when the rename failed, which the banner says: nothing opens and the editor stays.
    func projectForNewWindow() async -> UUID? {
        guard let id = snapshot?.projectID else { return nil }
        guard heldRename != nil else { return id }
        await stopAsk(bound: askStopBound)
        await applyHeldRename()
        return heldRename == nil && !saveFailed ? id : nil
    }

    // MARK: Editing text

    /// The rail tools in the keyboard bar of a sheet: it covers the whole rail, not only what the keyboard reaches.
    var sheetRailTools: [OfficeShellRail.Tool] { hasRailTools ? OfficeShellRail.Tool.allCases : [] }

    /// Ask Senko from the text editor's keyboard bar. Its panel is drawn in the editor, so the text editor goes first, and
    /// the table's sheet under a cell's; the last one gone opens it (`openWaitingAsk`).
    func askAfterSheets() {
        asksAfterSheets = true
        // The text first: with the table's sheet away it would show over the editor itself.
        textEditing = false
        tableEditing = false
    }

    func openWaitingAsk() {
        guard asksAfterSheets else { return }
        asksAfterSheets = false
        openAsk(withSelection: false)
    }

    /// Slide text, the speaker notes or a find field has the keyboard: the dock gives way.
    var isEditingText: Bool { textEditing || notesFocused || findFocused }

    /// Something asks for a sheet, a cover or an alert of the editor's: it shows once the tool panel's sheet has gone.
    var requestsPresentation: Bool {
        textEditing || tableEditing || presenting || showingPreferences || showingAbout || exportOptions || confirmingDelete
            || exportURL != nil || reviewRequest != nil || flowRequest != nil || !rehearsalTimings.isEmpty
    }
}

/// Feeds the rail's state to the keyboard bars outside the shell's slots: the tools the keyboard covers, for the notes',
/// and whether there is a rail at all, for the sheets' (`DeckModel.sheetRailTools`).
struct SlidesDroppedTools: ViewModifier {
    let model: DeckModel
    @Environment(\.officeShellDroppedRailTools) private var dropped
    @Environment(\.officeShellLayout) private var layout

    func body(content: Content) -> some View {
        content
            .onChange(of: dropped, initial: true) { _, dropped in model.droppedRailTools = dropped }
            .onChange(of: layout == .folded, initial: true) { _, folded in model.hasRailTools = folded }
    }
}

/// Tells the editor that the shell turned wide or back, in the same update (`DeckModel.closedGroup`).
struct SlidesWideChange: ViewModifier {
    let changed: (Bool) -> Void
    @Environment(\.officeShellLayout) private var layout

    func body(content: Content) -> some View {
        content.onChange(of: layout == .wide) { _, wide in changed(wide) }
    }
}

/// The router the canvas and the tool panel see: what they ask for opens once the panel's sheet has gone.
struct SlidesRouterAfterPanel: ViewModifier {
    /// A command that has run closes the panel's sheet (Insert's do; Format, Design and Animate stay for the next pick).
    var closesPanel = false
    @Environment(\.slidesRouter) private var router
    @Environment(\.officeShellAfterPanel) private var afterPanel

    func body(content: Content) -> some View { content.environment(\.slidesRouter, gated) }

    private var gated: SlidesRouter {
        let base = router, after = afterPanel
        return SlidesRouter(form: { control in after { base.form(control) } },
                            moreTools: { group in after { base.moreTools(group) } },
                            importer: { id, media in after { base.importer(id, media) } },
                            review: { kind in after { base.review(kind) } },
                            tool: { tool in after { base.tool(tool) } },
                            // Beside the canvas the panel stays.
                            dismiss: { if closesPanel { after {} } },
                            present: { action in after { base.present(action) } })
    }
}

/// The shell's keyboard bar for a field with no bar of its own (the notes, Find): the rail's tools the keyboard covers,
/// and Hide Keyboard. It shows with a hardware keyboard too: the dock is away while the field has the focus.
struct SlidesFieldKeyboardBar: View {
    let dropped: [OfficeShellRail.Tool]
    let commands: OfficeShellCommands
    /// The bar lies on a strip's hairline.
    var onStrip = false
    let hide: () -> Void

    var body: some View {
        OfficeKeyboardBar(dropped: dropped, commands: commands, hide: hide) {}
            .padding(.top, onStrip ? -SenkoBorder.regular : 0)
    }
}
