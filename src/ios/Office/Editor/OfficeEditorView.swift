import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Opens a document in the editor, or in QuickLook when it can't be edited
/// here (design spec §10: the file is never touched).
struct OfficeDocumentScreen: View {
    let url: URL
    let onClose: () -> Void
    @State private var opened: Result<OfficeEditorModel, Error>?

    var body: some View {
        content.task {
            if opened == nil {
                // WordCraft opens the document (off the main actor); a file it refuses opens read-only.
                do {
                    opened = .success(try await DocsEditorSetup.open(url, scheduler: Self.testScheduler))
                } catch {
                    opened = .failure(error)
                }
            }
            #if DEBUG
            await appendForUITest()
            #endif
        }
    }

    #if DEBUG
    /// UI tests pass `-officeTestAgentAppend <markdown>`: once the editor is up, `senko-docs append`
    /// adds it through the bridge and the app's own environment, as the agent would: the Documents
    /// permission is checked (its prompt shows over the editor), then the banner and its Undo.
    private func appendForUITest() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard case .success(let model)? = opened, let flag = arguments.firstIndex(of: "-officeTestAgentAppend"),
              flag + 1 < arguments.count else { return }
        try? await Task.sleep(for: .seconds(1))
        let input = "/var/senko/workspace/uitest-append.md"
        var env = DocsOffloadBridge.environment(sessionId: nil)
        let markdown = arguments[flag + 1]
        env.readInput = { $0 == input ? markdown : nil }
        _ = await DocsOffloadBridge.handle(["append", model.session.url.lastPathComponent, "--markdown", input],
                                           sessionId: nil, env: env)
    }
    #endif

    /// DEBUG `-officeTestHoldAutosave YES`: autosave never fires, so a UI test can act while the
    /// document is still being edited (Done and backgrounding still save). Release: the default.
    private static var testScheduler: DocAutosaveScheduler? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-officeTestHoldAutosave"), flag + 1 < arguments.count, arguments[flag + 1] == "YES" {
            return HeldAutosave()
        }
        #endif
        return nil
    }

    #if DEBUG
    private struct HeldAutosave: DocAutosaveScheduler {
        func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
        private struct Held: DocScheduledWork { func cancel() {} }
    }
    #endif

    @ViewBuilder private var content: some View {
        switch opened {
        case nil:
            ZStack {
                Color(OfficeChrome.chromeSurround).ignoresSafeArea()
                SenkoSpinner()
            }
        case .success(let model)?:
            OfficeEditorView(model: model, onClose: onClose)
        case .failure?:
            NavigationStack {
                OfficePreview(url: url)
                    .ignoresSafeArea(edges: .bottom)
                    .safeAreaInset(edge: .top) {
                        Text("Senko can't edit this document, so it opens read-only.")
                            .senkoType(.footnote)
                            .foregroundStyle(SenkoColor.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(8)
                            .background(SenkoColor.surface)
                    }
                    .senkoNavigationTitle(Text(url.deletingPathExtension().lastPathComponent))
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            // Ink, not the ember tint: the system moves this lone item into iPhone Duo's side
                            // rail, where every screen's ✕ is ink (as the editor's).
                            Button(action: onClose) { Image(systemName: "xmark").foregroundStyle(SenkoColor.ink) }
                                .tint(SenkoColor.ink)
                                .accessibilityLabel("Close").accessibilityIdentifier("office.preview.done")
                        }
                    }
            }
        }
    }
}

