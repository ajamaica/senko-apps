import SwiftUI
import UserNotifications
import WebKit
import CryptoKit
import AppIntents

/// Shared page treatment for Advanced settings, including pushed editors and sheets.
private struct SenkoSettingsPage: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.defaultMinListRowHeight, SenkoControl.settingsRowHeight)
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper)
            .tint(SenkoColor.ember)
    }
}

extension View {
    func senkoSettingsPage() -> some View {
        modifier(SenkoSettingsPage())
    }
}

/// Settings' native lists keep their disclosure, swipe, edit and form behavior.
/// Apply explicitly so editor sheets that also use senkoSettingsPage stay unchanged.
private struct SenkoSettingsChrome: ViewModifier {
    /// Settings' pushed pages take the editor role; a page shown as its own stacked sheet (from Code) doesn't.
    var editorRole = true

    func body(content: Content) -> some View {
        content
            .senkoSettingsPage()
            .senkoType(.body)
            .foregroundStyle(SenkoColor.ink)
            .listStyle(.insetGrouped)
            .listSectionSpacing(20)
            .listRowSeparatorTint(SenkoColor.line)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarRole(editorRole ? .editor : .automatic)
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

extension View {
    func senkoSettingsChrome(editorRole: Bool = true) -> some View { modifier(SenkoSettingsChrome(editorRole: editorRole)) }
}

/// Settings row in the Integrations shape: icon column, medium name, optional copper status. `color` is the row's tone
/// (ink; ember for an action such as Run now; error for a destructive one); a disabled row draws at
/// `SenkoOpacity.disabled`. At the accessibility text sizes the glyph sits above the title, so the title has the full
/// row width and never breaks inside a word.
struct SenkoSettingsRowLabel: View {
    let title: Text
    let symbol: String
    var status: LocalizedStringKey?
    var color = SenkoColor.ink
    /// A second line in `footnote` `secondary` under the title (an automation's trigger).
    var detail: Text?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    init(title: LocalizedStringKey, symbol: String, status: LocalizedStringKey? = nil, color: Color = SenkoColor.ink) {
        self.title = Text(title); self.symbol = symbol; self.status = status; self.color = color
    }

    /// A title that is the person's own text (an automation's name), shown as written, with an optional detail line.
    init(verbatim title: String, detail: String? = nil, symbol: String, color: Color = SenkoColor.ink) {
        self.title = Text(verbatim: title); self.symbol = symbol; self.color = color
        self.detail = detail.map { Text(verbatim: $0) }
    }

    /// The glyph sits above the title at the accessibility text sizes.
    static func stacksGlyph(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        let layout = Self.stacksGlyph(at: typeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: SenkoSpace.s6))
            : AnyLayout(HStackLayout(spacing: SenkoSpace.s14))
        layout {
            SenkoRowGlyph(symbol).foregroundStyle(color).accessibilityHidden(true)
                .anchorPreference(key: SenkoSettingsRowGlyphKey.self, value: .bounds) { $0 }
            VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                title.senkoType(.body, emphasis: true).foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
                    .anchorPreference(key: SenkoSettingsRowTitleKey.self, value: .bounds) { $0 }
                if let detail {
                    detail.senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let status {
                    Text(status).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember)
                }
            }
        }
        .frame(minHeight: SenkoControl.hitArea).padding(.vertical, SenkoSpace.s6)
        .opacity(isEnabled ? 1 : SenkoOpacity.disabled)
    }
}

/// The Settings row's glyph and title frames, for tests.
struct SenkoSettingsRowGlyphKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

struct SenkoSettingsRowTitleKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// A Home tile glyph that grows with Dynamic Type, so large labels don't sit under a tiny icon.
private struct HomeTileIcon: View {
    let name: String
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = SenkoIconSize.large
    var body: some View { homeIcon(name, size: min(side, SenkoIconSize.hero)) }
}

private func homeIcon(_ name: String, size: CGFloat) -> some View {
    Image(name).renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size)
}

