import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhotosUI

extension EnvironmentValues {
    @Entry var showVideos: @MainActor @Sendable () -> Void = {}
}

/// Lives at the window root so changing the Home layout cannot close an editor. A document chat's video project
/// (`DeepLinkCoordinator.requestVideoProject`) goes to one window, the one that claims it: its Videos shows and gets the
/// project in its inbox; no other window's editor sees it. Home opens the project list; a project asked for by itself (a
/// document chat's, a shared video's) opens straight in its editor, or in the list when that is already up.
struct VideosPresenter: ViewModifier {
    private enum Screen: String, Identifiable {
        case library, project
        var id: String { rawValue }
    }
    @ObservedObject private var links = DeepLinkCoordinator.shared
    @Environment(\.senkoWindow) private var window
    @Environment(\.openWindow) private var openWindow
    @State private var screen: Screen?
    @State private var inbox: UUID?
    /// A video shared with "Open in Senko" that this window took.
    @State private var sharedMedia: URL?
    /// Nothing presents while App Lock is on (R5b).
    @State private var gate = OfficePresentationGate()
    func body(content: Content) -> some View {
        content.environment(\.showVideos) {
            #if targetEnvironment(macCatalyst)
            gate.run("videos") { openWindow(value: SenkoAppWindowRoute.videos(projectId: nil, sharedMediaURL: nil)) }
            #else
            gate.run("videos") { if screen == nil { screen = .library } }
            #endif
        }
            .onReceive(links.$pendingVideoProject) { id in
                guard let id, links.claim(.videoProject, for: window) else { return }
                gate.run("videos") {
                    #if targetEnvironment(macCatalyst)
                    openWindow(value: SenkoAppWindowRoute.videos(projectId: id, sharedMediaURL: nil))
                    #else
                    inbox = id
                    if screen == nil { screen = .project }
                    #endif
                }
            }
            .onReceive(links.$pendingVideoMedia) { url in
                guard let url, window?.isTarget(origin: nil) ?? true else { return }
                // After this emission: @Published stores the new value once its subscribers have run.
                Task { @MainActor in if links.pendingVideoMedia == url { links.pendingVideoMedia = nil } }
                gate.run("videos") {
                    #if targetEnvironment(macCatalyst)
                    openWindow(value: SenkoAppWindowRoute.videos(projectId: nil, sharedMediaURL: url))
                    #else
                    sharedMedia = url
                    if screen == nil { screen = .project }
                    #endif
                }
            }
            .background {
                Color.clear.fullScreenCover(item: $screen, onDismiss: { links.pendingVideoProject = nil; inbox = nil; sharedMedia = nil }) { screen in
                    switch screen {
                    case .library: VideosScreen(inbox: $inbox, sharedMedia: $sharedMedia)
                    case .project: VideosScreen(inbox: $inbox, sharedMedia: $sharedMedia) { self.screen = nil }
                    }
                }
            }
            .releasesHeldPresentations(gate)
    }
}

