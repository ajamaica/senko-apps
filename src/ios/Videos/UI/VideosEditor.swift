import SwiftUI
import UIKit
import PhotosUI

/// The open project: the header, the monitor and transport, the timeline and the tools, in the arrangement `VideosLayout`
/// picks. Its sheets, pickers and lists are in VideosEditorSheets.swift; the passing notices in VideosNotices.swift.
struct VideosEditor: View {
    let model: VideosModel
    /// Tests: the Duo side rail as given instead of the window's, for Ask's placement.
    var sideRailOverride: Bool? = nil
    /// Leaves Videos (the "Open AI Settings" route).
    let leave: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var importing = false
    @State var importingAudio = false
    /// Editing tools are open (on the model: opening and closing them is a form change, `VideosModel.formChanged`).
    var tools: Bool {
        get { model.toolsOpen }
        nonmutating set { model.toolsOpen = newValue }
    }
    /// ⋯ › History's sheet (compact, landscape and tabletop; wide shows History in its inspector).
    @State var history = false
    @State var panel: VideoPanel?
    /// The open form's unsaved values, so a layout change moving it between its sheet and the inspector keeps them.
    @State var drafts = VideoFormDrafts()
    @State var photos = false
    @State var photo: PhotosPickerItem?
    @State var relinkItem: Int64?
    @State var forceReplacement = false
    @State var importingTimeline = false
    @State var pendingImport: VideoImport?
    @State private var renaming = false
    @State private var deletingOpen = false
    @Environment(\.windowSize) private var windowSize
    /// The editor's leading and trailing safe-area insets: the header lays out inside them (EditorHeaderRules.headerWidth).
    @State private var headerInsets: [CGFloat] = [0, 0]
    /// iPhone Duo's outer display: the header's buttons stack in the side rail, as the Docs editor's (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// The command and tools sheets' height: the eyedropper lowers them to medium so the monitor shows above.
    @State var formDetent: PresentationDetent = .large
    /// Tabletop: the sheets' height, at most the flat half (`VideosLayout.tabletopSheetHeight`); nil in the other modes.
    @State var tabletopSheetHeight: CGFloat?
    /// The caption's Dynamic Type scale: the compact monitor leaves the timeline room at the current text size.
    @ScaledMetric(relativeTo: .caption) private var textScale: CGFloat = 1
    /// The hinge (foldable iPhone): half-open with the inner display in landscape lays the editor out on the fold.
    @State private var hinge: HingePosture = .unavailable
    /// Where the editor's area sits in its window (whole points), measured off the body: with the hinge and the window
    /// size it places the crease.
    @State private var areaOrigin: CGPoint = .zero
    /// Where Ask Senko's collapsed sheet's top rests (EditorChatCollapsedTopKey, global) and where the workspace ends
    /// (global): landscape's monitor leaves the room between them free, so the transport stays above the sheet.
    @State private var askCollapsedTop: CGFloat?
    @State private var workspaceBottom: CGFloat = 0

