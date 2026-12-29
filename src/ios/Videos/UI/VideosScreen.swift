import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var model: VideosModel
    /// The model has been given a project to open.
    @State private var asked = false
    /// Lets go of Ask Senko's host when the screen goes away without Done (it holds the editor strongly).
    @State private var askTeardown = VideosAskTeardown()
    @State private var creating = false
    @State private var importingProject = false
    @State private var name = ""
    @State private var preset = "landscape"
    @State private var fps: Int64 = 30
    @State private var deleting: VideoProject?
    var body: some View {
        ZStack {
            NavigationStack {
                Group { if model.open { VideosEditor(model: model, sideRailOverride: sideRailOverride) { dismiss() } } else if onProjectClosed != nil { opening } else { library } }
                    .navigationBarTitleDisplayMode(.inline)
                    .background(SenkoColor.paper)
            }
            // A fresh bar per mode: switching in place kept the list's large-title height over the editor's title row.
            // Inside the ZStack, so the screen's own task and lifecycle modifiers keep their identity.
            .id(model.open)
        }
        #if DEBUG
        .frame(maxWidth: VideosChrome.debugEditorWidth ?? .infinity,
               maxHeight: model.debugShortWindow ? 400 : VideosChrome.debugEditorHeight ?? .infinity, alignment: .top)
        #endif
        .tint(SenkoColor.ember)
        .task { model.refresh() }
        .background {
            Color.clear.fileImporter(isPresented: $importingProject, allowedContentTypes: [.zip]) { result in
                switch result { case .success(let url): model.importProject(url); case .failure(let error): model.error = error.localizedDescription }
            }
        }
        // The open project's own errors are the editor's to show (VideosEditor), clear of its menu.
        .alert("Video could not be updated", isPresented: Binding(get: { !model.open && model.error != nil }, set: { if !$0 { model.error = nil } })) {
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
    }
    /// The project asked for by itself is closed, or didn't open (and its error was read), and no other is on its way.
    private var projectGone: Bool {
        onProjectClosed != nil && asked && !model.open && !model.opening && model.error == nil && inbox == nil && sharedMedia == nil
    }
    /// The project asked for by itself on its way (nothing once it has closed: the screen is leaving).
    private var opening: some View {
        Color.clear
            .overlay { if model.opening, model.error == nil { SenkoSpinner() } }
            .safeAreaInset(edge: .bottom, spacing: 0) { VideosNotices(model: model).padding(.top, 8).background(SenkoColor.paper) }
    }
    /// The project list: Office's inline title, an X that closes Videos, and one + menu (new first, then the import).
    private var libraryChrome: some View {
        projectList
            .safeAreaInset(edge: .top, spacing: 0) { if let switcher { switcher } }
            .safeAreaInset(edge: .bottom, spacing: 0) { VideosNotices(model: model).padding(.top, 8).background(SenkoColor.paper) }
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
