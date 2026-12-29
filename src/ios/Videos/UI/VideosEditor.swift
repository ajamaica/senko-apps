import SwiftUI
import UIKit
import PhotosUI

/// The open project in the studio app shell (docs/design/senko-style.md, "Studio app shell"): the monitor, the viewer's bar,
/// the timeline and the inspector in the shell's slots, in the form `VideosShellLayout` picks. What the shell's bar, menu and
/// tools hold is in VideosShell.swift, the sheets, pickers and lists in VideosEditorSheets.swift, the passing notices in
/// VideosNotices.swift.
struct VideosEditor: View {
    let model: VideosModel
    /// Tests: the Duo side rail as given instead of the window's.
    var sideRailOverride: Bool? = nil
    /// Leaves Videos (the "Open AI Settings" route).
    let leave: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var importing = false
    @State var importingAudio = false
    /// The Project menu › History's sheet (compact, landscape and tabletop; wide shows History in its inspector).
    @State var history = false
    @State var photos = false
    @State var photo: PhotosPickerItem?
    @State var relinkItem: Int64?
    @State var forceReplacement = false
    @State var importingTimeline = false
    @State var pendingImport: VideoImport?
    @State var deletingOpen = false
    /// The sheet on screen, or the last one that was: what its closing closes.
    @State var sheetUp: VideoSheet?
    /// The shell's menu is out of the way of what the editor presents (`wantsToPresent`).
    @State var menuGone = false
    /// A picker or an alert is over the editor, or on its way out (`wantedSheet`).
    @State var othersUp = false
    @State var host = ShellHost()
    /// Counts the times the shell's menu has gone, whose name field may have had the keys.
    @State private var menusClosed = 0
    @Environment(\.windowSize) private var windowSize
    /// iPhone Duo's outer display, where the shell's buttons and Ask Senko's share the side rail.
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// The forms' sheet's height: the eyedropper lowers them to medium so the monitor shows above.
    @State var formDetent: PresentationDetent = .large
    /// Tabletop: the sheets' height, at most the flat half (`VideosLayout.tabletopSheetHeight`); nil in the other modes.
    @State var tabletopSheetHeight: CGFloat?
    /// The caption's Dynamic Type scale: the compact monitor leaves the timeline room at the current text size.
    @ScaledMetric(relativeTo: .caption) private var textScale: CGFloat = 1
    /// The hinge (foldable iPhone): half-open with the inner display in landscape lays the editor out on the fold.
    @State private var hinge: HingePosture = .unavailable
    /// Where the shell sits in its window (whole points), measured off the body: with the hinge and the window size it
    /// places the crease.
    @State private var areaOrigin: CGPoint = .zero
    /// Where Ask Senko's collapsed sheet's top rests (EditorChatCollapsedTopKey) and where the shell ends (both global):
    /// landscape's stage leaves the room between them free, so the transport stays above the sheet.
    @State private var askCollapsedTop: CGFloat?
    @State private var shellBottom: CGFloat = 0