struct SenkoHome: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.opensSeparateWindows) private var supportsMultipleWindows
    /// This window's Documents screen (Home › Office; final review 1).
    @Environment(\.showOfficeDocuments) private var showOfficeDocuments
    @Environment(\.showProduction) private var showProduction

    var sidebar = false
    var showsHistoryDrawer = true
    var activeSessionId: String? = nil
    var searchRequest = 0
    var onHome: () -> Void = {}
    let sessions: [ChatSession]
    let onOpen: (String) -> Void
    let onStart: (String) -> Void
    let onSettings: () -> Void
    let onBrowser: () -> Void
    let onTerminal: () -> Void
    let onFiles: () -> Void
    let onCameraTask: (String, InputAttachment) -> Void
    let historySessions: [ChatSession]
    let folders: [ChatFolder]
    let snippets: [String: String]
    @Binding var search: String
    @Binding var selecting: Bool
    @Binding var selectedIds: Set<String>
    let onSearch: () -> Void
    let onAction: (SessionMenuAction) -> Void
    let onFolderAction: (SenkoFolderAction, ChatFolder) -> Void
    let selectionTools: (@escaping (@escaping () -> Void) -> Void) -> AnyView
    let syncEnabled: Bool
    @ObservedObject private var access = SenkoSessionStore.shared
    @ObservedObject private var providers = ProviderConfigStore.shared
    @ObservedObject private var artifacts = SenkoArtifactStore.shared
    @ObservedObject private var mascot = SenkoMascotStore.shared
    @ObservedObject private var peopleChats = PeopleChatStore.shared
    @AppStorage(SenkoMascotStore.enabledKey) private var showMascot = true
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .subheadline) private var compactHistoryHandleHeight = 57.0
    @ScaledMetric(relativeTo: .subheadline) private var duoHistoryHandleHeight = 76.0
    @ScaledMetric(relativeTo: .footnote) private var historyPreviewHeight = SenkoHistoryLip.previewHeight
    /// Matches SenkoHistoryDrawer's handle: taller on Duo, and taller again when it names the latest chat.
    private var historyHandleHeight: CGFloat {
        let named = compactHistoryHandleHeight + (historyPreview == nil ? 0 : historyPreviewHeight)
        return sideRail ? max(duoHistoryHandleHeight, named) : named
    }
    /// The latest chat, shown on the collapsed History handle: its title, or its last message while untitled.
    private var historyPreview: String? {
        guard let latest = sessions.max(by: { $0.updatedAt < $1.updatedAt }) else { return nil }
        return [latest.title, latest.lastMessage].lazy.compactMap { text in
            text?.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        }.first
    }
    @AppStorage("permissionWelcomeCompletedV2") private var welcomeDone = false
    @State private var welcomeDismissed = false
    @FocusState private var historySearchFocused: Bool
    @State private var history = false
    @State private var groupFilter: String?
    @State private var pinnedOnly = false
    @State private var showingApps = false
    @State private var pendingApp: (() -> Void)?
    @State private var actionSession: ChatSession?
    @State private var pendingSessionAction: SessionMenuAction?
    @AppStorage("homeTaskPinsV1") private var taskPins = SenkoHomeTask.defaultPins
    @State private var exploringTasks = false
    @State private var pendingTaskPrompt: String?
    @State private var showingCamera = false
    @State private var showingVoice = false
    @State private var pendingCameraTask: (String, InputAttachment)?
    /// iPhone Duo's outer display (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// Home's top safe-area inset: about 0 when no status bar or navigation bar sits above the header.
    #if targetEnvironment(macCatalyst)
    @State private var homeTopInset: CGFloat = 0
    #else
    @State private var homeTopInset = WindowMetrics.keyWindow?.safeAreaInsets.top ?? 0
    #endif
    private var ready: Bool { access.isSignedIn || ((!providers.config.agentLoopModelEntryIds.isEmpty || !providers.config.agentLoopGroupIds.isEmpty) && providers.instances.contains { $0.isEnabled }) }
    private var visible: [ChatSession] {
        return historySessions.filter { session in
            (!pinnedOnly || session.isPinned) && (groupFilter == nil ||
                (groupFilter == "ungrouped" ? !folders.contains { $0.id == session.folderId } : session.folderId == groupFilter))
        }.sorted { ($0.pinnedAt ?? .distantPast) > ($1.pinnedAt ?? .distantPast) }
    }
    /// Group chats among the person's own chats. They belong to no folder and cannot be pinned, so a folder or the
    /// pinned filter leaves them out, as does selecting (they are not deleted or moved in bulk).
    private var visibleGroupChats: [PeopleChat] {
        guard peopleChats.available, !pinnedOnly, groupFilter == nil, !selecting else { return [] }
        return peopleChats.chats.filter { PeopleChatHistoryRow.matches($0, search: search) }
    }
    /// History's rows in order: pinned chats first, then everything by when it last changed.
    private var historyEntries: [SenkoHistoryEntry] {
        SenkoHistoryEntry.merged(sessions: visible, groupChats: visibleGroupChats)
    }
    var body: some View {
        Group {
            if sidebar {
                historySheet
                    .bootReveal(.rest)
                    // The list paints the sidebar's paper; keep it while the list itself fades in at launch.
                    .background(SenkoColor.paper.ignoresSafeArea())
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            HStack(spacing: SenkoSpace.s8) {
                                SenkoMark.image(size: .large).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                                    .bootMarkTarget()
                                Text("senko").font(.custom("Manrope-Bold", fixedSize: 24)) // style: exception (Brand marks and mascot: the senko wordmark keeps its fixed drawn size)
                                    .bootReveal(.header)
                            }
                            .fixedSize()
                            .foregroundStyle(SenkoColor.ink)
                        }.sharedBackgroundVisibility(.hidden)
                        ToolbarItem(placement: .topBarTrailing) {
                            SenkoIconButton("gearshape", label: "Settings", action: onSettings).bootReveal(.header)
                        }.sharedBackgroundVisibility(.hidden)
                    }
            } else if !welcomeDone && !welcomeDismissed {
                SenkoIntroduction { welcomeDone = true; welcomeDismissed = true }
            } else {
                home
            }
        }
        .onChange(of: searchRequest) { _ in
            if showsHistoryDrawer && !sidebar { history = true }
            historySearchFocused = true
        }
        .task { await access.prepare() }
        .onAppear { updateMascot() }
        #if DEBUG
        .onAppear { if showsHistoryDrawer, PeopleChatLaunch.takeScreen("history") != nil { history = true } }
        #endif
        // Group chats stay current while the app is in front.
        .task(id: PeopleChatWatch(phase: scenePhase, signedIn: access.isSignedIn || PeopleChatLaunch.usesFixture)) {
            // Only with a Senko session: asking must never be what creates one.
            let signedIn = access.isSignedIn || PeopleChatLaunch.usesFixture
            if !signedIn { peopleChats.signedOut() }
            else if scenePhase == .active { peopleChats.start() }
            // Another window may still be in front: the app itself has to be in the background.
            else if scenePhase == .background, UIApplication.shared.applicationState == .background { peopleChats.stop() }
        }
        .onChange(of: showMascot) { _ in updateMascot() }
        .onChange(of: scenePhase) { phase in if phase == .active { updateMascot() } }
        .fullScreenCover(isPresented: $showingCamera, onDismiss: {
            guard let task = pendingCameraTask else { return }
            pendingCameraTask = nil
            onCameraTask(task.0, task.1)
        }) {
            SenkoCameraTaskView { prompt, attachment in
                pendingCameraTask = (prompt, attachment)
                showingCamera = false
            }
        }
        .onChange(of: folders.map(\.id)) { ids in
            if let groupFilter, groupFilter != "ungrouped", !ids.contains(groupFilter) { self.groupFilter = nil }
        }
        .fullScreenCover(isPresented: $showingVoice) { SenkoVoiceView() }
    }
    private func updateMascot() {
        guard !sidebar else { return }
        mascot.showCurrent()
        if showMascot { mascot.refreshIfDue() }
    }
    private var home: some View {
        VStack(spacing: 0) {
            if showsHistoryDrawer {
                HStack(spacing: SenkoSpace.s8) {
                    SenkoMark.image(size: .large)
                        .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                        .bootMarkTarget()
                    Text("senko").font(.custom("Manrope-Bold", fixedSize: 27)).tracking(-1.4) // style: exception (Brand marks and mascot: the senko wordmark keeps its fixed drawn size)
                        .bootReveal(.header)
                    Spacer()
                    if !sideRail {
                        SenkoCircleButton("gearshape", label: "Settings", action: onSettings).bootReveal(.header)
                    }
                }
                .padding(.horizontal, SenkoSpace.s20)
                .frame(maxWidth: 680, minHeight: SenkoControl.hitArea)
                // Keep the logo off the screen edge when nothing sits above it (e.g. the Duo's outer display
                // with the status bar in the side rail); matches the 24pt the side-rail bar leaves.
                .padding(.top, max(0, SenkoSpace.s24 - homeTopInset))
            }
            GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    requestEntry.bootReveal(.requestEntry)
                    if let error = access.preparationError, !ready {
                        Text(error).senkoType(.body).foregroundStyle(SenkoColor.error)
                            .padding(.top, SenkoSpace.s12)
                        Button { Task { await access.prepare(retry: true) } } label: { Label("Try again", systemImage: "arrow.clockwise") }
                            .buttonStyle(.senko(.secondary, size: .compact))
                            .padding(.top, SenkoSpace.s4)
                    }
                    inputShortcuts.senkoCard(large: true).bootReveal(.tiles).padding(.vertical, SenkoSpace.s16)
                    Group {
                        if !artifacts.items.isEmpty { SenkoHomeArtifacts() }
                        SenkoHomePublishedApps()
                        SenkoTaskShortcuts(pins: $taskPins, ready: ready, explore: { exploringTasks = true }, start: onStart)
                        Spacer(minLength: SenkoSpace.s24)
                        SuggestionOptInCard(sessionCount: historySessions.count)
                        SenkoSubscriptionCard(compact: true)
                        SenkoHomeReminders(ready: ready, onStart: onStart)
                    }
                    .bootReveal(.rest)
                }
                // Keep the last visible action clear of the History handle.
                #if targetEnvironment(macCatalyst)
                .padding(.top, showsHistoryDrawer ? SenkoSpace.s0 : SenkoSpace.s24)
                #endif
                .padding(.horizontal, SenkoSpace.s20).padding(.bottom, SenkoSpace.s20).frame(maxWidth: 680)
                .frame(minHeight: viewport.size.height, alignment: .top)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            // Reserve actual layout space for the drawer, rather than a clear
            // scroll inset that lets content paint underneath it and the home indicator.
            .clipped()
            }
            .padding(.bottom, showsHistoryDrawer ? historyHandleHeight : 0)
        }
        .accessibilityHidden(history && showsHistoryDrawer)
        .overlay {
            if showsHistoryDrawer {
            SenkoHistoryDrawer(isExpanded: $history, fullBleed: sideRail, preview: historyPreview,
                               unread: peopleChats.available && peopleChats.unreadChats > 0, onCollapsed: {
                selecting = false
                selectedIds.removeAll()
            }) {
                historySheet
            }
            .bootReveal(.rest)
            }
        }
        // On the Duo's outer display the open drawer runs under the side rail, and New chat and Close move there.
        .sideRailActions(sideRail && showsHistoryDrawer && history) {
            Button { history = false } label: { SenkoCircleLabel(symbol: "xmark") }
                // Not "Close history": the drawer handle already has that label, and UI tests look it up by name.
                .buttonStyle(.senkoCircle).accessibilityLabel("Close")
            if selecting {
                Button { selecting = false; selectedIds = [] } label: { SenkoCircleLabel(symbol: "checkmark") }
                    .buttonStyle(.senkoCircle).accessibilityLabel("Done")
            } else {
                Button { performHistoryAction { onStart("") } } label: {
                    SenkoCircleLabel(symbol: "square.and.pencil")
                }
                .buttonStyle(.senkoCircle).accessibilityLabel("New chat").disabled(!ready)
            }
        }
        .foregroundStyle(SenkoColor.ink).tint(SenkoColor.ember)
        .background(SenkoColor.paper.ignoresSafeArea())
        // On the Duo's outer display, bar items sit in the side rail beside the clock, so Settings moves there.
        .tracksSideRail($sideRail)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { homeTopInset = $0 }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if sideRail && showsHistoryDrawer && !history {
                    Button(action: onSettings) { homeIcon("HomeSettings", size: 23) }.accessibilityLabel("Settings")
                        .bootReveal(.header)
                }
            }
        }
        #if targetEnvironment(macCatalyst)
        .toolbar(.hidden, for: .navigationBar)
        #else
        .toolbar(!showsHistoryDrawer || (sideRail && !history) ? .visible : .hidden, for: .navigationBar)
        #endif
        .onAppear { SenkoWidgetStore.sync(taskPins) }
        .onChange(of: taskPins) { SenkoWidgetStore.sync($0) }

        .onChange(of: history) { _, expanded in
            if !expanded { historySearchFocused = false }
        }
        // The split sidebar can take over while the drawer is open; drop the
        // expanded state so it doesn't hide Home or reopen when the sidebar collapses.
        .onChange(of: showsHistoryDrawer) { _, shown in
            if !shown { history = false }
        }
        .onReceive(DeepLinkCoordinator.shared.$pendingSearchQuery) { query in
            guard let query else { return }
            // Clear after this emission reaches every subscriber (ContentView navigates Home).
            DispatchQueue.main.async { DeepLinkCoordinator.shared.pendingSearchQuery = nil }
            pinnedOnly = false; groupFilter = nil
            selecting = false; selectedIds.removeAll()
            search = query; onSearch()
            if showsHistoryDrawer && !sidebar { history = true }
        }
        .sheet(isPresented: $exploringTasks, onDismiss: {
            if let prompt = pendingTaskPrompt { pendingTaskPrompt = nil; onStart(prompt) }
        }) {
            SenkoTaskExplorer(pins: $taskPins, ready: ready) { prompt in
                pendingTaskPrompt = prompt
                exploringTasks = false
            }
            .senkoMacSheet(width: 660, height: 620)
        }
    }

    // Chat owns the editable composer. Home only starts the request or voice input.
    private var requestEntry: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s4) {
            Button { onStart("") } label: {
                Text(access.isPreparing && !ready ? "Getting ready…" : "Ask Senko…")
                    .senkoType(.display)
                    .foregroundStyle(ready ? SenkoColor.ink : SenkoColor.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SenkoEntryButtonStyle())
            .accessibilityLabel("Start task")
            .disabled(!ready)
            HStack(spacing: SenkoSpace.s4) {
                Spacer()
                PeopleChatHomeEntry()
                SenkoIconButton("mic", label: "Voice input") { QuickActionRouter.shared.openWidget(voice: true) }
                SenkoCircleButton("arrow.forward", spoken: Text("New task"), filled: true) { onStart("") }
            }
            .disabled(!ready)
        }
        .padding(.leading, SenkoSpace.s20)
        .padding([.top, .trailing, .bottom], SenkoSpace.s12)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.xl))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xl).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .overlay(alignment: .topTrailing) {
            if showMascot {
                // Only the paws overlap the rim. Keep the entire head inside the scroll view.
                (mascot.eventImage.map(Image.init(uiImage:)) ?? Image("SenkoPeeking"))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 83, height: 56)
                    .padding(.trailing, SenkoSpace.s20)
                    .offset(y: -52)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        // style: exception (Brand marks and mascot: reserve the full height of the peeking cat)
        .padding(.top, showMascot ? 56 : SenkoSpace.s16)
    }

    private var inputShortcuts: some View {
        let row = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            row { captureTools }
            rowSeparator
            row { creationTools }
        }
    }

    private var rowSeparator: some View {
        SenkoColor.line.frame(height: SenkoBorder.regular)
            .padding(.horizontal, SenkoSpace.s16).accessibilityHidden(true)
    }

    @ViewBuilder private var toolSeparator: some View {
        if dynamicTypeSize.isAccessibilitySize {
            rowSeparator
        } else {
            SenkoColor.line.frame(width: SenkoBorder.regular, height: sidebar ? SenkoSpace.s32 : SenkoControl.hitArea)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var captureTools: some View {
        toolEntry("Camera", detail: "Read, identify, or measure", icon: "HomeCamera", id: "home.camera", action: {
            #if targetEnvironment(macCatalyst)
            let reqId = MacAppWindowBridge.shared.registerCameraTask(handler: onCameraTask)
            openWindow(value: SenkoAppWindowRoute.camera(requestId: reqId))
            #else
            showingCamera = true
            #endif
        })
            .disabled(!ready)
            .opacity(ready ? 1 : SenkoOpacity.disabled)
        toolSeparator
        toolEntry("Browser", detail: "Ask about a page", icon: "HomeBrowser", id: "home.browser", action: onBrowser)
        toolSeparator
        toolEntry("Files", detail: "Browse files", icon: "HomeFiles", id: "home.files", action: onFiles)
    }

    @ViewBuilder private var creationTools: some View {
        toolEntry("Voice", detail: "Meeting notes, translation, and conversation", icon: "HomeMic", id: "home.voice", action: {
            #if targetEnvironment(macCatalyst)
            openWindow(value: SenkoAppWindowRoute.voice)
            #else
            showingVoice = true
            #endif
        })
            .disabled(!ready)
            .opacity(ready ? 1 : SenkoOpacity.disabled)
        toolSeparator
        toolEntry("Office", detail: "Write and edit documents", icon: "HomeDoc", id: "home.office", action: { showOfficeDocuments() })
        toolSeparator
        // Code joins the detail while its switch is on, which is every build.
        toolEntry("Production", detail: CodeFeature.isEnabled ? "Videos, images, code, and terminal" : "Videos, images, and terminal",
                  icon: "HomeVideo", id: "home.production", action: { showProduction() })
    }

    private func toolEntry(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String, id: String, action: @escaping () -> Void) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(HStackLayout(spacing: SenkoSpace.s16))
            : AnyLayout(VStackLayout(spacing: sidebar ? SenkoSpace.s4 : SenkoSpace.s8))
        return Button {
            if sidebar {
                // Present the destination after the apps popover has dismissed.
                pendingApp = action
                showingApps = false
            } else {
                action()
            }
        } label: {
            layout {
                if sidebar && !stacked {
                    homeIcon(icon, size: SenkoIconSize.control).accessibilityHidden(true)
                } else {
                    HomeTileIcon(name: icon).accessibilityHidden(true)
                }
                Text(title).senkoType(sidebar && !stacked ? .footnote : .body, emphasis: true)
                    .multilineTextAlignment(stacked ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, stacked ? SenkoSpace.s16 : SenkoSpace.s4)
            .padding(.vertical, sidebar ? SenkoSpace.s6 : SenkoSpace.s16)
            .frame(minWidth: SenkoControl.hitArea, maxWidth: .infinity, minHeight: SenkoControl.hitArea,
                   alignment: stacked ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(SenkoEntryButtonStyle())
        .accessibilityHint(Text(detail))
        .accessibilityIdentifier(sidebar ? "sidebar." + id : id)
        .bootReveal(.tiles, index: Self.toolOrder.firstIndex(of: id) ?? 0)
    }
    /// The tiles' reading order; in the launch animation each arrives a beat after the one before.
    private static let toolOrder = ["home.camera", "home.browser", "home.files", "home.voice", "home.office", "home.production"]

    // The drawer belongs to the navigation root. Keep its place and filters
    // while a chat is pushed or an action sheet is presented above it.
    private func performHistoryAction(_ action: () -> Void) {
        historySearchFocused = false
        action()
    }

    private var historySheet: some View {
        List {
            historyHeader
                // These controls share one List row. Automatic button styling
                // makes a row tap invoke multiple actions (Done, Clear, Select all).
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: SenkoSpace.s8, leading: historyRowInset, bottom: 0, trailing: historyRowInset))
            ForEach(historyEntries) { entry in
                switch entry {
                case .groupChat(let chat):
                    PeopleChatHistoryRow(chat: chat) { performHistoryAction { peopleChats.present(.chat(id: chat.id)) } }
                        .listRowBackground(sidebar && activeSessionId == entry.id ? SenkoColor.ember.opacity(0.12) : Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: historyRowInset, bottom: 0, trailing: historyRowInset))
                        .listRowSeparatorTint(SenkoColor.line)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                case .session(let session):
                    historyRow(session)
                        #if targetEnvironment(macCatalyst)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: SenkoSpace.s2, leading: SenkoSpace.s12, bottom: SenkoSpace.s2, trailing: SenkoSpace.s12))
                        #else
                        .listRowBackground(sidebar && activeSessionId == session.id ? SenkoColor.ember.opacity(0.12) : Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: historyRowInset, bottom: 0, trailing: historyRowInset))
                        #endif
                        .listRowSeparatorTint(SenkoColor.line)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if !selecting {
                                Button { onAction(.togglePin(session.id)) } label: {
                                    Label(session.isPinned ? "Unpin" : "Pin", systemImage: session.isPinned ? "pin.slash" : "pin")
                                }
                                .tint(SenkoColor.ember)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !selecting {
                                Button { performHistoryAction { onAction(.delete(session.id)) } } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .tint(SenkoColor.error)
                                Button { actionSession = session } label: {
                                    Label("More", systemImage: "ellipsis")
                                }
                                .tint(SenkoColor.secondary)
                                .accessibilityLabel("Conversation actions")
                            }
                        }
                }
            }
            if historyEntries.isEmpty {
                historyEmptyState
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 18, bottom: 24, trailing: 18))
            }
        }
        // Selection changes controls, not row heights. Avoid the List's implicit
        // cell animations fighting the long-press gesture and bottom toolbar.
        .transaction(value: selecting) { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        #if targetEnvironment(macCatalyst)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(SenkoColor.paper, for: .navigationBar)
        #endif
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)

            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    selectionTools { action in performHistoryAction(action) }
                        .frame(maxWidth: 520).padding(.horizontal, 12).padding(.bottom, 8)
                }
            }
            .background(SenkoColor.paper)
            .foregroundStyle(SenkoColor.ink).tint(SenkoColor.ember)
        .sheet(item: $actionSession, onDismiss: {
            let action = pendingSessionAction
            pendingSessionAction = nil
            if let action {
                if case .select(let id) = action { selecting = true; selectedIds = [id] }
                else { performHistoryAction { onAction(action) } }
            }
        }) { session in
            conversationActions(session)
        }
    }

    /// History's Select all / Deselect all in select mode. It sits in a `List` row, where a bare `Label` takes the list
    /// row's look (the icon in a wide column, the title squeezed into a tall empty capsule): the Style action label
    /// draws icon and title, on one line at their own width (the sidebar's header row is narrow); at the accessibility
    /// sizes the title may wrap rather than clip.
    static func selectAllAction(allSelected: Bool, accessibilitySize: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(allSelected ? "Deselect all" : "Select all", systemImage: allSelected ? "circle" : "checkmark.circle")
                .fixedSize(horizontal: !accessibilitySize, vertical: true)
        }
        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        .labelStyle(SenkoActionLabelStyle())
    }

    /// The history header's side inset inside its list row (the sidebar's is wider).
    private var historyRowInset: CGFloat { sidebar ? SenkoSpace.s24 : SenkoSpace.s18 }

    private var sidebarShortcuts: some View {
        HStack(spacing: SenkoSpace.s0) {
            Button(action: onHome) {
                Label("Home", systemImage: "house")
                    .senkoType(.headline, plain: true)
                    .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
                    .padding(.horizontal, SenkoSpace.s12)
                    .contentShape(Rectangle())
            }
            SenkoColor.line.frame(width: SenkoBorder.regular, height: SenkoIconSize.control)
                .accessibilityHidden(true)
            SenkoIconButton("square.grid.2x2", label: "Show apps", tone: .ink) {
                historySearchFocused = false
                showingApps = true
            }
            .accessibilityIdentifier("sidebar.apps")
            .popover(isPresented: $showingApps) {
                SenkoPopoverMenu {
                    inputShortcuts.frame(width: SenkoControl.hitArea * 6)
                }
                .onDisappear {
                    let action = pendingApp
                    pendingApp = nil
                    action?()
                }
            }
        }
        .background(activeSessionId == nil ? SenkoColor.ember.opacity(0.12) : SenkoColor.surface,
                    in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    private var historyHeader: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            if sidebar { sidebarShortcuts }
            HStack(spacing: 12) {
                Text(selecting ? "Select chats" : sidebar ? "Conversations" : "Your history")
                    .senkoType(.title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selecting {
                    // On the Duo's outer display Done moves to the side rail with Close.
                    if !(sideRail && showsHistoryDrawer && !sidebar) {
                        // The Style action label: inside the history List a bare `Label` takes the list row's look.
                        Button { selecting = false; selectedIds = [] } label: { Label("Done", systemImage: "checkmark") }
                            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                            .labelStyle(SenkoActionLabelStyle())
                    }
                } else if !(sideRail && showsHistoryDrawer && !sidebar) {
                    SenkoCircleButton("square.and.pencil", label: "New chat") { performHistoryAction { onStart("") } }
                        .disabled(!ready)
                }
            }
            historySearch
            HStack(spacing: SenkoSpace.s4) {
                if selecting {
                    Text("\(selectedIds.count) selected").senkoType(.micro)
                } else {
                    let count = String(localized: "\(historyEntries.count) conversations")
                    Text(verbatim: (filterNames + [count]).joined(separator: " · "))
                        .senkoType(.micro)
                        .foregroundStyle(hasFilters ? SenkoColor.ember : SenkoColor.secondary)
                }
                Spacer()
                if selecting {
                    let allSelected = !visible.isEmpty && visible.allSatisfy { selectedIds.contains($0.id) }
                    Self.selectAllAction(allSelected: allSelected, accessibilitySize: dynamicTypeSize.isAccessibilitySize) {
                        if allSelected { selectedIds.subtract(visible.map(\.id)) }
                        else { selectedIds.formUnion(visible.map(\.id)) }
                    }
                } else if hasFilters {
                    SenkoIconButton("xmark", label: "Clear filters", tone: .ember) {
                        pinnedOnly = false
                        groupFilter = nil
                    }
                    .accessibilityIdentifier("history.clearFilters")
                }
            }
            .frame(minHeight: selecting ? SenkoControl.hitArea : SenkoSpace.s24)
            if let folder = folders.first(where: { $0.id == groupFilter }) {
                Menu {
                    Button(folder.isPinned ? "Unpin group" : "Pin group") { performHistoryAction { onFolderAction(.pin, folder) } }
                    Button("Rename group") { performHistoryAction { onFolderAction(.rename, folder) } }
                    Button("New conversation in group") { performHistoryAction { onFolderAction(.newChat, folder) } }
                    Button("Remove group, keep conversations") { performHistoryAction { onFolderAction(.remove, folder) } }
                    Button("Delete group & conversations", role: .destructive) { performHistoryAction { onFolderAction(.delete, folder) } }
                } label: {
                    Label("Group options", systemImage: "folder")
                }.buttonStyle(.senko(.secondary, size: .compact))
            }
        }
    }
    private var hasFilters: Bool { pinnedOnly || groupFilter != nil }

    private var filterNames: [String] {
        var names: [String] = []
        if pinnedOnly { names.append(String(localized: "Pinned")) }
        if groupFilter == "ungrouped" { names.append(String(localized: "Ungrouped")) }
        else if let folder = folders.first(where: { $0.id == groupFilter }) { names.append(folder.name) }
        return names
    }

    private var historySearch: some View {
        HStack(spacing: SenkoSpace.s8) {
            SenkoSearchField(focused: historySearchFocused, systemImage: search.isEmpty ? "magnifyingglass" : nil) {
                TextField("Search history", text: $search)
                    .senkoType(.body)
                    .focused($historySearchFocused)
                    .accessibilityIdentifier("Search conversations and messages")
                    .onChange(of: search) { _ in onSearch() }
                if !search.isEmpty {
                    SenkoIconButton("xmark.circle.fill", label: "Clear search", tone: .muted) { search = "" }
                }
            }
            Menu {
                Button {
                    pinnedOnly.toggle()
                } label: {
                    Label("Pinned only", systemImage: pinnedOnly ? "checkmark" : "pin")
                }
                .menuActionDismissBehavior(.disabled)
                .accessibilityAddTraits(pinnedOnly ? .isSelected : [])
                Section("Group") {
                    groupChoice(nil, title: String(localized: "All groups"))
                    groupChoice("ungrouped", title: String(localized: "Ungrouped"))
                    ForEach(folders.sorted { $0.isPinned && !$1.isPinned }) { folder in
                        groupChoice(folder.id, title: folder.name)
                    }
                }
                Button("Done") {}
            } label: {
                SenkoCircleLabel(symbol: "slider.horizontal.3", ember: hasFilters)
            }
            .accessibilityIdentifier("history.filters")
            .accessibilityLabel("Filters")
            .accessibilityValue(Text(verbatim: filterNames.joined(separator: ", ")))
        }
    }

    private func groupChoice(_ id: String?, title: String) -> some View {
        Button { groupFilter = id } label: {
            Label { Text(verbatim: title) } icon: {
                Image(systemName: groupFilter == id ? "checkmark" : id == nil ? "tray.full" : "folder")
            }
        }
        .accessibilityAddTraits(groupFilter == id ? .isSelected : [])
    }

    private func conversationText(_ session: ChatSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // Titles and previews are the user's and the model's words: each sits on its own text's start edge.
            let title = session.title?.isEmpty == false ? session.title! : AppLocalized("Untitled conversation")
            let preview = history ? (snippets[session.id] ?? session.lastMessage.orEmpty) : session.lastMessage.orEmpty
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let ref = session.documentRef {
                    Image(systemName: DocumentSessionRow.symbol(for: ref.kind))
                        .senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.ember)
                        .accessibilityHidden(true)
                }
                Text(verbatim: title).senkoType(.body, emphasis: true).lineLimit(2)
                if session.isProactive { ProactiveTag() }
                if session.isPinned { Image(systemName: "pin").senkoIcon(SenkoIconSize.small).accessibilityLabel("Pinned conversation").foregroundStyle(SenkoColor.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .readsInOwnDirection(title)
            let subtitle = session.documentRef.map { "\(AppLocalized(DocumentSessionRow.appName(for: $0.kind))) · \(preview)" } ?? preview
            Text(verbatim: subtitle)
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(search.isEmpty ? 1 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .readsInOwnDirection(subtitle)
            if let folder = folders.first(where: { $0.id == session.folderId }) {
                Label(folder.name, systemImage: "folder").senkoType(.micro).foregroundStyle(SenkoColor.secondary)
            }
        }.frame(maxWidth: .infinity, minHeight: 58, alignment: .leading).padding(.vertical, 12).contentShape(Rectangle())
    }
    /// Spoken label for a document chat; nil leaves an ordinary row's own text.
    private func documentRowLabel(_ session: ChatSession) -> String? {
        guard let ref = session.documentRef else { return nil }
        let title = session.title?.isEmpty == false ? session.title! : ref.name
        return AppLocalized("\(title), \(AppLocalized(DocumentSessionRow.appName(for: ref.kind))) document chat")
    }
    private func historyRow(_ session: ChatSession) -> some View {
        VStack(spacing: 12) {
            HStack {
                Button {
                    if selecting {
                        if selectedIds.contains(session.id) { selectedIds.remove(session.id) } else { selectedIds.insert(session.id) }
                    } else if let ref = session.documentRef {
                        // The editor opens the document with its chat; when it can't, the chat opens as before.
                        performHistoryAction { if !EditorDocumentCatalog.open(ref) { onOpen(session.id) } }
                    } else { performHistoryAction { onOpen(session.id) } }
                } label: {
                    HStack(spacing: 14) {
                        conversationText(session)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        // Reserve the trailing checkmark's space so entering
                        // selection never rewraps previews or shifts the list.
                        SenkoRowGlyph(selectedIds.contains(session.id) ? "checkmark.circle.fill" : "circle", size: SenkoIconSize.large, width: .large)
                            .foregroundStyle(selectedIds.contains(session.id) ? SenkoColor.ember : SenkoColor.line)
                            .opacity(selecting ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("History conversation \(session.id)")
                .modifier(OptionalAccessibilityLabel(label: documentRowLabel(session)))
                .accessibilityAddTraits(selecting && selectedIds.contains(session.id) ? .isSelected : [])
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    SenkoHaptics.play(.actionConfirmed)
                    selecting = true
                    selectedIds.insert(session.id)
                })
                .accessibilityAction(named: "Select conversation") {
                    selecting = true
                    selectedIds.insert(session.id)
                }
                #if targetEnvironment(macCatalyst)
                .padding(.horizontal, SenkoSpace.s12)
                .modifier(MacSidebarRowSurface(isSelected: sidebar && activeSessionId == session.id))
                .contextMenu {
                    if supportsMultipleWindows {
                        Button {
                            openWindow(value: SenkoWindowRoute(sessionId: session.id, chatOnly: true))
                        } label: {
                            Label("Open in new window", systemImage: "macwindow.on.rectangle")
                        }
                    }
                    Button { performHistoryAction { onAction(.togglePin(session.id)) } } label: {
                        Label(session.isPinned ? "Unpin" : "Pin", systemImage: session.isPinned ? "pin.slash" : "pin")
                    }
                    Button { performHistoryAction { onAction(.editTitle(session.id)) } } label: {
                        Label("Rename chat", systemImage: "pencil")
                    }
                    Button { performHistoryAction { onAction(.regenerateTitle(session.id)) } } label: {
                        Label("Regenerate title", systemImage: "arrow.clockwise")
                    }
                    Button { performHistoryAction { onAction(.duplicate(session.id)) } } label: {
                        Label("Duplicate", systemImage: "doc.on.doc")
                    }
                    Button { performHistoryAction { onAction(.moveToFolder(session.id)) } } label: {
                        Label("Move to group", systemImage: "folder")
                    }
                    Menu {
                        Button { performHistoryAction { onAction(.exportJSON(session.id)) } } label: {
                            Label("JSON", systemImage: "doc.badge.gearshape")
                        }
                        Button { performHistoryAction { onAction(.exportText(session.id)) } } label: {
                            Label("Plain text", systemImage: "doc.text")
                        }
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    if SessionLockStore.shared.isLocked(session.id) {
                        Button { performHistoryAction { onAction(.unlockSession(session.id)) } } label: {
                            Label("Remove conversation lock", systemImage: "lock.open")
                        }
                    } else {
                        Button { performHistoryAction { onAction(.lockSession(session.id)) } } label: {
                            Label("Lock conversation", systemImage: "lock")
                        }
                    }
                    if syncEnabled {
                        Button { performHistoryAction { onAction(.forceSync(session.id)) } } label: {
                            Label("Sync conversation", systemImage: "icloud.and.arrow.up")
                        }
                        Button { performHistoryAction { onAction(.forcePull(session.id)) } } label: {
                            Label("Restore from iCloud", systemImage: "icloud.and.arrow.down")
                        }
                    }
                    Divider()
                    Button(role: .destructive) { performHistoryAction { onAction(.delete(session.id)) } } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                #endif

            }
        }
    }
    private func performSessionAction(_ action: SessionMenuAction) {
        pendingSessionAction = action
        actionSession = nil
    }

    private func conversationAction(_ title: LocalizedStringKey, icon: String, action: SessionMenuAction) -> some View {
        Button { performSessionAction(action) } label: {
            Label(title, systemImage: icon).senkoType(.body)
        }
    }

    private func conversationActions(_ session: ChatSession) -> some View {
        NavigationStack {
            List {
                Section {
                    if supportsMultipleWindows {
                        Button {
                            actionSession = nil
                            openWindow(value: SenkoWindowRoute(sessionId: session.id, chatOnly: true))
                        } label: {
                            Label("Open in new window", systemImage: "macwindow.on.rectangle")
                        }
                    }
                    conversationAction("Rename chat", icon: "pencil", action: .editTitle(session.id))
                    conversationAction("Regenerate title", icon: "arrow.clockwise", action: .regenerateTitle(session.id))
                    conversationAction("Duplicate", icon: "doc.on.doc", action: .duplicate(session.id))
                    conversationAction("Move to group", icon: "folder", action: .moveToFolder(session.id))
                    Menu {
                        conversationAction("JSON", icon: "doc.badge.gearshape", action: .exportJSON(session.id))
                        conversationAction("Plain text", icon: "doc.text", action: .exportText(session.id))
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    if SessionLockStore.shared.isLocked(session.id) {
                        conversationAction("Remove conversation lock", icon: "lock.open", action: .unlockSession(session.id))
                    } else { conversationAction("Lock conversation", icon: "lock", action: .lockSession(session.id)) }
                    if syncEnabled {
                        conversationAction("Sync conversation", icon: "icloud.and.arrow.up", action: .forceSync(session.id))
                        conversationAction("Restore from iCloud", icon: "icloud.and.arrow.down", action: .forcePull(session.id))
                    }

                }
                .listRowBackground(SenkoColor.surface)
            }
            .senkoSettingsPage()
            .senkoType(.body)
            .senkoNavigationTitle(Text("Conversation actions"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { actionSession = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .senkoMacSheet(width: 440, height: 500)
    }

    private var historyEmptyState: some View {
        let filtered = !search.isEmpty || hasFilters
        let actionTitle: LocalizedStringKey = hasFilters ? "Clear filters" : filtered ? "Clear search" : "Start a task"
        return SenkoSectionEmpty(filtered ? "No matches" : "No tasks yet",
                                 systemImage: filtered ? "magnifyingglass" : "clock.arrow.circlepath",
                                 message: filtered ? "Try another search or filter." : "Your conversations will appear here.") {
            Button {
                if hasFilters { pinnedOnly = false; groupFilter = nil }
                else if filtered { search = "" }
                else { performHistoryAction { onStart("") } }
            } label: {
                Label(actionTitle, systemImage: filtered ? "xmark" : "square.and.pencil")
            }.buttonStyle(.senko(.secondary, size: .compact))
        }
    }

}

/// Rounded selection and Mac hover surface for sidebar items.
private struct MacSidebarRowSurface: ViewModifier {
    let isSelected: Bool
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    #endif

    func body(content: Content) -> some View {
        content
            #if targetEnvironment(macCatalyst)
            .background(
                isSelected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill)
                    : hovered ? SenkoColor.raised : Color.clear,
                in: RoundedRectangle(cornerRadius: SenkoRadius.md)
            )
            .onHover { hovered = $0 }
            #else
            .background(
                isSelected ? SenkoColor.ember.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: SenkoRadius.md)
            )
            #endif
    }
}

/// The collapsed History handle (the lip at the foot of Home).
enum SenkoHistoryLip {
    /// The extra height of the handle when it names the latest chat.
    static let previewHeight: CGFloat = 20
}

/// Where a drag draws the lip, and where it comes to rest.
enum HistoryLipRelease {
    /// Whether a released lip opens. `translation` and `velocity` are positive downward, `progress` is 1 when open.
    static func rest(progress: CGFloat, translation: CGFloat, velocity: CGFloat, travel: CGFloat) -> Bool {
        // Measured up from closed: a tie goes to the lower stop, and exactly half way has to close.
        SenkoSettle.target(position: progress * travel - translation, velocity: -velocity, stops: [0, travel]) > 0
    }

    /// The drawn distance below fully open. Above open the lip resists, but only as far as the part of the drawer
    /// below the screen (`topGap`) reaches; below closed it stays: past either, it would leave the bottom edge.
    static func offset(_ position: CGFloat, travel: CGFloat, topGap: CGFloat) -> CGFloat {
        min(travel, max(-topGap, SenkoSettle.resisted(position, in: 0...travel)))
    }
}

/// One persistent surface: its offset follows the drag continuously, then settles at an edge.
struct SenkoHistoryDrawer<Content: View>: View {
    @Binding var isExpanded: Bool
    /// Extends under the right and bottom safe areas (iPhone Duo's side rail and home indicator), like a system
    /// sheet, while the handle and content stay inside them.
    var fullBleed = false
    /// The latest chat's title, shown under "History" on the collapsed handle.
    var preview: String? = nil
    /// A group chat has messages the person has not read: a dot on the handle's icon.
    var unread = false
    let onCollapsed: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .subheadline) private var compactHandleHeight = 57.0
    /// iPhone Duo: the handle sits on the home-indicator edge, so give it a bigger target.
    @ScaledMetric(relativeTo: .subheadline) private var duoHandleHeight = 76.0
    @ScaledMetric(relativeTo: .footnote) private var previewHeight = SenkoHistoryLip.previewHeight
    private var handleHeight: CGFloat {
        // The Duo's taller handle already has room for the latest chat's line.
        let named = compactHandleHeight + (preview == nil ? 0 : previewHeight)
        return fullBleed ? max(duoHandleHeight, named) : named
    }
    // Tight corners fit the Duo's outer display when the drawer extends beneath its rail.
    private var cornerRadius: CGFloat { fullBleed ? 8 : 24 }
    /// Phones (iPhone and Duo's outer display): the drawer is laid out on the whole screen, so its corners follow the
    /// display's own (`ConcentricRectangle`): the Duo's D shape, the iPhone's rounded rectangle. iPad keeps its card.
    /// The collapsed handle's top corners on phones: round, as the screen's own corners it opens into.
    private static var handleCornerRadius: CGFloat { 36 }
    private var screenShaped: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    @State private var progress: CGFloat = 0
    @State private var dragOffset: CGFloat = 0
    @State private var catching = SenkoPanelCatch()

    var body: some View {
        GeometryReader { geometry in
            // A reader that ignores the safe area reports no bottom or trailing inset, so take the home indicator's
            // height and the rail's width from the window. Without the bottom inset the collapsed handle sat that
            // far below the space Home reserves for it, leaving an empty band above the drawer.
            let window = WindowMetrics.keyWindow?.safeAreaInsets
            let insets = screenShaped
                ? EdgeInsets(top: 0, leading: window?.left ?? 0, bottom: window?.bottom ?? 0, trailing: window?.right ?? 0)
                : fullBleed ? EdgeInsets(top: 0, leading: 0, bottom: window?.bottom ?? 0, trailing: window?.right ?? 0)
                : EdgeInsets()
            // Screen-shaped, the open drawer stops under the status bar (8 pt below it); with no status bar over the
            // content (Duo: it's in the rail) it fills the display, D shape and all.
            let statusBar = window?.top ?? 0
            let topGap: CGFloat = screenShaped ? (statusBar > 0 ? statusBar + 8 : 0) : 0
            let height = screenShaped ? geometry.size.height : max(geometry.size.height - 8, handleHeight + insets.bottom)
            let travel = max(height - topGap - handleHeight - insets.bottom, 1)
            let resting = (1 - progress) * travel
            let offset = HistoryLipRelease.offset(resting + dragOffset, travel: travel, topGap: topGap)
            let openness = 1 - max(0, offset) / travel
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    Button { isExpanded.toggle() } label: {
                        VStack(spacing: 8) {
                            Capsule().fill(SenkoColor.secondary.opacity(0.4))
                                .frame(width: 38, height: 4)
                            VStack(spacing: SenkoSpace.s2) {
                                HStack(spacing: 7) {
                                    homeIcon("HomeHistory", size: fullBleed ? 24 : 20).accessibilityHidden(true)
                                        .overlay(alignment: .topTrailing) { if unread { PeopleChatUnreadDot() } }
                                    Text("History")
                                }
                                .font(fullBleed ? SenkoType.headline.font(plain: true) : SenkoType.body.font())
                                if let preview {
                                    Text(verbatim: preview).font(SenkoType.footnote.font())
                                        .lineLimit(1).truncationMode(.tail)
                                        .padding(.horizontal, SenkoSpace.s24)
                                }
                            }
                            .opacity(1 - openness)
                            .environment(\.layoutDirection, direction)
                        }
                        .foregroundStyle(SenkoColor.secondary)
                        .padding(.top, fullBleed ? 10 : 8)
                        .frame(maxWidth: .infinity).frame(height: handleHeight - (handleHeight - 44) * openness, alignment: .top)
                        .contentShape(Rectangle())
                        .padding(.leading, insets.leading).padding(.trailing, insets.trailing)
                    }
                    .buttonStyle(.plain)
                    .gesture(HistoryHandleGesture(onChanged: { translation in
                        catching.follow(translation, rest: resting, in: 0...travel) { dragOffset = $0 }
                    }, onEnded: { translation, velocity, cancelled in
                        let moved = catching.end() + translation
                        // A drag the system took over (go Home, switch apps) leaves the drawer where it was.
                        let expand = HistoryLipRelease.rest(progress: progress, translation: cancelled ? 0 : moved,
                                                            velocity: cancelled ? 0 : velocity, travel: travel)
                        if expand != isExpanded { isExpanded = expand }
                        else { settle() }
                    }))
                    .accessibilityLabel(isExpanded ? "Close history" : "Open history")
                    .accessibilityValue(isExpanded ? "" : preview ?? "")
                    .zIndex(1)
                    content()
                        .environment(\.layoutDirection, direction)
                        // Screen-shaped, the list never peeks below a collapsed drawer: it fades in over the first
                        // quarter of the opening. (A fixed band hid it, but drew a line across the rising list, and
                        // faded out, the list's top blinked in where it had been.)
                        .opacity(screenShaped ? min(1, openness * 4) : 1)
                        // The list draws rows past its own frame; clipped only at the drawer's foot, they showed in the
                        // home indicator's band and blinked as the list recycled them.
                        .clipped()
                        .padding(.leading, insets.leading).padding(.trailing, insets.trailing)
                        // Screen-shaped, the drawer's foot sits `topGap` below the screen: the list ends above it.
                        .padding(.bottom, insets.bottom + topGap)
                        .frame(maxWidth: .infinity)
                        .frame(height: height - (handleHeight - (handleHeight - 44) * openness))
                        .contentShape(Rectangle())
                        .clipped()
                        // Collapsed, the list lies below the handle: touches there are not the drawer's.
                        .allowsHitTesting(openness > 0.01)
                        .accessibilityHidden(openness < 0.95)
                        .gesture(HistoryPullGesture(enabled: isExpanded, onChanged: { translation in
                            catching.follow(max(0, translation), rest: resting, in: 0...travel) { dragOffset = $0 }
                        }, onEnded: { translation, velocity, cancelled in
                            catching.end()
                            let projected = translation + velocity * 0.2
                            if !cancelled && projected > min(180, travel * 0.3) {
                                isExpanded = false
                            } else {
                                settle()
                            }
                        }))
                }
                .frame(height: height)
                .background(SenkoColor.paper)
                .clipShape(drawerShape(openness: openness))
                .overlay(alignment: .top) {
                    // Open at the bottom: the side lines carry on through the strip beneath, down to the screen edge.
                    // Screen-shaped, the sides are the screen's own edges: the line runs along the top and its corners
                    // only, fading out down the sides. Where the open drawer reaches the screen's top (Duo: no status
                    // bar over it) its top is the screen's edge too, so the line fades out as it opens.
                    if screenShaped {
                        drawerShape(openness: openness)
                            .stroke(SenkoColor.line, lineWidth: SenkoBorder.regular)
                            .mask(alignment: .top) {
                                LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom)
                                    .frame(height: 96)
                            }
                            .opacity(topGap > 0 ? 1 : 1 - openness)
                            .allowsHitTesting(false)
                    } else {
                        DrawerOutline(radius: cornerRadius)
                            .stroke(SenkoColor.line, lineWidth: SenkoBorder.regular)
                            .padding(SenkoBorder.hairline)
                            .allowsHitTesting(false)
                    }
                }
                // The slide is an offset, never a layout move: the shape is resolved on the laid-out frame (the whole
                // screen), so its corners stay the display's wherever the drawer is.
                .senkoPanel(at: offset, catching: catching) { drawer, drawn in
                    // Never above the screen's top: the foot would leave the bottom edge.
                    drawer.offset(y: max(0, topGap + drawn))
                }
                if insets.bottom > 0 && !screenShaped {
                    // Fixed under the handle, so the list never peeks below a collapsed drawer.
                    SenkoColor.paper
                        .overlay {
                            // Stroked like the outline above, so the two lines meet without a step.
                            DrawerOutline(radius: 0, sidesOnly: true)
                                .stroke(SenkoColor.line, lineWidth: SenkoBorder.regular)
                                .padding(.horizontal, SenkoBorder.hairline)
                        }
                        .frame(height: insets.bottom)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: screenShaped ? .infinity : 680)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .clipped()
            .background {
                // Dim the whole screen, including the system bars. Only the
                // moving drawer is clipped to the content's safe-area bounds.
                SenkoColor.scrim.opacity(openness)
                    .ignoresSafeArea()
                    .allowsHitTesting(openness > 0.01)
                    .accessibilityHidden(true)
                    .onTapGesture { isExpanded = false }
            }
        }
        .ignoresSafeArea(.container, edges: screenShaped ? .all : fullBleed ? [.trailing, .bottom] : [])
        // The rail is hardware on the physical right in both directions, and `insets.trailing` is its width: in a
        // left-to-right island, `.trailing` above names that edge. The handle and content get the reading direction back.
        .keepsLeftToRight()
        .onAppear { progress = isExpanded ? 1 : 0 }
        .onChange(of: isExpanded) { _, _ in settle() }
    }

    /// The drawer's outline. Screen-shaped: round at the top only, the collapsed handle's top included, so the shape
    /// it rises with is the one it fills the screen with. The foot is square: the screen's own corners round it (a
    /// concentric foot took one radius for both corners, and on the Duo's D shape cut a wedge out of the other).
    private func drawerShape(openness: CGFloat) -> AnyShape {
        if screenShaped {
            // The concentric radius follows where the drawer is drawn, so the collapsed handle (far from the screen's
            // top) would get only the minimum: a large one keeps the handle round, and open it meets the screen's.
            return AnyShape(ConcentricRectangle(uniformTopCorners: .concentric(minimum: .fixed(Self.handleCornerRadius)),
                                                uniformBottomCorners: .fixed(0)))
        }
        return AnyShape(UnevenRoundedRectangle(topLeadingRadius: cornerRadius, topTrailingRadius: cornerRadius))
    }

    private func settle() {
        // The settle spring, not an eased token: the drawer follows the finger and this settle takes
        // over from the drag on release, so it has to carry on from the hand's movement.
        withAnimation(reduceMotion ? nil : SenkoMotion.settle, completionCriteria: .removed) {
            progress = isExpanded ? 1 : 0
            dragOffset = 0
        } completion: {
            if !isExpanded { onCollapsed() }
        }
    }
}

/// The drawer's outline: rounded top corners and both sides, open at the bottom.
/// `sidesOnly` draws just the two side lines, for the strip beneath the drawer.
private struct DrawerOutline: Shape {
    let radius: CGFloat
    var sidesOnly = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if sidesOnly {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            return path
        }
        let r = min(radius, rect.width / 2, rect.height)
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + r), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}

/// The handle's drag. It begins only on a mostly vertical movement, so a sideways swipe along the bottom of the
/// screen (switching apps) never moves the drawer, and it reports a drag the system cancels.
private struct HistoryHandleGesture: UIGestureRecognizerRepresentable {
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat, Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // Window coordinates remain stable as the drawer follows the finger.
        let translation = pan.translation(in: pan.view?.window).y
        switch pan.state {
        case .began, .changed:
            onChanged(translation)
        case .ended, .cancelled, .failed:
            onEnded(translation, pan.velocity(in: pan.view?.window).y, pan.state != .ended)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view?.window)
            return abs(velocity.y) > abs(velocity.x)
        }
    }
}

/// Accept only a downward pull that starts at the top of the vertical list.
/// UIKit arbitration lets row swipes and ordinary list scrolling win otherwise.
private struct HistoryPullGesture: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat, Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // Window coordinates remain stable as the drawer follows the finger.
        let translation = pan.translation(in: pan.view?.window).y
        let velocity = pan.velocity(in: pan.view?.window).y
        switch pan.state {
        case .began:
            context.coordinator.takeOverScroll()
            onChanged(translation)
        case .changed:
            onChanged(translation)
        case .ended, .cancelled, .failed:
            context.coordinator.restoreScroll()
            onEnded(translation, velocity, pan.state != .ended)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = false
        private weak var scrollView: UIScrollView?
        private var startedAtTop = false
        private var pausedScroll = false

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard enabled else { return false }
            var view = touch.view
            scrollView = nil
            while let current = view {
                if let scroll = current as? UIScrollView {
                    // Leave nested horizontal scrolling to its owner.
                    if scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                    scrollView = scroll
                    break
                }
                view = current.superview
            }
            guard let scrollView else { return false }
            startedAtTop = scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 1
            return startedAtTop
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, startedAtTop, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view?.window)
            return velocity.y > 0 && velocity.y > abs(velocity.x)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other === scrollView?.panGestureRecognizer
        }

        func takeOverScroll() {
            guard let scrollView else { return }
            pausedScroll = scrollView.panGestureRecognizer.isEnabled
            scrollView.panGestureRecognizer.isEnabled = false
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top), animated: false)
        }

        func restoreScroll() {
            if pausedScroll { scrollView?.panGestureRecognizer.isEnabled = true }
            pausedScroll = false
        }

        deinit {
            // Also release the list if navigation removes the drawer mid-gesture.
            MainActor.assumeIsolated { restoreScroll() }
        }
    }
}

private extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
}

/// A local, illustrative story. No example runs a tool, books travel, or asks for access.
struct SenkoIntroduction: View {
    /// Forward-to-end, mirrored by SF Symbols in right-to-left (DirectionalSymbolTests).
    static let skipSymbol = "arrow.forward.to.line"
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0

    private var title: LocalizedStringKey {
        switch step {
        case 0: return "identity_intro_title_idea"
        case 1: return "identity_intro_title_create"
        default: return "identity_intro_title_yours"
        }
    }
    private var subtitle: LocalizedStringKey {
        switch step {
        case 0: return "identity_intro_subtitle_idea"
        case 1: return "identity_intro_subtitle_create"
        default: return "Turn what you find into something you can use."
        }
    }
    private var action: LocalizedStringKey {
        switch step {
        case 0: return "See what unfolds"
        case 1: return "Keep going"
        default: return "Try your first idea"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image("SenkoMark").renderingMode(.template).resizable().frame(width: 28, height: 28)
                    .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                Text("senko").font(.custom("Manrope-Bold", fixedSize: 25)).tracking(-1) // style: exception (Brand marks and mascot: the senko wordmark keeps its fixed drawn size)
                Spacer()
                // Skip leaves the steps for good: a navigation glyph that points where "Keep going" does (the end of the
                // line, so it mirrors), not a transport one.
                Button(action: onDone) { Label("Skip", systemImage: Self.skipSymbol) }
                    .buttonStyle(.senko(.secondary, size: .compact)).fixedSize(horizontal: true, vertical: false)
            }.padding(.horizontal, 28).frame(maxWidth: 600)
            ScrollView {
                VStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(title).senkoType(.display)
                            .foregroundStyle(step == 0 ? SenkoColor.ember : SenkoColor.ink)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text(subtitle).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    IdentityIntroductionScene(page: step)
                }.padding(.horizontal, 28).padding(.vertical, 20)
                    .frame(maxWidth: 600).frame(maxWidth: .infinity)
            }
            .id(step)
            .transition(reduceMotion ? .identity : .opacity)
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(0..<3) { index in
                            Capsule().fill(index == step ? SenkoColor.ember : SenkoColor.line)
                                .frame(width: index == step ? 26 : 8, height: 5)
                        }
                    }.accessibilityHidden(true)
                    Text("\(step + 1) of 3").senkoType(.caption).foregroundStyle(SenkoColor.secondary).padding(.leading, SenkoSpace.s6)
                    Spacer()
                    if step > 0 {
                        Button { move(to: step - 1) } label: { Label("Back", systemImage: "chevron.backward") }
                            .buttonStyle(.senko(.secondary, size: .compact)).fixedSize(horizontal: true, vertical: false)
                    }
                }.frame(minHeight: 48)
                Button {
                    if step < 2 { move(to: step + 1) } else { onDone() }
                } label: {
                    Label(action, systemImage: "arrow.forward")
                }.buttonStyle(.senko(.primary, arrangement: .forward))
                    .accessibilityIdentifier("onboarding.next")
            }.padding(.horizontal, 28).padding(.bottom, 16).frame(maxWidth: 600)
        }
        .foregroundStyle(SenkoColor.ink).tint(SenkoColor.ember)
        .background(SenkoColor.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func move(to page: Int) {
        withSenkoAnimation(.standard, reduceMotion: reduceMotion) { step = page }
    }
}