struct VideosScreen: View {
    /// Production's Videos | Images | Terminal switch, shown above the project list (not over the editor).
    let switcher: AnyView?
    /// A document chat's project this window claimed (VideosPresenter): the model opens it with Ask Senko's panel.
    /// Production's hosted screen has none, so a chat-list tap never touches its editor.
    @Binding private var inbox: UUID?
    /// `model`: an editor already open (the hosted view tests); nil makes the screen's own.
    /// A video another app shared ("Open in Senko"): the model makes a project from it.
    @Binding private var sharedMedia: URL?
    /// Tests: the Duo side rail as given instead of the window's, for Ask's placement.
    private let sideRailOverride: Bool?
    /// Only the project asked for (`inbox`, `sharedMedia`), with no project list around it: called once it has closed, or
    /// couldn't open. Nil shows the list.
    private let onProjectClosed: (() -> Void)?
    init(switcher: AnyView? = nil, inbox: Binding<UUID?> = .constant(nil), sharedMedia: Binding<URL?> = .constant(nil),
         model: VideosModel? = nil, sideRailOverride: Bool? = nil, onProjectClosed: (() -> Void)? = nil) {
        self.switcher = switcher
        self.onProjectClosed = onProjectClosed
        self.sideRailOverride = sideRailOverride
        _inbox = inbox
        _sharedMedia = sharedMedia
        _model = State(initialValue: model ?? VideosModel())
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: VideosModel
    /// The model has been given a project to open.
    @State private var asked = false
    /// Lets go of Ask Senko's host when the screen goes away without Done (it holds the editor strongly).
    @State private var askTeardown = VideosAskTeardown()
    @State private var creating = false
    @State private var importing = false
    @State private var importingAudio = false
    @State private var importingProject = false
    /// Editing tools are open (on the model: opening and closing them is a form change, `VideosModel.formChanged`).
    private var tools: Bool {
        get { model.toolsOpen }
        nonmutating set { model.toolsOpen = newValue }
    }
    /// ⋯ › History's sheet (compact, landscape and tabletop; wide shows History in its inspector).
    @State private var history = false
    @State private var panel: VideoPanel?
    /// The open form's unsaved values, so a layout change moving it between its sheet and the inspector keeps them.
    @State private var drafts = VideoFormDrafts()
    @State private var name = ""
    @State private var preset = "landscape"
    @State private var fps: Int64 = 30
    @State private var photos = false
    @State private var photo: PhotosPickerItem?
    @State private var relinkItem: Int64?
    @State private var forceReplacement = false
    @State private var importingTimeline = false
    @State private var pendingImport: VideoImport?
    @State private var deleting: VideoProject?
    @State private var renaming = false
    @State private var deletingOpen = false
    @Environment(\.windowSize) private var windowSize
    /// The editor's leading and trailing safe-area insets: the header lays out inside them (EditorHeaderRules.headerWidth).
    @State private var headerInsets: [CGFloat] = [0, 0]
    /// iPhone Duo's outer display: the header's buttons stack in the side rail, as the Docs editor's (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// The command and tools sheets' height: the eyedropper lowers them to medium so the monitor shows above.
    @State private var formDetent: PresentationDetent = .large
    /// Tabletop: the sheets' height, at most the flat half (`VideosLayout.tabletopSheetHeight`); nil in the other modes.
    @State private var tabletopSheetHeight: CGFloat?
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
    #if DEBUG
    /// `-videosUITestResizeToggle YES`: `videos.debug.resize` lays the editor out at most 400 points tall and back (a
    /// window resize without a relaunch: compact ↔ landscape on a phone), so a UI test can change the mode mid-edit.
    @State private var debugShortWindow = false
    #endif
    var body: some View {
        ZStack {
            NavigationStack {
                Group { if model.open { editor } else if onProjectClosed != nil { opening } else { library } }
                    .navigationBarTitleDisplayMode(.inline)
                    .background(SenkoColor.paper)
            }
            // A fresh bar per mode: switching in place kept the list's large-title height over the editor's title row.
            // Inside the ZStack, so the screen's own task and lifecycle modifiers keep their identity.
            .id(model.open)
        }
        #if DEBUG
        .frame(maxWidth: VideosChrome.debugEditorWidth ?? .infinity,
               maxHeight: debugShortWindow ? 400 : VideosChrome.debugEditorHeight ?? .infinity, alignment: .top)
        #endif
        .tint(SenkoColor.ember)
        .task { model.refresh() }
        .sheet(item: presentedSheet, onDismiss: presentPendingImport) { sheet in
            switch sheet {
            case .tools: editingTools.modifier(VideoFormSheet(model: model, detent: $formDetent, cap: tabletopSheetHeight)).modifier(formDrafts)
            case .command(let command): VideoCommandForm(command: command, model: model)
                .modifier(VideoFormSheet(model: model, detent: $formDetent, cap: tabletopSheetHeight)).modifier(formDrafts)
            case .history: VideoHistorySheet(model: model, cap: tabletopSheetHeight)
            case .share(let url): EditorActivityView(url: url) { model.sharing = nil }
                .presentationDetents([.medium, .large]).ignoresSafeArea()
            case .panel(let panel):
                VStack(spacing: 0) {
                    EditorPanelHeader(symbol: panel == .media ? "photo.on.rectangle" : "slider.horizontal.3", title: panel == .media ? "Media" : "Clip",
                                      closable: true, closeID: "videos.panel.close") { self.panel = nil }
                        .accessibilityElement(children: .contain).accessibilityIdentifier("videos.panel.header")
                    if panel == .media { media(column: false) } else { inspector }
                }
                .background(SenkoColor.paper)
                .presentationDetents(tabletopSheetHeight.map { [.height($0)] } ?? (dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large]))
                .presentationDragIndicator(.visible)
            }
        }
        .background {
            Color.clear.fileImporter(isPresented: $importing, allowedContentTypes: importingTimeline ? [.data] : importingAudio ? [.audio] : [.movie, .audio, .image]) { result in
                switch result { case .success(let url): model.importMedia(url, relink: relinkItem, force: forceReplacement, interchange: importingTimeline); case .failure(let error): model.error = error.localizedDescription }
                relinkItem = nil; importingTimeline = false; importingAudio = false
            }
            Color.clear.photosPicker(isPresented: $photos, selection: $photo, matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
            Color.clear.fileImporter(isPresented: $importingProject, allowedContentTypes: [.zip]) { result in
                switch result { case .success(let url): model.importProject(url); case .failure(let error): model.error = error.localizedDescription }
            }
        }
        .onChange(of: photo) { _, item in if let item { photo = nil; model.importPhoto(item) } }
        // Entering wide moves what is up into the inspector: History becomes its tab, a form or the tools Properties, a
        // panel its tab (the History sheet and the panel close: leaving wide later never brings back a stale one).
        // Leaving wide keeps the tab; a form and the tools go back to their sheet with their values.
        .onChange(of: model.layoutMode) { old, new in
            guard new == .wide, old != .wide else { return }
            model.inspectorTab = VideoInspectorRules.tabEnteringWide(current: model.inspectorTab, history: history,
                                                                      form: model.selectedCommand != nil || tools, panel: panel)
            history = false; panel = nil
        }
        // A new form starts with fresh drafts; in wide, opening a form or the tools shows Properties.
        .onChange(of: openForm) { _, form in
            drafts.open(form)
            if form != nil, model.layoutMode == .wide { model.inspectorTab = .properties }
        }
        .alert("Video could not be updated", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .interactiveDismissDisabled(model.open || model.busy || model.recordingSince != nil)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, model.recordingSince != nil { model.stopRecording() }
            // Ask Senko stops and squashes what it did into one saved step (the app may be locked or ended next), under a
            // background-task assertion so iOS gives it time to finish.
            if phase == .background {
                let assertion = EditorBackgroundAssertion()
                Task {
                    await model.enteredBackground()
                    assertion.end()
                }
            }
            if phase != .active { model.pausePlayback() }
        }
        .onAppear { askTeardown.model = model }
        // A document chat tapped in the chat list, claimed by this window: its project opens (another one closes first),
        // then its panel (VideosModel.openFromChat).
        .onChange(of: inbox, initial: true) { _, id in
            guard let id else { return }
            inbox = nil
            asked = true
            model.openFromChat(id)
        }
        .onChange(of: sharedMedia, initial: true) { _, url in
            guard let url else { return }
            sharedMedia = nil
            asked = true
            model.createFromShared(url)
        }
        .onChange(of: projectGone) { _, gone in if gone { onProjectClosed?() } }
        .onDisappear { model.discardRecording(); model.pausePlayback() }
        .accessibilityIdentifier("videos.screen")
        #if DEBUG
        // `-videosUITestOpen media|clip|history|ask`: that panel, History or Ask Senko's panel (screenshots; tabletop on the Duo's outer display
        // folds ⋯ into the system column).
        .task(id: model.open) {
            guard let form = UserDefaults.standard.string(forKey: "videosUITestOpen") else { return }
            try? await Task.sleep(for: .seconds(1))
            switch form {
            case "media" where model.open: show(.media)
            case "clip" where model.open: show(.clip)
            case "history" where model.open: history = true
            case "ask" where model.open:
                // The panel opens once the project's id is known (the open's update reads it).
                for _ in 0..<100 where model.projectID == nil { try? await Task.sleep(for: .milliseconds(100)) }
                model.openAsk()
            default: break
            }
        }
        #endif
    }
    /// The project asked for by itself is closed, or didn't open (and its error was read), and no other is on its way.
    private var projectGone: Bool {
        onProjectClosed != nil && asked && !model.open && !model.opening && model.error == nil && inbox == nil && sharedMedia == nil
    }
    /// The project asked for by itself on its way (nothing once it has closed: the screen is leaving).
    private var opening: some View {
        Color.clear
            .overlay { if model.opening, model.error == nil { SenkoSpinner() } }
            .safeAreaInset(edge: .bottom, spacing: 0) { banners.padding(.top, 8).background(SenkoColor.paper) }
    }
    /// The project list: Office's inline title, an X that closes Videos, and one + menu (new first, then the import).
    private var libraryChrome: some View {
        projectList
            .safeAreaInset(edge: .top, spacing: 0) { if let switcher { switcher } }
            .safeAreaInset(edge: .bottom, spacing: 0) { banners.padding(.top, 8).background(SenkoColor.paper) }
            .senkoNavigationTitle(Text("Videos"))
            .toolbar {
                // Both move to iPhone Duo's side rail while it shows (see `sideRailActions`).
                ToolbarItem(placement: .cancellationAction) {
                    if !sideRail && !isStandaloneWindow { libraryClose.opensInWindow(.production) }
                }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    if !sideRail { libraryAdd }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) { libraryClose.buttonStyle(.plain); libraryAdd }
            .tracksSideRail($sideRail)
    }
    private var libraryClose: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .accessibilityLabel("Close").accessibilityIdentifier("videos.close")
            .disabled(model.busy || model.recordingSince != nil)
    }
    private var libraryAdd: some View {
        Menu {
            Button("New Video", systemImage: "film") { creating = true }.accessibilityIdentifier("videos.add.new")
            Divider()
            Button("Import Project…", systemImage: "square.and.arrow.down") { importingProject = true }.accessibilityIdentifier("videos.add.import")
        } label: { SenkoCircleLabel(symbol: "plus") }
            .accessibilityLabel("New or Import").accessibilityIdentifier("videos.add")
            .disabled(model.busy)
    }
    private enum VideoImport { case photos, files, audio }
    private func requestImport(_ source: VideoImport) {
        pendingImport = source
        // A sheet up: the picker waits for it to go (presentPendingImport on dismiss). Wide shows them inline: at once.
        let sheet = model.layoutMode != .wide && (panel != nil || tools || model.selectedCommand != nil)
        panel = nil; tools = false; model.selectedCommand = nil
        if !sheet { presentPendingImport() }
    }
    private func presentPendingImport() {
        guard let source = pendingImport else { return }
        pendingImport = nil
        switch source { case .photos: photos = true; case .files: importingAudio = false; importing = true; case .audio: importingAudio = true; importing = true }
    }
    private enum VideoSheet: Identifiable {
        case tools, history, command(VideoCommand), share(URL), panel(VideoPanel)
        var id: String {
            switch self {
            case .panel(let panel): "panel:\(panel.rawValue)"
            case .tools: "tools"
            case .history: "history"
            case .command(let command): "command:\(command.id)"
            case .share(let url): "share:\(url.absoluteString)"
            }
        }
    }
    private var presentedSheet: Binding<VideoSheet?> {
        let mode = model.layoutMode
        func sheet(_ host: VideoInspectorRules.Host) -> Bool { VideoInspectorRules.isSheet(host, mode: mode) }
        return Binding(get: {
            if tools, sheet(.tools) { return .tools }
            if history, sheet(.history) { return .history }
            if let command = model.selectedCommand, sheet(.command) { return .command(command) }
            if let url = model.sharing { return .share(url) }
            if let panel, sheet(.panel) { return .panel(panel) }
            return nil
        }, set: {
            guard $0 == nil else { return }
            // Wide shows only Share as a sheet: the inline forms, tools and panels stay as they are. The mode is read
            // now, not when the binding was made: the sheet a change into wide takes down writes nil through the binding
            // of the compact layout.
            model.sharing = nil
            if model.layoutMode != .wide { tools = false; history = false; panel = nil; model.selectedCommand = nil }
        })
    }
    /// The open form's id (Editing tools: "tools"): drafts and the inspector follow it.
    private var openForm: String? { model.selectedCommand?.id ?? (tools ? "tools" : nil) }
    /// Every form's host (sheet or inspector) gives it the drafts under the open form's id.
    private var formDrafts: VideoFormDraftScope { VideoFormDraftScope(drafts: drafts, session: openForm ?? "") }
    /// The Media or Clip panel: a sheet, or in wide its inspector tab.
    private func show(_ target: VideoPanel) {
        if model.layoutMode == .wide { model.inspectorTab = VideoInspectorRules.tab(for: target) } else { panel = target }
    }
    private var editingTools: some View {
        VideoAdvancedTools(model: model, importTimeline: { importingTimeline = true; relinkItem = nil; requestImport(.files) },
                           relink: { item, force in relinkItem = item; forceReplacement = force; importingTimeline = false; requestImport(.files) })
    }
    /// Office's list: grouped rows, swipe to delete, hold for Delete; an empty state with New Video.
    @ViewBuilder private var projectList: some View {
        if model.projects.isEmpty {
            SenkoEmptyState(title: "No videos yet", message: "Start a video or import an existing project.", symbol: "video") {
                Button { creating = true } label: { Label("New Video", systemImage: "plus") }
                    .buttonStyle(.senko(.primary)).disabled(model.busy)
                    .accessibilityIdentifier("videos.empty.new")
            }
        } else {
            List {
                ForEach(model.projects) { project in
                    let title = project.title.isEmpty ? AppLocalized("Untitled Video") : project.title
                    HStack(spacing: SenkoSpace.s8) {
                    Button { model.open(project) } label: {
                        HStack(spacing: 14) {
                            VideoProjectThumbnail(url: project.thumbnail, modified: project.modified, empty: project.duration <= 0)
                            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                                Text(title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink).lineLimit(2)
                                HStack(spacing: 0) {
                                    Text(verbatim: "\(Int(project.duration / 60)):\(String(format: "%02d", Int(project.duration.truncatingRemainder(dividingBy: 60)))) · ").monospacedDigit()
                                    Text(project.modified, format: .relative(presentation: .named))
                                }.senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain).disabled(model.busy)
                    .accessibilityIdentifier("videos.project.\(title)")
                    Menu { Button("Delete", systemImage: "trash", role: .destructive) { deleting = project } }
                        label: { SenkoCircleLabel(symbol: "ellipsis") }.accessibilityLabel("More").disabled(model.busy)
                    }
                    .frame(minHeight: 88)
                    .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowSeparatorTint(SenkoColor.line)
                    .listRowBackground(SenkoColor.paper)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { deleting = project } label: { Label("Delete", systemImage: "trash") }
                            .tint(SenkoColor.error)
                    }
                    .contextMenu {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = project }
                    }
                }
            }
            .listStyle(.plain).senkoSettingsPage()
            .frame(maxWidth: OfficeLayout.listMaxWidth)
            .frame(maxWidth: .infinity)
        }
    }
    private var library: some View {
        libraryChrome
            // Phones open it full height, so Frame rate sits above Create (tour item 10; Android skips the partial state).
            .sheet(isPresented: $creating) { newVideo.presentationDetents(dynamicTypeSize.isAccessibilitySize || horizontalSizeClass == .compact ? [.large] : [.medium, .large]).presentationDragIndicator(.visible) }
            .alert("Delete Video?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { project in
                // Disabled while the model works: a delete then would close the alert and do nothing (M7).
                Button("Delete", role: .destructive) { model.delete(project) }.disabled(model.busy)
                Button("Cancel", role: .cancel) {}
            } message: { project in
                Text("“\(project.title.isEmpty ? AppLocalized("Untitled Video") : project.title)” and its imported media will be deleted. This can't be undone.")
            }
    }
    /// Same shape as the editor's panels: the header (film, New video, close), the name, the format chips, the frame rate
    /// menu, and the ember Create.
    private var newVideo: some View {
        VStack(spacing: 0) {
            EditorPanelHeader(symbol: "film", title: "New video", closable: true, closeID: "videos.panel.close") { creating = false }
                .accessibilityElement(children: .contain).accessibilityIdentifier("videos.panel.header")
            Form { Group {
                Section {
                    VideoTextRow(title: "Video name", text: $name, id: "videos.new.name")
                }
                Section {
                    HStack(spacing: SenkoSpace.s8) {
                        formatChip("landscape", title: "Landscape", symbol: "rectangle")
                        formatChip("portrait", title: "Portrait", symbol: "rectangle.portrait")
                        formatChip("square", title: "Square", symbol: "square")
                    }
                } header: { Text("Format") } footer: {
                    Text(verbatim: preset == "landscape" ? "16:9 · 1920 × 1080" : preset == "portrait" ? "9:16 · 1080 × 1920" : "1:1 · 1080 × 1080")
                }
                Section {
                    VideoMenuRow(title: "Frame rate", options: [24, 30, 60].map { VideoMenuOption(String($0), "\($0) fps") },
                                 selection: Binding(get: { String(fps) }, set: { fps = Int64($0) ?? 30 }), id: "videos.new.fps", symbol: "speedometer")
                }
            }.listRowBackground(SenkoColor.surface) }
            .videoSheetPage()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { creating = false; model.create(name, preset: preset, fps: fps) } label: { Label("Create", systemImage: "plus").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.primary)).disabled(model.busy)
                .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8).background(SenkoColor.paper)
                .accessibilityIdentifier("videos.new.create")
        }
        .background(SenkoColor.paper)
    }
    /// One format: icon over its name, ember with a 12 % ember fill when chosen (Photos' selected state).
    private func formatChip(_ value: String, title: LocalizedStringKey, symbol: String) -> some View {
        let selected = preset == value
        return Button { preset = value } label: {
            VStack(spacing: SenkoSpace.s4) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control)
                Text(title).senkoType(.caption, emphasis: true).lineLimit(1).senkoFit(.moderate)
            }
            .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.ink)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay {
                RoundedRectangle(cornerRadius: SenkoRadius.md)
                    .strokeBorder(selected ? SenkoColor.ember.opacity(0.35) : .clear, lineWidth: SenkoBorder.regular)
            }
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("videos.new.format.\(value)")
    }
    private var locked: Bool { model.editsRefused }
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
                banners(recording: true, notices: false)
                workspace(arranged, split: mode == .tabletop ? split : nil, flatScrolls: flatScrolls)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY.rounded() } action: { workspaceBottom = $0 }
                    .overlay(alignment: .topLeading) {
                        // The large-text column scrolls: its notices sit inline at its top instead (a push is fine there).
                        if !(arranged == .compact && dynamicTypeSize.isAccessibilitySize) && !flatScrolls {
                            GeometryReader { area in
                                let frame = VideosLayout.noticeFrame(mode: arranged, width: area.size.width)
                                noticeCard.frame(width: frame.width).padding(.top, VideosLayout.noticeTop(mode: arranged)).offset(x: frame.x)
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
                        Button { debugShortWindow.toggle() } label: {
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
        dismiss()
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

    /// The notices above the workspace (the library shows them at the bottom): a voice-over recording, a transfer, a
    /// running export, and "Updated by Senko" after the agent changed the project.
    /// The passing notices on an opaque card (they float over the monitor).
    @ViewBuilder private var noticeCard: some View {
        if showsSenkoNotice || (model.recordingSince == nil && (model.transferLabel != nil || model.progress != nil)) {
            // One surface: the banners inside draw no tint or margin of their own (`floating`).
            VStack(spacing: 0) { banners(recording: false, notices: true, floating: true) }
                .background(SenkoColor.paper, in: RoundedRectangle(cornerRadius: SenkoRadius.xl))
                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xl).strokeBorder(SenkoColor.ember.opacity(0.18), lineWidth: SenkoBorder.regular))
                .shadow(color: SenkoColor.shadow, radius: SenkoElevation.dialog, y: 2)
                // The frame already holds the monitor's 12pt paddings: another 12 floats the card inside the picture.
                .padding(.horizontal, 24)
        }
    }
    private var banners: some View { banners(recording: true, notices: true) }
    /// "Updated by Senko" steps aside while the preview's handles show (it would sit on them, at the top of the monitor);
    /// transfers and exports keep showing their progress.
    private var showsSenkoNotice: Bool { model.senkoUpdate && !model.previewToolActive }
    @ViewBuilder private func banners(recording: Bool, notices: Bool, floating: Bool = false) -> some View {
        if recording, let began = model.recordingSince {
            TimelineView(.periodic(from: began, by: 1)) { context in
                SenkoBanner(text: Text("Voice-over · \(Int(context.date.timeIntervalSince(began))) s").monospacedDigit(), symbol: "mic.fill") {
                    Button { model.stopRecording() } label: {
                        Label("Stop and save", systemImage: "record.circle").labelStyle(.titleAndIcon).frame(minHeight: 44)
                    }.accessibilityIdentifier("videos.editor.recording.stop")
                    Button(role: .destructive) { model.discardRecording() } label: {
                        Label("Discard", systemImage: "trash").labelStyle(.titleAndIcon).frame(minHeight: 44)
                    }.foregroundStyle(SenkoColor.error).accessibilityIdentifier("videos.editor.recording.discard")
                }
                .accessibilityElement(children: .contain).accessibilityIdentifier("videos.editor.recording")
            }
        }
        if notices, model.recordingSince == nil, let label = model.transferLabel {
            SenkoBanner(text: model.cancellingTransfer ? Text("Cancelling…") : Text(LocalizedStringKey(label)), symbol: "arrow.down.circle", floating: floating,
                         detail: model.transferProgress.map { Text($0, format: .percent.precision(.fractionLength(0)).rounded(rule: .down)) },
                         progress: model.transferProgress.map { .fraction($0) } ?? .running) {
                Button { model.cancelTransfer() } label: {
                    Label("Cancel transfer", systemImage: "xmark.circle").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }.help("Cancel transfer").disabled(model.cancellingTransfer).accessibilityIdentifier("videos.editor.transfer.cancel")
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("videos.editor.transfer")
        } else if notices, model.recordingSince == nil, let progress = model.progress {
            // "Working" then its percentage, apart: only the word may truncate (a narrow monitor column, German).
            SenkoBanner(text: Text("Working (progress)"), symbol: "gearshape.2", floating: floating,
                         detail: Text(progress, format: .percent.precision(.fractionLength(0)).rounded(rule: .down)), progress: .fraction(progress)) {
                Button { model.cancelExport() } label: {
                    Label("Stop", systemImage: "stop.circle").labelStyle(.titleAndIcon).frame(minHeight: 44)
                }.accessibilityIdentifier("videos.editor.progress.stop")
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("videos.editor.progress")
        }
        if notices, showsSenkoNotice {
            SenkoBanner(text: Text("Updated by Senko"), symbol: nil, floating: floating) {
                Button { model.undoSenkoUpdate() } label: {
                    Image(systemName: "arrow.uturn.backward").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Undo").help("Undo").disabled(locked).accessibilityIdentifier("videos.editor.senkoBanner.undo")
                Button { model.dismissSenkoUpdate() } label: { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Dismiss update").help("Dismiss update").accessibilityIdentifier("videos.editor.senkoBanner.dismiss")
            }
            .accessibilityIdentifier("videos.editor.senkoBanner")
        }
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
                            banners(recording: false, notices: true)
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
                            banners(recording: false, notices: true)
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
    /// Media and Clip sheets use the same grouped list as Editing tools and the
    /// command forms, so every editor sheet reads as one family.
    /// `column`: the wide layout's media column, whose buttons are `videos.mediaColumn.*` (the Media sheet's stay
    /// `videos.media.*`), so each control has one id even while the sheet is open over the column.
    /// Import from (Photos, Files, Record tiles), then the project's media (a dashed box while empty), then Create and
    /// Relink (VideoProjectSummary.swift holds the tiles and the box).
    private func media(column: Bool) -> some View {
        let prefix = column ? "videos.mediaColumn" : "videos.media"
        return List {
            Section {
                VideoMenuRow(title: "Track", options: [VideoMenuOption("", "Automatic")] + model.tracks.filter { !$0["locked"].flag }.map { VideoMenuOption(String($0["id"].int), verbatim: $0["name"].text) },
                             selection: Binding(get: { model.mediaTrackID.map(String.init) ?? "" }, set: { model.mediaTrackID = Int64($0) }), id: "\(prefix).track", symbol: "line.3.horizontal")
                VideoMediaImportRow(prefix: prefix, photos: { requestImport(.photos) },
                                    files: { relinkItem = nil; importingTimeline = false; requestImport(.files) },
                                    audio: { relinkItem = nil; importingTimeline = false; requestImport(.audio) },
                                    record: {
                                        // The phone's sheet goes, so the recording banner's Stop is in reach.
                                        if !column { panel = nil }
                                        model.startRecording()
                                    })
                    .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                    .listRowBackground(Color.clear)
            } header: { Text("Import from") }
            Section {
                if model.media.isEmpty {
                    VideoMediaEmptyBox(prefix: prefix)
                        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                        .listRowBackground(Color.clear)
                }
                ForEach(Array(model.media.enumerated()), id: \.offset) { _, item in
                    Button { model.placeMedia(item["item"]) } label: {
                        HStack {
                            Text(item.mediaName).foregroundStyle(SenkoColor.ink).lineLimit(2)
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(SenkoColor.ember)
                        }
                    }.accessibilityLabel("Add \(item.mediaName) to timeline")
                    .listRowBackground(SenkoColor.surface)
                }
            } header: { Text("Project media") } footer: {
                if !model.media.isEmpty { Text("Tap an item to place it at the playhead.") }
            }
            Group {
                Section {
                    Button("Color clip", systemImage: "paintpalette") { choose("file.newColorMatte") }
                        .accessibilityIdentifier("\(prefix).colorClip") // l10n-ok: a test id
                    // A title goes straight onto the timeline at the playhead, typed on the preview with the Title panel open.
                    Button("Title (text clip)", systemImage: "textformat") { panel = nil; model.addTitle() }
                        .accessibilityIdentifier("\(prefix).title")
                } header: { Text("Create") } footer: { Text("Color clips are added to this project's media. Titles go straight onto the timeline.") }
                if !model.missingMedia.isEmpty {
                    Section {
                        Button("Relink missing media (\(model.missingMedia.count))", systemImage: "exclamationmark.triangle") { panel = nil; tools = true }
                    }
                }
            }.listRowBackground(SenkoColor.surface)
        }.senkoSettingsPage().disabled(locked)
    }
    /// The inspector's Properties (wide): the open form, then Editing tools, then the selected clip, else the project.
    /// Closing a form there closes it in place (`videoFormClose`); the tab stays on Properties.
    private var inspectorProperties: some View {
        let content = VideoInspectorRules.properties(command: model.selectedCommand != nil, tools: tools, clip: model.selectedClip != .null)
        // One identity per kind: switching between the form, the tools, the clip and the project starts that list fresh.
        return inspectorContent(content).id(content)
    }
    @ViewBuilder private func inspectorContent(_ content: VideoInspectorRules.Properties) -> some View {
        switch content {
        case .command:
            if let command = model.selectedCommand {
                VideoCommandForm(command: command, model: model).id(command.id)
                    .environment(\.videoFormClose) { model.selectedCommand = nil }
                    .modifier(formDrafts)
            }
        case .tools:
            editingTools.environment(\.videoFormClose) { tools = false }.modifier(formDrafts)
        case .clip:
            inspector.accessibilityIdentifier("videos.inspector.clip")
        case .project:
            VideoProjectSummary(model: model) { choose("sequence.settings") }
        }
    }
    /// The Clip list (the Clip sheet, and wide's Properties with a clip selected): the clip's header, its Sound, Timing
    /// and Effects (VideoClipHeader.swift), then Ask Senko, Move, Split and Fit to frame, its title, the nudges, masks
    /// and Delete.
    private var inspector: some View {
        List {
            if model.selectedClip == .null {
                SenkoSectionEmpty("No clip selected", systemImage: "rectangle.dashed", message: "Tap a clip on the timeline to trim it, add effects or adjust its sound.")
                    .listRowBackground(Color.clear)
            } else {
                Section { VideoClipHeader(model: model, clip: model.selectedClip) }.listRowBackground(SenkoColor.surface)
                VideoClipQuickSections(model: model, choose: choose)
                Group {
                Section {
                    // Ask Senko about this clip (its chip names it), as the phone context bar's chip.
                    Button {
                        if let ref = model.selectedClipRef { model.performContextAction(.askSenko, ref, open: choose) }
                    } label: {
                        Label { Text("Ask Senko") } icon: { SenkoMark.image(size: .control).accessibilityHidden(true) }
                    }
                    .foregroundStyle(SenkoColor.ember)
                    .disabled(!model.askEntryEnabled)
                    .accessibilityIdentifier("videos.clip.askSenko")
                    Button("Move", systemImage: "arrow.left.and.right") { choose("timeline.move") }
                    Button("Split at playhead", systemImage: "scissors") { model.runEdit("sequence.addEdit") }
                    if model.snapshot["sequence"]["video"].array.contains(where: { $0["items"].array.contains(where: { $0["clip"] == model.selectedClip["clip"] }) }) {
                        Toggle(isOn: Binding(get: { model.selectedClip["scaleToFrame"].flag }, set: { _ in model.runEdit("clip.scaleToFrameSize") })) {
                            Label("Fit to frame", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                    }
                }
                if let title = model.firstTitle(in: model.selectedClip) {
                    Section {
                        Button("Title (text clip)", systemImage: "textformat") { panel = nil; model.openTitlePanel(title) }
                            .accessibilityIdentifier("videos.clip.title")
                    }
                }
                Section("Nudge one frame") {
                    Button("Trim start later", systemImage: "arrow.right.to.line") { trim("in", 1) } // direction: absolute (timeline)
                    Button("Trim end earlier", systemImage: "arrow.left.to.line") { trim("out", -1) } // direction: absolute (timeline)
                }
                Section("Masks") {
                    Button("Create mask", systemImage: "circle.dashed") { choose("masks.add") }
                    Button("Mask controls", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { choose("masks.set") }
                }
                Section { Button("Delete clip", systemImage: "trash", role: .destructive) { model.runEdit("edit.clear") }.foregroundStyle(SenkoColor.error) }
                }.listRowBackground(SenkoColor.surface)
            }
        }.senkoSettingsPage().disabled(locked)
    }
    /// Opens a command's form in place of any panel or Editing tools: one form at a time, never one stacked over the tools.
    private func choose(_ id: String) { panel = nil; tools = false; model.selectedCommand = model.commands.first { $0.id == id } }
    private func trim(_ edge: String, _ delta: Int64) { model.runEdit("timeline.trim", ["clip": model.selectedClip["clip"], "edge": .string(edge), "deltaFrames": .integer(delta)]) }
}

private struct VideoProjectThumbnail: View {
    let url: URL
    let modified: Date
    /// An empty project has no picture yet: show the film icon rather than a blank frame.
    var empty = false
    @State private var bytes: Data?
    var body: some View {
        Group {
            if !empty, let bytes, let image = UIImage(data: bytes) { Image(uiImage: image).resizable().scaledToFit() }
            else { Image(systemName: "film").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ink) }
        }.frame(width: 64, height: 60).background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular)).accessibilityHidden(true)
            .task(id: "\(url.path)|\(modified.timeIntervalSince1970)") { bytes = await Task.detached { guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 128 << 10 else { return nil as Data? }; return try? Data(contentsOf: url) }.value }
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

/// The command and tools sheets: medium and large, large only at accessibility sizes; while the eyedropper is armed they
/// drop to medium and let taps reach the monitor above. While a mask or an effect's points show on the preview, the
/// monitor (and the editor's Undo) above a medium sheet take touches too; so does the Title panel's (the title is typed
/// and chosen on the preview).
private struct VideoFormSheet: ViewModifier {
    let model: VideosModel
    @Binding var detent: PresentationDetent
    /// Tabletop: the sheet's one height, the flat half's (`VideosLayout.tabletopSheetHeight`), so it never covers the
    /// preview on the upright half (the eyedropper has no need to lower it).
    var cap: CGFloat?
    /// The on-screen keyboard's height while one is up (0 when none), taken as it rises: a sheet rides up over a keyboard
    /// at its detent height, so tabletop's detent gives that height back (`typingCap`). Held until it hides, so a keyboard
    /// that changes its frame (the suggestion bar) never resizes the sheet.
    @State private var keyboard: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The keyboard counted: the real one, else (DEBUG) the `-videosDebugKeyboardHeight` seam.
    private var keyboardHeight: CGFloat {
        #if DEBUG
        keyboard > 0 ? keyboard : VideosChrome.debugKeyboardHeight ?? 0
        #else
        keyboard
        #endif
    }
    /// Tabletop with a keyboard up: the flat half's height less the keyboard's (at least 120, the content scrolling), so the
    /// lifted sheet's top stays on the flat half (Android's `tabletopTypingPanelMax`). Nil at rest: the cap holds.
    private var typingCap: CGFloat? {
        guard let cap, keyboardHeight > 0 else { return nil }
        return VideosLayout.tabletopTypingSheetHeight(cap: cap, keyboard: keyboardHeight)
    }
    private var opening: PresentationDetent {
        (typingCap ?? cap).map { .height($0) } ?? (dynamicTypeSize.isAccessibilitySize ? .large : .medium)
    }
    func body(content: Content) -> some View {
        let sampling = model.samplingID != nil
        // A mask or points on the preview: the monitor must be reachable, at accessibility sizes too (the sheet still opens
        // large there; it can be lowered to medium).
        let preview = sampling || model.previewTarget?.isShape == true || model.titlePanelOpen || model.transitionPanelOpen
        // Tabletop: the cap, and the typing height while a keyboard is up (both in the set, so the change is a detent move).
        let detents: Set<PresentationDetent> = cap.map { cap in Set([cap, typingCap].compactMap { $0 }.map { .height($0) }) }
            ?? (dynamicTypeSize.isAccessibilitySize && !preview ? [.large] : [.medium, .large])
        content
            .presentationDetents(detents, selection: $detent)
            .presentationBackgroundInteraction(preview ? .enabled(upThrough: cap.map { .height($0) } ?? .medium) : .disabled)
            .presentationDragIndicator(.visible)
            .onAppear { detent = opening }
            // Into or out of tabletop (or the flat half resizing): the sheet takes that mode's height.
            .onChange(of: cap) { detent = opening }
            .onChange(of: typingCap) { detent = opening }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
                guard keyboard == 0, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                keyboard = frame.height
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = 0 }
            .onChange(of: model.samplingID) { _, armed in if armed != nil { detent = (typingCap ?? cap).map { .height($0) } ?? .medium } }
            // A form that closes stops the eyedropper (VideosModel.formChanged); one moving to the inspector keeps it.
            #if DEBUG
            // `-videosUITestTimelineProbe YES`: the sheet's frame, for the tabletop test (its top against the crease).
            .background {
                if VideoTimelineStateProbe.enabled {
                    SenkoColor.ink.opacity(0.01).ignoresSafeArea().accessibilityElement()
                        .accessibilityLabel(Text(verbatim: "Form sheet")).accessibilityValue(Text(verbatim: cap.map { ["cap=\(Int($0))", "detent=\(Int(typingCap ?? $0))"].joined(separator: " ") } ?? "cap=none"))
                        .accessibilityIdentifier("videos.debug.formSheet")
                }
            }
            // The editor's own toggle sits under a raised sheet (typing): the sheet carries one too.
            .overlay(alignment: .topTrailing) {
                if UserDefaults.standard.bool(forKey: "videosUITestLayoutToggle") {
                    Button { model.debugForceCompact.toggle() } label: {
                        Image(systemName: "rectangle.portrait.arrowtriangle.2.outward").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text(verbatim: "Toggle compact layout")).help(Text(verbatim: "Toggle compact layout"))
                    .accessibilityIdentifier("videos.debug.toggleCompact.sheet")
                    .padding(.top, 52)
                }
            }
            #endif
    }
}