/// The Word-inspired editor screen (design spec §6 "Editor screen").
struct OfficeEditorView: View {
    @Bindable var model: OfficeEditorModel
    /// Tests: the Duo side rail as given instead of the window's (`WindowMetrics.hasSideRail`), for Ask's placement.
    var sideRailOverride: Bool? = nil
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowSize) private var windowSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming = false
    @State private var pendingTitle: String?
    @State private var closeBlocked = false
    @State private var showingConflict = false
    @State private var sharing: SharedFile?
    @State private var showingInfo = false
    @State private var confirmingDelete = false
    @State private var showingError = false
    /// What top-bar actions and alerts do once the format sheet has finished dismissing, in order.
    @State private var afterFormat = OfficeFormatQueue()
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var choosingFile = false
    @State private var takingPhoto = false
    @State private var editingAlt = false
    @State private var altDraft = ""
    /// The editor window's full size (safe areas and keyboard included); zero until measured.
    @State private var window = CGSize.zero
    /// The header's bottom (and the content's top), for the bars' insets over the page.
    @State private var pageSpace = PageSpace()
    /// The canvas's frame and Ask Senko's collapsed sheet's top, for the bars' insets over the page (edge to edge).
    @State private var barSpace = BarSpace()
    @State private var keyboard = OfficeKeyboard()
    /// The keyboard's top with its input bar, for the folded rail and tool bar (OfficeFoldedChrome).
    @State private var keyboardTop = OfficeKeyboardTop()
    /// The format tab, shared by the sheet and the panel; Home again once Format closes (final review M2).
    @State private var formatTab = OfficeFormatSheet.Tab.home
    /// A tool's form on screen (OfficeEditorModel.formRequest).
    @State private var toolForm: DocsToolForm?
    /// The page view's ribbon tab; a crossing from the phone layout with Format open takes Format's.
    @State private var ribbonTab = OfficeRibbon.Tab.home
    @State private var hardwareKeyboard = OfficeHardwareKeyboard()
    /// The page zoom waiting for its 150 ms (plan ruling 5), and the zoom it will set.
    @State private var zoomTask: Task<Void, Never>?
    @State private var scheduledZoom: Double?
    /// The first measured window has had its zoom (applied at once, never after the 150 ms wait),
    /// whichever of the onAppear calls and the window's measurement comes first (fix round 1 M2).
    @State private var zoomedOnce = false
    /// iPhone Duo's outer display: the bar's ✕ and actions go to the side rail, and the header stops at it.
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// Where Ask Senko's collapsed sheet's top rests (EditorChatCollapsedTopKey, global), while the panel shows.
    @State private var askCollapsedTop: CGFloat?

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    /// The layout rules for this window (plan rulings 7–9; Phase 6 rulings 3 and 13).
    private var chrome: OfficeLayout.Chrome {
        OfficeLayout.chrome(OfficeLayout.Input(
            width: window.width, height: window.height, keyboard: keyboard.height, textWidthTwips: model.textWidth,
            editingCell: false, formatOpen: model.showingFormat, saveError: isError,
            wideClass: horizontalSizeClass == .regular && verticalSizeClass == .regular, page: model.page,
            hardwareKeyboard: hardwareKeyboard.attached))
    }

    /// The page view (SPEC "Wide layout, ribbon, shortcuts and pointer" 4–5): the ribbon over the canvas.
    private var pageMode: Bool { window.width > 0 && chrome.mode == .page }

    /// Format as the panel beside the page, now.
    private var showsPanel: Bool { model.showingFormat && chrome.formatAsSidePanel }

    /// Where Ask Senko's panel sits (the panel resolves the same): the phone's sheet, or a side column in an expanded
    /// window, where the page makes room for it.
    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: hasSideRail)
    }

    private var hasSideRail: Bool { sideRailOverride ?? sideRail }

    /// iPhone Duo's outer display with the panel open: the editor's bar and the panel's model and ✕ share the side rail
    /// as one column (`railDone`, the panel's two, `railTools`), as in Sheets and Slides.
    private var askOnRail: Bool { model.askOpen && hasSideRail && askPlacement == .sheet }

    /// iPhone Duo's outer display (the folded shell, OfficeFoldedChrome): Docs puts ✕ and its tools on the rail itself,
    /// and its tools in the bottom tool bar.
    private var folded: Bool { hasSideRail && !pageMode }

    /// The side column's width while the panel is open there; 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen, case .side(let width) = askPlacement else { return 0 }
        return width
    }

    /// One rail item and the gap under it: the system's slot height plus 12 (WindowMetrics.sideRailSlot).
    private var railStep: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + 12
    }

    var body: some View {
        NavigationStack {
            // One structure for both layouts, so the canvas keeps its place (and its identity) when the
            // window crosses between them: re-hosting the first responder mid-layout cycles SwiftUI's graph.
            // The ribbon is in the page's header (over the page, edge to edge).
            ZStack {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        page(chrome)
                        if showsPanel {
                            Divider().ignoresSafeArea()
                            OfficeFormatSheet(model: model, presentation: .panel, tab: $formatTab)
                                .frame(width: OfficeLayout.sidePanelWidth)
                                .transition(.move(edge: .trailing))
                        }
                    }
                    // Phones: the ribbon's tabs at the bottom. The keyboard covers them (they never ride up on it): hidden while
                    // something is being typed (the keyboard's own bar is up, software or hardware keyboard), and under Ask Senko.
                    if !pageMode && !model.askOpen && !model.pageFocused { OfficeToolBar(items: toolBarItems) }
                }
                // The content's top, under the top bar.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { pageSpace.contentTop = $0 }
                .padding(.trailing, askSideWidth)
                askPanel
            }
            // The page ends at the collapsed sheet's top while the panel is the phone's sheet: what Senko edits can be
            // scrolled clear of it (the canvas's bottom inset).
            .onPreferenceChange(EditorChatCollapsedTopKey.self) { askCollapsedTop = $0 }
            // `paper`, as Slides and Sheets: the header, the bars and Duo's rail are one colour (the editors' shared shell).
            .background(SenkoColor.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            // Edge to edge: the page scrolls under the navigation bar too; the header's bar material runs up behind it.
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if askOnRail || folded {
                    // Duo's rail with the panel open, or folded: the bar's items are in the rail, placed by the editor
                    // (railDone, railTools, foldedRailTools).
                } else if sideRail {
                    // A plain bar item: the system moves it into the rail in its own circle, above the actions,
                    // as Slides and Sheets do. The custom circle below stays in the bar. Ink, not the app's ember tint,
                    // like every other screen's ✕ in the rail (Files, Voice, Browser, Terminal, cards).
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: done) { Image(systemName: "xmark").foregroundStyle(SenkoColor.ink) }
                            .tint(SenkoColor.ink)
                            .accessibilityLabel("Close").accessibilityIdentifier("office.editor.done")
                    }
                } else {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: done) { SenkoCircleLabel(symbol: "xmark") }.buttonStyle(.plain)
                            .accessibilityLabel("Close").accessibilityIdentifier("office.editor.done")
                            .opensInWindow(.officeDocument(url: model.session.url)) {
                                // As Done: everything is saved and the editor closed before the window opens it.
                                model.endEditing()
                                await model.wordcraft?.idle()
                                return await finishDone()
                            }
                    }.sharedBackgroundVisibility(.hidden)
                }
                if !askOnRail && !folded {
                    ToolbarItemGroup(placement: .topBarTrailing) { topBar }
                }
            }
            // Folded: ✕ on top, then Undo, Redo, Ask Senko, Share and ⋯, what the keyboard would cover inside ⋯.
            .sideRailActions(folded && !askOnRail) { railDone }
            .sideRailActions(folded && !askOnRail, topInset: railStep) { foldedRailTools }
            // Duo's rail while the panel is open (`askOnRail`): Close on top, the panel's model and Minimize next (its
            // `railTopInset`), then the editor's tools.
            .sideRailActions(askOnRail) { railDone }
            .sideRailActions(askOnRail, topInset: railStep * 3) { railTools }
        }
        .tracksSideRail($sideRail)
        .tint(SenkoColor.ember)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { window = proxy.size }
                    .onChange(of: proxy.size) { _, size in window = size }
            }
            .ignoresSafeArea()
        }
        .onAppear {
            hardwareKeyboard.start()
            keyboard.start(window: { [weak model] in model?.wordcraftCanvas?.window },
                           area: { [weak model] in
                               guard let canvas = model?.wordcraftCanvas, let window = canvas.window else { return nil }
                               return canvas.convert(canvas.bounds, to: window)
                           }) { [weak model] in
                guard let canvas = model?.wordcraftCanvas, canvas.isFirstResponder else { return 0 }
                return canvas.inputAccessoryView?.bounds.height ?? 0
            }
            follow(chrome, immediately: true)
            // The fallback waits while the editor still presents something (the sheet leaving slowly).
            afterFormat.sheetStillShown = { [weak model] in model?.wordcraftCanvas?.presentingController?.presentedViewController != nil }
            afterFormat.closedWithNothingQueued = { [weak model] in model?.formatSheetClosed() }
        }
        .onDisappear { zoomTask?.cancel() }
        .onChange(of: chrome) { _, chrome in follow(chrome) }
        .onChange(of: model.showingFormat) { _, open in if !open { formatTab = .home } }
        .onChange(of: window) { _, _ in keyboard.refresh() }
        .onChange(of: keyboard.height) { _, _ in follow(chrome) }
        // The editor follows the system appearance: its chrome has dark colours and WordCraft draws the page dark.
        // The editor stays open to `senko-docs` while a picker covers it; it leaves the open list
        // only on Done, Close Without Saving, Delete or when the model goes (OfficeOpenDocuments).
        .onAppear { if model.session.state == .conflict { showingConflict = true } }
        // "Updated by Senko" shows for 6 seconds (SPEC F.4); a newer agent edit starts it again.
        .task(id: model.agentUpdate) {
            guard let update = model.agentUpdate else { return }
            try? await Task.sleep(for: .seconds(OfficeEditorModel.agentBannerSeconds))
            model.agentUpdateExpired(update)
        }
        .onChange(of: model.session.state) { _, state in
            if state == .conflict { afterLeavingFormat { showingConflict = true } }
        }
        .onChange(of: model.errorMessage) { _, message in
            if message != nil { afterLeavingFormat { showingError = true } }
        }
        .onChange(of: model.findRequested) { _, requested in
            guard requested else { return }
            model.findRequested = false
            afterLeavingFormat { model.showingFind = true }
        }
        .onChange(of: model.askRequest) { _, request in
            guard let request else { return }
            model.askRequest = nil
            afterLeavingFormat { openAsk(withSelection: request.withSelection) }
        }
        // A document chat tapped in the chat list opens the document with Ask Senko's panel: on appear, or at once when
        // this editor already shows it.
        .onAppear { if DocsEditorDocuments.takeAskRequest(for: model.session.url) { openAsk(withSelection: false) } }
        .onReceive(NotificationCenter.default.publisher(for: .senkoDocsOpenAsk)) { note in
            guard let url = note.object as? URL, OfficeDocumentID.key(url) == OfficeDocumentID.key(model.session.url),
                  DocsEditorDocuments.takeAskRequest(for: url) else { return }
            openAsk(withSelection: false)
        }
        .onChange(of: model.askOpen) { _, open in if !open { askCollapsedTop = nil } }
        .onChange(of: model.pictureRequest) { _, request in
            guard let request else { return }
            model.pictureRequest = nil
            afterLeavingFormat { present(request) }
        }
        // A tool's form (a chart's data, a form field's choices): its sheet, once the format sheet stepped aside.
        .onChange(of: model.formRequest?.id) { _, _ in
            guard let form = model.formRequest else { return }
            model.formRequest = nil
            afterLeavingFormat { toolForm = form }
        }
        .sheet(item: $toolForm, onDismiss: { afterFormat.otherSheetDismissed() }) { form in
            OfficeToolFormSheet(form: form) { model.submit(form, values: $0) }
                .presentationDetents([.medium, .large])
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images, preferredItemEncoding: .current)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    model.errorMessage = OfficeEditorModel.pictureUnreadable
                    return
                }
                // In place of the selection: a picture being replaced is the selection.
                await model.insertImage(data: data)
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            // Read off the main thread with the import, inside the security scope.
            let read: @Sendable () -> Data? = {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: url)
            }
            Task { await model.insertImage(reading: read) }
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            DocCameraPicker { image in
                takingPhoto = false
                if let image { Task { await model.insertImage(photo: image) } }
            }
            .ignoresSafeArea()
        }
        .alert("Alt Text", isPresented: $editingAlt) {
            TextField("Describe the picture", text: $altDraft)
                .accessibilityIdentifier("office.picture.alt.field")
            Button("Save") { model.setAltText(altDraft) }
                .accessibilityIdentifier("office.picture.alt.save")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Alt text describes the picture for people who can't see it.")
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                // Ask Senko's panel closes and its running message stops and squashes into one step, then the document
                // saves (after WordCraft's queued edits), under a background-task assertion so iOS gives it the time. The
                // save first is skipped while Senko holds the document (saveBeforeBackground).
                model.saveBeforeBackground()
                let assertion = EditorBackgroundAssertion()
                Task { @MainActor in
                    await model.enteredBackground()
                    assertion.end()
                }
            case .active: model.checkForExternalChange()
            default: break
            }
        }
        // The sheet only where Format isn't the panel. A rotation that makes it the panel dismisses
        // the sheet, whose onDismiss then runs the queue; the panel itself queues nothing. SwiftUI
        // writes false back on that dismissal too, which must not close Format: it is the panel now.
        // OfficeFormatQueue also covers an onDismiss SwiftUI doesn't send (Task 2 re-review Minor 1).
        .formatSheet(isPresented: Binding(get: { formatSheetWanted },
                                          set: { if !$0, !chrome.formatAsSidePanel { model.showingFormat = false } }),
                     queue: afterFormat) {
            OfficeFormatSheet(model: model, presentation: .sheet, tab: $formatTab)
                .presentationDetents([.height(330), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(330)))
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $sharing, onDismiss: { afterFormat.otherSheetDismissed() }) { file in
            DocumentExportView(fileURL: file.url)
        }
        .sheet(isPresented: $showingInfo, onDismiss: { afterFormat.otherSheetDismissed() }) {
            OfficeDocumentInfoSheet(title: model.title, info: model.documentInfo())
        }
        .alert("Delete Document?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                if model.deleteDocument() { onClose() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(model.title)” will be deleted. This can't be undone.")
        }
        .sheet(isPresented: $renaming, onDismiss: {
            if let title = pendingTitle {
                pendingTitle = nil
                model.rename(to: title)
            }
            afterFormat.otherSheetDismissed()
        }) {
            OfficeRenameSheet(title: model.title) { pendingTitle = $0 }
        }
        .alert("This Document Changed", isPresented: $showingConflict) {
            Button("Keep Mine") { model.keepMine() }
            Button("Use the File's Version", role: .destructive) { model.takeTheirs() }
        } message: {
            Text("“\(model.title)” was changed outside Senko while you were editing.")
        }
        .alert("Couldn't Save", isPresented: $closeBlocked) {
            Button("Keep Editing", role: .cancel) {}
            Button("Close Without Saving", role: .destructive) {
                OfficeOpenDocuments.unregister(model)
                model.dropAsk()
                onClose()
            }
        } message: {
            Text(saveError ?? AppLocalized("Your latest changes aren't saved yet."))
        }
        .alert("Can't Do That", isPresented: Binding(get: { showingError && model.errorMessage != nil },
                                                    set: { if !$0 {
                                                        showingError = false
                                                        model.errorMessage = nil
                                                        // A share whose export failed opened this alert instead of its sheet.
                                                        afterFormat.otherSheetDismissed()
                                                    } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    /// A phone at an accessibility text size: Redo and Share go inside ⋯, so the bar keeps its items beside Close. Phones
    /// otherwise have five trailing items (Undo, Redo, Ask Senko, Share, ⋯), as Duo's rail.
    private var compactBar: Bool { !pageMode && dynamicTypeSize.isAccessibilitySize }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Word's top bar (spec §6): undo · Ask Senko · format · find · ⋯ (Share inside ⋯) on a compact width, with share
    /// before ⋯ on a regular one; in the page view undo · redo · Ask Senko · find · share · ⋯, with no Format (the ribbon
    /// is up) and no Redo in ⋯ (SPEC "Wide layout…" 5).
    @ViewBuilder private var topBar: some View {
        Button { model.perform(.undo) } label: { Image(systemName: "arrow.uturn.backward") }
            .disabled(!model.canPerform(.undo))
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("office.editor.undo")
        if pageMode || !compactBar {
            Button { model.perform(.redo) } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canPerform(.redo))
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("office.editor.redo")
        }
        // The page view's ribbon has Ask Senko on its tab row, so the bar (and Duo's rail) don't repeat it. Phones have
        // Format and Find in the bottom tool bar.
        if !pageMode {
            askButton
        } else {
            Button { model.perform(.find) } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel("Find and Replace")
            .accessibilityIdentifier("office.editor.find")
        }
        if !compactBar {
            shareMenu { Image(systemName: "square.and.arrow.up") }
        }
        moreMenu(holdsShare: compactBar, holdsRedo: compactBar) { Image(systemName: "ellipsis") }
    }

    /// Ask Senko in the top bar (the Senko mark): the panel opens with no chip. Its id, `office.editor.topDraft`, is kept
    /// from the button this one replaced, because the UI tests key on it.
    /// While Senko works with the panel minimized, the ember ring turns around it.
    private var askButton: some View {
        Button { model.requestAsk(withSelection: false) } label: {
            SenkoMark.image(size: .control).askSenkoWorkingRing(askRinging, inset: -7)
        }
            .accessibilityLabel("Ask Senko")
            .askSenkoWorkingValue(askRinging)
            .accessibilityIdentifier("office.editor.topDraft")
    }

    /// Senko works with the panel minimized: the Ask button's ring.
    private var askRinging: Bool { model.askMinimized && model.askWorking }

    /// Share: the Word document, a PDF or Markdown.
    private func shareMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu { shareItems } label: {
            label()
        }
        .accessibilityLabel("Share")
        .accessibilityIdentifier("office.editor.share")
    }

    /// Share's three formats, in the bar's Share or in ⋯'s.
    @ViewBuilder private var shareItems: some View {
        Button { afterLeavingFormat(focus: .backAfterSheet) { Task { share(await model.exportDocx()) } } } label: {
            Label("Word Document", systemImage: "doc.text")
        }
        Button { afterLeavingFormat(focus: .backAfterSheet) { Task { share(await model.exportPDF()) } } } label: {
            Label("PDF", systemImage: "doc.richtext")
        }
        Button { afterLeavingFormat(focus: .backAfterSheet) { Task { share(await model.exportMarkdown()) } } } label: {
            Label("Markdown", systemImage: "text.document")
        }
    }

    /// ⋯: Redo (phones), Share (`holdsShare`: a compact width), Rename, Document Info and Delete; folded, also Undo and
    /// Ask Senko when the rail has no room for them above the keyboard.
    private func moreMenu(holdsShare: Bool = false, holdsUndo: Bool = false, holdsAsk: Bool = false,
                          holdsRedo: Bool = true, @ViewBuilder label: () -> some View) -> some View {
        Menu {
            if holdsUndo {
                Button { afterLeavingFormat(focus: .back) { model.perform(.undo) } } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                    .disabled(!model.canPerform(.undo))
            }
            if !pageMode && holdsRedo {
                Button { afterLeavingFormat(focus: .back) { model.perform(.redo) } } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                }
                    .disabled(!model.canRedo)
                    .accessibilityIdentifier("office.editor.redo")
            }
            if holdsAsk {
                Button { model.requestAsk(withSelection: false) } label: { OfficeFoldedRail.askLabel }
            }
            if holdsShare {
                Menu { shareItems } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("office.editor.more.share")
            }
            Button { afterLeavingFormat(focus: .backAfterSheet) { renaming = true } } label: { Label("Rename", systemImage: "pencil") }
            Button { afterLeavingFormat(focus: .backAfterSheet) { showingInfo = true } } label: {
                Label("Document Info", systemImage: "info.circle")
            }
            Divider()
            Button(role: .destructive) { afterLeavingFormat { confirmingDelete = true } } label: { Label("Delete", systemImage: "trash") }
        } label: {
            label()
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("office.editor.more")
    }

    /// iPhone Duo's outer display with Ask Senko's panel open: the editor's Close keeps the rail's first slot (the
    /// panel's model and ✕ go under it).
    private var railDone: some View {
        Button(action: done) { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("office.editor.done")
    }

    /// The bar's tools under the panel's two in Duo's rail: Undo, Format (or Redo in the page view), Find, Share and More.
    @ViewBuilder private var railTools: some View {
        Button { model.perform(.undo) } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
            .buttonStyle(.plain)
            .disabled(!model.canPerform(.undo))
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("office.editor.undo")
        if pageMode {
            Button { model.perform(.redo) } label: { SenkoCircleLabel(symbol: "arrow.uturn.forward") }
                .buttonStyle(.plain)
                .disabled(!model.canPerform(.redo))
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("office.editor.redo")
        } else {
            Button { model.showFormat() } label: { SenkoCircleLabel(symbol: "textformat") }
                .buttonStyle(.plain)
                .accessibilityLabel("Format")
                .accessibilityIdentifier("office.editor.format")
        }
        Button { model.perform(.find) } label: { SenkoCircleLabel(symbol: "magnifyingglass") }
            .buttonStyle(.plain)
            .accessibilityLabel("Find and Replace")
            .accessibilityIdentifier("office.editor.find")
        shareMenu { SenkoCircleLabel(symbol: "square.and.arrow.up") }
            .menuStyle(.button)
            .buttonStyle(.plain)
        moreMenu { SenkoCircleLabel(symbol: "ellipsis") }
            .menuStyle(.button)
            .buttonStyle(.plain)
    }

    /// The folded rail under ✕ (OfficeFoldedRail): Undo, Redo, Ask Senko and Share while they fit above the keyboard, then
    /// ⋯ holding the rest.
    @ViewBuilder private var foldedRailTools: some View {
        let toolsTop = (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).minY } ?? 0) + railStep
        let shown = OfficeFoldedRail.shown(toolsTop: toolsTop, step: railStep, keyboardTop: keyboardTop.top)
        if shown.contains(.undo) {
            Button { model.perform(.undo) } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
                .buttonStyle(.plain)
                .disabled(!model.canPerform(.undo))
                .accessibilityLabel("Undo")
                .accessibilityIdentifier("office.editor.undo")
        }
        if shown.contains(.redo) {
            Button { model.perform(.redo) } label: { SenkoCircleLabel(symbol: "arrow.uturn.forward") }
                .buttonStyle(.plain)
                .disabled(!model.canPerform(.redo))
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("office.editor.redo")
        }
        if shown.contains(.ask) {
            Button { model.requestAsk(withSelection: false) } label: {
                SenkoMark.image(size: .control).askSenkoWorkingRing(askRinging, inset: -7)
                    .foregroundStyle(SenkoColor.ember).sideRailCircle()
            }
                .buttonStyle(.plain)
                .accessibilityLabel("Ask Senko")
                .askSenkoWorkingValue(askRinging)
                .accessibilityIdentifier("office.editor.topDraft")
        }
        if shown.contains(.share) {
            shareMenu { SenkoCircleLabel(symbol: "square.and.arrow.up") }
                .menuStyle(.button)
                .buttonStyle(.plain)
        }
        moreMenu(holdsShare: !shown.contains(.share), holdsUndo: !shown.contains(.undo), holdsAsk: !shown.contains(.ask),
                 holdsRedo: !shown.contains(.redo)) { SenkoCircleLabel(symbol: "ellipsis") }
            .menuStyle(.button)
            .buttonStyle(.plain)
    }

    /// The folded bottom tool bar: Format, Insert and Styles open the format sheet on their tab; Find opens find.
    private var toolBarItems: [OfficeToolBar.Item] {
        let open = model.showingFormat
        func format(_ tab: OfficeFormatSheet.Tab) { formatTab = tab; model.showFormat() }
        return [
            .init(title: "Format", symbol: "textformat", id: "office.editor.format", selected: open && formatTab == .home) { format(.home) },
            .init(title: "Insert", symbol: "plus", id: "office.tool.insert", selected: open && formatTab == .insert) { format(.insert) },
            .init(title: "Styles", symbol: "list.bullet.indent", id: "office.tool.styles", selected: open && formatTab == .styles) { format(.styles) },
            .init(title: "More", symbol: "ellipsis.circle", id: "office.tool.more", selected: open && formatTab == .more) { format(.more) },
            .init(title: "Find", symbol: "magnifyingglass", id: "office.editor.find", selected: model.showingFind) { model.perform(.find) },
        ]
    }

    /// Ask Senko's chat panel over the page (the phone's sheet) or beside it (a side column; the page moves over).
    @ViewBuilder private var askPanel: some View {
        if model.askOpen, let session = model.askSession, let host = model.askHost {
            // On Duo's rail Close keeps the first slot; model and Minimize go under it (Minimize, not a second ✕: the
            // panel hides and Senko keeps working; the top bar's Ask brings it back). Any close (Done, Stop, the app going
            // to the background) takes the panel away and leaves the keyboard down. The user's Minimize gives the page its
            // keyboard back as the ✕ it replaced did (ruling R6), and only when the page takes typing and Senko is idle: a
            // Minimize mid-message leaves it down (final review M2, as Android's Back).
            EditorChatPanel(session: session, state: host.state, idPrefix: "docs.ask", sideRail: sideRailOverride,
                            railTopInset: askOnRail ? railStep : 0, onOpenSettings: openAISettings,
                            onMinimize: {
                                let idle = model.acceptsInput && !model.askWorking
                                model.minimizeAsk()
                                if idle { _ = model.wordcraftCanvas?.becomeFirstResponder() }
                            }) {
                model.closeAsk()
            }
            .id(ObjectIdentifier(host))
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// The page, edge to edge as Word and Pages on a phone: the canvas runs from the window's top to its bottom, under
    /// the status bar, the navigation bar and the header (the ribbon, the title row, find, the agent banner), and under
    /// Ask Senko's sheet, the keyboard with its bar and the home indicator. The bars draw over it on a translucent material
    /// in the chrome colour. The canvas takes their heights as content insets (DocsCanvasView.bars, which adds the
    /// keyboard and the home indicator itself), so at rest the page sits between them as before; scrolled or zoomed in
    /// it passes under them. On a wide window the pages fit to the page column (ruling 6), grey beside it, and zoomed in
    /// they use the full width.
    private func page(_ chrome: OfficeLayout.Chrome) -> some View {
        DocsCanvasRepresentable(model: model, pageColumnWidth: window.width > 0 ? chrome.pageColumnWidth : nil,
                                bars: barSpace.bars(headerBottom: pageSpace.headerBottom, panelTop: panelTop),
                                barEdges: pageSpace.headerBottom > 0 ? (pageSpace.headerBottom, panelTop) : nil)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .ignoresSafeArea(.container, edges: [.top, .bottom])
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barSpace.canvas = $0 }
            .frame(maxWidth: .infinity)
            .background(Color(OfficeChrome.chromeSurround).ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) {
                header(showsTitle: chrome.showsTitleRow)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { pageSpace.headerBottom = $0 }
            }
    }

    /// Tells the model and the canvas what this layout means for them.
    /// `immediately`: the zoom too, without the 150 ms wait (the editor's first layout).
    private func follow(_ chrome: OfficeLayout.Chrome, immediately: Bool = false) {
        if window.width > 0 {
            // The page view (SPEC "Wide layout…" 4 and 6): the zoom once the window settles.
            model.formatCloseKeepsKeyboardDown = chrome.mode == .page && !hardwareKeyboard.attached
            scheduleZoom(chrome.page?.zoom ?? 1, immediately: immediately || !zoomedOnce)
            zoomedOnce = true
            model.wordcraftCanvas?.showsKeyboardBar = chrome.showsKeyboardBar
            // Into the page view with Format open: the ribbon takes its tab and Format closes (a sheet's
            // queued actions run from its onDismiss, once, as in Phase 5).
            if chrome.mode == .page, model.showingFormat {
                ribbonTab = OfficeRibbon.Tab(formatTab)
                model.showingFormat = false
            }
        }
        let wasPanel = model.formatIsPanel
        model.formatIsPanel = chrome.formatAsSidePanel
        // The panel became the sheet: the keyboard steps aside for it, as Format does.
        if wasPanel, !chrome.formatAsSidePanel, model.showingFormat { model.showFormat() }
    }

    /// Plan ruling 5: a new zoom applies 150 ms after the last window change (the model also waits
    /// for a composition to end).
    private func scheduleZoom(_ zoom: Double, immediately: Bool) {
        if immediately {
            zoomTask?.cancel()
            scheduledZoom = nil
            model.setPageZoom(zoom)
            return
        }
        guard scheduledZoom != zoom else { return }
        zoomTask?.cancel()
        guard zoom != model.pageZoom else {
            scheduledZoom = nil
            // The model may still hold an older zoom waiting for a composition: this one replaces it
            // (fix round 1 M1). At the model's own zoom it changes nothing.
            model.setPageZoom(zoom)
            return
        }
        scheduledZoom = zoom
        zoomTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            scheduledZoom = nil
            model.setPageZoom(zoom)
        }
    }

    /// Over the page: in the page view the ribbon, then the title row (hidden over a compact keyboard), the find bar
    /// and the agent's banner.
    private func header(showsTitle: Bool) -> some View {
        VStack(spacing: 0) {
            if pageMode {
                // The editors' shared shell: the title row on top, then the ribbon (Ask Senko on its tab row).
                OfficeEditorHeader(fillsSurface: false) {
                    if showsTitle { titleRow }
                } ribbon: {
                    OfficeRibbon(model: model, tab: $ribbonTab)
                }
                Divider()
            } else if showsTitle {
                titleRow
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
            if model.showingFind { OfficeFindBar(model: model) }
            if model.showsAgentBanner { agentBanner }
            Divider()
        }
        // Not downward: a background runs into every safe-area edge, and below the header that is the page,
        // down to the keyboard, which it painted over (the post-rebase blank page, final fix).
        // Up, it runs behind the navigation bar and the status bar: one translucent bar over the page.
        // Not under the Duo's side rail: the rail keeps one colour from the clock down, as in Slides and Sheets.
        // With the ribbon (the editors' shared shell) it is solid `paper`, the colour of Slides' and Sheets' headers and of
        // Duo's rail beside it; the blur's lighter tint showed as a second colour.
        .chromeBarMaterial(ignoresSafeAreaEdges: sideRail ? [.top, .leading] : [.top, .horizontal], opaque: pageMode || folded)
        // The bars take the touches on them; the page under them gets none.
        .contentShape(Rectangle())
    }

    /// After an agent edit (SPEC F.4): its Undo is the editor's Undo while the banner shows.
    private var agentBanner: some View {
        SenkoBanner(text: Text("Updated by Senko"), symbol: nil) {
            Button { model.undoAgentEdit() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .fixedSize()
                .accessibilityIdentifier("office.editor.agentUndo")
        }
        .transition(.opacity)
        .accessibilityIdentifier("office.editor.agentBanner")
    }

    /// SwiftUI can present only one thing at a time, so the format sheet steps aside
    /// first; the action runs from its onDismiss (at once if it wasn't up), never in
    /// the same update that closes it.
    private func leaveFormat() {
        model.showingFormat = false
    }

    /// The panel closes at once and, with no sheet on screen, the action runs now; while a sheet
    /// is up (or still leaving after a rotation) it waits for the sheet's onDismiss (OfficeFormatQueue).
    /// `focus`: an action that takes no focus of its own gives it back once it ran, or once the sheet it opened closes.
    private func afterLeavingFormat(focus: OfficeFormatQueue.Focus = .own, _ action: @escaping () -> Void) {
        afterFormat.run(formatOpen: model.showingFormat, asPanel: chrome.formatAsSidePanel, leave: leaveFormat,
                        sheetWanted: { formatSheetWanted }, focus: focus, action)
    }

    /// Format shows as the sheet now (not as the panel, and never in the page view).
    private var formatSheetWanted: Bool { model.showingFormat && !chrome.formatAsSidePanel && !pageMode }

    /// Opens what the Insert tab or a picture's menu asked for (the format sheet is already out of the way).
    private func present(_ request: OfficeEditorModel.PictureRequest) {
        switch request {
        case .photos:
            choosingPhoto = true
        case .camera:
            takingPhoto = true
        case .files:
            choosingFile = true
        case .altText:
            altDraft = model.altText()
            editingAlt = true
        case .replace(let source):
            // WordCraft's selected picture: the new one goes in its place (an insert over the selection).
            if source == .photos { choosingPhoto = true } else { choosingFile = true }
        }
    }

    private func share(_ url: URL?) {
        if let url { sharing = SharedFile(url: url) }
    }

    private var titleRow: some View {
        SenkoEditorTitle(app: .docs, title: model.title, state: stateText, stateIsError: isError) {
            afterLeavingFormat(focus: .backAfterSheet) { renaming = true }
        }
        .accessibilityHint("Renames the document")
        #if DEBUG
        // UI tests pass `-officeTestExposeZoom YES` to read the page zoom, the undo depth and the save state.
        // Verbatim, so the probe never becomes a catalog key.
        .accessibilityValue(Text(verbatim: zoomProbe))
        #endif
        .accessibilityIdentifier("office.editor.title")
    }

    #if DEBUG
    private var zoomProbe: String {
        guard Self.exposesZoom else { return "" }
        let state = model.session.state == .dirty ? "dirty" : "\(model.session.state)"
        // pinch: the canvas's zoom over the fit (pinch to zoom, Make Larger and Make Smaller).
        let pinch = String(format: "%.2f", Double(model.wordcraft?.zoom ?? 1))
        return "zoom=\(model.pageZoom) pinch=\(pinch) undo=\(model.undoDepth) state=\(state)"
    }

    private static let exposesZoom: Bool = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-officeTestExposeZoom"), flag + 1 < arguments.count else { return false }
        return arguments[flag + 1] == "YES"
    }()
    #endif

    private var stateText: String {
        switch model.session.state {
        case .saved: AppLocalized("Saved")
        case .dirty: AppLocalized("Editing…")
        case .conflict: AppLocalized("Changed elsewhere")
        case .failed: AppLocalized("Not saved")
        }
    }

    private var isError: Bool {
        if case .failed = model.session.state { return true }
        return model.session.state == .conflict
    }

    private var saveError: String? {
        if case .failed(let message) = model.session.state { return message }
        return nil
    }

    /// The collapsed sheet's top, while Ask Senko's panel is the phone's sheet: the page's bottom bar.
    private var panelTop: CGFloat? { model.askOpen && askPlacement == .sheet ? askCollapsedTop : nil }

    /// Opens Ask Senko's panel (the format sheet is already out of the way). The page gives up the keyboard, so the
    /// panel's field can take it and nothing typed lands in the document by mistake.
    private func openAsk(withSelection: Bool) {
        _ = model.wordcraftCanvas?.resignFirstResponder()
        Task { @MainActor in
            await model.openAsk(withSelection: withSelection)
        }
    }

    /// "Open AI Settings" (the panel's no-model route): the editor closes as Done does (Ask stops, every change is saved),
    /// then Settings › Providers opens.
    private func openAISettings() {
        Task { @MainActor in
            model.endEditing()
            await model.wordcraft?.idle()
            guard await finishDone() else { return }
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    private func done() {
        model.endEditing()
        // Ask Senko's running message stops and squashes; WordCraft's queued edits finish and are saved first; then the
        // session writes them.
        Task { @MainActor in
            await model.wordcraft?.idle()
            await finishDone()
        }
    }

    @discardableResult
    private func finishDone() async -> Bool {
        if await model.closeStoppingAsk() {
            // A zoom still waiting its 150 ms would restyle the closed document (final review 6).
            zoomTask?.cancel()
            zoomTask = nil
            onClose()
            return true
        } else if model.session.state == .conflict {
            afterLeavingFormat { showingConflict = true }
        } else {
            afterLeavingFormat { closeBlocked = true }
        }
        return false
    }
}

/// Words, characters and paragraphs (the ⋯ menu's Document Info).
struct OfficeDocumentInfoSheet: View {
    let title: String
    let info: OfficeEditorModel.DocumentInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("Words", value: info.words.formatted())
                LabeledContent("Characters", value: info.characters.formatted())
                LabeledContent("Paragraphs", value: info.paragraphs.formatted())
                if let modified = info.modified {
                    LabeledContent("Modified", value: modified.formatted(date: .abbreviated, time: .shortened))
                }
                if let bytes = info.bytes {
                    LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                }
            }
            .senkoNavigationTitle(Text(title))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }
}