    var body: some View {
        presentations(editor)
            .alert("Video could not be updated", isPresented: Binding(get: { menuGone && model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("OK") { model.error = nil }
            } message: { Text(model.error ?? "") }
    }
    var locked: Bool { model.editsRefused }
    /// A form is open, Editing tools included. In wide it sits beside the timeline, whose clip selection, trim, move and
    /// transition chips wait for it, as media does, so the form never loses its clip under it.
    private var formOpen: Bool { model.formOpen }
    /// Changes whenever the key host may have lost the keys: a form, sheet, menu or alert closed, typing ended, a new layout.
    private var keyReclaim: Int {
        ([model.formOpen, model.titleEditing == nil, history, model.openPanel == nil, menusClosed, deletingOpen, model.sharing == nil,
          scenePhase == .active, model.error == nil, model.layoutMode, model.askOpen] as [AnyHashable]).hashValue
    }
    private var wantsToPresent: Bool { wantedSheet != nil || deletingOpen || model.error != nil }

    private var editor: some View {
        // The shell, with Ask Senko's panel over it (phone sheet) or beside it (side column, the shell moved over).
        ZStack {
            GeometryReader { geometry in
                #if DEBUG
                // The seam stands in for a keyboard only while no real one is up (they would add up).
                let fakeKeyboard = geometry.safeAreaInsets.bottom > VideosLayout.keyboardInset ? 0 : VideosChrome.debugKeyboardHeight ?? 0
                #else
                let fakeKeyboard: CGFloat = 0
                #endif
                let layout = layout(in: geometry, fakeKeyboard: fakeKeyboard)
                shell(layout)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY.rounded() } action: { shellBottom = $0 }
                    #if DEBUG
                    // The keyboard seam: the shell loses that height, as under a real keyboard.
                    .padding(.bottom, fakeKeyboard)
                    .overlay(alignment: .bottomTrailing) { if VideoTimelineStateProbe.enabled { VideoTimelineStateProbe(model: model) } }
                    #endif
                    .onChange(of: layout.mode, initial: true) { _, value in model.layoutMode = value }
                    .onChange(of: layout.sheetHeight, initial: true) { _, value in tabletopSheetHeight = value }
                    .onHingePostureChange { hinge = $0 }
                    .onGeometryChange(for: CGPoint.self) { proxy in
                        let origin = proxy.frame(in: .global).origin
                        return CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
                    } action: { areaOrigin = $0 }
            }
            // Ask Senko's panel rides up on its own keyboard: nothing under it moves.
            .ignoresSafeArea(.keyboard, edges: model.askOpen ? .bottom : [])
            .padding(.trailing, askSideWidth)
            askPanel
        }
        #if DEBUG
        // Over Ask Senko's sheet, which fills the screen while it is typed in.
        .overlay(alignment: .topTrailing) { debugToggles.padding(.top, ShellMetrics.bar).padding(.trailing, askSideWidth) }
        #endif
        .onPreferenceChange(EditorChatCollapsedTopKey.self) { askCollapsedTop = $0 }
        .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: model.askOpen)
        // The hardware keyboard's host (VideoKeyCommands.swift): behind every arrangement, so a mode change keeps it.
        .background { VideoKeyCommandHost(model: model, reclaim: keyReclaim).frame(width: 1, height: 1).accessibilityHidden(true) }
        // The shell's bar shows the name; the screen keeps its title for VoiceOver and presentation.
        .navigationTitle(model.projectTitle)
        .tracksSideRail($sideRail)
        .alert("Delete Video?", isPresented: Binding(get: { menuGone && deletingOpen && !shareUp }, set: { if !$0 { deletingOpen = false } })) {
            Button("Delete", role: .destructive) { model.deleteOpenProject() }.disabled(model.busy)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(model.projectTitle)” and its imported media will be deleted. This can't be undone.")
        }
    }

    // MARK: The shell

    /// The form for the box the shell gets, from the crease across the window (tabletop) and the keyboard over it. Its height
    /// counts an on-screen keyboard back in, so typing never flips it.
    private func layout(in geometry: GeometryProxy, fakeKeyboard: CGFloat) -> VideosShellLayout {
        let size = CGSize(width: geometry.size.width, height: geometry.size.height - fakeKeyboard)
        let keyboard = VideosLayout.keyboardHeight(bottomInset: geometry.safeAreaInsets.bottom, debug: fakeKeyboard)
        // The bar is above what the crease has to leave room for.
        let bar = ShellMetrics.bar
        let crease = VideosLayout.crease(posture: hinge, windowSize: windowSize.orKeyWindowSize,
                                         frameInWindow: CGRect(x: areaOrigin.x, y: areaOrigin.y + bar, width: size.width,
                                                               height: VideosLayout.layoutHeight(visible: size.height, keyboard: keyboard) - bar))
        #if DEBUG
        let forceCompact = model.debugForceCompact
        #else
        let forceCompact = false
        #endif
        return VideosShellLayout(size: size, keyboard: keyboard, crease: crease.map { $0 + bar },
                                 accessibility: dynamicTypeSize.isAccessibilitySize, textScale: textScale,
                                 minWidth: VideosLayout.debugWideMinWidth, forceCompact: forceCompact)
    }