/// Clearly labeled illustrations, not live tasks or simulated progress.
private struct IdentityIntroductionScene: View {
    let page: Int
    var body: some View {
        VStack(spacing: 14) {
            IdentityExample(kind: page * 2, compact: false, delay: 0.2)
                .modifier(IdentityReveal(delay: 0))
            IdentityExample(kind: page * 2 + 1, compact: true, delay: 0.7)
                .modifier(IdentityReveal(delay: 0.12))
        }
    }
}

private struct IdentityExample: View {
    let kind: Int
    let compact: Bool
    var delay: Double = 0
    private var title: LocalizedStringKey {
        ["identity_sheets", "identity_docs", "identity_photos", "identity_slides", "identity_websites", "identity_organize"][kind]
    }
    private var surface: Color {
        [SenkoColor.sage, SenkoColor.sand, SenkoColor.lilac, SenkoColor.peach, SenkoColor.peach, SenkoColor.sage][kind]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).senkoType(.title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: SenkoSpace.s12)
                Text("EXAMPLE").senkoType(.micro)
                    .foregroundStyle(SenkoColor.ink.opacity(0.7))
            }
            IdentityDrawing(kind: kind, delay: delay).frame(height: compact ? 70 : 150)
                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
                .accessibilityHidden(true)
        }
        .padding(22).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.example.\(kind)")
    }
}