    var body: some View { presentations(editor) }
    var locked: Bool { model.editsRefused }
    /// Changes whenever the key host may have lost the keys: a form, sheet or alert closed, typing ended, a new layout.
    private var keyReclaim: Int {
        ([model.formOpen, model.titleEditing == nil, history, panel == nil, renaming, deletingOpen, model.sharing == nil,
          scenePhase == .active, model.error == nil, model.layoutMode, model.askOpen] as [AnyHashable]).hashValue
    }
    /// The open project: the suite header (Close; one capsule of Undo, Redo, Share, ⋯), the title row under it on
    /// phones (in the header line on wide and landscape windows), any banners, then the arrangement `VideosLayout` picks.
    /// The mode is a pure function of the area: its height counts an on-screen keyboard back in (a bottom inset over 100,
    /// the Photos rule), so typing never flips it, and a half-open fold's crease puts it in tabletop.
    private var editor: some View {
        GeometryReader { geometry in
            #if DEBUG
            // The seam stands in for a keyboard only while no real one is up (they would add up).
            let fakeKeyboard = geometry.safeAreaInsets.bottom > VideosLayout.keyboardInset ? 0 : VideosChrome.debugKeyboardHeight ?? 0
            #else
            let fakeKeyboard: CGFloat = 0
            #endif
            let keyboard = VideosLayout.keyboardHeight(bottomInset: geometry.safeAreaInsets.bottom, debug: fakeKeyboard)
            let height = VideosLayout.layoutHeight(visible: geometry.size.height - fakeKeyboard, keyboard: keyboard)
            let crease = VideosLayout.crease(posture: hinge, windowSize: windowSize.orKeyWindowSize,
                                             frameInWindow: CGRect(origin: areaOrigin, size: CGSize(width: geometry.size.width, height: height)))
            let measured = VideosLayout.mode(width: geometry.size.width, height: height, accessibility: dynamicTypeSize.isAccessibilitySize,
                                             crease: crease, minWidth: VideosLayout.debugWideMinWidth)
            #if DEBUG
            let mode: VideosLayoutMode = model.debugForceCompact ? .compact : measured
            #else
            let mode = measured
            #endif
            // Tabletop's halves (in this area's space): the keyboard squeezes the flat half to its typing room.
            let split = crease.map { VideosLayout.tabletopSplit(crease: $0, visible: geometry.size.height - fakeKeyboard, keyboard: keyboard) }
            let arranged = mode
            // Tabletop's flat half scrolls at large text or when too short to hold its rows (decided at rest).
            let flatScrolls = mode == .tabletop && crease.map {
                VideosLayout.tabletopFlatScrolls(height: height, crease: $0, accessibility: dynamicTypeSize.isAccessibilitySize)
            } == true
            VStack(spacing: 0) {
                if arranged == .compact { titleLine(inline: false).padding(.horizontal, 20).padding(.bottom, 2) }
                // A voice-over recording pushes the workspace down (it lasts); the passing notices float over the
                // monitor's column, so the layout never jumps.
                VideosNotices(model: model, notices: false)
                workspace(arranged, split: mode == .tabletop ? split : nil, flatScrolls: flatScrolls)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY.rounded() } action: { workspaceBottom = $0 }
                    .overlay(alignment: .topLeading) {
                        // The large-text column scrolls: its notices sit inline at its top instead (a push is fine there).
                        if !(arranged == .compact && dynamicTypeSize.isAccessibilitySize) && !flatScrolls {
                            GeometryReader { area in
                                let frame = VideosLayout.noticeFrame(mode: arranged, width: area.size.width)
                                VideosNoticeCard(model: model).frame(width: frame.width).padding(.top, VideosLayout.noticeTop(mode: arranged)).offset(x: frame.x)
                            }
                        }
                    }
            }
            .coordinateSpace(.named(Self.editorSpace))
            #if DEBUG
            // The keyboard seam: the workspace loses that height, as under a real keyboard.
            .padding(.bottom, fakeKeyboard)
            .overlay(alignment: .bottomTrailing) { if VideoTimelineStateProbe.enabled { VideoTimelineStateProbe(model: model) } }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 0) {
                    // `-videosUITestLayoutToggle YES`: lay out as compact whatever the size, and back (leaves wide mid-edit).
                    if UserDefaults.standard.bool(forKey: "videosUITestLayoutToggle") {
                        Button { model.debugForceCompact.toggle() } label: {
                            Image(systemName: "rectangle.portrait.arrowtriangle.2.outward").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Text(verbatim: "Toggle compact layout")).help(Text(verbatim: "Toggle compact layout"))
                        .accessibilityIdentifier("videos.debug.toggleCompact")
                    }
                    if UserDefaults.standard.bool(forKey: "videosUITestResizeToggle") {
                        Button { model.debugShortWindow.toggle() } label: {
                            Image(systemName: "arrow.up.and.down.square").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Text(verbatim: "Resize editor")).help(Text(verbatim: "Resize editor"))
                        .accessibilityIdentifier("videos.debug.resize")
                    }
                }
            }
            #endif
            .onChange(of: mode, initial: true) { _, value in model.layoutMode = value }
            // The sheets' height comes from the resting split (no keyboard): typing in a form never resizes its sheet.
            .onChange(of: mode == .tabletop ? crease.map { VideosLayout.tabletopSheetHeight(
                areaHeight: height, flatTop: VideosLayout.tabletopSplit(crease: $0, visible: height, keyboard: 0).flatTop) } : nil,
                      initial: true) { _, value in tabletopSheetHeight = value }
            .onHingePostureChange { hinge = $0 }
            .onGeometryChange(for: CGPoint.self) { proxy in
                let origin = proxy.frame(in: .global).origin
                return CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
            } action: { areaOrigin = $0 }
            .onGeometryChange(for: [CGFloat].self) { proxy in
                [proxy.safeAreaInsets.leading.rounded(), proxy.safeAreaInsets.trailing.rounded()]
            } action: { headerInsets = $0 }
            // In the GeometryReader, so the bar follows the arrangement the body uses.
            .toolbar { editorToolbar(inline: arranged != .compact, wide: VideosChrome.showsAskPill(wide: arranged == .wide, headerWidth: headerWidth)) }
        }
        // Ask Senko's panel over the editor (phone sheet) or beside it (side column, the editor moved over).
        .padding(.trailing, askSideWidth)
        .overlay { askPanel }
        .onPreferenceChange(EditorChatCollapsedTopKey.self) { askCollapsedTop = $0 }
        .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: model.askOpen)
        // Duo's rail while the panel is open (`askOnRail`): Close on top, the panel's model and Minimize next (its
        // `railTopInset`), then the header's buttons.
        .sideRailActions(askOnRail) { railClose }
        .sideRailActions(askOnRail, topInset: railStep * 3) { railTools }
        // The hardware keyboard's host (VideoKeyCommands.swift): behind every arrangement, so a mode change keeps it.
        .background { VideoKeyCommandHost(model: model, reclaim: keyReclaim).frame(width: 1, height: 1).accessibilityHidden(true) }
        // The title row shows the name in full; the bar's own copy is removed, but the screen keeps its title for
        // VoiceOver and presentation.
        .navigationTitle(model.projectTitle)
        .toolbar(removing: .title)
        .tracksSideRail($sideRail)
        .toolbarBackground(SenkoColor.paper, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(isPresented: $renaming) {
            OfficeRenameSheet(title: model.projectTitle, heading: "Rename Video", fieldID: "videos.rename.field",
                              saveID: "videos.rename.confirm", cancelID: "videos.rename.cancel") { title in Task { await model.rename(title) } }
        }
        .alert("Delete Video?", isPresented: $deletingOpen) {
            Button("Delete", role: .destructive) { model.deleteOpenProject() }.disabled(model.busy)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(model.projectTitle)” and its imported media will be deleted. This can't be undone.")
        }
    }

    // MARK: Header

    /// The width the header lays out in: the window's inside its horizontal safe-area insets, or, in UI tests,
    /// `-videosDebugEditorWidth` when that is narrower.
    private var headerWidth: CGFloat {
        let safe = EditorHeaderRules.headerWidth(window: windowSize.orKeyWindowSize.width, leading: headerInsets.first ?? 0,
                                                 trailing: headerInsets.last ?? 0)
        #if DEBUG
        if let debug = VideosChrome.debugEditorWidth { return min(debug, safe) }
        #endif
        return safe
    }
    /// The side rail has room for every item; the bar folds Redo into ⋯ when narrow.
    private var headerItems: [EditorHeaderItem] {
        sideRail ? VideosChrome.headerItems : EditorHeaderRules.items(VideosChrome.headerItems, width: headerWidth)
    }

    @ToolbarContentBuilder private func editorToolbar(inline: Bool, wide: Bool) -> some ToolbarContent {
        // Duo's outer display with the panel open: Close and the header's buttons move into the side rail around the
        // panel's model and ✕ (`askOnRail`), so the bar keeps nothing the system would put there.
        if !askOnRail {
            // On the Duo the system moves this plain item into the rail in its own circle: ink there, not the editor's
            // ember tint, like every other screen's rail ✕ (as the Docs editor's).
            ToolbarItem(placement: .topBarLeading) {
                if sideRail {
                    closeButton(.sideRail).tint(SenkoColor.ink)
                } else {
                    closeButton(.bar).opensInWindow(ownsSurface: false, leave: {
                        // As Close; the window opens the project once this editor has let go of it.
                        model.close()
                        for _ in 0..<500 where model.open { try? await Task.sleep(for: .milliseconds(20)) }
                        return !model.open
                    }, route: {
                        model.projectID.map { .videos(projectId: $0, sharedMediaURL: nil) }
                    })
                }
            }
        }
        // Wide and landscape windows: one header line, as Photos', Close followed by the title, save state and detail.
        if inline {
            ToolbarItem(placement: .topBarLeading) { titleLine(inline: true).padding(.horizontal, 8) }
                .sharedBackgroundVisibility(.hidden)
        }
        // With the panel open on Duo's outer display they are in the side rail instead (railClose, railTools).
        if sideRail, !askOnRail {
            // iPhone Duo's outer display: a group, as the Docs editor's, which the system stacks in the side rail under
            // the clock (a single HStack item stays in the bar).
            ToolbarItemGroup(placement: .topBarTrailing) {
                ForEach(headerItems, id: \.self) { item in headerButton(item, wide: false) }
            }
        } else if !sideRail {
            // One item, one capsule: the buttons side by side with no gaps.
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 0) {
                    ForEach(headerItems, id: \.self) { item in headerButton(item, wide: wide) }
                }
                .padding(.horizontal, EditorHeaderRules.pillInset)
            }
        }
    }

    /// One trailing header button: a 44pt square, ember like the bar's other glyphs.
    @ViewBuilder private func headerButton(_ item: EditorHeaderItem, wide: Bool) -> some View {
        let box = EditorHeaderRules.button
        switch item {
        case .undo:
            Button { model.dismissSenkoUpdate(); model.undo() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Undo").accessibilityIdentifier("videos.undo").disabled(locked || !model.snapshot["canUndo"].flag)
        case .redo:
            Button { model.redo() } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Redo").accessibilityIdentifier("videos.redo").disabled(locked || !model.snapshot["canRedo"].flag)
        case .share:
            // Opening the menu changes nothing: playback keeps going until a format is chosen.
            Menu { shareMenu } label: {
                Image(systemName: "square.and.arrow.up").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Share").accessibilityIdentifier("videos.share").disabled(!model.canShare || model.selectedCommand != nil)
        case .more:
            Menu { actionsMenu } label: {
                Image(systemName: "ellipsis").frame(width: box, height: box).contentShape(Rectangle())
            }
            .accessibilityLabel("Video actions").accessibilityIdentifier("videos.more").disabled(locked || model.selectedCommand != nil)
        case .ask:
            askButton(wide: wide)
        }
    }

    /// Ask Senko in the header: the Senko mark on phones, an "Ask Senko" pill (ember on a 12 % ember capsule) on wide
    /// windows. It opens the panel about the selection (a title, a clip, the in/out range), as Photos'.
    /// While Senko works with the panel minimized, the ember ring turns around the mark.
    @ViewBuilder private func askButton(wide: Bool) -> some View {
        let open = { model.openAsk() }
        let working = model.askMinimized && model.askWorking
        if wide {
            Button(action: open) {
                HStack(spacing: SenkoSpace.s6) {
                    SenkoMark.scaledImage(base: .large, relativeTo: .body, upTo: .display).accessibilityHidden(true)
                        .askSenkoWorkingRing(working, inset: -5)
                    Text("Ask Senko").lineLimit(1)
                }
                .senkoType(.body, emphasis: true)
                .padding(.horizontal, SenkoSpace.s12)
                .frame(minHeight: EditorHeaderRules.button)
                .foregroundStyle(SenkoColor.ember)
                .background(SenkoColor.ember.opacity(SenkoOpacity.toneFill), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .disabled(!model.askEntryEnabled)
            .accessibilityAddTraits(model.askOpen ? .isSelected : [])
            .askSenkoWorkingValue(working)
            .accessibilityIdentifier("videos.ask")
        } else {
            let box = EditorHeaderRules.button
            Button(action: open) {
                SenkoMark.image(size: .large).askSenkoWorkingRing(working, inset: -7)
                    .frame(width: box, height: box).contentShape(Rectangle())
            }
            .foregroundStyle(SenkoColor.ember)
            .disabled(!model.askEntryEnabled)
            .accessibilityLabel("Ask Senko")
            .accessibilityAddTraits(model.askOpen ? .isSelected : [])
            .askSenkoWorkingValue(working)
            .accessibilityIdentifier("videos.ask")
        }
    }

    /// Where Ask Senko's panel sits (the panel resolves the same): the phone's sheet, or a side column in an expanded
    /// window, where the editor makes room for it. Every arrangement uses it (phase 4 plan, "Videos landscape"): a
    /// landscape phone gets the sheet, and its monitor leaves the collapsed sheet's height free.
    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: hasSideRail)
    }

    /// iPhone Duo's outer display with the panel open: the editor's bar and the panel's model and ✕ share the side rail
    /// as one column (`railClose`, the panel, `railTools`).
    private var hasSideRail: Bool { sideRailOverride ?? sideRail }

    private var askOnRail: Bool { model.askOpen && hasSideRail && askPlacement == .sheet }

    /// The side column's width while the panel is open there; 0 otherwise.
    private var askSideWidth: CGFloat {
        guard model.askOpen, case .side(let width) = askPlacement else { return 0 }
        return width
    }

    /// Ask Senko's chat panel while it is open (ids `videos.ask.*`): the phone's sheet over the tool strip, or the column
    /// beside the editor.
    @ViewBuilder private var askPanel: some View {
        if model.askOpen, let session = model.askSession, let host = model.askHost {
            // Close keeps the rail's first slot; model and Minimize go under it (Minimize, not a second ✕: the panel hides
            // and Senko keeps working; Ask brings it back).
            EditorChatPanel(session: session, state: host.state, idPrefix: "videos.ask", sideRail: sideRailOverride, railTopInset: askOnRail ? railStep : 0,
                            onOpenSettings: openAISettings, onMinimize: { model.minimizeAsk() }) {
                model.closeAsk()
            }
            .id(host.projectID)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// The phone's sheet lies over the tool strip and the context bar (compact and tabletop): they step aside under it,
    /// keeping their room.
    private func askCovers(_ mode: VideosLayoutMode) -> Bool {
        model.askOpen && askPlacement == .sheet && (mode == .compact || mode == .tabletop)
    }

    /// Landscape with the sheet open: how far the collapsed sheet reaches up over the workspace's foot, which the monitor
    /// column leaves free.
    private func askReserve(_ mode: VideosLayoutMode) -> CGFloat {
        guard model.askOpen, askPlacement == .sheet, mode == .landscape, let top = askCollapsedTop else { return 0 }
        return max(0, (workspaceBottom - top).rounded(.up))
    }

    /// How Close draws its ✕: the bar's glyph, ink in the Duo's side rail (as every screen's rail ✕), or the rail's circle
    /// while Ask Senko's panel shares the rail.
    private enum CloseLook { case bar, sideRail, circle }
    /// Close: usable while Ask Senko holds the editor (close() stops it, waits for its squash and the parked playhead,
    /// then closes). Always the ✕ icon, spoken "Close".
    private func closeButton(_ look: CloseLook) -> some View {
        Button { model.close() } label: {
            switch look {
            case .bar: SenkoJoinedClose { Image(systemName: "xmark") }
            case .sideRail: Image(systemName: "xmark").foregroundStyle(SenkoColor.ink)
            case .circle: SenkoCircleLabel(symbol: "xmark")
            }
        }
            .accessibilityLabel("Close").disabled(locked && !model.askHolding).accessibilityIdentifier("videos.editor.done")
    }

    /// iPhone Duo's outer display with Ask Senko's panel open: Close keeps the rail's first slot (the panel's model and ✕
    /// go under it); the header's Undo, Redo, Share and ⋯ follow (`railTools`).
    private var railClose: some View {
        closeButton(.circle).buttonStyle(.plain)
    }

    @ViewBuilder private var railTools: some View {
        Button { model.dismissSenkoUpdate(); model.undo() } label: { SenkoCircleLabel(symbol: "arrow.uturn.backward") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel("Undo").accessibilityIdentifier("videos.undo").disabled(locked || !model.snapshot["canUndo"].flag)
        Button { model.redo() } label: { SenkoCircleLabel(symbol: "arrow.uturn.forward") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel("Redo").accessibilityIdentifier("videos.redo").disabled(locked || !model.snapshot["canRedo"].flag)
        Menu { shareMenu } label: { SenkoCircleLabel(symbol: "square.and.arrow.up") }
            .menuStyle(.button).buttonStyle(.plain)
            .accessibilityLabel("Share").accessibilityIdentifier("videos.share").disabled(!model.canShare || model.selectedCommand != nil)
        Menu { actionsMenu } label: { SenkoCircleLabel(symbol: "ellipsis") }
            .menuStyle(.button).buttonStyle(.plain)
            .accessibilityLabel("Video actions").accessibilityIdentifier("videos.more").disabled(locked || model.selectedCommand != nil)
    }

    /// One rail item and the gap under it: the system's slot height plus 12 (WindowMetrics.sideRailSlot).
    private var railStep: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + 12
    }

    /// "Open AI Settings" (the panel's no-model route): the editor closes (Ask stops, the project saves) and Settings ›
    /// Providers opens, as Photos.
    private func openAISettings() {
        model.close()
        leave()
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    /// Every export format, then the project bundle. An empty sequence says why the video formats are unavailable.
    @ViewBuilder private var shareMenu: some View {
        let empty = model.snapshot["sequence"]["durationFrames"].int == 0
        Section {
            ForEach(model.shareFormats.filter(\.isVideo)) { format in
                Button(format.title, systemImage: format.symbol) { model.share(format) }
                    .disabled(!model.isShareAvailable(format)).accessibilityIdentifier(format.testID)
            }
        } header: {
            if empty { Text("Add a clip to export a video") }
        }
        Section {
            Button(VideoShareFormat.project.title, systemImage: VideoShareFormat.project.symbol) { model.share(.project) }
                .disabled(!model.isShareAvailable(.project)).accessibilityIdentifier(VideoShareFormat.project.testID)
        }
    }

    @ViewBuilder private var actionsMenu: some View {
        // The narrowest bars keep Redo here (EditorHeaderRules.redoMinWidth), as Photos does.
        if !headerItems.contains(.redo) {
            Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                .disabled(!model.snapshot["canRedo"].flag).accessibilityIdentifier("videos.menu.redo")
        }
        // Wide windows show History in the inspector instead.
        if model.layoutMode != .wide {
            Button("History", systemImage: "clock.arrow.circlepath") { history = true }.accessibilityIdentifier("videos.menu.history")
        }
        Button("Rename…", systemImage: "pencil") { renaming = true }.accessibilityIdentifier("videos.menu.rename")
        Button("Project settings…", systemImage: "gearshape") { choose("sequence.settings") }
            .disabled(!model.commands.contains { $0.id == "sequence.settings" }).accessibilityIdentifier("videos.menu.settings")
        Button("Audio mixer", systemImage: "slider.vertical.3") { choose("mixer.setStrip") }.accessibilityIdentifier("videos.menu.mixer")
        Button("Editing tools", systemImage: "wrench.and.screwdriver") { tools = true }.accessibilityIdentifier("videos.menu.tools")
        if !model.missingMedia.isEmpty {
            Button("Relink media (\(model.missingMedia.count))", systemImage: "exclamationmark.triangle") { tools = true }
                .accessibilityIdentifier("videos.menu.relink")
        }
        Divider()
        Button("Delete Video…", systemImage: "trash", role: .destructive) { deletingOpen = true }.accessibilityIdentifier("videos.menu.deleteVideo")
    }

    /// The title (tap to rename), the save state and `duration · W × H · fps`. In the bar (wide, landscape) one line sized
    /// to fit. Under the bar (compact) one line when everything fits whole; else the detail moves to a second line; a name
    /// too long even for that truncates in the middle.
    @ViewBuilder private func titleLine(inline: Bool) -> some View {
        if inline {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                titleButton(inline: true)
                saveStateLabel
                detailLabel
            }
            .fixedSize(horizontal: true, vertical: false)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleButton(inline: false, whole: true)
                    saveStateLabel
                    Spacer(minLength: 8)
                    detailLabel.fixedSize()
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        titleButton(inline: false).layoutPriority(1)
                        saveStateLabel
                        Spacer(minLength: 0)
                    }
                    detailLabel.padding(.bottom, 4)
                }
            }
        }
    }

    /// The project name and its pencil: tap to rename. `whole`: refuses to truncate (the one-line candidate).
    private func titleButton(inline: Bool, whole: Bool = false) -> some View {
        let title = model.projectTitle.isEmpty ? AppLocalized("Untitled Video") : model.projectTitle
        return Button { renaming = true } label: {
            HStack(spacing: 6) {
                Text(verbatim: title).senkoType(inline ? .headline : .title, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .lineLimit(1).truncationMode(.middle)
                    // In the bar the line is sized to fit, not squeezed: a long name stops at 280pt.
                    .frame(maxWidth: inline ? 280 : nil, alignment: .leading).fixedSize(horizontal: inline || whole, vertical: false)
                Image(systemName: "pencil").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(locked)
        .accessibilityLabel(Text(verbatim: title)).accessibilityHint("Rename Video")
        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("videos.editor.title")
    }

    /// Saved / Editing… / Not saved, in the secondary ink as Photos shows every state.
    private var saveStateLabel: some View {
        let state = model.saveState
        return Text(EditorHeaderRules.saveState(busy: state.busy, saved: state.saved, failed: state.failed)).senkoType(.footnote)
            .foregroundStyle(SenkoColor.secondary).lineLimit(1).fixedSize()
            .contentTransition(.opacity)
            .accessibilityIdentifier("videos.editor.saveState")
    }

    private var detailLabel: some View {
        Text(verbatim: model.titleDetail).senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.secondary)
            .lineLimit(1).truncationMode(.tail)
            .accessibilityIdentifier("videos.editor.detail")
    }

    // MARK: Workspace

    /// `wide`: tool column, then monitor and transport beside the media list (the inspector's slot), the timeline taking
    /// the rest of the height. `landscape`: monitor column, timeline, rail. `compact`: monitor, transport, timeline, tool
    /// strip (accessibility sizes scroll the whole column).
    /// Same views, same slots (the Images pattern): every arrangement but the large-text column places one monitor, one
    /// transport and one timeline panel in the same spot of one tree, and only the layouts around them change, so a
    /// fold, unfold or rotation keeps their identity (the timeline's zoom and scroll live on the model besides).
    private func workspace(_ mode: VideosLayoutMode, split: VideosLayout.TabletopSplit?, flatScrolls: Bool) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            if mode == .tabletop && flatScrolls, let split {
                // Large text or a short flat half on tabletop: the monitor keeps the upright half, the flat half scrolls
                // (its notices inline at its top, as the large-text column's), the context bar and the strip stay pinned.
                let top = geometry.frame(in: .named(Self.editorSpace)).minY
                VStack(spacing: 0) {
                    viewerPicture(height: max(0, split.upper - top - 12), split: true).padding(.horizontal, 12).padding(.top, 12)
                    ScrollView {
                        VStack(spacing: 12) {
                            VideosNotices(model: model, recording: false)
                            viewerBar(split: true)
                            timeline()
                        }.padding([.horizontal, .bottom], 12)
                    }.padding(.top, split.flatTop - split.upper).frame(maxHeight: .infinity)
                    if showsCompactBar { contextBar }
                    toolStrip
                }
            } else if mode == .compact && dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 12) {
                            VideosNotices(model: model, recording: false)
                            VStack(spacing: 0) {
                                viewerPicture(height: min(200, size.height * 0.3), split: false)
                                viewerBar(split: false)
                            }
                            timeline()
                        }.padding(12)
                    }.frame(maxHeight: .infinity)
                    if showsCompactBar { contextBar }
                    toolStrip
                }
            } else {
                let rail = mode == .wide || mode == .landscape
                let layout = rail ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    // Wide: the tools on the left (the inspector takes the right); landscape keeps its rail on the right.
                    if mode == .wide { toolRail(leading: true) }
                    GeometryReader { area in
                        // Tabletop: the crease's split in this area's space.
                        let top = area.frame(in: .named(Self.editorSpace)).minY
                        arrangement(mode, size: size, area: area.size,
                                    split: split.map { VideosLayout.TabletopSplit(upper: $0.upper - top, flatTop: $0.flatTop - top) })
                    }
                    // Tabletop: the upright half and the viewer bar keep their room; a flat half too short for the rest
                    // (a keyboard over it) runs on under the keyboard instead of over the preview.
                    .frame(minHeight: split.map { $0.flatTop - geometry.frame(in: .named(Self.editorSpace)).minY + VideosLayout.viewerBarHeight })
                    if mode == .landscape { toolRail(leading: false) }
                    // The selected clip's actions, above the strip (a phone's form sheet covers them: hidden meanwhile).
                    if !rail {
                        if showsCompactBar { contextBar }
                        toolStrip
                    }
                }
                .padding([.leading, .vertical], rail ? 12 : 0)
                .padding(.trailing, mode == .wide ? 12 : 0)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
    /// The monitor, transport and timeline panel of `mode`, in the area left by the rail or the strip (`area`; `size` is
    /// the whole workspace).
    private func arrangement(_ mode: VideosLayoutMode, size: CGSize, area: CGSize, split: VideosLayout.TabletopSplit?) -> some View {
        let wide = mode == .wide, landscape = mode == .landscape, tabletop = mode == .tabletop && split != nil
        let phone = mode == .compact || tabletop
        // Wide: the monitor column is the width less the tool column, the inspector and the gaps.
        let wideMonitor = VideosLayout.wideMonitorHeight(column: VideosLayout.wideMonitorColumn(width: size.width), height: size.height)
        // Landscape: never taller than a 16:9 frame of the column, so wide screens do not letterbox.
        let landscapeColumn = size.width * 0.42
        // Compact: the preview grows with the width, but leaves the timeline room for its header, ruler and two tracks
        // (VideosLayout.compactMonitorHeight, as Android). The context bar's 48 points count whether or not it shows, so
        // selecting a clip never moves the monitor or the timeline's top (only the panel's foot).
        let bar: CGFloat = showsCompactBar ? 0 : 48
        // Tabletop: the monitor fills the upright half, 12 below its top to 8 above the crease; the viewer bar starts 8
        // below the crease, on the flat half with the timeline panel, the context bar and the tool strip.
        let monitorHeight = wide ? wideMonitor
            : landscape ? VideosLayout.landscapeMonitorHeight(height: size.height, column: landscapeColumn, askReserve: askReserve(mode))
            : tabletop ? max(0, (split?.upper ?? 0) - 12)
            : VideosLayout.compactMonitorHeight(width: area.width, height: area.height - 8 - bar, textScale: textScale)
        let topHeight = VideosLayout.wideTopHeight(monitor: monitorHeight, height: size.height)
        let outer = landscape ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        let top = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(spacing: 0))
        return outer {
            top {
                // The viewer panel: the picture with its bar under it (tabletop parts them at the crease).
                VStack(spacing: tabletop ? 2 * VideosLayout.tabletopCreaseGap : 0) {
                    viewerPicture(height: monitorHeight, split: tabletop)
                    viewerBar(split: tabletop)
                }
                // Wide: the column takes what the tools and the inspector leave, however narrow (a folded Duo's outer
                // display leaves 18 points): the inspector and the timeline always keep their room.
                // A row taller than the monitor and transport (the inspector needs the height) centres them in it.
                .frame(minWidth: wide ? 0 : nil, maxWidth: wide ? .infinity : nil, maxHeight: wide ? .infinity : nil, alignment: wide ? .center : .top)
                // Clipped in wide only (one shape, so the monitor keeps its identity across modes).
                .clipShape(Rectangle().inset(by: wide ? 0 : -10_000))
                .frame(width: landscape ? landscapeColumn : nil)
                if wide {
                    VideoInspector(model: model, formOpen: formOpen) {
                        media(column: true).disabled(formOpen).allowsHitTesting(!formOpen)
                    } properties: { inspectorProperties }
                    .frame(width: VideosLayout.debugWideInspectorWidth)
                }
            }.frame(height: wide ? topHeight : nil, alignment: .top)
            // Wide and landscape put the clip's Split, Duplicate and Delete on the timeline's toolbar (the rest is in the
            // Clip list: Properties, or the rail's Clip); phones show the context bar above the tool strip instead.
            timelinePanel(wide: wide, clipActions: wide || landscape)
        }
        .padding(.horizontal, phone ? 12 : 0).padding(.top, tabletop ? 12 : mode == .compact ? 8 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    /// The editor area's coordinate space: tabletop's split is measured in it.
    private static let editorSpace = "videos.editor"
    private var showsCompactBar: Bool { model.selectedClip != .null && !formOpen }
    /// The context bar (VideoContextBar.swift): busy or recording disables it; a form beside it (iPad) does too.
    private var contextBar: some View {
        VideoContextBar(model: model, locked: formOpen) { id in choose(id) }
            .background(SenkoColor.surface)
            .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: 0.5) }
            .modifier(VideoAskCovered(covered: askCovers(model.layoutMode)))
    }
    private func monitor(height: CGFloat) -> some View { VideoMonitor(model: model, height: height) }
    /// The timeline on a raised panel that takes the rest of the height, so a short sequence doesn't leave the window
    /// half empty (iPad portrait, an unfolded fold).
    /// The timeline's toolbar starts at the panel's top; `clipActions`: it carries the selected clip's Split, Duplicate
    /// and Delete (wide and landscape, which show no context bar).
    private func timelinePanel(wide: Bool, clipActions: Bool) -> some View {
        VStack(spacing: 0) {
            // The toolbar stays at the panel's top; the tracks scroll under it (`scrollsTracks`).
            timeline(wide: wide, clipActions: clipActions, scrollsTracks: true).padding(.horizontal, 8)
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(SenkoColor.raised.opacity(0.45), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .accessibilityElement(children: .contain).accessibilityIdentifier("videos.timeline.panel")
    }
    /// The timeline. `wide`: its toolbar has the zoom slider; `clipActions`: the selected clip's Split, Duplicate and
    /// Delete (the context bar's, where no context bar shows them).
    private func timeline(wide: Bool = false, clipActions: Bool = false, scrollsTracks: Bool = false) -> some View {
        VideoTimeline(model: model, wide: wide, clipActions: clipActions, editsLocked: formOpen, addMedia: { show(.media) },
                      chooseClipAction: { action in
                          if let ref = model.selectedClipRef { model.performContextAction(action, ref, open: choose) }
                      }, scrollsTracks: scrollsTracks)
    }
    /// A form sheet is up. With a mask, points, a title or a transition on screen the editor behind it takes touches (the
    /// monitor, Undo, and the timeline's ruler and playhead head: scrubbing as on a phone, where the transport stays
    /// live); clip selection, trim, move, the transition chips, media and tools do not, so the form never loses its
    /// clip under it (iPad's form sheet leaves them in view).
    /// Editing tools count as a form: inline in wide they sit beside the timeline, which waits for them like any form.
    private var formOpen: Bool { model.formOpen }
    private var toolStrip: some View {
        ViewThatFits(in: .horizontal) {
            toolRow(fill: true)
            ScrollView(.horizontal, showsIndicators: false) { toolRow(fill: false) }
        }.padding(.horizontal, SenkoSpace.s8).padding(.vertical, SenkoSpace.s6)
            .frame(maxWidth: .infinity)
            .background(SenkoColor.surface)
            .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.hairline) }
            // Like system tab bars, the strip stops growing at the largest standard size;
            // a long press shows each tool in the large content viewer.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .contain).accessibilityLabel("Video tools").accessibilityIdentifier("videos.tools")
            // Disabled, not only untouchable, while a form is open: VoiceOver cannot activate them either.
            .disabled(locked || formOpen)
            .allowsHitTesting(!formOpen)
            .modifier(VideoAskCovered(covered: askCovers(model.layoutMode)))
    }
    /// `leading`: the wide tool column, inset from the window's edge (rounded all round); else landscape's rail, flush
    /// with the trailing edge.
    private func toolRail(leading: Bool) -> some View {
        let width = leading ? VideosLayout.wideToolColumn : VideosLayout.landscapeToolRail
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 4) { toolItems(fill: false, rail: true, wide: leading).frame(width: width - 8) }.padding(.vertical, 8).padding(.horizontal, 4)
        }.frame(width: width).frame(maxHeight: .infinity)
            .background(SenkoColor.surface, in: UnevenRoundedRectangle(topLeadingRadius: SenkoRadius.md, bottomLeadingRadius: SenkoRadius.md,
                                                                       bottomTrailingRadius: leading ? SenkoRadius.md : 0,
                                                                       topTrailingRadius: leading ? SenkoRadius.md : 0))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .contain).accessibilityLabel("Video tools").accessibilityIdentifier("videos.tools")
            // Disabled, not only untouchable, while a form is open: VoiceOver cannot activate them either.
            .disabled(locked || formOpen)
            .allowsHitTesting(!formOpen)
    }
    private func toolRow(fill: Bool) -> some View {
        HStack(spacing: 4) { toolItems(fill: fill) }
    }
    /// `wide`: the tool column beside the inspector, which has its own Media tab (no Media tool) and shows the clip in
    /// Properties (the Clip tool selects it).
    @ViewBuilder private func toolItems(fill: Bool, rail: Bool = false, wide: Bool = false) -> some View {
        let noClip = model.selectedClip == .null
        let command = model.selectedCommand?.id
        // Wide's 60-point column: 52-point tiles.
        let tile = wide && rail
        Group {
            if !wide {
                toolButton("Media", icon: "photo.on.rectangle", id: "media", fill: fill, rail: rail, tile: tile, selected: panel == .media) { panel = .media }
            }
            toolButton("Clip", icon: "slider.horizontal.3", id: "clip", fill: fill, rail: rail, tile: tile,
                       selected: wide ? model.inspectorTab == .properties && openForm == nil && !noClip : panel == .clip) { show(.clip) }.disabled(noClip)
            toolButton("Split (clip)", icon: "scissors", id: "split", fill: fill, rail: rail, tile: tile) { model.runEdit("sequence.addEdit") }.disabled(noClip)
            toolButton("Effects", icon: "camera.filters", id: "effects", fill: fill, rail: rail, tile: tile, selected: command == "effects.apply") { choose("effects.apply") }.disabled(noClip)
            toolButton("Audio", icon: "waveform", id: "audio", fill: fill, rail: rail, tile: tile, selected: command == "mixer.setStrip") { choose("mixer.setStrip") }
            toolButton("Tools", icon: "wrench.and.screwdriver", id: "tools", fill: fill, rail: rail, tile: tile, selected: tools) { tools = true }
        }
    }
    /// As the Photos tool strip: ink icon and label, ember with a 12 % ember fill when the tool is open, dimmed when
    /// unavailable.
    /// Strip labels never compress: a row whose labels don't fit whole is rejected and the strip scrolls instead. The
    /// 72pt landscape rail wraps a long label onto two lines (German "Werkzeuge"), shrinking it a little if it must.
    /// `tile`: wide's column, a 52-point tile (the label in the caption's smaller size), the open tool on `raised`.
    private func toolButton(_ title: LocalizedStringKey, icon: String, id: String, fill: Bool, rail: Bool = false, tile: Bool = false,
                            selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VideoToolTile(title: title, icon: icon, fill: fill, rail: rail, tile: tile, selected: selected)
        }.buttonStyle(.plain)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: icon) }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(model.selectedClip == .null && ["clip", "split", "effects"].contains(id) ? Text("Select a clip on the timeline first.") : Text(verbatim: ""))
            .accessibilityIdentifier("videos.tool.\(id)")
    }
    /// The viewer panel's picture: rounded at the top, and at the foot too when `split` (tabletop: the crease parts it
    /// from the bar). One shape type in every arrangement, so the monitor keeps its identity across modes.
    private func viewerPicture(height: CGFloat, split: Bool) -> some View {
        monitor(height: height).clipShape(Self.panelShape(top: true, split: split))
    }
    /// The viewer panel's bar (timecode, transport, length) on the panel's surface; it stacks at accessibility sizes.
    private func viewerBar(split: Bool) -> some View {
        VideoViewerBar(model: model, stacked: dynamicTypeSize.isAccessibilitySize)
            .background(SenkoColor.surface, in: Self.panelShape(top: false, split: split))
    }
    /// One half of the viewer panel's radius-12 shape: the outer corners round; the inner ones too when `split`.
    private static func panelShape(top: Bool, split: Bool) -> UnevenRoundedRectangle {
        let outer: CGFloat = 12, inner: CGFloat = split ? 12 : 0
        return UnevenRoundedRectangle(topLeadingRadius: top ? outer : inner, bottomLeadingRadius: top ? inner : outer,
                                      bottomTrailingRadius: top ? inner : outer, topTrailingRadius: top ? outer : inner)
    }
}