    /// The same views in the same slots in every form: only their places change, so a fold keeps the monitor (and what it
    /// plays) and the timeline.
    private func shell(_ layout: VideosShellLayout) -> some View {
        let wide = layout.mode == .wide
        let actions = VideosShellActions(show: model.show, choose: model.choose, history: {
            // A step taken back could take the form's clip with it.
            model.closeForms()
            history = true
        }, delete: { deletingOpen = true })
        let panel = model.shellPanel
        // Over the panel the viewer's bar has its place under the picture, but for the keyboard, which needs its room.
        let barInStage = panel == nil ? !layout.scrolls : !layout.keyboardUp
        var commands = model.shellCommands
        commands.close = { Task { await leaveProject() } }
        return StudioShell(document: model.shellDocument, commands: commands, menu: model.shellMenu(actions), ids: .videos,
                           form: layout.form, tools: model.shellTools(column: false, actions), columnTools: model.shellTools(column: true, actions),
                           toolsLabel: "Video tools", toolsID: "videos.tools", panel: panel,
                           stripCovered: askCovers(layout), keyboardUp: layout.keyboardUp, wide: layout.wide(typingInInspector: typingInInspector), openInWindow: newWindow,
                           sideRailOverride: sideRailOverride) {
            // A voice-over recording lasts, so it takes its own room, clear of the bar's line; the passing notices float over
            // the monitor.
            if model.recordingSince != nil {
                VideosNotices(model: model, notices: false).padding(.top, SenkoSpace.s8)
            }
        } stage: {
            monitor(layout)
        } stageBar: {
            if barInStage { viewerBar.padding(.bottom, askReserve(layout)) }
        } workspace: {
            if layout.scrolls {
                ScrollView {
                    VStack(spacing: SenkoSpace.s12) {
                        VideosNotices(model: model, recording: false)
                        if !barInStage { viewerBar }
                        timeline().padding(.horizontal, SenkoSpace.s12)
                    }.padding(.bottom, SenkoSpace.s12)
                }
            } else {
                timelinePanel(layout.mode)
            }
        } contextBar: {
            // Wide and landscape put the clip's Split, Duplicate and Delete on the timeline's toolbar (the rest is in the Clip
            // list: Properties, or the rail's Clip).
            if !wide, layout.mode != .landscape, model.selectedClipRef != nil {
                SenkoStageBar {
                    if let row = model.trimRow { VideoTrimBar(model: model, row: row) } else { VideoContextBar(model: model) { id in model.choose(id) } }
                }
                    .modifier(VideoAskCovered(covered: askCovers(layout)))
            }
        } panelAccessory: {
            EmptyView()
        } panelBody: {
            if panel != nil { forms(.inPlace) }
        } columnFoot: {
            EmptyView()
        } leadingPane: {
            EmptyView()
        } inspector: {
            if wide {
                VideoInspector(model: model, formOpen: formOpen) {
                    media(column: true).disabled(formOpen).allowsHitTesting(!formOpen)
                } properties: { inspectorProperties }
            }
        }
    }

    /// A setting in the inspector has the keyboard (a title is typed on the picture beside it).
    private var typingInInspector: Bool {
        model.formOpen && model.formPlacement == .inspector && model.inspectorTab == .properties && model.titleEditing?.inline != true
    }

    private func monitor(_ layout: VideosShellLayout) -> some View {
        VideoMonitor(model: model)
            .frame(maxHeight: layout.monitorMax)
            // The passing notices, over the picture so the layout never jumps; at the scroller's top where it scrolls.
            .overlay(alignment: .top) {
                if !layout.scrolls { VideosNoticeCard(model: model).padding(.top, SenkoSpace.s8) }
            }
            .modifier(ShellPanelGate(wanted: wantsToPresent, open: $menuGone))
            .modifier(VideosAfterMenu { menusClosed += 1 })
    }

    /// The viewer's bar (timecode, transport, length); it stacks at accessibility sizes.
    private var viewerBar: some View {
        SenkoStageBar { VideoViewerBar(model: model, stacked: dynamicTypeSize.isAccessibilitySize) }
    }