/// Illustrations only, never live progress. Each example plays one pass of its work (cells settle, lines
/// write, shapes enter) and then rests; Reduce Motion shows the finished artwork at once.
private struct IdentityDrawing: View {
    let kind: Int
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var finished = false

    var body: some View {
        TimelineView(.animation(paused: finished || reduceMotion)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(start) - delay
            let t = finished || reduceMotion ? 1 : CGFloat(min(max(elapsed / SenkoMotion.loopPass, 0), 1))
            Canvas { context, size in draw(context, size, t) }
        }
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(delay + SenkoMotion.loopPass + 0.1))
            finished = true
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ t: CGFloat) {
        let w = size.width, h = size.height
        let ink = SenkoColor.ink, accent = SenkoColor.ember
        func step(_ a: CGFloat, _ b: CGFloat) -> CGFloat { SenkoMotion.step(t, a, b) }
        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color, _ radius: CGFloat = 4, alpha: CGFloat = 1) {
            guard alpha > 0, width > 0, height > 0 else { return }
            let shape = Path(roundedRect: CGRect(x: x*w, y: y*h, width: width*w, height: height*h), cornerRadius: radius)
            context.fill(shape, with: .color(color.opacity(alpha)))
        }
        func line(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat, _ color: Color, _ thickness: CGFloat = 1, drawn: CGFloat = 1) {
            guard drawn > 0 else { return }
            var path = Path(); path.move(to: CGPoint(x: x*w, y: y*h))
            path.addLine(to: CGPoint(x: (x + (endX - x) * drawn)*w, y: (y + (endY - y) * drawn)*h))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: thickness, lineCap: .round))
        }
        switch kind {
        case 0: // A sheet: cells fill row by row, the total settles, then the bar chart grows.
            rect(0, 0, 1, 1, SenkoColor.surface, 8)
            rect(0, 0, 1, 0.2, ink.opacity(0.08), 0, alpha: step(0, 0.2))
            let grid = step(0.05, 0.3)
            for row in 1...4 { line(0, CGFloat(row)/5, 1, CGFloat(row)/5, ink.opacity(0.13 * grid)) }
            for col in 1...3 { line(CGFloat(col)/4, 0, CGFloat(col)/4, 1, ink.opacity(0.13 * grid)) }
            for row in 1...3 {
                let p = step(0.12 + CGFloat(row) * 0.1, 0.42 + CGFloat(row) * 0.1)
                rect(0.04, CGFloat(row)*0.2+0.08, 0.13 * p, 0.035, ink.opacity(0.42), alpha: p)
                rect(0.30, CGFloat(row)*0.2+0.08, 0.1 * p, 0.035, ink.opacity(0.25), alpha: p)
                rect(0.55, CGFloat(row)*0.2+0.08, 0.12 * p, 0.035, ink.opacity(0.25), alpha: p)
            }
            rect(0.75, 0.8, 0.25, 0.2, accent.opacity(0.18), 0, alpha: step(0.55, 0.7))
            for col in 0...2 {
                let p = step(0.55 + CGFloat(col) * 0.1, 0.85 + CGFloat(col) * 0.1)
                let height = (0.1 + CGFloat(col) * 0.13) * p
                rect(0.79+CGFloat(col)*0.06, 0.75 - height, 0.035, height, accent)
            }
        case 1: // A document: the margin and title draw, then the lines write in.
            let margin = step(0, 0.3)
            rect(0, 0, 0.04, margin, accent)
            rect(0.10, 0.04, 0.45 * step(0.15, 0.45), 0.13, ink)
            for row in 0...2 {
                let p = step(0.4 + CGFloat(row) * 0.15, 0.7 + CGFloat(row) * 0.15)
                rect(0.10, 0.38+CGFloat(row)*0.24, (row == 2 ? 0.57 : 0.84) * p, 0.045, ink.opacity(0.3))
            }
        case 2: // A vector image: the sun rises, the hills lift, then selection handles appear.
            rect(0.05, 0.04, 0.90, 0.92, SenkoColor.surface, 5, alpha: step(0, 0.2))
            let sun = step(0.15, 0.5)
            let diameter = h * 0.20 * (0.6 + 0.4 * sun)
            let sunRect = CGRect(x: w*0.66 + (h*0.20 - diameter)/2, y: h*0.18 + h*0.08*(1 - sun) + (h*0.20 - diameter)/2, width: diameter, height: diameter)
            context.fill(Path(ellipseIn: sunRect), with: .color(accent.opacity(0.75 * sun)))
            let hills = step(0.3, 0.65)
            var mountain = Path(); mountain.move(to: CGPoint(x: w*0.08, y: h*0.88))
            for point in [CGPoint(x:w*0.36,y:h*0.32), CGPoint(x:w*0.57,y:h*0.69), CGPoint(x:w*0.72,y:h*0.48), CGPoint(x:w*0.92,y:h*0.88)] { mountain.addLine(to: point) }
            mountain.closeSubpath()
            context.fill(mountain.applying(CGAffineTransform(translationX: 0, y: h * 0.12 * (1 - hills))), with: .color(SenkoColor.sage.opacity(hills)))
            let handles = step(0.7, 0.9)
            for x in [0.05, 0.95] { for y in [0.04, 0.96] { context.stroke(Path(CGRect(x:w*x-3,y:h*y-3,width:6,height:6)), with:.color(ink.opacity(handles)),lineWidth:SenkoBorder.regular) } }
        case 3: // A slide: the title enters, then the copper panel, then its circle draws.
            rect(0, 0, 0.64, 1, SenkoColor.surface, 6, alpha: step(0, 0.2))
            let title = step(0.15, 0.4)
            rect(0.06 - 0.05 * (1 - title), 0.18, 0.37, 0.12, ink, alpha: title)
            rect(0.06, 0.44, 0.24 * step(0.3, 0.55), 0.05, ink.opacity(0.4))
            rect(0.06, 0.62, 0.31 * step(0.4, 0.65), 0.05, ink.opacity(0.4))
            let panel = step(0.45, 0.75)
            rect(0.70 + 0.1 * (1 - panel), 0, 0.30, 1, accent, 6, alpha: panel)
            let circle = Path(ellipseIn: CGRect(x:w*0.77,y:h*0.2,width:w*0.16,height:h*0.6)).trimmedPath(from: 0, to: step(0.7, 1))
            context.stroke(circle, with:.color(SenkoColor.paper),lineWidth:SenkoBorder.strong)
        case 4: // A small website: the hero block grows, its text writes, then the cards stack in.
            rect(0, 0, 1, 1, SenkoColor.surface, 8)
            line(0, 0.15, 1, 0.15, ink.opacity(0.15))
            for i in 0..<3 { rect(0.04+CGFloat(i)*0.04, 0.06, 0.016, 0.026, ink.opacity(0.4), alpha: step(0.05 + CGFloat(i) * 0.05, 0.2 + CGFloat(i) * 0.05)) }
            rect(0.05, 0.22, 0.90, 0.42 * step(0.15, 0.45), accent, 4)
            rect(0.10, 0.32, 0.48 * step(0.4, 0.6), 0.055, SenkoColor.paper)
            rect(0.10, 0.44, 0.34 * step(0.5, 0.7), 0.035, SenkoColor.paper.opacity(0.6))
            for i in 0..<3 {
                let p = step(0.55 + CGFloat(i) * 0.1, 0.8 + CGFloat(i) * 0.1)
                rect(0.05+CGFloat(i)*0.31, 0.72 + 0.08 * (1 - p), 0.28, 0.21, [SenkoColor.sage,SenkoColor.lilac,SenkoColor.sand][i], alpha: p)
            }
        default: // A checklist: each line writes, then its check draws.
            for row in 0..<3 {
                let y = CGFloat(row)*0.35+0.06
                let text = step(0.05 + CGFloat(row) * 0.2, 0.35 + CGFloat(row) * 0.2)
                rect(0.13, y+0.05, (row == 2 ? 0.48 : 0.74) * text, 0.05, ink.opacity(0.4))
                let check = step(0.3 + CGFloat(row) * 0.2, 0.5 + CGFloat(row) * 0.2)
                line(0.01, y+0.07, 0.035, y+0.15, accent, 2, drawn: min(check / 0.4, 1))
                line(0.035, y+0.15, 0.075, y, accent, 2, drawn: max((check - 0.4) / 0.6, 0))
            }
        }
    }
}

/// Finite entrances; Reduce Motion presents completed artwork immediately.
private struct IdentityReveal: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    func body(content: Content) -> some View {
        content.opacity(appeared || reduceMotion ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 12)
            .task {
                guard !reduceMotion else { appeared = true; return }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                withSenkoAnimation(.entrance) { appeared = true }
            }
    }
}

/// The shared copper-line motif used by onboarding and the subscription invitation.
struct SenkoLinework: View {
    var broad = false
    var body: some View {
        Canvas { context, size in
            if broad {
                for index in 0..<6 {
                    let radius = CGFloat(90 + index * 43)
                    let ellipse = CGRect(x: size.width * 1.15 - radius, y: -140 - radius * 0.72, width: radius * 2, height: radius * 1.44)
                    context.stroke(Path(ellipseIn: ellipse), with: .color(SenkoColor.ember.opacity(0.07)), lineWidth: 1.5) // style: exception (Brand marks and mascot: the copper linework motif behind the mark)
                }
            } else {
            for index in 0..<9 {
                let offset = CGFloat(index) * 18
                var path = Path()
                path.move(to: CGPoint(x: size.width * 0.48 + offset, y: -30))
                path.addCurve(to: CGPoint(x: size.width + 30, y: size.height * 0.85 + offset),
                    control1: CGPoint(x: size.width * 0.26 + offset, y: size.height * 0.55),
                    control2: CGPoint(x: size.width * 0.92 + offset, y: size.height * 0.28))
                context.stroke(path, with: .color(SenkoColor.ember.opacity(0.10)), lineWidth: 0.8) // style: exception (Brand marks and mascot: the copper linework motif behind the mark)
            }
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

enum SenkoFolderAction { case pin, rename, newChat, remove, delete }

/// Pending notifications belong to Senko; this does not read the Apple Reminders library.
private struct SenkoHomeReminders: View {
    let ready: Bool
    let onStart: (String) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var reminders: [SenkoHomeReminder] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !reminders.isEmpty {
            HStack {
                Label("Reminders", systemImage: "bell").senkoType(.headline)
                Spacer()
                Button { onStart("Schedule a reminder notification with apple-notification. Ask me what to remember and when before scheduling it.") } label: {
                    Label("Add", systemImage: "plus").senkoType(.body).frame(minHeight: SenkoControl.hitArea)
                }.disabled(!ready).accessibilityLabel("Set a reminder")
            }
            Text("Scheduled by Senko").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            SenkoHomeReminderRows(reminders: reminders)
            }
        }.padding(.top, reminders.isEmpty ? 0 : 12)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }
    }

    @MainActor private func refresh() async {
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        reminders = requests.filter { !$0.identifier.hasPrefix(SuggestionScheduler.idPrefix) }.compactMap { request in
            let date: Date?
            if let trigger = request.trigger as? UNCalendarNotificationTrigger { date = trigger.nextTriggerDate() }
            else if let trigger = request.trigger as? UNTimeIntervalNotificationTrigger { date = trigger.nextTriggerDate() }
            else { date = nil }
            guard let date, date > Date() else { return nil }
            return SenkoHomeReminder(id: request.identifier, title: request.content.title.isEmpty ? "Reminder" : request.content.title, date: date)
        }.sorted { $0.date < $1.date }
    }
}

struct SenkoHomeReminder: Identifiable {
    let id: String
    let title: String
    let date: Date
}

/// The first three reminders, and the rest behind "See all".
struct SenkoHomeReminderRows: View {
    let reminders: [SenkoHomeReminder]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // No spacing around the reveal: closed, it must add no gap. The gap is inside it.
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(reminders.prefix(3)) { row($0) }
                }
                if reminders.count > 3 {
                    SenkoReveal(isOpen: expanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(reminders.dropFirst(3)) { row($0) }
                        }.padding(.top, 8)
                    }
                }
            }
            if reminders.count > 3 {
                Button { expanded.toggle() } label: {
                    Label(expanded ? "Show less" : "See all (\(reminders.count))", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .senkoType(.body)
                }.frame(minHeight: SenkoControl.hitArea)
            }
        }
    }

    private func row(_ reminder: SenkoHomeReminder) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(reminder.title).senkoType(.headline, plain: true).lineLimit(2)
            Text(reminder.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
        }.padding(.vertical, 8)
    }
}



struct SenkoComposerEntrance: ViewModifier {
    let draftKey: String
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false

    func body(content: Content) -> some View {
        let visible = settled || !enabled || reduceMotion
        content
            .opacity(visible ? 1 : 0.65)
            .scaleEffect(visible ? 1 : 0.97, anchor: .bottom)
            .offset(y: visible ? 0 : 18)
            .task(id: draftKey) {
                guard enabled, !reduceMotion else { settled = true; return }
                settled = false
                await Task.yield()
                guard !Task.isCancelled else { return }
                withSenkoAnimation(.emphasized) { settled = true }
            }
    }
}



