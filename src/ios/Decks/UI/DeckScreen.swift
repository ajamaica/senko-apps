import SwiftUI

struct DeckPresenter: ViewModifier {
    /// Slides' sound and video through the app's audio session; Documents › Slides uses it too.
    static let appAudioSession: @MainActor @Sendable (Bool) -> Void = { active in
        if active { AudioSessionCoordinator.shared.begin(.mediaAttachment) } else { AudioSessionCoordinator.shared.end(.mediaAttachment) }
    }
    var audioSession: @MainActor @Sendable (Bool) -> Void = { _ in }
    @Environment(\.senkoWindow) private var window
    @Environment(\.openWindow) private var openWindow
    @State private var showing = false
    @State private var requestedProject: UUID?
    /// The request came from a document chat: the editor opens with Ask Senko's panel.
    @State private var requestedAsk = false
    /// While App Lock is on, `senko-slides open` and a card's Open wait, and show once after unlock (R5b).
    @State private var gate = OfficePresentationGate()
    func body(content: Content) -> some View {
        // A chat card or the agent opens a presentation here; its library is Documents › Slides.
        content
            .fullScreenCover(isPresented: $showing) {
                DeckScreen(initialProject: requestedProject, audioSession: audioSession, opensAsk: requestedAsk)
            }
            .onReceive(NotificationCenter.default.publisher(for: .senkoDecksOpen)) { notification in
                guard window?.isTarget(origin: senkoDecksOpenOrigin(notification)) ?? true else { return }
                let ask = senkoDecksOpenAsk(notification)
                Self.request(notification.object as? UUID, gate: gate) { project in
                    #if targetEnvironment(macCatalyst)
                    openWindow(value: SenkoAppWindowRoute.deck(projectId: project, opensAsk: ask))
                    #else
                    requestedProject = project
                    requestedAsk = ask
                    showing = true
                    #endif
                }
            }
            .releasesHeldPresentations(gate)
            // A presentation Siri asked for before this window was up (OfficeSiriRouter.showDeck).
            .task {
                guard let project = OfficeSiriRouter.takePendingDeck() else { return }
                Self.request(project, gate: gate) { project in
                    #if targetEnvironment(macCatalyst)
                    openWindow(value: SenkoAppWindowRoute.deck(projectId: project, opensAsk: false))
                    #else
                    requestedProject = project
                    requestedAsk = false
                    showing = true
                    #endif
                }
            }
            #if DEBUG
            // UI tests: `-decksTestOpenMissing YES` asks for a presentation that doesn't exist.
            .task {
                guard UserDefaults.standard.bool(forKey: "decksTestOpenMissing") else { return }
                try? await Task.sleep(for: .seconds(2))
                NotificationCenter.default.post(name: .senkoDecksOpen, object: UUID())
            }
            #endif
    }

    /// A presentation asked for: shown now, or after unlock while App Lock is on.
    @MainActor
    static func request(_ project: UUID?, gate: OfficePresentationGate, show: @escaping @MainActor (UUID?) -> Void) {
        gate.run("deck") { show(project) }
    }
}

/// Holds the editor's model for the editor's lifetime and drops its Ask host when the editor's state goes away (the
/// full-screen cover dismissed), never when something only covers it (a sheet, the AI consent prompt). SlidesEditorHost
/// holds the deck strongly, so without this a dismissal that skipped `back()` would leak both.
@MainActor
final class DeckAskTeardown {
    var model: DeckModel?

    nonisolated init() {}

    isolated deinit { model?.dropAsk() }
}

struct DeckScreen: View {
    var initialProject: UUID? = nil
    var audioSession: @MainActor @Sendable (Bool) -> Void = { _ in }
    /// Opens Ask Senko's panel once `initialProject` is open (a document chat tapped in the chat list).
    var opensAsk = false
    /// Tests: the Duo side rail as given instead of the window's (`WindowMetrics.hasSideRail`), for Ask's placement.
    var sideRailOverride: Bool? = nil

