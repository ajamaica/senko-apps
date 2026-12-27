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
                    .senkoSheetClose(accessibilityID: "office.preview.done", action: onClose)
            }
        }
    }
}

/// The document's editor: the Office app shell (`OfficeShell`) with the find bar and the agent's banner on top and the
/// WordCraft canvas. The pickers, a tool's form, the alerts and Ask Senko's panel live here.
struct OfficeEditorView: View {
    @Bindable var model: OfficeEditorModel
    /// Tests: the Duo side rail as given instead of the window's (`WindowMetrics.hasSideRail`), for the shell and Ask.
    var sideRailOverride: Bool? = nil
    let onClose: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowSize) private var windowSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The shell's layout, as its slots see it (`OfficeShellLayoutReader`).
    @State private var layout = OfficeShellLayout.phone
    /// What the editor presents (a sheet, a picker, an alert) may show: the tool panel's sheet is out of the way.
    @State private var panelGone = false
    @FocusState private var findFocused: Bool
    @FocusState private var replacementFocused: Bool
    @State private var closeBlocked = false
    @State private var showingConflict = false
    @State private var sharing: SharedFile?
    /// The page view's ribbon tab; a crossing from the phone layout with the tool panel open takes its group.
    @State private var ribbonTab = OfficeRibbon.Tab.home
    @State private var hardwareKeyboard = OfficeHardwareKeyboard()
    /// The page zoom waiting for its 150 ms (plan ruling 5), and the zoom it will set.
    @State private var zoomTask: Task<Void, Never>?
    @State private var scheduledZoom: Double?
    /// Where Ask Senko's collapsed sheet's top rests (EditorChatCollapsedTopKey, global), while the panel shows.
    @State private var askCollapsedTop: CGFloat?

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    // MARK: Layout

    private var window: CGSize { windowSize.orKeyWindowSize }

    /// The layout rules for this window (plan rulings 7–9; Phase 6 rulings 3 and 13).
    private var chrome: OfficeLayout.Chrome {
        OfficeLayout.chrome(OfficeLayout.Input(
            width: window.width, height: window.height, keyboard: 0, textWidthTwips: model.textWidth,
            editingCell: false, formatOpen: model.openGroup != nil, saveError: false,
            wideClass: horizontalSizeClass == .regular && verticalSizeClass == .regular
                && OfficeLayout.isWideWindow(width: window.width, height: window.height),
            page: model.page, hardwareKeyboard: hardwareKeyboard.attached))
    }

    /// The page view (SPEC "Wide layout, ribbon, shortcuts and pointer" 4–5), the shell's wide layout.
    private var pageMode: Bool { chrome.mode == .page }

    /// The tool panel goes beside the page, not over it (the shell's own rule).
    private var panelIsSide: Bool { OfficeShellRules.panelIsSide(layout: layout, width: window.width) }

    /// The page or a field of the find bar has the keyboard.
    private var editingText: Bool { model.pageFocused || findFocused || replacementFocused }

    /// Where Ask Senko's panel sits (the panel resolves the same): the phone's sheet, or a side column in an expanded
    /// window, where the page makes room for it.
    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: window, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: sideRailOverride ?? (layout == .folded))
    }

    /// The side column's width while the panel is open there; 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen, case .side(let width) = askPlacement else { return 0 }
        return width
    }

    // MARK: What the editor presents

    /// Something of the editor's own is to be presented: the tool panel's sheet goes first (`panelGone`).
    private var presents: Bool {
        model.formRequest != nil || model.pictureRequest != nil || model.findRequested || model.focusRequested || model.errorMessage != nil
            || model.confirmingDelete || sharing != nil || showingConflict || closeBlocked
    }

    /// `value` once the tool panel's sheet has gone.
    private func afterPanel<T>(_ value: Binding<T?>) -> Binding<T?> {
        Binding(get: { panelGone ? value.wrappedValue : nil }, set: { if panelGone { value.wrappedValue = $0 } })
    }

    private func afterPanel(_ shows: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { panelGone && shows.wrappedValue }, set: { if !$0 { shows.wrappedValue = false } })
    }

    private enum PictureSource { case photos, camera, files, altText }

    /// What the Insert tools or a picture's menu asked for. A picture being replaced is WordCraft's selection, so the new
    /// one goes in its place.
    private var pictureSource: PictureSource? {
        switch model.pictureRequest {
        case nil: nil
        case .photos: .photos
        case .camera: .camera
        case .files: .files
        case .altText: .altText
        case .replace(let source): source == .photos ? .photos : .files
        }
    }

    private func picks(_ source: PictureSource) -> Binding<Bool> {
        Binding(get: { panelGone && pictureSource == source },
                set: { if !$0, pictureSource == source { model.pictureRequest = nil } })
    }

    var body: some View {
        editor
            .onAppear {
                hardwareKeyboard.start()
                scheduleZoom(chrome.page?.zoom ?? 1, immediately: true)
                model.wordcraftCanvas?.showsKeyboardBar = chrome.showsKeyboardBar
                if model.session.state == .conflict { showingConflict = true }
                // A document chat tapped in the chat list opens the document with Ask Senko's panel.
                if DocsEditorDocuments.takeAskRequest(for: model.session.url) { openAsk(withSelection: false) }
            }
            .onDisappear { zoomTask?.cancel() }
            .onChange(of: chrome) { _, chrome in
                scheduleZoom(chrome.page?.zoom ?? 1, immediately: false)
                model.wordcraftCanvas?.showsKeyboardBar = chrome.showsKeyboardBar
            }
            .onChange(of: panelIsSide, initial: true) { _, side in model.panelIsSide = side }
            .onChange(of: editingText && !panelIsSide) { _, covered in
                // The tool panel's sheet would be under the keyboard; beside the page the panel stays.
                if covered { model.openGroup = nil }
            }
            .onChange(of: model.openGroup) { group, open in
                // Into the page view with the panel open: the ribbon has replaced it, on the same tools.
                if open == nil, pageMode, let group { ribbonTab = OfficeRibbon.Tab(group: group) }
            }
            // "Updated by Senko" shows for 6 seconds (SPEC F.4); a newer agent edit starts it again.
            .task(id: model.agentUpdate) {
                guard let update = model.agentUpdate else { return }
                try? await Task.sleep(for: .seconds(OfficeEditorModel.agentBannerSeconds))
                model.agentUpdateExpired(update)
            }
            .onChange(of: model.session.state) { _, state in if state == .conflict { showingConflict = true } }
            .onChange(of: panelGone && model.findRequested) { _, opens in if opens { model.openFind() } }
            .onChange(of: panelGone && model.focusRequested) { _, focuses in
                guard focuses else { return }
                model.focusRequested = false
                _ = model.wordcraftCanvas?.becomeFirstResponder()
            }
            .onChange(of: model.askRequest) { _, request in
                guard let request else { return }
                model.askRequest = nil
                openAsk(withSelection: request.withSelection)
            }
            // This document was already open here when its chat was tapped.
            .onReceive(NotificationCenter.default.publisher(for: .senkoDocsOpenAsk)) { note in
                guard let url = note.object as? URL, OfficeDocumentID.key(url) == OfficeDocumentID.key(model.session.url),
                      DocsEditorDocuments.takeAskRequest(for: url) else { return }
                openAsk(withSelection: false)
            }
            .onChange(of: model.askOpen) { _, open in if !open { askCollapsedTop = nil } }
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
            // A tool's form (a chart's data, a form field's choices).
            .sheet(item: afterPanel($model.formRequest)) { form in
                OfficeToolFormSheet(form: form) { model.submit(form, values: $0) }
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: afterPanel($sharing)) { file in DocumentExportView(fileURL: file.url) }
            .modifier(pictures)
            .modifier(alerts)
    }

    private var pictures: DocsPicturePickers {
        DocsPicturePickers(model: model, photos: picks(.photos), camera: picks(.camera), files: picks(.files), alt: picks(.altText))
    }

    private var alerts: DocsFileAlerts {
        DocsFileAlerts(model: model, deleting: afterPanel($model.confirmingDelete), conflict: afterPanel($showingConflict),
                       closeBlocked: afterPanel($closeBlocked),
                       refused: Binding(get: { panelGone && model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }),
                       onClose: onClose)
    }

    // MARK: The shell

    /// The shell and Ask Senko's panel over it, or beside it (the shell makes room).
    private var editor: some View {
        NavigationStack {
            ZStack {
                shell.padding(.trailing, askSideWidth)
                askPanel
            }
            // The page ends at the collapsed sheet's top while the panel is the phone's sheet: what Senko edits can be
            // scrolled clear of it (the canvas's bottom inset).
            .onPreferenceChange(EditorChatCollapsedTopKey.self) { askCollapsedTop = $0 }
            .background(SenkoColor.paper.ignoresSafeArea())
        }
        .tint(SenkoColor.ember)
    }

    private var shell: some View {
        OfficeShell(document: model.shellDocument, commands: model.shellCommands(close: done),
                    menu: model.shellMenu(pageMode: pageMode, share: { share { await model.exportDocx() } },
                                          exportPDF: { share { await model.exportPDF() } },
                                          exportMarkdown: { share { await model.exportMarkdown() } }, print: printDocument),
                    groups: model.shellToolGroups, selectedGroup: openGroup, isEditingText: editingText, supportsWide: pageMode,
                    openInWindow: OfficeShellWindow(route: {
                        model.endEditing()
                        await model.wordcraft?.idle()
                        return await model.fileForNewWindow().map { .officeDocument(url: $0) }
                    }, leave: finishDone),
                    sideRailOverride: sideRailOverride) {
            if model.showingFind { OfficeFindBar(model: model, find: $findFocused, replace: $replacementFocused) }
            if model.showsAgentBanner { agentBanner }
        } canvas: {
            canvas
        } bottomStrip: {
            if findFocused || replacementFocused {
                DocsFindKeyboardBar(commands: model.shellCommands(close: done), always: chrome.showsKeyboardBar, hide: endFindEditing)
            }
        } ribbon: {
            OfficeRibbon(model: model, tab: $ribbonTab)
        } panel: { group in
            DocsPanel(model: model, group: group)
        }
    }

    /// The find bar's fields give up the keyboard; the bar stays.
    private func endFindEditing() {
        findFocused = false
        replacementFocused = false
    }

    /// The open tool group. The panel over the page and the keyboard never share the screen: opening one puts the
    /// keyboard down, and it stays down when the panel closes.
    private var openGroup: Binding<String?> {
        Binding(get: { model.openGroup }, set: { group in
            if group != nil, !panelIsSide { model.endEditing() }
            model.openGroup = group
        })
    }

    /// The page between the shell's bars. The canvas insets its own foot for what covers it: the keyboard with its bar, Ask
    /// Senko's collapsed sheet and the home indicator. On a wide window the pages fit to the page column (ruling 6), grey
    /// beside it, and zoomed in they use the full width.
    private var canvas: some View {
        DocsCanvasRepresentable(model: model, pageColumnWidth: chrome.pageColumnWidth, coveredFrom: panelTop)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .ignoresSafeArea(.container, edges: .bottom)
            .background(Color(OfficeChrome.chromeSurround))
            .modifier(OfficeShellLayoutReader(layout: $layout))
            .modifier(OfficeShellPanelGate(wanted: presents, open: $panelGone))
            .modifier(DocsKeyboardBarTools(bar: model.keyboardBar))
            #if DEBUG
            .overlay(alignment: .topLeading) { if Self.exposesZoom { probe } }
            #endif
    }

    /// The collapsed sheet's top, while Ask Senko's panel is the phone's sheet: where the page ends.
    private var panelTop: CGFloat? { model.askOpen && askPlacement == .sheet ? askCollapsedTop : nil }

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

    #if DEBUG
    /// UI tests pass `-officeTestExposeZoom YES` to read the page zoom, the undo depth and the save state.
    /// Verbatim, so the probe never becomes a catalog key.
    private var probe: some View {
        let state = model.session.state == .dirty ? "dirty" : "\(model.session.state)"
        // pinch: the canvas's zoom over the fit (pinch to zoom, the menu's Zoom, Make Larger and Make Smaller).
        let pinch = String(format: "%.2f", Double(model.wordcraft?.zoom ?? 1))
        return Color.clear.frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Probe"))
            .accessibilityValue(Text(verbatim: "zoom=\(model.pageZoom) pinch=\(pinch) undo=\(model.undoDepth) state=\(state)"))
            .accessibilityIdentifier("office.docs.probe")
    }

    private static let exposesZoom: Bool = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-officeTestExposeZoom"), flag + 1 < arguments.count else { return false }
        return arguments[flag + 1] == "YES"
    }()
    #endif

    /// Plan ruling 5: a new zoom applies 150 ms after the last window change (the model also waits
    /// for a composition to end). `immediately`: the editor's first layout.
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

    // MARK: Ask Senko

    /// Ask Senko's chat panel over the page (the phone's sheet) or beside it (a side column; the page moves over).
    @ViewBuilder private var askPanel: some View {
        if model.askOpen, let session = model.askSession, let host = model.askHost {
            // On Duo's rail Close keeps the first slot; model and Minimize go under it (Minimize, not a second ✕: the
            // panel hides and Senko keeps working; Ask brings it back). Any close (Close, Stop, the app going to the
            // background) takes the panel away and leaves the keyboard down. The user's Minimize gives the page its
            // keyboard back as the ✕ it replaced did (ruling R6), and only when the page takes typing and Senko is idle: a
            // Minimize mid-message leaves it down (final review M2, as Android's Back).
            EditorChatPanel(session: session, state: host.state, idPrefix: "docs.ask", sideRail: sideRailOverride,
                            railTopInset: OfficeShellRail.askPanelTopInset(layout: layout), onOpenSettings: openAISettings,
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

    /// Opens Ask Senko's panel. The page gives up the keyboard, so the panel's field can take it and nothing typed lands in
    /// the document by mistake.
    private func openAsk(withSelection: Bool) {
        endFindEditing()
        _ = model.wordcraftCanvas?.resignFirstResponder()
        Task { @MainActor in
            await model.openAsk(withSelection: withSelection)
        }
    }

    /// "Open AI Settings" (the panel's no-model route): the editor closes as Close does (Ask stops, every change is saved),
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

    // MARK: Share, Export and Print

    /// Shares the file `make` writes; when it couldn't, its message shows instead.
    private func share(_ make: @escaping @MainActor () async -> URL?) {
        Task { if let url = await make() { sharing = SharedFile(url: url) } }
    }

    /// Print: the document's PDF in the system's print panel.
    private func printDocument() {
        Task {
            guard let data = await model.makePDF() else { return }
            guard UIPrintInteractionController.isPrintingAvailable else {
                model.errorMessage = AppLocalized("Printing isn't available on this device.")
                return
            }
            guard UIPrintInteractionController.canPrint(data) else {
                model.errorMessage = AppLocalized("The PDF can't be printed.")
                return
            }
            let window = model.wordcraftCanvas?.window
            SheetsPDF.present(data, title: model.title, from: window?.officeShellTitleFrame, in: window) { error in
                model.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Leaving

    private func done() {
        model.endEditing()
        // Ask Senko's running message stops and squashes; WordCraft's queued edits finish and are saved first; then the
        // session writes them.
        Task { @MainActor in
            await model.wordcraft?.idle()
            await finishDone()
        }
    }

    /// Saves, closes and leaves the screen; false when a save failed and the editor stays, with its alert.
    @discardableResult
    private func finishDone() async -> Bool {
        if await model.closeStoppingAsk() {
            // A zoom still waiting its 150 ms would restyle the closed document (final review 6).
            zoomTask?.cancel()
            zoomTask = nil
            onClose()
            return true
        }
        if model.session.state == .conflict { showingConflict = true } else { closeBlocked = true }
        return false
    }
}

/// The pickers for a picture (Photos, the camera, Files) and a picture's alt text.
private struct DocsPicturePickers: ViewModifier {
    let model: OfficeEditorModel
    @Binding var photos: Bool
    @Binding var camera: Bool
    @Binding var files: Bool
    @Binding var alt: Bool
    @State private var photo: PhotosPickerItem?
    @State private var altDraft = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: model.pictureRequest) { _, request in if request == .altText { altDraft = model.altText() } }
            .photosPicker(isPresented: $photos, selection: $photo, matching: .images, preferredItemEncoding: .current)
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
            .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                // Read off the main thread with the import, inside the security scope.
                let read: @Sendable () -> Data? = {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                }
                Task { await model.insertImage(reading: read) }
            }
            .fullScreenCover(isPresented: $camera) {
                DocCameraPicker { image in
                    camera = false
                    if let image { Task { await model.insertImage(photo: image) } }
                }
                .ignoresSafeArea()
            }
            .alert("Alt Text", isPresented: $alt) {
                TextField("Describe the picture", text: $altDraft)
                    .accessibilityIdentifier("office.picture.alt.field")
                Button("Save") { model.setAltText(altDraft) }
                    .accessibilityIdentifier("office.picture.alt.save")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Alt text describes the picture for people who can't see it.")
            }
    }
}

/// The alerts about the document's file: deleting it, a change made elsewhere, a close that couldn't save, and what the
/// editor refused.
private struct DocsFileAlerts: ViewModifier {
    let model: OfficeEditorModel
    @Binding var deleting: Bool
    @Binding var conflict: Bool
    @Binding var closeBlocked: Bool
    @Binding var refused: Bool
    let onClose: () -> Void

    private var saveError: String? {
        if case .failed(let message) = model.session.state { return message }
        return nil
    }

    func body(content: Content) -> some View {
        content
            .alert("Delete Document?", isPresented: $deleting) {
                Button("Delete", role: .destructive) {
                    if model.deleteDocument() { onClose() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("“\(model.title)” will be deleted. This can't be undone.")
            }
            .alert("This Document Changed", isPresented: $conflict) {
                Button("Keep Mine") { model.keepMine() }
                Button("Use the File's Version", role: .destructive) { model.takeTheirs() }
            } message: {
                Text("“\(model.title)” was changed outside Senko while you were editing.")
            }
            .alert("Couldn't Save", isPresented: $closeBlocked) {
                Button("Keep Editing", role: .cancel) {}
                Button("Close Without Saving", role: .destructive) {
                    model.closeWithoutSaving()
                    onClose()
                }
            } message: {
                Text(saveError ?? AppLocalized("Your latest changes aren't saved yet."))
            }
            .alert("Can't Do That", isPresented: $refused) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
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

/// Find and replace, in the shell's top strip while it is open: WordCraft's search runs through the
/// whole document in order and selects each match.
struct OfficeFindBar: View {
    @Bindable var model: OfficeEditorModel
    @State private var replacement = ""
    @State private var replacing = false
    /// The editor's, which hides the shell's dock while either field is edited.
    let find: FocusState<Bool>.Binding
    let replace: FocusState<Bool>.Binding

    var body: some View {
        SenkoFindBar(query: $model.findQuery, placeholder: "Find", count: model.findStatus, focus: find,
                     ids: .init(field: "office.find.field", count: "office.find.status",
                                previous: "office.find.previous", next: "office.find.next"),
                     // Return steps to the next match; the field keeps the keyboard, so nothing reaches the document.
                     onSubmit: {
                         model.findNext()
                         find.wrappedValue = true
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
            // An icon, so the bar keeps to one row on Duo's outer display, where the keyboard leaves the page little room.
            SenkoIconButton("checkmark", label: "Done", tone: .ember) { model.closeFind() }
                .accessibilityIdentifier("office.find.done")
        } below: {
            if replacing {
                SenkoFieldAnswersRow(minFieldWidth: SenkoFindBar<EmptyView, EmptyView>.wellMinWidth) {
                    TextField("Replace with", text: $replacement)
                        .senkoType(.body).foregroundStyle(SenkoColor.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused(replace)
                        .senkoFindWell(focused: replace.wrappedValue)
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
        .padding(.horizontal, SenkoSpace.s12)
        .padding(.vertical, SenkoSpace.s4)
        .onAppear { find.wrappedValue = true }
        // Find again while the bar is open (⌘F, the menu).
        .onChange(of: model.findFocusRequest) { _, _ in find.wrappedValue = true }
    }
}