/// Wraps pinned task chips without reducing their touch target or text size.
private struct SenkoHomeTaskFlow: Layout {
    let spacing: CGFloat
    /// Reserve space for Explore beside the last pin, even when its title needs several lines.
    private func arrangement(_ subviews: Subviews, width: CGFloat) -> (CGSize, [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        var rowStart = 0
        func finishRow() {
            for index in rowStart..<frames.count {
                frames[index].origin.y = y + (rowHeight - frames[index].height) / 2
            }
            rowStart = frames.count
        }
        for (index, view) in subviews.enumerated() {
            let reserve = index == subviews.count - 2 ? SenkoControl.hitArea + spacing : 0
            let available = max(SenkoControl.hitArea, width - reserve)
            let size = view.sizeThatFits(ProposedViewSize(width: available, height: nil))
            if x > 0 && x + size.width > available {
                finishRow()
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        finishRow()
        return (CGSize(width: width, height: y + rowHeight), frames)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(subviews, width: proposal.width ?? 320).0
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, arrangement(subviews, width: bounds.width).1) {
            // SwiftUI mirrors a custom layout's placements in right-to-left (ContentWritingDirectionTests), so rows fill
            // from the reading start without help here.
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }
}

private struct SenkoTaskShortcuts: View {
    @Binding var pins: String
    /// Read so a renamed or deleted custom task updates the chips.
    @AppStorage(SenkoCustomTasks.key, store: SenkoCustomTasks.defaults) private var customTasks = Data()
    let ready: Bool
    let explore: () -> Void
    let start: (String) -> Void
    var body: some View {
        // Wrapping keeps pinned tasks and Explore accessible in narrow windows.
        SenkoHomeTaskFlow(spacing: SenkoSpace.s6) {
            ForEach(SenkoHomeTask.pinned(pins)) { task in
                SenkoChip(verbatim: task.title, isSelected: false) { TaskUseLog().record(task.id); start(task.prompt) } icon: {
                    SenkoTaskIcon(task: task, symbol: SenkoIconSize.inline, frame: SenkoIconSize.control)
                }
                .compactIcon()
                .disabled(!ready)
                .contextMenu {
                    Button { moveFirst(task) } label: { Label("Move to first", systemImage: "arrow.up.to.line") }
                    Button(role: .destructive) { pins = SenkoHomeTask.pinned(pins).filter { $0.id != task.id }.map(\.id).joined(separator: ",") } label: {
                        Label("Remove from Home", systemImage: "minus.circle")
                    }
                }
            }
            SenkoCircleButton("plus", label: "Explore tasks", ember: true, action: explore)
        }
    }
    private func moveFirst(_ task: SenkoHomeTask) {
        pins = ([task] + SenkoHomeTask.pinned(pins).filter { $0.id != task.id }).map(\.id).joined(separator: ",")
    }
}

/// Explore tasks: every phone task, grouped by category, with the four Home shortcuts shown as slots above.
/// Close is an ✕; on iPhone Duo's outer display it moves to the side rail.
private struct SenkoTaskExplorer: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var pins: String
    let ready: Bool
    let start: (String) -> Void
    @State private var search = ""
    @State private var replacing: SenkoHomeTask?
    @State private var editing: SenkoCustomTaskDraft?
    @State private var sideRail = WindowMetrics.hasSideRail()
    @AppStorage(SenkoCustomTasks.key, store: SenkoCustomTasks.defaults) private var customData = Data()
    private var custom: [SenkoCustomTask] { SenkoCustomTasks.decode(customData) }
    private var myTasksCategory: String { String(localized: "My tasks") }
    private var matching: [SenkoHomeTask] {
        (custom.map(\.task) + SenkoHomeTask.all).filter {
            search.isEmpty || "\($0.title) \($0.category) \($0.hint)".localizedCaseInsensitiveContains(search)
        }
    }
    /// Without a search, My tasks has its own section with New task, so it is left out here.
    private var categories: [String] {
        matching.reduce(into: []) { if !$0.contains($1.category) && !(search.isEmpty && $1.category == myTasksCategory) { $0.append($1.category) } }
    }
    private var pinned: [SenkoHomeTask] { SenkoHomeTask.pinned(pins) }
    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    Section {
                        SenkoTaskHomeSlots(pinned: pinned)
                            .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
                    }.listRowBackground(SenkoColor.surface)
                }
                if search.isEmpty {
                    Section {
                        ForEach(custom) { row($0.task) }
                        Button { editing = SenkoCustomTaskDraft(task: nil) } label: {
                            HStack(spacing: SenkoSpace.s14) {
                                SenkoRowGlyph("plus", width: .circle, square: true)
                                    .foregroundStyle(SenkoColor.ember)
                                    .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous)
                                        .strokeBorder(SenkoColor.ember.opacity(0.35), style: StrokeStyle(lineWidth: SenkoBorder.regular, dash: [4, 3])))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("New task").senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ember)
                                    Text("Save a request you make often").senkoType(.caption)
                                        .foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.vertical, 8).frame(minHeight: 60).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .disabled(custom.count >= SenkoCustomTasks.limit)
                            .accessibilityIdentifier("tasks.new")
                            .listRowBackground(SenkoColor.surface)
                    } header: { sectionHeader(myTasksCategory) }
                }
                if matching.isEmpty {
                    SenkoSectionEmpty("No matches", systemImage: "magnifyingglass", message: "Try another search or filter.")
                        .listRowBackground(Color.clear)
                }
                ForEach(categories, id: \.self) { category in
                    Section {
                        ForEach(matching.filter { $0.category == category }) { task in
                            row(task)
                        }
                    } header: { sectionHeader(category) }
                }
            }
            .senkoSettingsPage()
            .listStyle(.insetGrouped)
            .listSectionSpacing(20)
            .listRowSeparatorTint(SenkoColor.line)
            .senkoNavigationTitle(Text("Explore tasks"))
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search tasks")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !sideRail { closeButton }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) { closeButton }
            .tracksSideRail($sideRail)
            .confirmationDialog("Replace a Home shortcut", isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), titleVisibility: .visible, presenting: replacing) { new in
                ForEach(pinned) { old in
                    Button(old.title) {
                        pins = pinned.map { $0.id == old.id ? new.id : $0.id }.joined(separator: ",")
                        replacing = nil
                    }
                }
                Button("Cancel", role: .cancel) { replacing = nil }
            } message: { _ in Text("Home has four shortcuts. Choose one to replace.") }
            .sheet(item: $editing) { draft in
                SenkoCustomTaskEditor(original: draft.task) { saved in
                    SenkoCustomTasks.save(saved)
                } onDelete: { id in
                    delete(id)
                }
            }
        }.tint(SenkoColor.ember).presentationDetents([.large]).presentationDragIndicator(.visible)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).senkoType(.footnote, emphasis: true)
            .foregroundStyle(SenkoColor.secondary).textCase(nil)
    }

    private func delete(_ id: String) {
        pins = pinned.filter { $0.id != id }.map(\.id).joined(separator: ",")
        SenkoCustomTasks.delete(id)
    }

    private var closeButton: some View {
        // "Done" stays the accessibility label from the earlier text button.
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel("Done").accessibilityIdentifier("tasks.done")
            #if targetEnvironment(macCatalyst)
            .keyboardShortcut(.escape, modifiers: [])
            #endif
    }

    private func row(_ task: SenkoHomeTask) -> some View {
        let isPinned = isPinned(task)
        return HStack(spacing: 8) {
            Button { TaskUseLog().record(task.id); start(task.prompt) } label: {
                HStack(alignment: .center, spacing: 14) {
                    SenkoTaskIcon(task: task, symbol: SenkoIconSize.control, frame: 20)
                        .foregroundStyle(SenkoColor.ink)
                        .frame(width: 40, height: 40)
                        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(task.hint).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.vertical, 8).frame(minHeight: 60)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!ready)
                .accessibilityLabel("\(task.title), \(task.hint)")
                .accessibilityHint("Opens an editable request in chat")
                .accessibilityIdentifier("Use now")
            // Unpinned: an outlined circle; pinned: the filled ember circle, as on the approved explorer.
            Button { toggle(task) } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin").senkoIcon(SenkoIconSize.control)
                    .foregroundStyle(isPinned ? SenkoColor.onEmber : SenkoColor.secondary)
                    .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
                    .background(isPinned ? SenkoColor.ember : Color.clear, in: Circle())
                    .overlay(Circle().strokeBorder(isPinned ? Color.clear : SenkoColor.line, lineWidth: SenkoBorder.regular))
                    .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                    .contentShape(Rectangle())
                    .senkoAnimation(.standard, value: isPinned)
            }.buttonStyle(.borderless)
                .accessibilityLabel(isPinned ? String(localized: "Remove \(task.title) from Home") : String(localized: "Add \(task.title) to Home"))
                .accessibilityAddTraits(isPinned ? .isSelected : [])
        }.listRowBackground(SenkoColor.surface)
        .modifier(SenkoCustomTaskActions(custom: custom.first { $0.id == task.id }, edit: { editing = SenkoCustomTaskDraft(task: $0) },
                                         delete: { delete($0.id) }))
    }

    private func isPinned(_ task: SenkoHomeTask) -> Bool { pinned.contains { $0.id == task.id } }
    private func toggle(_ task: SenkoHomeTask) {
        let current = pinned
        if isPinned(task) { pins = current.filter { $0.id != task.id }.map(\.id).joined(separator: ",") }
        else if current.count < 4 { pins = (current.map(\.id) + [task.id]).joined(separator: ",") }
        else { replacing = task }
    }
}

/// Identifies one opening of the custom task editor; `task` is nil for a new task.
private struct SenkoCustomTaskDraft: Identifiable {
    let id = UUID()
    let task: SenkoCustomTask?
}

/// Edit and Delete for the person's own tasks, by swipe and by long press. Built-in tasks get neither.
private struct SenkoCustomTaskActions: ViewModifier {
    let custom: SenkoCustomTask?
    let edit: (SenkoCustomTask) -> Void
    let delete: (SenkoCustomTask) -> Void
    func body(content: Content) -> some View {
        if let custom {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) { delete(custom) } label: { Label("Delete", systemImage: "trash") }
                        .tint(SenkoColor.error)
                    Button { edit(custom) } label: { Label("Edit", systemImage: "pencil") }
                        .tint(SenkoColor.secondary)
                }
                .contextMenu {
                    Button { edit(custom) } label: { Label("Edit", systemImage: "pencil") }
                    Button(role: .destructive) { delete(custom) } label: { Label("Delete", systemImage: "trash") }
                }
        } else {
            content
        }
    }
}

/// Create or edit one of the person's own tasks: a name, the request Senko drafts, and a line icon.
/// Close and Save are circles; on iPhone Duo's outer display both move to the side rail.
private struct SenkoCustomTaskEditor: View {
    let original: SenkoCustomTask?
    let onSave: (SenkoCustomTask) -> Void
    let onDelete: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var prompt: String
    @State private var icon: String
    @State private var confirmingDelete = false
    @State private var sideRail = WindowMetrics.hasSideRail()
    @FocusState private var titleFocused: Bool

    init(original: SenkoCustomTask?, onSave: @escaping (SenkoCustomTask) -> Void, onDelete: @escaping (String) -> Void) {
        self.original = original
        self.onSave = onSave
        self.onDelete = onDelete
        _title = State(initialValue: original?.title ?? "")
        _prompt = State(initialValue: original?.prompt ?? "")
        _icon = State(initialValue: original?.icon ?? SenkoCustomTask.icons[0])
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("For example, Plan my week", text: $title)
                        .senkoType(.body).focused($titleFocused)
                        .accessibilityIdentifier("customTask.title")
                        .onChange(of: title) { _, value in
                            if value.count > SenkoCustomTask.titleLimit { title = String(value.prefix(SenkoCustomTask.titleLimit)) }
                        }
                } header: { header("Name") }
                Section {
                    TextField("Describe what you want Senko to do", text: $prompt, axis: .vertical)
                        .senkoType(.body).lineLimit(4...12)
                        .accessibilityIdentifier("customTask.prompt")
                        .onChange(of: prompt) { _, value in
                            if value.count > SenkoCustomTask.promptLimit { prompt = String(value.prefix(SenkoCustomTask.promptLimit)) }
                        }
                } header: { header("What should Senko do?") } footer: {
                    Text("Starting this task opens it as a draft you can edit before sending. It stays on this device.")
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
                        ForEach(SenkoCustomTask.icons, id: \.self) { symbol in
                            let selected = symbol == icon
                            Button { icon = symbol } label: {
                                Image(systemName: symbol).senkoIcon(SenkoIconSize.control)
                                    .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.ink)
                                    .frame(width: 44, height: 44)
                                    .background(selected ? SenkoColor.ember.opacity(0.12) : SenkoColor.raised,
                                                in: RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous)
                                        .strokeBorder(selected ? SenkoColor.ember : Color.clear, lineWidth: SenkoBorder.strong))
                                    .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel(SenkoCustomTask.iconName(symbol))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }.padding(.vertical, 4)
                } header: { header("Icon") }
                if let original {
                    Section {
                        Button(role: .destructive) { confirmingDelete = true } label: {
                            Label("Delete task", systemImage: "trash").senkoType(.body)
                        }.foregroundStyle(SenkoColor.error)
                            .confirmationDialog("Delete \(original.title)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                                Button("Delete task", role: .destructive) {
                                    onDelete(original.id)
                                    dismiss()
                                }
                            } message: { Text("It is also removed from Home.") }
                    }
                }
            }
            // Settings chrome without its editor toolbar role, which adds a system control to iPhone Duo's rail
            // when this sheet stacks over Explore tasks.
            .senkoSettingsPage()
            .listStyle(.insetGrouped)
            .listSectionSpacing(20)
            .listRowSeparatorTint(SenkoColor.line)
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .senkoNavigationTitle(original == nil ? Text("New task") : Text("Edit task"))
            .toolbar {
                // Trailing only: a leading item puts a system control into the Duo rail over our own.
                if !sideRail {
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 4) { closeButton; saveButton }
                    }.sharedBackgroundVisibility(.hidden)
                }
            }
            .sideRailActions(sideRail) { closeButton; saveButton }
            .tracksSideRail($sideRail)
            .onAppear { if original == nil { titleFocused = true } }
        }.tint(SenkoColor.ember).interactiveDismissDisabled(canSave && original == nil)
    }

    private func header(_ text: LocalizedStringKey) -> some View {
        Text(text).senkoType(.footnote, emphasis: true)
            .foregroundStyle(SenkoColor.secondary).textCase(nil)
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel("Close").accessibilityIdentifier("customTask.close")
    }

    private var saveButton: some View {
        Button {
            onSave(SenkoCustomTask(id: original?.id ?? SenkoCustomTask.idPrefix + UUID().uuidString.lowercased(),
                                   title: title, prompt: prompt, icon: icon))
            dismiss()
        } label: {
            Image(systemName: "checkmark").senkoIcon(SenkoIconSize.control, weight: .medium)
                .foregroundStyle(canSave ? SenkoColor.paper : SenkoColor.secondary)
                .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
                .background(canSave ? SenkoColor.ember : SenkoColor.raised, in: Circle())
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!canSave)
            .accessibilityLabel("Save").accessibilityIdentifier("customTask.save")
    }
}

/// The four Home shortcut slots: pinned tasks first, then dashed empty places.
private struct SenkoTaskHomeSlots: View {
    let pinned: [SenkoHomeTask]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "pin.fill").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.ember)
                Text("On Home").senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                Spacer(minLength: SenkoSpace.s8)
                Text("\(pinned.count) of 4").senkoType(.caption, emphasis: true)
                    .foregroundStyle(SenkoColor.ember).monospacedDigit()
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(SenkoColor.ember.opacity(0.10), in: Capsule())
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                ForEach(0..<4, id: \.self) { index in
                    if index < pinned.count {
                        HStack(spacing: 8) {
                            SenkoTaskIcon(task: pinned[index], symbol: SenkoIconSize.inline, frame: SenkoIconSize.inline).foregroundStyle(SenkoColor.ink)
                            Text(pinned[index].title).senkoType(.caption, emphasis: true)
                                .foregroundStyle(SenkoColor.ink).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .background(SenkoColor.paper, in: Capsule())
                            .overlay(Capsule().strokeBorder(SenkoColor.line))
                    } else {
                        Text("Empty").senkoType(.caption)
                            .foregroundStyle(SenkoColor.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(Capsule().strokeBorder(SenkoColor.line, style: StrokeStyle(lineWidth: SenkoBorder.regular, dash: [4, 4])))
                    }
                }
            }
            Text(pinned.count < 4 ? "Pin a task to start it from Home." : "Home is full. Pinning another asks which one to replace.")
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(pinned.count) of 4 Home shortcuts saved")
        .accessibilityValue(pinned.map(\.title).formatted(.list(type: .and)))
    }
}

/// Uses Home's own line icons where they exist, so a task looks the same on Home and here.
/// A task's icon: Senko's drawn art at `frame`, or a system symbol at the `symbol` icon-size token in that frame.
private struct SenkoTaskIcon: View {
    let task: SenkoHomeTask
    let symbol: CGFloat
    let frame: CGFloat
    var body: some View {
        switch task.id {
        case "event", "agenda": homeIcon("HomeCalendar", size: frame)
        case "contacts": homeIcon("HomeContact", size: frame)
        case "files": homeIcon("HomeFiles", size: frame)
        case "document": homeIcon("HomeDoc", size: frame)
        case "csv": homeIcon("HomeSheet", size: frame)
        default: Image(systemName: task.icon).senkoIcon(symbol).frame(width: frame, height: frame)
        }
    }
}