    /// `model` is for tests (an editor model they can drive); the app leaves it to the screen.
    init(initialProject: UUID? = nil, audioSession: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
         opensAsk: Bool = false, sideRailOverride: Bool? = nil, model: DeckModel? = nil) {
        self.initialProject = initialProject
        self.audioSession = audioSession
        self.opensAsk = opensAsk
        self.sideRailOverride = sideRailOverride
        _model = State(initialValue: model ?? DeckModel())
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoCloseWindow) private var closeWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.senkoWindow) private var window
    @Environment(\.windowSize) private var windowSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: DeckModel
    /// Lets go of Ask when the editor really leaves (its state is released on dismissal, not when a sheet or the consent
    /// prompt covers it); DeckModel.dropAsk.
    @State private var askTeardown = DeckAskTeardown()
    @State private var loaded = false
    @State private var closing = false
    /// The shell's layout, as its slots see it (`OfficeShellLayoutReader`).
    @State private var layout = OfficeShellLayout.phone
    /// What the editor presents may show: the tool panel's sheet and the Document menu are out of the way.
    @State private var panelGone = false
    /// The show's cover is up, or still leaving.
    @State private var showUp = false
    /// This screen's window, for the print panel.
    @State private var host = SheetsHostWindow()
    // The ribbon's and Format's open tabs, per scene, so they survive rotation, a fold and scene restore (spec §4.1).
    @SceneStorage("slides.ribbonTab") private var ribbonTabRaw = SlideRibbon.Tab.home.rawValue
    @SceneStorage("slides.formatTab") private var formatTabRaw = SlidesFormatTab.text.rawValue
    /// Bumped whenever the editor may have lost the first responder its key host needs (SlidesKeyCommandHost).
    @State private var keyReclaim = 0

    private var ribbonTab: Binding<SlideRibbon.Tab> {
        Binding(get: { SlideRibbon.Tab(rawValue: ribbonTabRaw) ?? .home }, set: { ribbonTabRaw = $0.rawValue })
    }
    private var formatTab: Binding<SlidesFormatTab> {
        Binding(get: { SlidesFormatTab(rawValue: formatTabRaw) ?? .text }, set: { formatTabRaw = $0.rawValue })
    }

    /// Changes whenever something presented over the editor opens or closes.
    private var presentationKey: [Bool] {
        [model.openGroup != nil, model.reviewRequest != nil, model.exportOptions, model.confirmingDelete, model.textEditing,
         model.tableEditing, model.showingPreferences, model.showingAbout, model.exportURL != nil, model.presenting]
    }

    private var size: CGSize { windowSize.orKeyWindowSize }

    /// The tool panel goes beside the canvas, not over it (the shell's own rule).
    private var panelIsSide: Bool { OfficeShellRules.panelIsSide(layout: layout, width: size.width) }

    /// The side column's width while Ask Senko's panel is open in one (an expanded window; the panel resolves the same);
    /// 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen else { return 0 }
        let placement = EditorChatPanelPlacement.resolve(windowSize: size, idiom: UIDevice.current.userInterfaceIdiom,
                                                         hasSideRail: sideRailOverride ?? (layout == .folded))
        guard case .side(let width) = placement else { return 0 }
        return width
    }

    /// `value` once the tool panel's sheet and the Document menu have gone.
    private func afterPanel<T>(_ value: Binding<T?>) -> Binding<T?> {
        Binding(get: { panelGone ? value.wrappedValue : nil }, set: { if panelGone { value.wrappedValue = $0 } })
    }

    private func afterPanel(_ shows: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { panelGone && shows.wrappedValue }, set: { if !$0 { shows.wrappedValue = false } })
    }

    var body: some View {
        presented
            .task {
                model.audio.session = audioSession
                model.audio.onFailure = { model.error = $0 }
                model.audio.onInterruption = { Task {await model.interruptPlayback()} }
                askTeardown.model = model
                await model.load()
                if let id = initialProject, let project = model.projects.first(where: { $0.id == id }) {
                    await model.open(project)
                    await OfficeSiriRouter.selectPendingSlide(in: model)
                    if opensAsk, model.snapshot?.projectID == id { model.openAsk(withSelection: false) }
                }
                loaded = true
            }
            .task {
                while !Task.isCancelled { await model.pollMedia(); try? await Task.sleep(for: .milliseconds(100)) }
            }
            .onChange(of: scenePhase) { _,phase in if phase == .background {enterBackground()} else if phase == .active {model.suspended=false; keyReclaim += 1} }
            // The editor going away lets go of Ask (it holds the deck strongly; DeckModel.dropAsk).
            .onDisappear { if !model.presenting { model.audio.stop(); if let projectID=model.snapshot?.projectID {Task { _ = try? await model.worker.media("stopAll", projectID: projectID) }} } }
            .onReceive(NotificationCenter.default.publisher(for: .senkoDecksChanged)) { _ in Task { await model.refresh() } }
            .onReceive(NotificationCenter.default.publisher(for: .senkoDecksOpen)) { notification in
                guard window?.isTarget(origin: senkoDecksOpenOrigin(notification)) ?? true else { return }
                if let id = notification.object as? UUID {
                    Task {
                        await model.load()
                        if let project = model.projects.first(where: { $0.id == id }) {
                            await model.open(project)
                            await OfficeSiriRouter.selectPendingSlide(in: model)
                            if senkoDecksOpenAsk(notification), model.snapshot?.projectID == id { model.openAsk(withSelection: false) }
                        }
                    }
                }
            }
            .onChange(of: model.openGroup) { _, group in opened(group) }
            .onChange(of: model.formatRequests) { _, _ in showFormat() }
            .onChange(of: model.askOpen) { _, open in if open { model.notesFocused = false } }
            // The tool panel's sheet would cover the keyboard bar; beside the canvas the panel stays.
            .onChange(of: model.isEditingText && !panelIsSide) { _, covered in if covered { model.openGroup = nil } }
            // Anything presented over the editor closing, or a command running, may leave no first responder.
            .onChange(of: presentationKey) { _, _ in keyReclaim += 1 }
            .onChange(of: model.state["revision"].number) { _, _ in keyReclaim += 1 }
    }

    /// The editor with everything it presents. Each waits for the tool panel's sheet and the Document menu (`panelGone`),
    /// so one thing is presented at a time.
    private var presented: some View {
        content
            .modifier(SlidesRouting(model: model, review: afterPanel($model.reviewRequest), flow: afterPanel($model.flowRequest),
                                    ended: { keyReclaim += 1 }))
            .sheet(isPresented: Binding(get: { panelGone && model.exportURL != nil && !model.exportOptions }, set: { if !$0 { model.exportURL = nil } })) {
                if let url = model.exportURL { DeckShare(url: url) }
            }
            .sheet(isPresented: afterPanel($model.showingPreferences)) { DeckPreferences(model: model) }
            .sheet(isPresented: afterPanel($model.showingAbout)) { DeckAbout() }
            .sheet(isPresented: afterPanel($model.exportOptions)) { DeckExportOptions(model: model) }
            .sheet(isPresented: afterPanel($model.tableEditing), onDismiss: model.openWaitingAsk) { DeckTableEditor(model: model) }
            .sheet(isPresented: Binding(get: { panelGone && model.textEditing && !model.tableEditing }, set: { if !$0 { model.textEditing = false } }),
                   onDismiss: model.openWaitingAsk) {
                DeckTextEditor(model: model)
            }
            .fullScreenCover(isPresented: afterPanel($model.presenting), onDismiss: { showUp = false }) {
                DeckShowView(model: model).onAppear { showUp = true }
            }
            // The show ends and leaves its timings in one update: the question waits until the cover has gone.
            .alert("Keep rehearsal timings?", isPresented: Binding(get: { panelGone && !showUp && !model.rehearsalTimings.isEmpty }, set: { if !$0 { model.rehearsalTimings = [] } })) {
                Button("Keep timings") { Task { await model.saveRehearsal() } }
                Button("Discard", role: .cancel) { model.rehearsalTimings = [] }
            } message: { Text("Use the time spent on each slide for automatic playback.") }
            .alert("Delete Presentation?", isPresented: afterPanel($model.confirmingDelete)) {
                Button("Delete", role: .destructive) { Task { await delete() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This presentation will be deleted from Documents.") }
    }

    /// The shell once the presentation is open, and while it closes; before that a spinner, or why there is none.
    @ViewBuilder private var content: some View {
        if model.snapshot != nil || closing {
            editor
        } else {
            NavigationStack {
                Group {
                    if loaded && !model.busy { unavailable } else { SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .background(SenkoColor.paper.ignoresSafeArea())
                .senkoSheetClose(accessibilityID: "slides.opening.close", action: leaveScreen)
            }
            .tint(SenkoColor.ember)
        }
    }

    /// Opened from a chat card or the agent for a presentation that is no longer in Documents.
    /// Close returns to the previous screen, as in the editor.
    private var unavailable: some View {
        SenkoSectionEmpty("This presentation isn't available", systemImage: "rectangle.on.rectangle.slash",
                          message: "It may have been deleted or renamed in Documents.") // l10n-keys
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.editor.unavailable")
    }

    // MARK: The shell

    /// The shell and Ask Senko's panel over it, or beside it (the shell makes room).
    private var editor: some View {
        NavigationStack {
            ZStack {
                shell.padding(.trailing, askSideWidth)
                askPanel
            }
            .background(SheetsSceneReader { host.window = $0 })
            .background(SenkoColor.paper.ignoresSafeArea())
            // Close is letting go of the presentation: nothing else may start.
            .disabled(closing)
        }
        .tint(SenkoColor.ember)
    }

    private var commands: OfficeShellCommands { model.shellCommands(close: { Task { await leave() } }) }

    private var shell: some View {
        OfficeShell(document: model.shellDocument, commands: commands, menu: model.shellMenu(print: printPresentation),
                    groups: model.shellToolGroups, action: model.shellAction, selectedGroup: $model.openGroup,
                    isEditingText: model.isEditingText,
                    openInWindow: OfficeShellWindow(route: {
                        await model.projectForNewWindow().map { .deck(projectId: $0, opensAsk: false) }
                    }, leave: leave),
                    sideRailOverride: sideRailOverride) {
            if model.state["document"]["selection"]["target"]["kind"].text != "slides", model.snapshot != nil { DeckMasterRail(model: model) }
            if let error = model.error { errorBanner(error) }
        } canvas: {
            canvas
        } bottomStrip: {
            bottomStrip
        } ribbon: {
            SlidesRibbon(model: model, tab: ribbonTab)
        } panel: { group in
            SlidesPanel(model: model, group: group, tab: formatTab)
        }
    }

    /// A localized lead line, then the message: a boundary message in the app language, the engine's own text as it is.
    private func errorBanner(_ error: String) -> some View {
        SenkoBanner(text: Text("Couldn't apply that change"), message: Text(verbatim: SlidesMessages.shown(error)),
                    symbol: "exclamationmark.triangle", lines: .wrap, severity: .warning) {
            SenkoIconButton("xmark", label: "Dismiss", tone: .ember) { model.error = nil }
                .hoverEffect(.highlight)
        }
        .accessibilityIdentifier("slides.editor.error")
    }

    /// The view mode's content, with the thumbnails beside it where there is no strip.
    private var canvas: some View {
        HStack(spacing: 0) {
            if SlidesLayout.usesRail(layout, size: size) { SlidesRail(model: model, vertical: true) }
            Group {
                if model.snapshot != nil { DeckMainView(model: model) } else { SenkoSpinner() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SlidesKeyCommandHost(model: model, reclaim: keyReclaim).accessibilityHidden(true))
            // Down to the screen's bottom edge, but not into Duo's rail beside it, so the rail keeps one colour from
            // the clock down (the shared shell).
            .background { SlidesLayout.surround.ignoresSafeArea(.container, edges: .bottom) }
            // A container element, so "slides.canvas" names it and not every child (the objects carry
            // slides.canvas.object.<id>).
            .accessibilityElement(children: .contain).accessibilityIdentifier("slides.canvas")
            .modifier(SlidesCanvasUnderAsk(covered: model.askOpen && askSideWidth == 0))
        }
        .modifier(OfficeShellLayoutReader(layout: $layout))
        .modifier(OfficeShellPanelGate(wanted: model.requestsPresentation, open: $panelGone))
        .modifier(SlidesDroppedTools(model: model))
        .modifier(SlidesWideChange(changed: carryTab))
        .modifier(SlidesRouterAfterPanel())
        // A canvas touch while something else holds the keys (DeckCanvas.touched) asks for the host's own reclaim.
        .environment(\.slidesReclaimKeys, { keyReclaim += 1 })
    }

    /// The object list and the notes while View shows them, then the thumbnails.
    @ViewBuilder private var bottomStrip: some View {
        if model.showObjects { DeckObjectList(model: model).frame(maxHeight: 180) }
        if model.showNotes && model.viewMode != "Notes page" { SlidesNotesField(model: model) } // l10n-ok: view-mode id
        if SlidesLayout.usesStrip(layout, size: size, typing: model.notesFocused) {
            // Under the phone's Ask sheet the strip goes, but keeps its room (S4 #16, fix round 1).
            SlidesRail(model: model, vertical: false)
                .modifier(SlidesStripVisibility(shown: !model.askOpen || askSideWidth > 0))
        }
        if model.notesFocused {
            SlidesFieldKeyboardBar(dropped: model.droppedRailTools, commands: commands, onStrip: true) {
                model.notesFocused = false
                keyReclaim += 1
            }
        }
    }

    /// Ask Senko's chat panel over the editor (the phone's sheet) or beside it (a side column; the editor moves over).
    @ViewBuilder private var askPanel: some View {
        if model.askOpen, let session = model.askSession, let host = model.askHost {
            // On Duo's rail Close keeps the first slot; model and Minimize go under it (Minimize, not a second ✕: the panel
            // hides and Senko keeps working; Ask brings it back). Both give the key host its first responder back.
            EditorChatPanel(session: session, state: host.state, idPrefix: "slides.ask", sideRail: sideRailOverride,
                            railTopInset: OfficeShellRail.askPanelTopInset(layout: layout), onOpenSettings: openAISettings,
                            onMinimize: {
                                model.minimizeAsk()
                                keyReclaim += 1
                            }) {
                model.closeAsk()
                keyReclaim += 1
            }
            .id(host.projectID)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: The tool panel

    /// Format opens on the kept tab while the selection has it, else on the selection's own.
    private func opened(_ group: String?) {
        guard group == "format" else { return }
        let format = model.selectionFormat
        if format.editingText || !SlidesPanel.formatTabs(format).contains(formatTab.wrappedValue) { formatTabRaw = format.phoneTab.rawValue }
    }

    /// The engine asks for its format pane: the Home tab with the ribbon, else the Format panel, unless something is
    /// presented. The panel and Ask Senko's column never share the room beside the canvas: the column hides, and the chat
    /// stays as it is, so Ask reopens on it (a running message goes on). Ask's sheet stays.
    private func showFormat() {
        if layout == .wide { return ribbonTab.wrappedValue = .home }
        guard !model.requestsPresentation else { return }
        if model.askOpen {
            guard askSideWidth > 0 else { return }
            model.hideAsk()
        }
        model.openGroup = "format"
    }

    /// Between the ribbon and the panel the open tab goes along (OfficeEditorView.follow).
    private func carryTab(wide: Bool) {
        if wide {
            guard let group = model.openGroup ?? model.closedGroup else { return }
            ribbonTab.wrappedValue = switch group {
            case "insert": .insert
            case "design": .design
            case "animate": .animate
            default: SlideRibbon.Tab(carrying: formatTab.wrappedValue)
            }
        } else if let tab = SlidesFormatTab(carrying: ribbonTab.wrappedValue) {
            formatTabRaw = tab.rawValue
        }
    }

    // MARK: Leaving

    /// Close: every change is saved, so the editor lets go of the presentation and the screen goes. Usable while Ask
    /// Senko holds it: `back()` stops it, waits for its one step, then closes (ruling 4). False when a task that never
    /// finished keeps the presentation open.
    @discardableResult
    private func leave() async -> Bool {
        guard !closing else { return false }
        closing = true
        _ = await model.whenFree()
        await model.back()
        guard model.snapshot == nil else {
            closing = false
            return false
        }
        leaveScreen()
        return true
    }

    private func leaveScreen() { if let closeWindow { closeWindow() } else { dismiss() } }

    /// "Open AI Settings" (the panel's no-model route; Ask plan ruling 12): the editor closes (every change is saved, Ask
    /// stops) and Settings › Providers opens, as Android's DeckScreen does.
    private func openAISettings() {
        Task {
            guard await leave() else { return }
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    private func delete() async {
        guard let project = model.currentProject, await model.whenFree() else { return }
        closing = true
        await model.back()
        await model.perform { try await $0.delete(project); return nil }
        if model.error == nil && !model.projects.contains(where: { $0.id == project.id }) { return leaveScreen() }
        // Keep the editor open with the error banner: reopen the deck that back() closed.
        let error = model.error
        await model.open(project)
        if let error { model.error = error }
        closing = false
    }

    /// The app went to the background (plan ruling 4): Ask stops now (the panel's chat closes itself too), and the squash
    /// and playback suspend run under a background-task assertion so iOS gives them time to finish.
    private func enterBackground() {
        model.closeAsk()
        let assertion = EditorBackgroundAssertion()
        Task {
            await model.enterBackground()
            assertion.end()
        }
    }

    // MARK: Print

    /// The whole presentation as a PDF in the system's print panel; Export Options prints handouts and ranges.
    private func printPresentation() {
        Task {
            guard let data = await model.printablePDF() else { return }
            SheetsPDF.present(data, title: model.title, from: host.window?.officeShellTitleFrame, in: host.window) { error in
                model.error = error.localizedDescription
            }
        }
    }
}
struct DeckShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The phone strip under Ask Senko's card (S4 #16): hidden, it keeps its room but takes no touches, no VoiceOver and no
/// keyboard focus (disabled, so Full Keyboard Access skips it; fix round 2). The dock goes while Ask Senko is open, so its
/// room is kept here too and the slide stays where it was. Android twin: DeckScreen.kt's strip Box.
struct SlidesStripVisibility: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).allowsHitTesting(shown).disabled(!shown).accessibilityHidden(!shown)
            .padding(.bottom, shown ? 0 : OfficeShellMetrics.dock)
    }
}

/// The canvas under Ask Senko's sheet: with the keyboard up the sheet lies over the slide, whose objects would otherwise
/// answer VoiceOver where the message field and Send are.
struct SlidesCanvasUnderAsk: ViewModifier {
    let covered: Bool
    @State private var keyboardUp = false

    func body(content: Content) -> some View {
        content.accessibilityHidden(covered && keyboardUp)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
}