/// The phone's tool strip and context bar under Ask Senko's sheet: hidden but keeping their room (the monitor and the
/// timeline don't move), and out of reach of touches and VoiceOver.
private struct VideoAskCovered: ViewModifier {
    let covered: Bool
    func body(content: Content) -> some View {
        content.opacity(covered ? 0 : 1).allowsHitTesting(!covered).accessibilityHidden(covered)
    }
}

/// A tool's face on the strip and rail: ink, ember only for the selected tool (`VideosChrome.toolTint`), with a tone fill
/// (`raised` on wide's tiles) when open, dimmed when unavailable.
private struct VideoToolTile: View {
    let title: LocalizedStringKey
    let icon: String
    let fill: Bool
    let rail: Bool
    let tile: Bool
    let selected: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        VStack(spacing: tile ? SenkoSpace.s2 : SenkoSpace.s4) {
            Image(systemName: icon).senkoIcon(SenkoIconSize.control).frame(height: 22)
            if tile {
                Text(title).senkoType(.micro).lineLimit(2).multilineTextAlignment(.center).senkoFit(.strong)
            } else if rail {
                Text(title).senkoType(.caption).lineLimit(2).multilineTextAlignment(.center).senkoFit(.moderate)
            } else {
                Text(title).senkoType(.caption).lineLimit(1).fixedSize()
            }
        }
            .foregroundStyle(VideosChrome.toolTint(selected: selected, enabled: enabled))
            .frame(minWidth: tile ? VideosLayout.wideToolTile : 56, maxWidth: fill ? .infinity : tile ? VideosLayout.wideToolTile : nil,
                   minHeight: tile ? VideosLayout.wideToolTile : 52)
            .padding(.horizontal, fill || tile ? 0 : SenkoSpace.s4)
            .background(selected ? (tile ? SenkoColor.raised : SenkoColor.ember.opacity(SenkoOpacity.toneFill)) : .clear,
                        in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
    }
}