// Pins reference the original creation, so edits remain visible when reopened.
struct SenkoArtifact: Codable, Identifiable {
    let id: String
    let title: String
    var url: URL? { SenkoArtifactStore.resolve(id) }
}

@MainActor
final class SenkoArtifactStore: ObservableObject {
    static let shared = SenkoArtifactStore()
    @Published private(set) var items: [SenkoArtifact]
    @Published private(set) var previewRevision = 0
    private static let key = "senkoArtifactsV1"
    init() {
        items = (UserDefaults.standard.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([SenkoArtifact].self, from: $0)
        }) ?? []
        syncWidget()
        // Once a launch whatever the items: a preview may have changed while the widget could not draw it.
        SenkoArtifactWidgetStore.reload()
    }
    func syncWidget() {
        let locks = SessionLockStore.shared
        SenkoArtifactWidgetStore.sync(Self.widgetItems(items, locked: locks.lockedSessionIds, appLockEnabled: locks.appLockEnabled))
    }
    /// What the Artifacts widget may show. It sits outside the lock, so it follows Spotlight's rule: nothing while
    /// App Lock is on, and never a creation from a locked chat or one whose file is gone.
    static func widgetItems(_ items: [SenkoArtifact], locked: Set<String>, appLockEnabled: Bool) -> [SenkoArtifactWidgetItem] {
        SenkoSpotlightIndex.project(sessions: [], artifacts: items, locked: locked, appLockEnabled: appLockEnabled)
            .map { SenkoArtifactWidgetItem(id: $0.id, title: $0.title) }
    }
    nonisolated static func widgetID(_ identity: String) -> String {
        SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    nonisolated private static var roots: [(String, URL)] {
        [("home:", URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)),
         ("group:", SenkoPaths.containerRoot)]
    }
    nonisolated static func identity(_ url: URL) -> String {
        guard url.isFileURL else { return url.absoluteString }
        let path = url.standardizedFileURL.path
        for (prefix, root) in roots {
            let base = root.standardizedFileURL.path + "/"
            if path.hasPrefix(base) { return prefix + String(path.dropFirst(base.count)) }
        }
        return url.absoluteString
    }
    nonisolated static func resolve(_ id: String) -> URL? {
        for (prefix, root) in roots where id.hasPrefix(prefix) {
            return root.appendingPathComponent(String(id.dropFirst(prefix.count)))
        }
        return URL(string: id)
    }
    nonisolated static func previewFile(_ url: URL) -> URL {
        let digest = widgetID(identity(url))
        return SenkoArtifactWidgetStore.previewFile(digest) ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArtifactPreviews", isDirectory: true).appendingPathComponent(digest + ".jpg")
    }
    func capture(_ url: URL, webView: WKWebView) {
        guard contains(url), webView.bounds.width > 0, webView.bounds.height > 0 else { return }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 480
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            // The snapshot is the screen's size in pixels; the file keeps the preview's (see `previewSide`).
            guard let snapshot = image?.jpegData(compressionQuality: 0.9) else { return }
            let target = Self.previewFile(url)
            Task { @MainActor in
                let saved = await Task.detached(priority: .utility) {
                    guard let data = SenkoArtifactWidgetStore.previewData(snapshot) else { return false }
                    do {
                        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try data.write(to: target, options: .atomic)
                        return true
                    } catch { return false }
                }.value
                if saved { self?.previewRevision += 1; SenkoArtifactWidgetStore.reload() }
            }
        }
    }
    func contains(_ url: URL) -> Bool { items.contains { $0.id == Self.identity(url) } }
    func toggle(_ url: URL, title: String) {
        guard ["file", "http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let id = Self.identity(url)
        if items.contains(where: { $0.id == id }) { items.removeAll { $0.id == id } }
        else {
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            items.insert(SenkoArtifact(id: id, title: name.isEmpty ? (url.isFileURL ? url.deletingPathExtension().lastPathComponent : url.host ?? "Untitled artifact") : name), at: 0)
        }
        save()
    }
    /// After a chat is deleted: pins on files that were kept follow them to their new place
    /// (with their preview), and pins on anything else that was in the chat's folder go away.
    func chatDeleted(folder: URL, moves: [(from: URL, to: URL)]) {
        let gone = Self.identity(folder) + "/"
        var changed = false
        items = items.compactMap { item in
            for move in moves {
                let from = Self.identity(move.from)
                guard item.id == from || item.id.hasPrefix(from + "/"), let old = Self.resolve(item.id) else { continue }
                let id = Self.identity(move.to) + item.id.dropFirst(from.count)
                guard let new = Self.resolve(id) else { continue }
                try? FileManager.default.moveItem(at: Self.previewFile(old), to: Self.previewFile(new))
                changed = true
                return SenkoArtifact(id: id, title: item.title)
            }
            if item.id.hasPrefix(gone) { changed = true; return nil }
            return item
        }
        if changed { save() }
    }
    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.key) }
        syncWidget()
        SenkoShortcutsProvider.updateAppShortcutParameters()
        NotificationCenter.default.post(name: .senkoSearchContentChanged, object: nil)
    }
}

/// Pin or unpin a page or file to Senko Home (a preview's bar, or iPhone Duo's side rail): ember while pinned.
// style: exception (Style composition: a SenkoIconButton (ember pinned, muted not); in iPhone Duo's side rail the rail's own sideRailCircle glyph; over the full-screen page the marked overlay glyph)
struct SenkoArtifactPinButton: View {
    let url: URL
    let title: String
    var webView: WKWebView? = nil
    /// The full-screen page's form: the glyph in a 44 circle on the page's glass, beside its More (as at base).
    var overMedia = false
    @ObservedObject private var store = SenkoArtifactStore.shared
    @Environment(\.isInSideRail) private var inSideRail
    var body: some View {
        let pinned = store.contains(url)
        Group {
            if overMedia {
                Button(action: toggle) {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? SenkoColor.ember : SenkoColor.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
            } else if inSideRail {
                // In the Duo's side rail the pin sits in the same circle as Close and More.
                Button(action: toggle) {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? SenkoColor.ember : SenkoColor.secondary)
                        .sideRailCircle()
                        .foregroundStyle(pinned ? SenkoColor.ember : SenkoColor.secondary)
                }
            } else {
                SenkoCircleButton(pinned ? "pin.fill" : "pin", label: pinned ? "Unpin from Senko Home" : "Pin to Senko Home",
                                  ember: pinned, action: toggle)
            }
        }
        .task(id: webView?.isLoading) {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled, let webView, !webView.isLoading { store.capture(url, webView: webView) }
        }
        .accessibilityLabel(pinned ? "Unpin from Senko Home" : "Pin to Senko Home")
        .disabled(!["file", "http", "https"].contains(url.scheme?.lowercased() ?? ""))
    }

    private func toggle() {
        store.toggle(url, title: title)
        if let webView { store.capture(url, webView: webView) }
    }
}

private struct HomeArtifactPaper: View {
    let accent: Color
    var body: some View {
        Canvas { context, _ in
            let outline = Path { p in
                p.move(to: CGPoint(x: 4, y: 0.5)); p.addLine(to: CGPoint(x: 34, y: 0.5))
                p.addQuadCurve(to: CGPoint(x: 45.5, y: 12), control: CGPoint(x: 45.5, y: 0.5))
                p.addLine(to: CGPoint(x: 45.5, y: 52.5))
                p.addQuadCurve(to: CGPoint(x: 41.5, y: 56.5), control: CGPoint(x: 45.5, y: 56.5))
                p.addLine(to: CGPoint(x: 4.5, y: 56.5))
                p.addQuadCurve(to: CGPoint(x: 0.5, y: 52.5), control: CGPoint(x: 0.5, y: 56.5))
                p.addLine(to: CGPoint(x: 0.5, y: 4.5))
                p.addQuadCurve(to: CGPoint(x: 4, y: 0.5), control: CGPoint(x: 0.5, y: 0.5))
                p.closeSubpath()
            }
            context.fill(outline, with: .color(SenkoColor.surface))
            context.stroke(outline, with: .color(SenkoColor.line), lineWidth: SenkoBorder.regular)
            var fold = Path(); fold.move(to: CGPoint(x: 34.5, y: 0.5))
            fold.addLine(to: CGPoint(x: 34.5, y: 10.5)); fold.addQuadCurve(to: CGPoint(x: 36, y: 12), control: CGPoint(x: 34.5, y: 12))
            fold.addLine(to: CGPoint(x: 45.5, y: 12))
            fold.addQuadCurve(to: CGPoint(x: 34.5, y: 0.5), control: CGPoint(x: 45.5, y: 0.5))
            context.fill(fold, with: .color(SenkoColor.paper))
            context.stroke(fold, with: .color(SenkoColor.line), lineWidth: SenkoBorder.regular)
            context.fill(Capsule().path(in: CGRect(x: 9, y: 46, width: 28, height: 3)), with: .color(accent))
        }
    }
}

/// Every pinned artifact, as preview cards. Close is the Style's ✕; on iPhone Duo's outer display it moves to the side rail.
private struct SenkoArtifactsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                SenkoHomeArtifacts(expanded: true).padding(SenkoSpace.s20)
            }
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text("Artifacts"))
            .senkoSheetClose("Close artifacts", accessibilityID: "home.artifacts.close") { dismiss() }
        }.tint(SenkoColor.ember)
    }
}

struct SenkoHomeArtifacts: View {
    var expanded = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var store = SenkoArtifactStore.shared
    @State private var opened: SenkoArtifact?
    @State private var showingAll = false
    @State private var missingFile = false
    @Environment(\.senkoReduceMotion) private var reduceMotion
    private var displayed: [SenkoArtifact] { expanded ? store.items : Array(store.items.prefix(4)) }
    var body: some View {
        if !store.items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !expanded {
                    Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
                    SenkoSectionHeader(title: "Artifacts", actionID: "home.artifacts.viewAll") { showingAll = true }
                }
                LazyVGrid(columns: expanded
                    ? [GridItem(.adaptive(minimum: 150), spacing: SenkoSpace.s12, alignment: .top)]
                    : Array(repeating: GridItem(.flexible(), spacing: SenkoSpace.s6), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4),
                    spacing: SenkoSpace.s12) {
                    ForEach(displayed) { item in
                        if let url = item.url {
                            Button {
                                if url.isFileURL && !FileManager.default.fileExists(atPath: url.path) { missingFile = true }
                                else { opened = item }
                            } label: {
                                if expanded { SenkoArtifactCard(item: item, url: url, symbol: symbol(for: url), revision: store.previewRevision) }
                                else { artifactIcon(item, url: url).padding(.top, 5).padding(.bottom, 12) }
                            }
                            .buttonStyle(SenkoEntryButtonStyle())
                            .accessibilityLabel(Text(item.title))
                            .accessibilityIdentifier("home.artifact.\(SenkoArtifactStore.widgetID(item.id))")
                            .contextMenu {
                                Button(role: .destructive) {
                                    withSenkoRowChange(reduceMotion: reduceMotion) { store.toggle(url, title: item.title) }
                                } label: {
                                    Label("Remove from Home", systemImage: "trash")
                                }
                            }
                            .senkoRowTransition()
                        }
                    }
                }
            }
            .alert("Artifact unavailable", isPresented: $missingFile) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("The original file is no longer on this device. You can unpin it or recreate it in chat.")
            }
            .sheet(item: $opened) { item in
                if let url = item.url {
                    if url.isFileURL { SenkoHTMLPreviewView(fileURL: url) }
                    else { SenkoLinkPreviewView(url: url, browserPool: nil) }
                }
            }
            .sheet(isPresented: $showingAll) { SenkoArtifactsSheet() }
        }
    }
    private func artifactIcon(_ item: SenkoArtifact, url: URL) -> some View {
        VStack(spacing: 12) {
            ZStack {
                HomeArtifactPaper(accent: stripe(for: url))
                homeIcon(symbol(for: url), size: 24).offset(y: 2)
            }.frame(width: 46, height: 57).accessibilityHidden(true)
            Text(item.title).senkoType(.micro)
                .foregroundStyle(SenkoColor.ink).lineLimit(2)
                .multilineTextAlignment(.center)
        }.frame(minWidth: 48, maxWidth: .infinity, minHeight: 104, alignment: .top)
            .contentShape(Rectangle())
    }
    private func stripe(for url: URL) -> Color {
        switch url.pathExtension.lowercased() {
        case "xls", "xlsx", "csv", "ods": return SenkoColor.success
        case "ppt", "pptx", "odp": return SenkoColor.warning
        case "png", "jpg", "jpeg", "webp", "gif", "heic", "svg": return SenkoColor.ember
        default: return SenkoColor.line
        }
    }

    private func symbol(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "xls", "xlsx", "csv", "ods": return "HomeSheet"
        case "ppt", "pptx", "odp": return "HomeSlides"
        case "png", "jpg", "jpeg", "webp", "gif", "heic", "svg": return "HomePhoto"
        case "mp4", "mov", "webm": return "HomeVideo"
        case "html", "htm": return "HomeBrowser"
        default: return url.isFileURL ? "HomeDoc" : "HomeBrowser"
        }
    }
}


/// A pinned artifact in the full list: its page's picture over its name, on the Style's large card. Every card in
/// a row is the same height (the name keeps room for two lines), and the icon is the one the artifact has on Home.
private struct SenkoArtifactCard: View {
    let item: SenkoArtifact
    let url: URL
    /// Home's drawn icon for the artifact's kind.
    let symbol: String
    let revision: Int
    @State private var preview: UIImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(SenkoColor.paper).aspectRatio(1.6, contentMode: .fit)
                .overlay {
                    GeometryReader { proxy in
                        if let preview {
                            Image(uiImage: preview).resizable().scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top).clipped()
                        } else {
                            homeIcon(symbol, size: SenkoIconSize.display).foregroundStyle(SenkoColor.secondary)
                                .frame(width: proxy.size.width, height: proxy.size.height)
                        }
                    }.accessibilityHidden(true)
                }
            // A light page would otherwise run into the card.
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s8) {
                homeIcon(symbol, size: SenkoIconSize.inline).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    // A drawn icon has no baseline: a fifth of it hangs under the line, as a symbol's would.
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - $0.height / 5 }
                Text(item.title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(SenkoSpace.s12)
        }
        .senkoCard(large: true)
        .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
        .task(id: "\(item.id)-\(revision)") {
            let file = SenkoArtifactStore.previewFile(url)
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: file) }.value
            preview = data.flatMap { UIImage(data: $0) }
        }
    }
}


struct SenkoSelectionSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.sheet))
                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sheet).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
        } else {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: SenkoRadius.sheet))
        }
    }
}