    /// The timeline: its toolbar stays at the top, the tracks scroll under it.
    private func timelinePanel(_ mode: VideosLayoutMode) -> some View {
        timeline(wide: mode == .wide, clipActions: mode == .wide || mode == .landscape, scrollsTracks: true)
            .padding(.horizontal, SenkoSpace.s8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Down to the screen's bottom edge, never under the side rail, whose touches it would take.
            .background(SenkoColor.raised.opacity(0.45), ignoresSafeAreaEdges: .bottom)
            .accessibilityElement(children: .contain).accessibilityIdentifier("videos.timeline.panel")
    }
    /// `wide`: its toolbar has "+ Media" (the other forms have the Media tool) and the zoom slider; `clipActions`: the
    /// selected clip's Split, Duplicate and Delete (the context bar's, where no context bar shows them).
    private func timeline(wide: Bool = false, clipActions: Bool = false, scrollsTracks: Bool = false) -> some View {
        VideoTimeline(model: model, wide: wide, clipActions: clipActions, editsLocked: formOpen, addMedia: { model.show(.media) },
                      chooseClipAction: { action in
                          if let ref = model.selectedClipRef { model.performContextAction(action, ref, open: model.choose) }
                      }, scrollsTracks: scrollsTracks)
    }

    private var newWindow: ShellWindow {
        ShellWindow(route: { model.projectID.map { .videos(projectId: $0, sharedMediaURL: nil) } }, leave: leaveProject)
    }

    /// The model's `leave`. When the project stays open to share a file, History doesn't stay over it.
    @discardableResult private func leaveProject() async -> Bool {
        let left = await model.leave()
        if !left, model.sharing != nil { history = false }
        return left
    }

    // MARK: Ask Senko

    /// Where Ask Senko's panel sits (the panel resolves the same): the phone's sheet, or a side column in an expanded
    /// window, where the editor makes room for it. Every arrangement uses it (phase 4 plan, "Videos landscape"): a
    /// landscape phone gets the sheet, and its stage leaves the collapsed sheet's height free.
    private var askPlacement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: hasSideRail)
    }

    private var hasSideRail: Bool { sideRailOverride ?? sideRail }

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
            EditorChatPanel(session: session, state: host.state, idPrefix: "videos.ask", sideRail: sideRailOverride, railTopInset: askRailTop,
                            onOpenSettings: openAISettings, onMinimize: { model.minimizeAsk() }) {
                model.closeAsk()
            }
            .id(host.projectID)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Under the shell's ✕, which keeps the rail's first slot.
    private var askRailTop: CGFloat {
        let wide = model.layoutMode == .wide || model.layoutMode == .landscape
        return ShellRail.askPanelTopInset(layout: StudioShellRules.top(form: wide ? .wide : .compact, hasSideRail: hasSideRail))
    }

    /// The phone's sheet lies over the tool strip and the context bar (compact and tabletop): they step aside under it,
    /// keeping their room.
    private func askCovers(_ layout: VideosShellLayout) -> Bool {
        model.askOpen && askPlacement == .sheet && (layout.mode == .compact || layout.mode == .tabletop)
    }

    /// Landscape with the sheet open: how far the collapsed sheet reaches up over the shell's foot, which the transport
    /// stays above.
    private func askReserve(_ layout: VideosShellLayout) -> CGFloat {
        guard model.askOpen, askPlacement == .sheet, layout.mode == .landscape, let top = askCollapsedTop else { return 0 }
        return min(max(0, (shellBottom - top).rounded(.up)), layout.askReserveMax)
    }

    /// "Open AI Settings" (the panel's no-model route): the editor closes (Ask stops, the project saves) and Settings ›
    /// Providers opens, as Photos.
    private func openAISettings() {
        Task {
            guard await leaveProject() else { return }
            leave()
            try? await Task.sleep(for: .milliseconds(500))
            await UIApplication.shared.open(EditorChatSettings.url)
        }
    }

    #if DEBUG
    private var debugToggles: some View {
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
}

/// The context bar under Ask Senko's sheet: hidden but keeping its room (the monitor and the timeline don't move), and out
/// of reach of touches and VoiceOver, as the shell's strip.
private struct VideoAskCovered: ViewModifier {
    let covered: Bool
    func body(content: Content) -> some View {
        content.opacity(covered ? 0 : 1).allowsHitTesting(!covered).accessibilityHidden(covered)
    }
}

/// Runs `closed` when the shell's menu has gone.
private struct VideosAfterMenu: ViewModifier {
    let closed: () -> Void
    @Environment(\.shellMenuUp) private var menuUp

    func body(content: Content) -> some View {
        content.onChange(of: menuUp) { _, up in if !up { closed() } }
    }
}