/// The camera for Insert › Camera; reports the photo, or nil when cancelled.
struct DocCameraPicker: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}

/// Find and replace (spec §6 top bar), the editor's own bar: WordCraft's search runs through the
/// whole document in order and selects each match.
struct OfficeFindBar: View {
    @Bindable var model: OfficeEditorModel
    @State private var replacement = ""
    @State private var replacing = false
    @FocusState private var findFocused: Bool

    var body: some View {
        SenkoFindBar(query: $model.findQuery, placeholder: "Find", count: model.findStatus, focus: $findFocused,
                     ids: .init(field: "office.find.field", count: "office.find.status",
                                previous: "office.find.previous", next: "office.find.next"),
                     // Return steps to the next match; the field keeps the keyboard, so nothing reaches the document.
                     onSubmit: {
                         model.findNext()
                         findFocused = true
                     },
                     onPrevious: { model.findPrevious() }, onNext: { model.findNext() }) {
            Menu {
                Toggle(isOn: $model.findOptions.matchCase) { Label("Match Case", systemImage: "textformat") }
                    .accessibilityIdentifier("office.find.matchCase")
                Toggle(isOn: $model.findOptions.wholeWord) { Label("Whole Words", systemImage: "text.word.spacing") }
                    .accessibilityIdentifier("office.find.wholeWord")
                Toggle(isOn: $model.findOptions.wildcards) { Label("Wildcards", systemImage: "asterisk") }
                    .accessibilityIdentifier("office.find.wildcards")
            } label: {
                SenkoCircleLabel(symbol: model.findOptions.isDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Find Options")
            .accessibilityIdentifier("office.find.options")
            SenkoIconButton("arrow.left.arrow.right", label: "Replace") { replacing.toggle() }
                .accessibilityValue(replacing ? AppLocalized("On") : AppLocalized("Off"))
                .accessibilityIdentifier("office.find.toggleReplace")
            Button { model.closeFind() } label: { Label("Done", systemImage: "checkmark") }
                .buttonStyle(.senko(.secondary, size: .compact))
                .fixedSize()
                .accessibilityIdentifier("office.find.done")
        } below: {
            if replacing {
                SenkoFieldAnswersRow(minFieldWidth: SenkoFindBar<EmptyView, EmptyView>.wellMinWidth) {
                    TextField("Replace with", text: $replacement)
                        .senkoType(.body).foregroundStyle(SenkoColor.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .senkoFindWell()
                        .accessibilityIdentifier("office.find.replacement")
                } answers: {
                    Button { model.replaceCurrent(with: replacement) } label: {
                        Label("Replace", systemImage: "arrow.left.arrow.right")
                    }
                    .buttonStyle(.senko(.secondary, size: .compact))
                    .fixedSize()
                    .accessibilityIdentifier("office.find.replace")
                    Button { model.replaceAll(with: replacement) } label: {
                        Label("All", systemImage: "arrow.left.arrow.right.square")
                    }
                    .buttonStyle(.senko(.secondary, size: .compact))
                    .fixedSize()
                    .accessibilityLabel("Replace All")
                    .accessibilityIdentifier("office.find.replaceAll")
                }
                .disabled(model.findQuery.isEmpty)
            }
        }
        .padding(.horizontal, SenkoSpace.s16)
        .padding(.bottom, SenkoSpace.s8)
        .onAppear { findFocused = true }
        // The format sheet closed while Find was open (final review, parked 4).
        .onChange(of: model.findFocusRequest) { _, _ in findFocused = true }
    }
}

/// The canvas's frame in the window's coordinates, for the bars' heights over the page (DocsCanvasView.bars): above
/// it, from the canvas's top (the window's) to the header's bottom; below it, from Ask Senko's collapsed sheet's top to
/// the canvas's bottom (the keyboard and the home indicator the canvas measures itself).
struct BarSpace: Equatable {
    var canvas = CGRect.zero

    func bars(headerBottom: CGFloat, panelTop: CGFloat?) -> (top: CGFloat, bottom: CGFloat) {
        guard canvas.height > 0 else { return (0, 0) }
        return (max(0, headerBottom - canvas.minY), panelTop.map { max(0, canvas.maxY - $0) } ?? 0)
    }
}

extension View {
    /// The bars over the page (the Docs editor is edge to edge): a blur in the chrome colour, translucent enough for
    /// the page to show through as it scrolls under them, opaque enough for their controls to stay readable over
    /// text, in light and dark mode. Android: OfficeChrome.barOverPage.
    /// `opaque`: solid `paper` instead, as the other editors' headers.
    func chromeBarMaterial(ignoresSafeAreaEdges edges: Edge.Set, opaque: Bool = false) -> some View {
        background {
            ZStack {
                if opaque {
                    SenkoColor.paper
                } else {
                    Rectangle().fill(.regularMaterial)
                    SenkoColor.paper.opacity(OfficeChrome.barOverPageOpacity)
                }
            }
            .ignoresSafeArea(.container, edges: edges)
        }
    }
}

/// The page's chrome edges, in the window's coordinates: the content's top (under the top bar) and the header's bottom.
struct PageSpace: Equatable {
    /// The content's top: under the top bar (the ribbon, when there is one, starts here).
    var contentTop: CGFloat = 0
    var headerBottom: CGFloat = 0
}
