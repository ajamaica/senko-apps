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
    @State private var model: DeckModel
    /// iPhone Duo's outer display: Ask Senko's panel is the sheet, with its ✕ and model in the side rail.
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// The keyboard's top with its input bar, for the folded rail and tool bar (OfficeFoldedChrome).
    @State private var keyboardTop = OfficeKeyboardTop()
    /// Lets go of Ask when the editor really leaves (its state is released on dismissal, not when a sheet or the consent
    /// prompt covers it); DeckModel.dropAsk.
    @State private var askTeardown = DeckAskTeardown()
    /// The Senko mark grows with the text size, as the SF Symbols beside it do.
    @State private var exportOptions = false
    @State private var renamingTitle = false
    @State private var showingInfo = false
    @State private var confirmingDelete = false
    @State private var loaded = false
    @State private var closing = false
    @State private var chrome = SlidesLayout.chrome(width: 393, height: 852)
    @State private var visibleSize = CGSize(width: 393, height: 852)
    @State private var fullHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // The ribbon's and Aa's open tabs, per scene, so they survive rotation, a fold and scene restore (spec §4.1).
    @SceneStorage("slides.ribbonTab") private var ribbonTabRaw = SlideRibbon.Tab.home.rawValue
    @SceneStorage("slides.formatTab") private var formatTabRaw = SlidesFormatTab.text.rawValue
    @State private var formatOpen = false
    @State private var insertOpen = false
    @State private var moreToolsGroup: String?
    /// The review sheet the phone ⋯ menu asked for (its native query): phones have no Review tab.
    @State private var reviewKind: String?
    @State private var toolFlow: SlidesRouter.Flow?
    /// Aa's height: 360 over the canvas, or the whole height at an accessibility text size (360 shows a row or two there).
    @State private var formatDetent = PresentationDetent.height(360)
    /// One presentation at a time (Docs' OfficeFormatQueue): what the + grid hands on, and what the top bar opens
    /// while the Aa sheet is up, presents once that sheet has gone.
    @State private var insertQueue = OfficeFormatQueue()
    @State private var formatQueue = OfficeFormatQueue()
    /// The Aa sheet is on screen, from its appearance until the queue says it has gone (onDismiss or the fallback), or,
    /// as a backstop, until a reclaim finds nothing presented over the editor while Aa isn't wanted (`formatSheetBackstop`).
    @State private var formatSheetUp = false
    /// Bumped whenever the editor may have lost the first responder its key host needs (SlidesKeyCommandHost).
    @State private var keyReclaim = 0

    private var ribbonTab: Binding<SlideRibbon.Tab> {
        Binding(get: { SlideRibbon.Tab(rawValue: ribbonTabRaw) ?? .home }, set: { ribbonTabRaw = $0.rawValue })
    }
    private var formatTab: Binding<SlidesFormatTab> {
        Binding(get: { SlidesFormatTab(rawValue: formatTabRaw) ?? .text }, set: { formatTabRaw = $0.rawValue })
    }
    /// Aa as the bottom sheet (phones in portrait); the side panel otherwise, and nothing with the ribbon.
    private var formatSheetWanted: Bool { formatOpen && !chrome.wide && !chrome.formatBeside && !closing }
    private var insertSheetWanted: Bool { insertOpen && !chrome.wide && !closing }
    /// The Aa sheet is up or still leaving.
    private var formatInTheWay: Bool { formatSheetWanted || formatSheetUp }
    /// A reclaim (a revision, a presentation closing, a canvas touch) found nothing presented over the
    /// editor. If Aa isn't wanted but its flag is still up, SwiftUI dropped the sheet's onDismiss: the sheet has gone, so
    /// the queue hears it now (which clears the flag through `onGone` and runs what waited). Never while any sheet is up
    /// or leaving, so the text editor can't present over a leaving Aa (the early-onDisappear bug).
    private func formatSheetBackstop() {
        guard formatSheetUp, !formatSheetWanted else { return }
        if formatQueue.sheetOnScreen { formatQueue.sheetDismissed() } else { formatSheetUp = false }
    }
    /// Changes whenever something presented over the editor opens or closes.
    private var presentationKey: [Bool] {
        [formatSheetUp, insertOpen, moreToolsGroup != nil, reviewKind != nil, renamingTitle, showingInfo, exportOptions, confirmingDelete,
         model.textEditing, model.tableEditing, model.showingPreferences, model.showingAbout, model.exportURL != nil, model.presenting]
    }

    /// A top-bar action that presents something: at once, or after the Aa sheet has gone (it closes Aa first).
    private func afterFormat(_ action: @escaping () -> Void) {
        formatQueue.run(formatOpen: formatOpen, asPanel: chrome.formatBeside, leave: { formatOpen = false },
                        sheetWanted: { formatSheetWanted }, action)
    }

    /// The chrome for the window: wide from its height without the keyboard, roomy from the room the keyboard leaves.
    private func updateChrome() {
        chrome = SlidesLayout.chrome(visible: visibleSize, fullHeight: fullHeight)
    }

    /// Where Ask Senko's panel sits (the panel resolves the same): the phone's sheet, or a side column in an expanded
    /// window, where the editor makes room for it.
    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: hasSideRail)
    }

    /// iPhone Duo's outer display with the panel open: the editor's bar and the panel's model and ✕ share the side rail
    /// as one column (`railDone`, the panel, `railTools`).
    private var askOnRail: Bool { model.askOpen && hasSideRail && askPlacement == .sheet }

    private var hasSideRail: Bool { sideRailOverride ?? sideRail }
    /// iPhone Duo's outer display (the folded shell, OfficeFoldedChrome): ✕ and the tools on the rail, placed here, and the
    /// ribbon's tabs in the bottom tool bar.
    private var folded: Bool { hasSideRail && !chrome.wide }

    /// The side column's width while the panel is open there; 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen, case .side(let width) = askPlacement else { return 0 }
        return width
    }

    private var currentProject: DeckProject? { model.projects.first { $0.id == model.snapshot?.projectID } }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    if let error = model.error {
                        // A localized lead line, then the message: a boundary message in the app language, the engine's own text as it is.
                        SenkoBanner(text: Text("Couldn't apply that change"), message: Text(verbatim: SlidesMessages.shown(error)),
                                    symbol: "exclamationmark.triangle", lines: .wrap, severity: .warning) {
                            SenkoIconButton("xmark", label: "Dismiss", tone: .ember) { model.error = nil }
                                .hoverEffect(.highlight)
                        }
                        .padding(.top, SenkoSpace.s8)
                        .accessibilityIdentifier("slides.editor.error")
                    }
                    if model.snapshot != nil { editor }
                    else if loaded && !model.busy && !closing { unavailable }
                    else { SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .background(SenkoColor.paper.ignoresSafeArea())
                .onChange(of: geometry.size, initial: true) { _, size in
                    visibleSize = size
                    updateChrome()
                }
                // The same window without the keyboard: the soft keyboard must not swap the iPad's ribbon for the phone bar.
                .background(GeometryReader { full in
                    Color.clear.onChange(of: full.size, initial: true) { _, size in
                        fullHeight = size.height
                        updateChrome()
                    }
                }.ignoresSafeArea(.keyboard))
            }
            // Phones: Aa over the canvas, which stays usable above it (SheetsScreen). A rotation that makes Aa the side
            // panel dismisses the sheet; that write-back must not close Format (OfficeEditorView).
            .formatSheet(isPresented: Binding(get: { formatSheetWanted }, set: { if !$0, !chrome.formatBeside { formatOpen = false } }),
                         queue: formatQueue) {
                SlidesFormatSheet(model: model, tab: formatTab) { formatOpen = false }
                    .modifier(SlidesRouting(model: model))
                    .onAppear { formatSheetUp = true }
                    .presentationDetents([.height(360), .large], selection: $formatDetent)
                    .presentationBackgroundInteraction(.enabled(upThrough: .height(360)))
                    .presentationContentInteraction(.scrolls)
            }
            // The + grid: an insert closes it; a form, More Tools or a picker it asks for opens after it has gone.
            .formatSheet(isPresented: Binding(get: { insertSheetWanted }, set: { if !$0 { insertOpen = false } }), queue: insertQueue) {
                SlidesInsertGrid(model: model) { insertOpen = false }
                    .presentationDetents([.medium, .large])
            }
            // The root router (ribbon, side panel, + grid); its presentations wait for the + grid.
            .modifier(SlidesRouting(model: model, after: { action in
                insertQueue.run(formatOpen: insertOpen, asPanel: false, leave: { insertOpen = false },
                                sheetWanted: { insertSheetWanted }, action)
            }, moreTools: $moreToolsGroup, review: $reviewKind, flow: $toolFlow, ended: { keyReclaim += 1 }))
            .onChange(of: chrome.wide) { _, wide in
                if wide {
                    // Into the ribbon with Aa open: the ribbon takes its tab and Aa closes (OfficeEditorView.follow).
                    if formatOpen { ribbonTab.wrappedValue = SlideRibbon.Tab(carrying: formatTab.wrappedValue) }
                    formatOpen = false
                    insertOpen = false
                } else if let tab = SlidesFormatTab(carrying: ribbonTab.wrappedValue) {
                    formatTabRaw = tab.rawValue
                }
            }
            .onChange(of: formatOpen) { _, open in
                // Aa's side panel and Ask's column never share the room beside the canvas: Aa hides the column, and the
                // chat stays as it is, so Ask reopens on it (a running message goes on).
                if open, chrome.formatBeside, askSideWidth > 0 { model.hideAsk() }
                // Aa opens on the kept tab while the selection has it (Review Focus 2), else on the selection's own.
                if open { formatDetent = dynamicTypeSize.isAccessibilitySize ? .large : .height(360) }
                let format = model.selectionFormat
                if open, format.editingText || !format.phoneTabs.contains(formatTab.wrappedValue) { formatTabRaw = format.phoneTab.rawValue }
            }
            .onChange(of: model.formatRequests) { _, _ in if chrome.wide { ribbonTab.wrappedValue = .home } else { formatOpen = true } }
            // Ask's column opening closes Aa's side panel (see formatOpen above).
            .onChange(of: model.askOpen) { _, open in
                if open, chrome.formatBeside, formatOpen, askSideWidth > 0 { formatOpen = false }
            }
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            // Wide: the header's paper runs up behind the bar (OfficeEditorHeader), so the bar has no fill of its own.
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbarBackground(chrome.wide ? .hidden : .visible, for: .navigationBar)
            // Folded: the title row is the top; the rail holds the bar's items.
            .toolbar(folded ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        keyReclaim += 1
                    }
                        .frame(minHeight: 44)
                }
                if !askOnRail && !folded {
                    // iPhone Duo's rail: the same ink ✕ as every other screen's close there.
                    ToolbarItem(placement: .topBarLeading) {
                        if hasSideRail {
                            doneButton(Image(systemName: "xmark").foregroundStyle(SenkoColor.ink)).tint(SenkoColor.ink)
                        } else if !chrome.wide {
                            // Phones: ✕ in its circle, as Docs and Sheets (the editors' shared shell).
                            doneButton(SenkoCircleLabel(symbol: "xmark")).buttonStyle(.plain)
                        } else {
                            // Joined with the window button it is ✕, as every app's. Saved and closed (as Done) before
                            // the window opens the deck.
                            doneButton(SenkoJoinedClose { Image(systemName: "checkmark") })
                                .opensInWindow(ownsSurface: false, leave: {
                                    guard model.canClose else { return false }
                                    closing = true
                                    if model.snapshot != nil { await model.back() }
                                    if let closeWindow { closeWindow() } else { dismiss() }
                                    return true
                                }, route: {
                                    model.snapshot.map { .deck(projectId: $0.projectID, opensAsk: false) }
                                })
                        }
                    }
                    .sharedBackgroundVisibility(!chrome.wide && !hasSideRail ? .hidden : .automatic)
                }
                if model.snapshot != nil, !chrome.showsTitleRow {
                    // Short windows (phone landscape) hide the title row: the name and save state move into the bar, still one tap to rename.
                    ToolbarItem(placement: .principal) {
                        Button { afterFormat { renamingTitle = true } } label: {
                            VStack(spacing: 0) {
                                Text(model.title).senkoType(.headline).foregroundStyle(SenkoColor.ink).lineLimit(1)
                                Text(saveState).senkoType(.caption).foregroundStyle(saveStateColor)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("Renames the presentation")
                        .accessibilityIdentifier("slides.editor.title")
                    }
                }
                if model.snapshot != nil, !askOnRail, !folded {
                    if compactBar {
                        // A phone at an accessibility text size: the bar's own spacing would push
                        // Ask Senko and ⋯ into the system overflow. One item with 44-pt buttons side by side keeps all
                        // six controls in the bar (Ask plan ruling 13).
                        ToolbarItem(placement: .topBarTrailing) { HStack(spacing: 0) { topBar } }
                    } else {
                        ToolbarItemGroup(placement: .topBarTrailing) { topBar }
                    }
                }
            }
        }.tint(SenkoColor.ember)
             .task {
                formatQueue.onGone = { formatSheetUp = false }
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
            .tracksSideRail($sideRail)
            // Duo's rail while the panel is open (`askOnRail`): Done on top, the panel's model and Minimize next (its
            // `railTopInset`), then the editor's tools.
            .sideRailActions(askOnRail) { railDone }
            .sideRailActions(askOnRail, topInset: railStep * 3) { railTools }
            // Folded: ✕ on top, then Undo, Redo, Ask Senko, Share and ⋯, what the keyboard would cover inside ⋯.
            .sideRailActions(folded && !askOnRail) { railDone }
            .sideRailActions(folded && !askOnRail && model.snapshot != nil, topInset: railStep) { foldedRailTools }
            .sheet(isPresented: Binding(get: { model.exportURL != nil && !exportOptions }, set: { if !$0 { model.exportURL = nil } })) {
                if let url = model.exportURL { DeckShare(url: url) }
            }
            .sheet(isPresented: $model.showingPreferences) { DeckPreferences(model: model) }
            .sheet(isPresented: $model.showingAbout) { DeckAbout() }
            .sheet(isPresented: $exportOptions) { DeckExportOptions(model: model) }
            // The text and table editors wait for the Aa sheet to go (Aa › Edit Text, Edit Cells, a canvas edit under
            // Aa): one sheet at a time from the root, and Aa closes first.
            .sheet(isPresented: Binding(get: { model.tableEditing && !formatInTheWay }, set: { model.tableEditing = $0 })) { DeckTableEditor(model: model) }
            .sheet(isPresented: Binding(get: { model.textEditing && !model.tableEditing && !formatInTheWay }, set: { model.textEditing = $0 })) {
                DeckTextEditor(model: model)
            }
            .onChange(of: model.textEditing || model.tableEditing) { _, editing in if editing, formatSheetWanted { formatOpen = false } }
            // Anything presented over the editor closing, or a command running, may leave no first responder.
            .onChange(of: presentationKey) { _, _ in keyReclaim += 1 }
            .onChange(of: model.state["revision"].number) { _, _ in keyReclaim += 1 }
            .fullScreenCover(isPresented: $model.presenting) { DeckShowView(model: model) }
            .alert("Keep rehearsal timings?", isPresented: Binding(get: { !model.rehearsalTimings.isEmpty }, set: { if !$0 { model.rehearsalTimings = [] } })) {
                Button("Keep timings") { Task { await model.saveRehearsal() } }
                Button("Discard", role: .cancel) { model.rehearsalTimings = [] }
            } message: { Text("Use the time spent on each slide for automatic playback.") }
            .sheet(isPresented: $renamingTitle) {
                OfficeRenameSheet(title: model.title, heading: LocalizedStringKey("Rename Presentation")) { title in
                    guard let project = currentProject else { return }
                    Task {
                        await model.perform(mutating: true) { try await $0.rename(project, title: title); return nil }
                        await model.refresh()
                    }
                }
            }
            .sheet(isPresented: $showingInfo) { SlidesInfoSheet(model: model) }
            .alert("Delete Presentation?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive) {
                    guard let project = currentProject, !model.busy else { return }
                    Task {
                        closing = true
                        await model.back()
                        await model.perform { try await $0.delete(project); return nil }
                        if model.error == nil && !model.projects.contains(where: { $0.id == project.id }) { dismiss() }
                        else {
                            // Keep the editor open with the error banner: reopen the deck that back() closed.
                            let error = model.error
                            await model.open(project)
                            if let error { model.error = error }
                            closing = false
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This presentation will be deleted from Documents.") }
    }

    /// Opened from a chat card or the agent for a presentation that is no longer in Documents.
    /// The toolbar's Close button returns to the previous screen, as in the editor.
    private var unavailable: some View {
        SenkoSectionEmpty("This presentation isn't available", systemImage: "rectangle.on.rectangle.slash",
                          message: "It may have been deleted or renamed in Documents.") // l10n-keys
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.editor.unavailable")
    }

    /// The top bar: Undo · Redo · Ask · Share · ⋯ on a phone (the editors' shared shell; Format, Insert, Design, Animate and
    /// Play are in the bottom tool bar); Undo · Redo · Play · Share · ⋯ when wide, where the ribbon has the rest.
    /// What presents waits for the Aa sheet to go.
    @ViewBuilder private var topBar: some View {
        Button { Task { await model.command("edit.undo") } } label: { barIcon(Image(systemName: "arrow.uturn.backward")) }
            .disabled(!model.enabled("edit.undo"))
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("slides.editor.undo")
        if redoShown {
            Button { Task { await model.command("edit.redo") } } label: { barIcon(Image(systemName: "arrow.uturn.forward")) }
                .disabled(!model.enabled("edit.redo"))
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("slides.editor.redo")
        }
        // Ask Senko (spec §4): the Senko mark, before Play and Share (Ask plan ruling 13). With the ribbon up it is on the
        // ribbon's tab row (the editors' shared shell), so the bar and Duo's rail don't repeat it.
        // While Senko works with the panel minimized, the ember ring turns around the mark.
        if !chrome.wide {
        Button { model.openAsk(withSelection: false) } label: {
            barIcon(SenkoMark.scaledImage(base: .control, relativeTo: .body, upTo: .display)
                .askSenkoWorkingRing(model.askMinimized && model.askWorking, inset: -6))
        }
            .foregroundStyle(SenkoColor.ember)
            .disabled(model.snapshot == nil)
            .accessibilityLabel(AppLocalized("Ask Senko"))
            .accessibilityAddTraits(model.askOpen ? .isSelected : [])
            .askSenkoWorkingValue(model.askMinimized && model.askWorking)
            .accessibilityIdentifier("slides.ask")
        }
        if chrome.playInBar && chrome.wide {
            Menu { playItems() } label: {
                barIcon(Image(systemName: "play.fill"))
            } primaryAction: {
                play()
            }
            .disabled(model.busy)
            .accessibilityLabel("Play")
            .accessibilityIdentifier("slides.editor.play")
        }
        if shareShown {
            Menu { shareItems } label: { barIcon(Image(systemName: "square.and.arrow.up")) }
                .disabled(model.busy)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("slides.editor.share")
        }
        moreMenu(barIcon(Image(systemName: "ellipsis")))
    }

    /// Done: every change is saved, so the editor closes (checkmark and "Done", never a Close ✕, so it can't be taken for
    /// Ask Senko's ✕ beside it in Duo's rail). Usable while Ask Senko holds the deck: back() stops it, waits for the
    /// squash, then closes (ruling 4).
    private func doneButton(_ label: some View) -> some View {
        Button {
            Task {
                closing = true
                if model.snapshot != nil { await model.back() }
                if let closeWindow { closeWindow() } else { dismiss() }
            }
        } label: { label }
            .disabled(!model.canClose)
            .accessibilityLabel("Done")
            .accessibilityIdentifier("slides.editor.done")
    }

    /// ⋯: everything the bar has no room for.
    private func moreMenu(_ label: some View, railShows: [OfficeFoldedRail.Tool]? = nil) -> some View {
        Menu {
            if let railShows {
                // Folded: what the rail has no room for above the keyboard.
                if !railShows.contains(.undo) {
                    Button { Task { await model.command("edit.undo") } } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .disabled(!model.enabled("edit.undo"))
                }
            }
            if !chrome.playInBar {
                // Phones in portrait: the bar has no room for Play (spec §10), so it leads ⋯.
                playItems(currentID: "slides.editor.play")
                Divider()
            }
            if !shareShown, !(railShows?.contains(.share) ?? false) {
                // Phones in portrait: Ask Senko took Share's place in the bar (Ask plan ruling 13).
                Menu { shareItems } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("slides.editor.share")
            }
            if !redoShown, !(railShows?.contains(.redo) ?? false) {
                Button { Task { await model.command("edit.redo") } } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!model.enabled("edit.redo"))
                    .accessibilityIdentifier("slides.editor.redo")
            }
            if let railShows, !railShows.contains(.ask) {
                Button { model.openAsk(withSelection: false) } label: { OfficeFoldedRail.askLabel }
                    .disabled(model.snapshot == nil)
            }
            Button { afterFormat { renamingTitle = true } } label: { Label("Rename", systemImage: "pencil") }
                .disabled(model.busy)
                .accessibilityIdentifier("slides.editor.rename")
            Button { afterFormat { showingInfo = true } } label: { Label("Presentation Info", systemImage: "info.circle") }
                .accessibilityIdentifier("slides.editor.info")
            Button { afterFormat { Task { await model.loadPreferences() } } } label: { Label("Preferences", systemImage: "slider.horizontal.3") }
                .accessibilityIdentifier("slides.editor.preferences")
            Button { afterFormat { model.showingAbout = true } } label: { Label("About Slides", systemImage: "questionmark.circle") }
                .accessibilityIdentifier("slides.editor.about")
            Button {
                let group = chrome.wide ? SlideRibbon.moreToolsGroup(ribbonTab.wrappedValue, kind: model.selectionFormat.kind)
                                        : SlideRibbon.moreToolsGroup(formatTab.wrappedValue, kind: model.selectionFormat.kind)
                afterFormat { moreToolsGroup = group }
            } label: { Label(AppLocalized("More Tools…"), systemImage: "ellipsis.rectangle") }
                .accessibilityIdentifier("slides.editor.moretools")
            if !chrome.wide {
                // Phones have no ribbon: its View and Slide Show tabs stay here.
                Divider()
                Menu { DeckViewMenuItems(model: model) } label: { Label("View (Slides tab)", systemImage: "rectangle.split.3x1") }
                Menu {
                    Button("Rehearse Timings") { afterFormat { Task { await model.show("start", params: ["rehearse": .bool(true)]) } } }
                    ForEach(model.state["document"]["customShows"].array, id: \.self) { show in
                        Button(show["name"].text) { afterFormat { Task { await model.show("start", params: ["customShow": show["name"]]) } } }
                    }
                } label: { Label("Slide Show", systemImage: "play.rectangle") }
                // …and its Review tab: comments, spelling and accessibility (SlideRibbon.phoneMenu; Android: the Review section).
                // Written out, not in a ForEach or a Section: a menu drops the identifiers of rows inside either.
                Divider()
                reviewItem(SlideRibbon.phoneMenu[0])
                reviewItem(SlideRibbon.phoneMenu[1])
                reviewItem(SlideRibbon.phoneMenu[2])
                reviewItem(SlideRibbon.phoneMenu[3])
                reviewItem(SlideRibbon.phoneMenu[4])
            }
            Divider()
            Button(role: .destructive) { afterFormat { confirmingDelete = true } } label: { Label("Delete", systemImage: "trash") }
                .accessibilityIdentifier("slides.editor.delete")
        } label: { label }
        .disabled(model.busy)
        .accessibilityLabel("More")
        .accessibilityIdentifier("slides.editor.more")
    }

    /// iPhone Duo's outer display with Ask Senko's panel open: the editor's bar moves into the side rail around the
    /// panel's own model and ✕ (DeckScreen's toolbar is empty meanwhile, so the system puts nothing there). Done keeps
    /// the first slot; Undo, +, Aa and ⋯ go under the panel's two.
    private var railDone: some View {
        // The same ✕ circle as every rail close (`sideRailCircle`).
        doneButton(Image(systemName: "xmark").sideRailCircle())
            .buttonStyle(.plain)
    }

    @ViewBuilder private var railTools: some View {
        Button { Task { await model.command("edit.undo") } } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
            .buttonStyle(.plain)
            .disabled(!model.enabled("edit.undo"))
            .accessibilityLabel("Undo")
            .accessibilityIdentifier("slides.editor.undo")
        Button { afterFormat { insertOpen = true } } label: { SenkoCircleLabel(symbol: "plus") }
            .buttonStyle(.plain)
            .disabled(model.busy)
            .accessibilityLabel(AppLocalized("Insert"))
            .accessibilityIdentifier("slides.editor.insert")
        Button { formatOpen.toggle() } label: { SenkoCircleLabel(symbol: "textformat") }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLocalized("Format (Slides)"))
            .accessibilityAddTraits(formatOpen ? .isSelected : [])
            .accessibilityIdentifier("slides.editor.format")
        moreMenu(SenkoCircleLabel(symbol: "ellipsis"))
            .menuStyle(.button)
            .buttonStyle(.plain)
    }

    /// The folded rail under ✕ (OfficeFoldedRail): Undo, Redo, Ask Senko and Share while they fit above the keyboard, then
    /// ⋯ (Play leads it) holding the rest.
    @ViewBuilder private var foldedRailTools: some View {
        let toolsTop = (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).minY } ?? 0) + railStep
        let shown = OfficeFoldedRail.shown(toolsTop: toolsTop, step: railStep, keyboardTop: keyboardTop.top)
        if shown.contains(.undo) {
            Button { Task { await model.command("edit.undo") } } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
                .buttonStyle(.plain)
                .disabled(!model.enabled("edit.undo"))
                .accessibilityLabel("Undo")
                .accessibilityIdentifier("slides.editor.undo")
        }
        if shown.contains(.redo) {
            Button { Task { await model.command("edit.redo") } } label: { SenkoCircleLabel(symbol: "arrow.uturn.forward") }
                .buttonStyle(.plain)
                .disabled(!model.enabled("edit.redo"))
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("slides.editor.redo")
        }
        if shown.contains(.ask) {
            Button { model.openAsk(withSelection: false) } label: {
                SenkoMark.image(size: .control).askSenkoWorkingRing(model.askMinimized && model.askWorking, inset: -7)
                    .foregroundStyle(SenkoColor.ember).sideRailCircle()
            }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLocalized("Ask Senko"))
                .accessibilityAddTraits(model.askOpen ? .isSelected : [])
                .askSenkoWorkingValue(model.askMinimized && model.askWorking)
                .accessibilityIdentifier("slides.ask")
        }
        if shown.contains(.share) {
            Menu { shareItems } label: { SenkoCircleLabel(symbol: "square.and.arrow.up") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .disabled(model.busy)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("slides.editor.share")
        }
        moreMenu(SenkoCircleLabel(symbol: "ellipsis"), railShows: shown)
            .menuStyle(.button)
            .buttonStyle(.plain)
    }

    /// The folded bottom tool bar: Format and Insert open Aa and the + grid; Design and Animate open Aa on their tab;
    /// Play plays from the current slide.
    private var toolBarItems: [OfficeToolBar.Item] {
        let tab = formatTab.wrappedValue
        func format(_ to: SlidesFormatTab?) {
            if let to { formatTabRaw = to.rawValue }
            afterFormat { formatOpen = true }
        }
        let busy = model.busy
        return [
            .init(title: "Format", symbol: "textformat", id: "slides.editor.format",
                  selected: formatOpen && tab != .design && tab != .animate) { format(nil) },
            .init(title: "Insert", symbol: "plus", id: "slides.editor.insert", selected: insertOpen, enabled: !busy) {
                afterFormat { insertOpen = true }
            },
            .init(title: "Design", symbol: "paintpalette", id: "slides.tool.design", selected: formatOpen && tab == .design) { format(.design) },
            .init(title: "Animate", symbol: "circle.dashed.inset.filled", id: "slides.tool.animate", selected: formatOpen && tab == .animate) { format(.animate) },
            .init(title: "Play", symbol: "play.fill", id: "slides.tool.play", enabled: !busy) { play() },
        ]
    }

    /// One rail item and the gap under it: the system's slot height plus 12 (WindowMetrics.sideRailSlot).
    private var railStep: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + 12
    }

    /// One of the phone ⋯ menu's Review items: the review sheet on its native query, once Aa has gone.
    /// Find and Replace and Compare open their own sheets (SlidesRouter.Flow) the same way.
    private func reviewItem(_ tool: SlideRibbon.Tool) -> some View {
        Button {
            afterFormat {
                switch tool.action {
                case .find: toolFlow = .find
                case .compare: toolFlow = .compare
                default: reviewKind = tool.native[0]
                }
            }
        } label: {
            Label(SlidesWords.tool(tool).name, systemImage: SlidesSymbols.tool(tool))
        }
        .disabled(!SlideRibbon.enabled(tool, busy: model.busy, command: model.enabled))
        .accessibilityIdentifier("slides.editor." + tool.rawValue)
    }

    /// A phone at an accessibility text size: the trailing controls share one bar item (see the toolbar).
    private var compactBar: Bool { !chrome.wide && dynamicTypeSize.isAccessibilitySize }

    /// A bar icon; in the compact bar, a 44-pt target of its own (the bar item no longer pads it).
    @ViewBuilder private func barIcon(_ icon: some View) -> some View {
        if compactBar { icon.frame(width: 44, height: 44).contentShape(Rectangle()) } else { icon }
    }

    /// Share in the bar from 480 wide, and on phones (the editors' shared shell: Close · Undo · Redo · Ask · Share · ⋯, with
    /// Format, Insert and Play in the bottom tool bar) unless the text is at an accessibility size.
    private var shareInBar: Bool { chrome.playInBar }
    private var shareShown: Bool { chrome.wide ? shareInBar : !compactBar }
    /// Redo in the bar: as the chrome says when wide; on phones unless the text is at an accessibility size.
    private var redoShown: Bool { chrome.wide ? chrome.redoInBar : !compactBar }

    @ViewBuilder private var shareItems: some View {
        Button { export("pptx") } label: { Label("PowerPoint", systemImage: "rectangle.on.rectangle") }
        Button { export("pdf") } label: { Label("PDF", systemImage: "doc.richtext") }
        Button { export("png") } label: { Label("Images", systemImage: "photo.on.rectangle") }
        Menu("More Formats") {
            ForEach([("potx", AppLocalized("PowerPoint Template (.potx)")), ("ppsx", AppLocalized("PowerPoint Show (.ppsx)")),
                     ("deckcraft", AppLocalized("Slides File (.deckcraft)")), ("jpeg", AppLocalized("JPEG Images")),
                     ("outline", AppLocalized("Text Outline"))], id: \.0) { format, label in
                Button { export(format) } label: { Text(label) }
            }
        }
        Divider()
        Button { afterFormat { exportOptions = true } } label: { Label("Export Options and Print…", systemImage: "printer") }
    }

    /// Play from the current slide or from the start: the bar's Play menu, or the head of ⋯ on phones.
    @ViewBuilder private func playItems(currentID: String? = nil) -> some View {
        let current = Button { play() } label: { Label("Play from Current Slide", systemImage: "play") }
        if let currentID { current.accessibilityIdentifier(currentID) } else { current }
        Button { play(fromStart: true) } label: { Label("Play from Start", systemImage: "backward.end") }
    }

    private func play(fromStart: Bool = false) {
        let from = fromStart ? nil : currentSlide
        afterFormat { Task { await model.show("start", from: from) } }
    }

    private func export(_ format: String) { afterFormat { Task { await model.export(format) } } }

    /// Saved, Editing… while a task runs, or Not saved after a failed command (spec §3.2).
    private var saveState: String { model.saveFailed ? AppLocalized("Not saved") : model.busy ? AppLocalized("Editing…") : AppLocalized("Saved") }
    private var saveStateColor: Color { model.saveFailed ? SenkoColor.error : SenkoColor.secondary }

    private var currentSlide: Int { Int(model.state["document"]["selection"]["slide"].number) }

    /// The editor, with Ask Senko's panel over it (phone sheet) or beside it (side column, the editor moved over).
    private var editor: some View {
        ZStack {
            editorContent
                .padding(.trailing, askSideWidth)
            if model.askOpen, let session = model.askSession, let host = model.askHost {
                // Done keeps the rail's first slot; model and Minimize go under it (Minimize, not a second ✕: the panel
                // hides and Senko keeps working; Ask brings it back). Both give the key host its first responder back.
                EditorChatPanel(session: session, state: host.state, idPrefix: "slides.ask", sideRail: sideRailOverride,
                                railTopInset: askOnRail ? railStep : 0, onOpenSettings: openAISettings,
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
    }

    /// "Open AI Settings" (the panel's no-model route; Ask plan ruling 12): the editor closes (every change is saved, Ask
    /// stops) and Settings › Providers opens, as Android's DeckScreen does.
    private func openAISettings() {
        guard !closing else { return }
        Task {
            closing = true
            if model.snapshot != nil { await model.back() }
            dismiss()
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    private var editorContent: some View {
        VStack(spacing: 0) {
            // The editors' shared shell (Docs, Slides, Sheets): the title row on top, then the ribbon (Ask Senko on its tab row).
            if chrome.wide {
                OfficeEditorHeader {
                    if chrome.showsTitleRow { titleRow }
                } ribbon: {
                    SlidesRibbon(model: model, tab: ribbonTab)
                }
                Divider()
            } else if chrome.showsTitleRow {
                titleRow.padding(.horizontal, SenkoSpace.s20).padding(.vertical, SenkoSpace.s8)
                Divider()
            }
            if model.state["document"]["selection"]["target"]["kind"].text != "slides" { DeckMasterRail(model: model) }
            HStack(spacing: 0) {
                if chrome.rail { SlidesRail(model: model, vertical: true) }
                VStack(spacing: 0) {
                    canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(SlidesKeyCommandHost(model: model, reclaim: keyReclaim, nothingPresented: formatSheetBackstop)
                            .accessibilityHidden(true))
                        // A container element, so "slides.canvas" names it and not every child (the objects carry
                        // slides.canvas.object.<id>).
                        // Down to the screen's bottom edge, but not into Duo's rail beside it, so the rail keeps one colour from
                        // the clock down (the shared shell).
                        .background { SlidesLayout.surround.ignoresSafeArea(.container, edges: .bottom) }.accessibilityElement(children: .contain).accessibilityIdentifier("slides.canvas")
                    if chrome.strip {
                        // Under the phone's Ask sheet the strip goes, but keeps its room, so the slide doesn't resize (S4 #16, fix round 1).
                        let shown = SlidesLayout.showsStrip(chrome, askOpen: model.askOpen && askPlacement == .sheet)
                        SlidesRail(model: model, vertical: false, besideRail: folded).modifier(SlidesStripVisibility(shown: shown))
                    }
                }
                if chrome.formatBeside && formatOpen {
                    Divider()
                    SlidesFormatSheet(model: model, presentation: .panel, tab: formatTab) { formatOpen = false }
                        .frame(width: chrome.inspectorWidth)
                }
                // Folded: a hairline closes the content on the right, against the rail (as Sheets' grid).
                if folded { Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.hairline) }
            }
            // Phones: the ribbon's tabs at the bottom. The keyboard covers them (they never ride up on it): hidden while
            // something is being typed (the keyboard's own bar is up, software or hardware keyboard), and under Ask Senko.
            if !chrome.wide && !model.askOpen && !model.textEditing { OfficeToolBar(items: toolBarItems) }
        }
        // A canvas touch while something else holds the keys (DeckCanvas.touched) asks for the host's own reclaim.
        .environment(\.slidesReclaimKeys, { keyReclaim += 1 })
    }

    private var titleRow: some View {
        // The editors' shared title row (as Docs and Sheets).
        SenkoEditorTitle(app: .slides, title: model.title, state: saveState, stateIsError: model.saveFailed) {
            afterFormat { renamingTitle = true }
        }
        .hoverEffect(.highlight)
        .disabled(model.busy)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Renames the presentation")
        .accessibilityIdentifier("slides.editor.title")
    }

    private var canvas: some View { DeckMainView(model: model) }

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
}
struct DeckShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The phone strip under Ask Senko's card (S4 #16): hidden, it keeps its room but takes no touches, no VoiceOver and no
/// keyboard focus (disabled, so Full Keyboard Access skips it; fix round 2). Android twin: DeckScreen.kt's strip Box.
struct SlidesStripVisibility: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).allowsHitTesting(shown).disabled(!shown).accessibilityHidden(!shown)
    }
}