/// Store prices replace these explicit previews once subscription products are configured.
struct SenkoSubscriptionSheet: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var purchases = SenkoPurchases.shared
    @State private var catalog = SenkoPricingCatalog.preview
    @State private var selectedID = "plus"
    @State private var hasChosen = false
    @State private var showingDetails = false
    @State private var windowHeight = WindowMetrics.keyWindow?.bounds.height ?? 0
    @State private var sideRail = WindowMetrics.hasSideRail()
    var allowanceReached = false
    var tokenPacks = false
    /// A pinned footer would cover the plan choices at accessibility text sizes or in
    /// short windows (the iPhone Duo outer display), so it scrolls with the content there.
    /// The window, not the sheet, decides: the sheet is short while it animates in.
    private var inlineFooter: Bool {
        dynamicTypeSize.isAccessibilitySize || (windowHeight > 0 && windowHeight < 760)
    }
    private var offers: [SenkoPlanOffer] { tokenPacks ? catalog.tokenPacks : catalog.plans }
    private var selection: SenkoPlanOffer? { offers.first { $0.id == selectedID } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image("SenkoMark").resizable().frame(width: 26, height: 26).accessibilityHidden(true)
                            Text(tokenPacks ? "Top up" : "Senko plans")
                                .senkoType(.display).accessibilityAddTraits(.isHeader)
                        }
                        Text(tokenPacks ? "A one-time boost for chat."
                             : allowanceReached ? "Your current allowance can’t cover this request. Find a plan with more room."
                             : "Phone tasks, images and voice, together.")
                            .foregroundStyle(SenkoColor.secondary).senkoType(.body)
                    }.padding(SenkoSpace.s18).frame(maxWidth: .infinity, alignment: .leading)
                        .background { SenkoLinework() }.background(SenkoColor.promo)
                        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.xl))
                    if !tokenPacks, let recommended = offers.first(where: { $0.featured == true }) {
                        Label("\(recommended.name) · Recommended", systemImage: "checkmark.seal")
                            .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ember)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: tokenPacks || dynamicTypeSize.isAccessibilitySize ? 1 : 3), spacing: 8) {
                        ForEach(offers) { offer in offerRow(offer) }
                    }
                    if !tokenPacks, let selection {
                        VStack(alignment: .leading, spacing: 12) {
                            Label(planSummary(selection), systemImage: "text.bubble")
                            if selection.images != nil, selection.speechCharacters != nil {
                                Label("Create and edit images", systemImage: "photo")
                                Label("Natural voice conversations", systemImage: "waveform")
                            }
                        }.senkoType(.body).foregroundStyle(SenkoColor.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(SenkoSpace.s18)
                            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
                    }
                    if tokenPacks {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Chat only · Images and voice not included", systemImage: "text.bubble")
                                .senkoType(.body, emphasis: true)
                            Text("Usage includes your messages, Senko’s replies and conversation context. Longer chats and complex tasks use more.")
                                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        }
                    }
                    DisclosureGroup(isExpanded: $showingDetails) {
                        Text(tokenPacks ? AppLocalized("Refills add extra chat usage. Images and spoken replies have separate allowances. Refills do not expire. They are used after your included chat allowance runs out and can also be used without an active plan.") + " " + refillAmounts
                             : AppLocalized("Chat has a 5-hour limit and a weekly limit. Each window starts with your first request and resets independently. Longer conversations and complex tasks use more of your allowance. Images and voice have separate limits."))
                            .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).padding(.top, SenkoSpace.s8)
                    } label: {
                        Text("How allowances work").senkoType(.body)
                    }.tint(SenkoColor.secondary)
                    .animation(SenkoMotion.animation(.emphasized, reduceMotion: reduceMotion), value: showingDetails)
                }.padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 24)
                    .frame(maxWidth: 520).frame(maxWidth: .infinity)
                if inlineFooter { purchaseFooter }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !inlineFooter { purchaseFooter }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                windowHeight = WindowMetrics.keyWindow?.bounds.height ?? windowHeight
            }
            .background(SenkoColor.paper).foregroundStyle(SenkoColor.ink).tint(SenkoColor.ember)
            .toolbar {
                if !sideRail {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close plans")
                    }
                }
            }
            // On the Duo's side rail the ✕ moves there as the rail circle.
            .sideRailActions(sideRail) {
                Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
                    .buttonStyle(.senkoCircle).accessibilityLabel("Close plans")
            }
            .tracksSideRail($sideRail)
        }.presentationDragIndicator(.visible)
        .task {
            purchases.start()
            await purchases.load()
            chooseDefault()
            if let updated: SenkoPricingCatalog = try? await SenkoAPIClient.get("v1/billing/catalog", authenticated: false),
               updated.plans.count == 3, !updated.tokenPacks.isEmpty {
                catalog = updated
                if !hasChosen || !offers.contains(where: { $0.id == selectedID }) { chooseDefault() }
            }
        }
    }
    private var purchaseFooter: some View {
        VStack(spacing: 12) {
            if let selection {
                HStack(alignment: .firstTextBaseline) {
                    Text(tokenPacks ? selection.refillName : selection.name).senkoType(.headline)
                    Spacer()
                    Text(price(selection) + (tokenPacks ? " once" : " / month")).senkoType(.body, emphasis: true)
                }
            }
            if tokenPacks, let selection {
                Text(refillSummary(selection))
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(purchases.available ? (tokenPacks ? "One-time purchase. Unused refill usage does not expire." : "Monthly subscription. Renews automatically until cancelled in App Store settings.") : "Pricing preview. Purchases aren’t available yet.")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).frame(maxWidth: .infinity, alignment: .leading)
            if let message = purchases.message {
                Text(message).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button {
                Task { await purchases.purchase(offer: selectedID, refill: tokenPacks) }
            } label: {
                Label(purchases.processing ? "Processing…" : tokenPacks ? "Buy refill" : "Subscribe", systemImage: "creditcard")
                    .frame(maxWidth: .infinity)
            }
                .buttonStyle(.senko(.primary))
                .disabled(purchases.product(for: selectedID, refill: tokenPacks) == nil || !purchases.available || purchases.awaitingDelivery.contains(purchases.product(for: selectedID, refill: tokenPacks)?.id ?? ""))
                .senkoLoading(purchases.processing || purchases.loading)
            legalLayout {
                Button("Restore purchases") { Task { await purchases.restore() } }
                    .disabled(purchases.processing)
                if purchases.product(for: selectedID, refill: tokenPacks) == nil {
                    Button("Retry") { Task { await purchases.load() } }.disabled(purchases.loading)
                }
                Link("Terms", destination: URL(string: "https://senko.computer/terms")!)
                Link("Privacy", destination: URL(string: "https://senko.computer/policy")!)
            }.senkoType(.caption).frame(minHeight: 32)
        }.padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: 520).frame(maxWidth: .infinity)
            .background(SenkoColor.paper)
            .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.hairline) }
    }
    private var legalLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 18))
    }
    private func credits(_ offer: SenkoPlanOffer) -> Int {
        guard let id = purchases.configuration?.refills[offer.id] else { return offer.tokens }
        return purchases.configuration?.refillCredits[id] ?? offer.tokens
    }
    private func price(_ offer: SenkoPlanOffer) -> String {
        if let product = purchases.product(for: offer.id, refill: tokenPacks) { return product.displayPrice }
        return purchases.available ? "—" : offer.price
    }
    private func chooseDefault() {
        selectedID = offers.first(where: { $0.featured == true })?.id ?? offers.first?.id ?? ""
    }
    /// The smallest offer, which the others are compared with.
    private var baseOffer: SenkoPlanOffer? { offers.min { credits($0) < credits($1) } }

    /// How many times the smallest offer's allowance this one includes, when that is a clean
    /// multiple; nil for the smallest offer itself. Plans scale chat, images and voice together,
    /// so one number compares them without quoting token counts.
    private func multiple(_ offer: SenkoPlanOffer) -> Int? {
        guard let base = baseOffer, base.id != offer.id, credits(base) > 0 else { return nil }
        let ratio = Double(credits(offer)) / Double(credits(base))
        let rounded = ratio.rounded()
        guard rounded >= 2, abs(ratio - rounded) < 0.05 else { return nil }
        return Int(rounded)
    }

    /// True when images and voice grow by the same multiple as chat.
    private func scalesEverything(_ offer: SenkoPlanOffer, by factor: Int) -> Bool {
        guard let base = baseOffer, let images = offer.images, let baseImages = base.images, baseImages > 0,
              let speech = offer.speechCharacters, let baseSpeech = base.speechCharacters, baseSpeech > 0
        else { return false }
        return images == baseImages * factor && speech == baseSpeech * factor
    }

    /// A short, plain comparison: "6× Plus" or "5× Small refill".
    private func comparison(_ offer: SenkoPlanOffer) -> String? {
        guard let factor = multiple(offer), let base = baseOffer else { return nil }
        return String(format: AppLocalized("%1$lld× %2$@"), factor, tokenPacks ? base.refillName : base.name)
    }

    private func planSummary(_ offer: SenkoPlanOffer) -> String {
        guard let factor = multiple(offer), let base = baseOffer else { return offer.usageDescription }
        return scalesEverything(offer, by: factor)
            ? String(format: AppLocalized("%1$lld× the chat, images and voice of %2$@"), factor, base.name)
            : String(format: AppLocalized("%1$lld× the chat of %2$@"), factor, base.name)
    }

    /// The exact amounts, for people who want them: "Small refill: 100,000 tokens, …".
    private var refillAmounts: String {
        offers.map { String(format: AppLocalized("%1$@: %2$@ tokens"), $0.refillName, credits($0).formatted()) }
            .joined(separator: ", ") + "."
    }

    private func refillSummary(_ offer: SenkoPlanOffer) -> String {
        comparison(offer) ?? AppLocalized("Extra chat when you need it")
    }

    private func offerRow(_ offer: SenkoPlanOffer) -> some View {
        let selected = selectedID == offer.id
        return Button {
            hasChosen = true
            withSenkoAnimation(.standard, reduceMotion: reduceMotion) { selectedID = offer.id }
        } label: {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    if tokenPacks {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .senkoIcon(SenkoIconSize.control).foregroundStyle(selected ? SenkoColor.ember : SenkoColor.secondary)
                        VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                            Text(offer.refillName).senkoType(.headline)
                            Text(refillSummary(offer))
                                .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ember)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(price(offer)).senkoType(.headline)
                    } else {
                        VStack(spacing: 10) {
                            HStack(spacing: 4) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .senkoIcon(SenkoIconSize.small).foregroundStyle(selected ? SenkoColor.ember : SenkoColor.secondary)
                                Text(offer.name).senkoType(.body, emphasis: true)
                            }
                            Text(price(offer)).senkoType(.title).monospacedDigit()
                                .lineLimit(1).senkoFit(.moderate)
                            Text(comparison(offer) ?? AppLocalized("Everyday use"))
                                .senkoType(.caption, emphasis: true)
                                .foregroundStyle(comparison(offer) == nil ? SenkoColor.secondary : SenkoColor.ember)
                                .multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity)
                    }
                }
                if tokenPacks {
                    GeometryReader { geometry in
                        let maximum = max(offers.map { credits($0) }.max() ?? 1, 1)
                        let fraction = min(max(Double(credits(offer)) / Double(maximum), 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule().fill(SenkoColor.ember.opacity(0.12))
                            Capsule().fill(SenkoColor.ember)
                                .frame(width: geometry.size.width * fraction)
                        }
                    }.frame(height: 6).padding(.top, 5)
                        .accessibilityHidden(true)
                }
            }.padding(.horizontal, tokenPacks ? 18 : 6).padding(.vertical, 18).frame(maxWidth: .infinity)
                .background(selected ? SenkoColor.ember.opacity(0.06) : SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.lg).stroke(selected ? SenkoColor.ember : SenkoColor.line, lineWidth: selected ? SenkoBorder.strong : SenkoBorder.regular))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The plan invitation (Home shows the compact form): a promotion card on the Style card, not a `SenkoBanner` notice.
/// A tap anywhere on it opens the plans; its action is "Find your plan".
struct SenkoSubscriptionCard: View {
    var compact = false
    @AppStorage("senkoSubscriptionBannerDismissedV1") private var dismissed = false
    @State private var showPlans = false
    @State private var showOpenAI = false
    var body: some View {
        if !dismissed {
            VStack(spacing: SenkoSpace.s4) {
                Group {
                    if compact {
                        Button { showPlans = true } label: {
                            HStack(spacing: SenkoSpace.s10) {
                                SenkoMark.image(size: .large).foregroundStyle(SenkoColor.ember)
                                Text("Find your plan").senkoType(.body, emphasis: true)
                                    .multilineTextAlignment(.leading)
                                Image(systemName: "arrow.forward").senkoIcon(SenkoIconSize.control)
                                    .foregroundStyle(SenkoColor.ember)
                            }
                            .padding(.horizontal, SenkoSpace.s16)
                            .padding(.vertical, SenkoSpace.s16)
                            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(SenkoEntryButtonStyle())
                        .accessibilityLabel("Find your plan")
                        .padding(.trailing, SenkoControl.hitArea + SenkoSpace.s8)
                    } else {
                        fullInvitation
                    }
                }
                .overlay(alignment: compact ? .trailing : .topTrailing) {
                    SenkoCloseButton(label: "Dismiss subscription invitation") { dismissed = true }
                        .padding(SenkoSpace.s4)
                }
                .background { SenkoLinework() }
                .senkoCard(large: true, fill: SenkoColor.promo)
                if !compact {
                    Button { showOpenAI = true } label: { Label("Or connect your OpenAI account", systemImage: "link") }
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).frame(minHeight: 44)
                }
            }
            .sheet(isPresented: $showPlans) { SenkoSubscriptionSheet() }
            .sheet(isPresented: $showOpenAI) {
                if let existing = ProviderConfigStore.shared.instances.first(where: { $0.providerType == .openAI && $0.credentialType == .oauth }) {
                    NavigationStack { ProviderInstanceDetailView(instanceId: existing.id) }
                } else {
                    NavigationStack { AddProviderView(connectOpenAI: true) }
                }
            }
        }
    }

    private var fullInvitation: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s18) {
            Button { showPlans = true } label: {
                VStack(alignment: .leading, spacing: SenkoSpace.s18) {
                    HStack(spacing: SenkoSpace.s20) {
                        Text("Ask it.\nSee it done.").senkoType(.display)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        SenkoMark.image(size: .lockup).foregroundStyle(SenkoColor.ember)
                            .rotationEffect(.degrees(-12))
                            .opacity(0.8).accessibilityHidden(true)
                    }
                    .padding(.trailing, SenkoControl.hitArea)
                    Text("Phone tasks, images and voice. One Senko plan.")
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SenkoEntryButtonStyle())
            Button { showPlans = true } label: { Label("Find your plan", systemImage: "arrow.forward") }
                .buttonStyle(.senko(.primary, arrangement: .forward))
        }
        .padding([.horizontal, .bottom], SenkoSpace.s20).padding(.top, SenkoSpace.s32)
    }
}

extension Notification.Name {
    static let senkoAllowanceReached = Notification.Name("senkoAllowanceReached")
}

enum SenkoAllowanceNotice {
    static func shouldPresent(status: Int, body: Data) -> Bool {
        guard status == 402 || status == 429,
              let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let error = json["error"] as? [String: Any],
              let code = error["code"] as? String,
              ["quota_exceeded", "media_quota_exceeded", "subscription_required"].contains(code) else { return false }
        return true
    }
    static func report(status: Int, body: Data) {
        guard shouldPresent(status: status, body: body) else { return }
        DispatchQueue.main.async { NotificationCenter.default.post(name: .senkoAllowanceReached, object: nil) }
    }
}

/// Applies a spoken label only when one is given.
private struct OptionalAccessibilityLabel: ViewModifier {
    let label: String?
    func body(content: Content) -> some View {
        if let label { content.accessibilityLabel(Text(verbatim: label)) } else { content }
    }
}
