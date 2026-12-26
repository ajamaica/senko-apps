import SwiftUI
import Combine
import UIKit

enum SessionMenuAction {
    case togglePin(String), exportJSON(String), exportText(String), editTitle(String)
    case regenerateTitle(String), lockSession(String), unlockSession(String), duplicate(String)
    case forceSync(String), forcePull(String), select(String), moveToFolder(String), delete(String)
}

struct ContentView: View {
    private let shareLog = AppLogger(category: "Root share delivery")
    @StateObject private var navigation: RootNavigationState
    @StateObject private var actions: RootActionState
    @StateObject private var commands: RootSessionCommands
    @StateObject private var browserPool = BrowserTabPool()
    @Binding var windowRoute: SenkoWindowRoute?
    let windowContext: SenkoWindowContext
    @Environment(\.opensSeparateWindows) private var supportsMultipleWindows
    @Environment(\.openWindow) private var openWindow
    @Environment(\.windowSize) private var windowSize
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var shareCoordinator: ShareCoordinator
    @ObservedObject private var deepLink = DeepLinkCoordinator.shared
    @ObservedObject private var quickActionRouter = QuickActionRouter.shared
    @ObservedObject private var workflow = QuickActionWorkflow.shared
    @ObservedObject private var sidebarActivityTracker = SessionActivityTracker.shared
    @ObservedObject private var sidebarBadgeStore = SessionBadgeStore.shared
    @ObservedObject private var sidebarConcurrencyManager = SessionConcurrencyManager.shared
    @AppStorage("launchScreen") private var launchScreen = 3
    @AppStorage("cloudSync.v2.enabled") private var iCloudSyncEnabled = false
    @AppStorage("appLanguage") private var appLanguage = ""
    @State private var searchRequest = 0
    /// The sync note the root is showing, if any.
    @State private var syncNote: SenkoPassingNote.ID?
    /// Starts pinned (`.all`): `.automatic` turns the sidebar into a hidden
    /// overlay on portrait-width windows such as the iPhone Duo's inner display.
    /// The sidebar already lists conversations, so the detail Home only brings
    /// back its History drawer once the user collapses the sidebar.
    @State private var splitColumns: NavigationSplitViewVisibility = .all
    @State private var didInitialLoad = false
    @StateObject private var bootAnimation: BootAnimationState
    #if targetEnvironment(macCatalyst)
    @State private var appliedDetachedWindowSize = false
    #endif
    /// Set when the launch `.task` first starts. SwiftUI restarts `.task` whenever the root comes back on screen, e.g.
    /// after a UIKit full-screen modal (a card's or artifact's full view) is dismissed; running the launch again
    /// re-opened the last chat on top of itself.
    @State private var startedInitialLoad = false
    /// Column visibility and layout when the scene last left `.active`; see `SplitColumnsHold`.
    /// Waits for the screen over the window to close (`holdLayout`).
    @State private var heldLayout: Task<Void, Never>?
    @State private var heldSplitColumns: (columns: NavigationSplitViewVisibility, wide: Bool)?
    @State private var consumedQuickActionTrigger = 0
    @State private var previousSelectedSessionId: String?
    @State private var previousStackSessionId: String?
    @State private var showTerminal = false
    /// A link's terminal command waiting for the user's confirmation.
    @State private var confirmingTerminalCommand: String?
    /// The exact text the dialog showed: only that is approved.
    @State private var shownTerminalCommand: String?
    @State private var terminalCommandAccepted = false
    /// The kept terminal on show (Production's list, or Home's Terminal).
    @State private var openTerminalID: OpenTerminal?
    @State private var showFiles = false
    @State private var showBrowser = false
    @State private var showVoice = false
    @State private var showAlarmList = false
    @State private var prefilledAutomation: SenkoAutomation?
    @State private var activeToolSheet: RootToolSheet?
    /// The browser's "Chats" closed it: the chat list shows once it is gone.
    @State private var showChatsAfterBrowser = false
    @State private var folderPickerRequest: FolderPickerRequest?
    @State private var exitFolderSelectionOnDismiss = false
    @State private var folderToRename: ChatFolder?
    @State private var renameFolderText = ""
    @State private var renameFolderDesc = ""
    @State private var folderToDissolve: ChatFolder?

    @MainActor init(windowRoute: Binding<SenkoWindowRoute?> = .constant(nil),
                    windowContext: SenkoWindowContext? = nil) {
        let navigation = RootNavigationState()
        let actions = RootActionState()
        _navigation = StateObject(wrappedValue: navigation)
        _actions = StateObject(wrappedValue: actions)
        _commands = StateObject(wrappedValue: RootSessionCommands(navigation: navigation, actions: actions))
        #if targetEnvironment(macCatalyst)
        _browserPool = StateObject(wrappedValue: MacAppWindowBridge.shared.homeBrowserPool)
        #endif
        _windowRoute = windowRoute
        self.windowContext = windowContext ?? SenkoWindowContext()
        let mainWindow = windowRoute.wrappedValue == nil
        _bootAnimation = StateObject(wrappedValue: BootAnimationState(launch: Self.bootLaunch(mainWindow: mainWindow)))
    }

    /// What is known before the first frame; whether the launch stays on Home comes later (`loadInitialContent`).
    @MainActor private static func bootLaunch(mainWindow: Bool) -> BootAnimation.Launch {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        let environment = ProcessInfo.processInfo.environment
        #if targetEnvironment(macCatalyst)
        let mac = true
        #else
        let mac = false
        #endif
        return BootAnimation.Launch(
            showsIntroduction: !defaults.bool(forKey: "permissionWelcomeCompletedV2"),
            locked: SessionLockStore.shared.isLockDueNow,
            mainWindow: mainWindow,
            mac: mac,
            reduceMotion: UIAccessibility.isReduceMotionEnabled,
            // Tests launch with defaults on the command line (`-launchScreen 3`) or under XCTest.
            uiTest: !arguments.isEmpty || environment["XCTestConfigurationFilePath"] != nil
                || environment.keys.contains { $0.hasPrefix("UITEST_") })
    }

    private var sessions: [ChatSession] {
        get { navigation.sessions }
        nonmutating set { navigation.sessions = newValue }
    }
    private var folders: [ChatFolder] {
        get { navigation.folders }
        nonmutating set { navigation.folders = newValue }
    }
    private var selectedSessionId: String? {
        get { navigation.selectedSessionId }
        nonmutating set { navigation.selectedSessionId = newValue }
    }
    private var isWideLayout: Bool { navigation.isWideLayout }
    private var visibleSession: String? {
        isWideLayout ? navigation.selectedSessionId : navigation.currentStackSessionId
    }
    private var useSplit: Bool {
        windowRoute?.chatOnly == true || WindowMetrics.usesSplitNavigation(windowSize: windowSize.orKeyWindowSize, idiom: UIDevice.current.userInterfaceIdiom)
    }
    private var filteredSessions: [ChatSession] {
        guard let matches = navigation.searchMatchedIds else { return sessions }
        return sessions.filter { matches.contains($0.id) }
    }

    var body: some View {
        eventContent
            .modifier(RootWindowActionsBridge(
                newChat: handleNewChatRequest,
                goHome: goHome,
                toggleSidebar: toggleSidebar,
                focusSearch: { searchRequest += 1 },
                openSettings: { activeToolSheet = .settings },
                openTerminal: { resumeTerminal() },
                openFiles: { openFilesApp() },
                openBrowser: { openBrowserApp() },
                openVoice: { openVoiceApp() }
            ))
            .background {
                Button("Search") { searchRequest += 1 }
                    .keyboardShortcut("f", modifiers: .command)
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                    .disabled(visibleSession != nil && !isWideLayout)
            }
            .bootAnimationHost(bootAnimation)
            .onChange(of: visibleSession) { bootAnimation.navigationChanged(leftHome: $1 != nil) }
            .onChange(of: activeToolSheet != nil) { bootAnimation.navigationChanged(leftHome: $1) }
            .modifier(OfficeDocumentPresenter())
            .modifier(VideosPresenter())
            .modifier(ImagesPresenter())
            .modifier(CodePresenter())
            .modifier(SenkoSuiteSiriPresenter(browserPool: browserPool, showBrowser: $showBrowser))
            .modifier(ProductionPresenter(openTerminal: { id in
                #if targetEnvironment(macCatalyst)
                openWindow(value: SenkoAppWindowRoute.terminal(keptId: id, sessionId: nil, initCommand: nil))
                #else
                openTerminalID = OpenTerminal(id: id)
                #endif
            }))
            .modifier(DeckPresenter(audioSession: DeckPresenter.appAudioSession))
            .task {
                guard !startedInitialLoad else { return }
                startedInitialLoad = true
                navigation.isWideLayout = useSplit
                await loadInitialContent()
                navigation.flushPendingBackgroundNavigation()
                consumeColdActions()
            }
            // Only while active: in the background the window is laid out at the other display's size for a
            // moment (iPhone Duo), and switching layouts rebuilds the chat on screen. The return applies it.
            .onChange(of: useSplit) { wide in
                let covered = LayoutChangeGate.isCovered(windowContext.window)
                if LayoutChangeGate.applies(in: scenePhase, covered: covered) { changeLayout(wide) }
                else if covered { holdLayout() }
            }
            .onChange(of: appLanguage) { _ in ViewModelCache.shared.suspendAllForTreeRemount() }
            .onChange(of: scenePhase) { phaseChanged($0) }
    }

    @ViewBuilder private var layout: some View {
        if windowRoute?.chatOnly == true {
            NavigationStack {
                Group {
                    if let id = visibleSession ?? windowRoute?.sessionId { chat(id) }
                    else { home(sidebar: false) }
                }
                .navigationDestination(item: Binding(
                    get: { navigation.peopleChatID.map(PeopleChatDestination.init) },
                    set: { if $0 == nil { navigation.peopleChatID = nil } })) { peopleChat($0.id) }
            }.accessibilityLabel("Detached chat window")
        } else if isWideLayout {
            NavigationSplitView(columnVisibility: $splitColumns) {
                home(sidebar: true)
                    #if targetEnvironment(macCatalyst)
                    .navigationSplitViewColumnWidth(min: 260, ideal: 290, max: 360)
                    #else
                    .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)
                    #endif
                    .appFontScale()
            } detail: {
                if let id = navigation.peopleChatID { peopleChat(id).appFontScale() }
                else if let id = navigation.selectedSessionId { chat(id).appFontScale() }
                else {
                    #if targetEnvironment(macCatalyst)
                    home(sidebar: false, drawer: false).appFontScale()
                    #else
                    home(sidebar: false, drawer: splitColumns == .detailOnly).appFontScale()
                    #endif
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack(path: $navigation.navigationPath) {
                home(sidebar: false)
                    .navigationDestination(for: String.self) { id in chat(id) }
                    .navigationDestination(for: PeopleChatDestination.self) { peopleChat($0.id) }
            }
        }
    }

    private func peopleChat(_ id: String) -> some View {
        PeopleChatScreen(chatID: id).id(PeopleChatDestination(id: id))
    }

    private func chat(_ id: String) -> some View {
        AIChatView(sessionId: DraftSessionID.isDraft(id) ? nil : id,
                   draftId: DraftSessionID.isDraft(id) ? id : nil,
                   initialGroupId: DraftSessionID.groupId(in: id))
            .id(id)
            .onAppear {
                if !isWideLayout { navigation.currentStackSessionId = id }
            }
    }

    private func home(sidebar: Bool, drawer: Bool = true) -> some View {
        SenkoHome(sidebar: sidebar, showsHistoryDrawer: !sidebar && drawer,
                  activeSessionId: navigation.peopleChatID.map { SenkoHistoryEntry.groupChatID($0) }
                      ?? navigation.newSessionRealId ?? visibleSession,
                  searchRequest: searchRequest,
                  onHome: goHome, sessions: filteredSessions,
                  onOpen: { id in if !commands.isSessionHighlighted(id) { openSession(id) } },
                  onStart: { startDraft(prompt: $0) },
                  onSettings: { activeToolSheet = .settings },
                  onBrowser: { openBrowserApp() }, onTerminal: { resumeTerminal() },
                  onFiles: { openFilesApp() },
                  onCameraTask: { startDraft(prompt: $0, attachments: [$1]) },
                  historySessions: filteredSessions, folders: folders,
                  snippets: navigation.searchMatchSnippets, search: $navigation.searchText,
                  selecting: $actions.isSelecting, selectedIds: $actions.selectedIds,
                  onSearch: { navigation.showSearchBar = true },
                  onAction: { if let effect = SessionMenuEffect.of($0, in: sessions) { apply(effect) } },
                  onFolderAction: folderAction,
                  selectionTools: { perform in AnyView(selectionToolbar(perform: perform)) },
                  syncEnabled: iCloudSyncEnabled)
    }

    private var eventContent: some View {
        rootNotificationContent
            .onChange(of: navigation.searchText) { _ in navigation.scheduleSearch() }
            .onChange(of: navigation.selectedSessionId) { selectionChanged($0) }
            .onChange(of: navigation.currentStackSessionId) { stackChanged($0) }
            #if targetEnvironment(macCatalyst)
            .onAppear { syncMacWindowScene() }
            .onChange(of: visibleSession) { _ in syncMacWindowScene() }
            .onChange(of: sessions.map { "\($0.id):\($0.title ?? "")" }) { _ in syncMacWindowScene() }
            #endif
            .onChange(of: navigation.navigationPath.count) { count in
                if count == 0, navigation.pendingBackgroundNavigation == nil {
                    if !isWideLayout { navigation.peopleChatID = nil }
                    navigation.currentStackSessionId = nil
                    resignKeyboard()
                    advanceWorkflow()
                }
            }
            .onChange(of: quickActionRouter.newChatTrigger) { _ in consumeColdActions() }
            .onChange(of: workflow.state) { _ in advanceWorkflow() }
            .onChange(of: shareCoordinator.hasPendingShare) { pending in
                guard windowContext.isTarget(origin: nil) else { return }
                actions.receiveShare(pending, navigation: navigation, share: shareCoordinator)
            }
    }

    private var rootNotificationContent: some View {
        presentationContent
            .onReceive(NotificationCenter.default.publisher(for: .newChatRequested).receive(on: DispatchQueue.main)) { _ in
                guard windowContext.isTarget(origin: nil) else { return }
                handleNewChatRequest()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openSessionFromIntent).receive(on: DispatchQueue.main)) { note in
                guard windowContext.isTarget(origin: nil), let id = note.userInfo?["sessionId"] as? String else { return }
                NotificationNavigationStore.shared.markHandled()
                if visibleSession != id { navigation.switchToSession(id) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .moveInputToSession).receive(on: DispatchQueue.main)) { note in
                guard windowContext.isTarget(origin: nil), let id = note.userInfo?["targetId"] as? String else { return }
                if !isWideLayout || !commands.isSessionHighlighted(id) { navigation.switchToSession(id) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .sessionDidCreate).receive(on: DispatchQueue.main)) { note in sessionCreated(note) }
            .onReceive(NotificationCenter.default.publisher(for: .sessionDidUpdate)
                .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)) { _ in navigation.refreshSessionList() }
            .onReceive(NotificationCenter.default.publisher(for: .cloudSyncDidFetchChanges).receive(on: DispatchQueue.main)) { _ in navigation.refreshSessionList() }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("senkoLocalConversationsErased")).receive(on: DispatchQueue.main)) { _ in
                goHome();sessions = [];folders = [];navigation.refreshSessionList()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dismissAllImmersivePresentations).receive(on: DispatchQueue.main)) { _ in
                activeToolSheet = nil;showBrowser = false;showTerminal = false;openTerminalID = nil;showFiles = false
            }
    }

    /// Home's Terminal continues the terminal used last, or starts the first one.
    private func resumeTerminal() {
        let record = TerminalSessions.shared.mostRecent()
        TerminalSessions.shared.markUsed(record.id)
        #if targetEnvironment(macCatalyst)
        openWindow(value: SenkoAppWindowRoute.terminal(keptId: record.id, sessionId: nil, initCommand: nil))
        #else
        openTerminalID = OpenTerminal(id: record.id)
        #endif
    }

    private func openFilesApp() {
        #if targetEnvironment(macCatalyst)
        openWindow(value: SenkoAppWindowRoute.files(
            rootPath: filesRoot.path,
            initialPath: filesRoot.appendingPathComponent("var/senko").path,
            rootLabel: "/",
            chatId: nil
        ))
        #else
        showFiles = true
        #endif
    }

    private func openBrowserApp() {
        #if targetEnvironment(macCatalyst)
        MacAppWindowBridge.shared.onShowChatsFromBrowser = { [weak navigation] in
            guard let navigation else { return }
            navigation.selectedSessionId = nil
            navigation.currentStackSessionId = nil
        }
        openWindow(value: SenkoAppWindowRoute.browser)
        #else
        showBrowser = true
        #endif
    }

    private func openVoiceApp() {
        #if targetEnvironment(macCatalyst)
        openWindow(value: SenkoAppWindowRoute.voice)
        #else
        showVoice = true
        #endif
    }

    private func sessionCreated(_ note: Notification) {
                if let real = navigation.draftStored(note, visible: visibleSession, in: windowContext) {
                    rememberWindowSession(real)
                }
                navigation.handleSessionCreatedForPendingFolder(note)
                navigation.refreshSessionList()

    }

    private func openSession(_ id: String) { navigation.openSession(id) }
    private func processPendingShare() { _ = actions.stagePendingShare(share: shareCoordinator) }
    private func startDraft(prompt: String = "", attachments: [InputAttachment] = [], source: String? = nil) {
        let id = DraftSessionID.make()
        if !prompt.isEmpty || !attachments.isEmpty {
            ViewModelCache.discardPendingTransfer(reason: "Starting a new draft")
            ViewModelCache.pendingTransfer = .init(targetId: id, inputText: prompt, attachments: attachments, source: source)
        }
        navigation.switchToSession(id)
    }
    private func handleNewChatRequest() {
        consumedQuickActionTrigger = quickActionRouter.newChatTrigger
        switch workflow.state {
        case .ensuringHome: goHome();advanceWorkflow()
        case .pendingDispatch: advanceWorkflow()
        default: startDraft(prompt: quickActionRouter.consumeWidgetDraft() ?? "", source: quickActionRouter.consumeWidgetSource())
        }
    }
    private func goHome() {
        navigation.pendingBackgroundNavigation = nil
        navigation.selectedSessionId = nil
        navigation.currentStackSessionId = nil
        navigation.newSessionRealId = nil
        navigation.activeDraftId = nil
        navigation.peopleChatID = nil
        navigation.commitNavigationPath(NavigationPath(), animated: false)
        resignKeyboard()
    }
    private func toggleSidebar() {
        if windowRoute?.chatOnly == true {
            var route = windowRoute ?? SenkoWindowRoute(sessionId: visibleSession)
            route.chatOnly = false
            windowRoute = route
            splitColumns = .all
            #if targetEnvironment(macCatalyst)
            syncMacWindowScene()
            #endif
            return
        }
        guard isWideLayout else { return }
        splitColumns = splitColumns == .detailOnly ? .all : .detailOnly
    }

    #if targetEnvironment(macCatalyst)
    private func syncMacWindowScene() {
        guard let windowScene = windowContext.window?.windowScene else { return }
        let isDetached = windowRoute?.chatOnly == true
        windowScene.sizeRestrictions?.minimumSize = isDetached
            ? CGSize(width: 480, height: 520)
            : CGSize(width: 780, height: 560)
        if isDetached && !appliedDetachedWindowSize {
            appliedDetachedWindowSize = true
            let currentFrame = windowScene.effectiveGeometry.systemFrame
            if currentFrame.width > 820 {
                let targetWidth: CGFloat = 680
                let targetHeight = min(max(currentFrame.height, 680), 820)
                let frame = CGRect(x: currentFrame.origin.x + 36, y: currentFrame.origin.y + 24,
                                   width: targetWidth, height: targetHeight)
                windowScene.requestGeometryUpdate(.Mac(systemFrame: frame))
            }
        }
        if let activeId = visibleSession {
            if DraftSessionID.isDraft(activeId) {
                windowScene.title = AppLocalized("New Chat") + " — Senko"
            } else if let title = sessions.first(where: { $0.id == activeId })?.title, !title.isEmpty {
                windowScene.title = "\(title) — Senko"
            } else {
                windowScene.title = "Senko"
            }
        } else {
            windowScene.title = "Senko"
        }
    }
    #endif
    /// Waits for the initial load: until it ends, the launch destination could still replace the chat.
    private func advanceWorkflow() {
        guard windowContext.isTarget(origin: nil), didInitialLoad else { return }
        switch workflow.state {
        case .ensuringHome:
            if visibleSession == nil && navigation.navigationPath.isEmpty { workflow.markHome() }
            else { goHome() }
        case .pendingDispatch:
            let id = DraftSessionID.make()
            workflow.attachTargetSession(id)
            navigation.switchToSession(id)
        default: break
        }
    }
    private func consumeColdActions() {
        guard windowContext.isTarget(origin: nil) else { return }
        if UserDefaults.standard.string(forKey: "pendingSettingsReopen") != nil {
            DispatchQueue.main.async { activeToolSheet = .settings }
        }
        DispatchQueue.main.async {
            consumeNewChatTrigger()
            advanceWorkflow()
            receiveDeepLinks()
        }
    }
    private func consumeNewChatTrigger() {
        guard quickActionRouter.newChatTrigger != consumedQuickActionTrigger else { return }
        consumedQuickActionTrigger = quickActionRouter.newChatTrigger
        // This flow raised the trigger and has opened its chat; a draft now would cover it.
        if !workflow.hasOpenedItsChat { handleNewChatRequest() }
    }
    private func selectionChanged(_ id: String?) {
        guard isWideLayout else { return }
        let effect = SessionSwitch.selected(id, previous: previousSelectedSessionId,
                                           draftRealId: navigation.newSessionRealId, draftId: navigation.activeDraftId)
        if let redirect = effect.redirectTo { navigation.selectedSessionId = redirect;return }
        if let leaving = effect.suspend { SessionSwitch.suspendOutgoing(leaving) }
        if effect.clearDraftTracking { navigation.newSessionRealId = nil;navigation.activeDraftId = nil }
        if effect.refreshOutgoingPreview { navigation.scheduleOutgoingPreviewRefresh() }
        previousSelectedSessionId = id
        didShow(id)
        advanceWorkflow()
    }
    private func stackChanged(_ id: String?) {
        guard !isWideLayout else { return }
        if navigation.activeDraftId != id {
            navigation.newSessionRealId = nil
            navigation.activeDraftId = nil
        }
        if let leaving = SessionSwitch.leftOnStack(previous: previousStackSessionId, now: id) {
            SessionSwitch.suspendOutgoing(leaving)
            navigation.scheduleOutgoingPreviewRefresh()
        }
        previousStackSessionId = id
        didShow(id)
    }
    private func didShow(_ id: String?) {
        let shown = SessionSwitch.stored(id, draftRealId: navigation.newSessionRealId, draftId: navigation.activeDraftId)
        AIChatViewModel.activeSessionId = shown
        windowContext.showChat(shown)
        if let shown { SessionBadgeStore.shared.remove(.unread, for: shown) }
        rememberWindowSession(shown)
    }
    private func changeLayout(_ wide: Bool) {
        guard wide != isWideLayout else { return }
        bootAnimation.finish()
        AppLogger(category: "Layout").info("[Layout] split=\(wide) window=\(Int(windowSize.width))x\(Int(windowSize.height)) phase=\(String(describing: scenePhase))")
        let id = visibleSession
        if DraftSessionID.isDraft(id) { ViewModelCache.shared.keepDraftThroughRebuild(id) }
        navigation.isWideLayout = wide
        // Unfolding the Duo (or widening a window) always opens both panes; a
        // hide left over from an earlier wide stint or the resize mustn't stick.
        let groupChat = navigation.peopleChatID
        if wide { splitColumns = .all; navigation.selectedSessionId = id }
        else if let id { navigation.switchToSession(id) }
        // The group chat in the detail column goes back on the stack.
        else if let groupChat {
            navigation.commitNavigationPath(NavigationPath([PeopleChatDestination(id: groupChat)]), animated: false,
                                            peopleChat: groupChat)
        }
        else { navigation.commitNavigationPath(NavigationPath(), animated: false) }
    }
    /// Applies the window's layout once the screen open over it has closed. Left to the return when the app is in the
    /// background then: `phaseChanged` applies the layout.
    private func holdLayout() {
        heldLayout?.cancel()
        heldLayout = Task { @MainActor in
            let window = windowContext
            guard await LayoutChangeGate.uncovered(isCovered: { LayoutChangeGate.isCovered(window.window) }),
                  UIApplication.shared.applicationState == .active else { return }
            changeLayout(LayoutChangeGate.splitOnReturn(window: window.window, chatOnly: windowRoute?.chatOnly == true))
        }
    }
    private func phaseChanged(_ phase: ScenePhase) {
        if phase != .active {
            if heldSplitColumns == nil { heldSplitColumns = (splitColumns, isWideLayout) }
            SyncCore.shared.isAppInBackground = true;return
        }
        let held = heldSplitColumns
        heldSplitColumns = nil
        Task { @MainActor in
            await Task.yield()
            // The live state, not `scenePhase`: this task runs on the copy of the view captured before the change,
            // whose `scenePhase` still reads the old phase, so that check skipped this whole return.
            guard UIApplication.shared.applicationState == .active else { return }
            // `useSplit` also reads the captured environment: a late return task
            // must not undo a newer fold/unfold layout with the old display size.
            if LayoutChangeGate.isCovered(windowContext.window) {
                holdLayout()
            } else {
                changeLayout(LayoutChangeGate.splitOnReturn(window: windowContext.window,
                                                           chatOnly: windowRoute?.chatOnly == true))
            }
            if let columns = SplitColumnsHold.restore(held: held?.columns, heldWide: held?.wide ?? false,
                                                      current: splitColumns, wide: isWideLayout) {
                AppLogger(category: "Layout").info("[Layout] restored split columns \(String(describing: splitColumns)) → \(String(describing: columns)) on return")
                splitColumns = columns
            }
            navigation.flushPendingBackgroundNavigation()
            SyncCore.shared.isAppInBackground = false
            #if DEBUG
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
            if visibleSession == nil { resignKeyboard() }
        }
    }
    private func resignKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var presentationContent: some View {
        deletionContent
            .sheet(item: $activeToolSheet) { tool in
                switch tool {
                case .settings:
                    SettingsSheet(appearance: { AppearanceSettingsView(suspendForRemount: { ViewModelCache.shared.suspendAllForTreeRemount() }) },
                                  chatPreferences: { ChatPreferencesSettingsView() },
                                  eraseConversations: { SenkoEraseLocalConversationsView() },
                                  showTerminal: $showTerminal, browserPool: browserPool)
                        .senkoMacSheet(width: 720, height: 640, minWidth: 560, minHeight: 500)
                case .rootfsManagement:
                    NavigationStack { RootfsManagementView().toolbar { closeToolButton } }
                        .senkoMacSheet(width: 620, height: 560)
                case .browserManagement:
                    NavigationStack { BrowserManagementView(pool: browserPool, presentedAsSheet: true) }
                        .senkoMacSheet(width: 680, height: 580)
                case .syncMigrationDetail:
                    NavigationStack { SyncMigrationDetailView().toolbar { closeToolButton } }
                        .senkoMacSheet(width: 600, height: 520)
                }
            }
            .sheet(isPresented: $showAlarmList) { AlarmListView(presentedAsSheet: true) }
            .sheet(item: $prefilledAutomation) {
                PrefilledAutomationSheet(automation: $0)
                    .senkoMacSheet(width: 620, height: 560)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openAutomationEditorPrefilled).receive(on: DispatchQueue.main)) { note in
                drainSuggestionAction()
            }
            // Same presentation as a pinned artifact tapped on Home: the previews bring their own bar (Close in the
            // Duo side rail), so no outer stack or Done button.
            .sheet(item: $deepLink.pendingArtifact) { artifact in
                if let url = artifact.url {
                    if url.isFileURL { SenkoHTMLPreviewView(fileURL: url).senkoMacSheet(width: 860, height: 680) }
                    else { SenkoLinkPreviewView(url: url, browserPool: browserPool).senkoMacSheet(width: 860, height: 680) }
                }
            }
            // Settings and plain links ask for "the terminal": that is the kept one too. A link
            // that carries a command keeps its own one-off shell, so the command is not typed
            // into whatever the person left running.
            .onChange(of: showTerminal) { _, shown in
                guard shown else { return }
                #if targetEnvironment(macCatalyst)
                showTerminal = false
                if let command = deepLink.terminalInitCommand, !command.isEmpty {
                    deepLink.terminalInitCommand = nil
                    openWindow(value: SenkoAppWindowRoute.terminal(keptId: nil, sessionId: nil, initCommand: command))
                } else {
                    resumeTerminal()
                }
                #else
                guard deepLink.terminalInitCommand?.isEmpty != false else { return }
                showTerminal = false
                resumeTerminal()
                #endif
            }
            #if targetEnvironment(macCatalyst)
            .onChange(of: showBrowser) { _, shown in
                guard shown else { return }
                showBrowser = false
                openBrowserApp()
            }
            #endif
            // A link with a command opens nothing until the user has seen the command.
            .onChange(of: deepLink.pendingTerminalCommand) { _, command in
                if let command { terminalCommandAccepted = false; shownTerminalCommand = command; confirmingTerminalCommand = command }
            }
            .onAppear {
                // A link that launched the app arrived before this view.
                if let command = deepLink.pendingTerminalCommand { shownTerminalCommand = command; confirmingTerminalCommand = command }
            }
            .sheet(isPresented: Binding(get: { confirmingTerminalCommand != nil },
                                        set: { if !$0 { confirmingTerminalCommand = nil } }),
                   onDismiss: {
                       // After the sheet has gone, so the terminal's cover can present.
                       if terminalCommandAccepted, let shown = shownTerminalCommand {
                           deepLink.confirmTerminalCommand(shown: shown)
                       } else {
                           deepLink.cancelTerminalCommand()
                       }
                       terminalCommandAccepted = false
                       shownTerminalCommand = nil
                   }) {
                TerminalCommandConfirmation(command: shownTerminalCommand ?? "") { terminalCommandAccepted = true }
                    .senkoMacSheet(width: 520, height: 340)
            }
            .fullScreenCover(isPresented: $showVoice) {
                SenkoVoiceView()
            }
            .fullScreenCover(isPresented: $showTerminal) {
                NavigationStack {
                    LinuxTerminalView(showCloseButton: true, initCommand: deepLink.terminalInitCommand)
                        .onDisappear { deepLink.terminalInitCommand = nil }
                }
            }
            .fullScreenCover(item: $openTerminalID) { open in
                NavigationStack {
                    if let session = TerminalSessions.shared.session(for: open.id) {
                        LinuxTerminalView(session: session, title: TerminalSessions.shared.title(of: open.id) ?? "",
                                          showCloseButton: true) { TerminalSessions.shared.saveOutput() }
                            .window(.terminal(keptId: open.id, sessionId: nil, initCommand: nil))
                    }
                }
            }
            .fullScreenCover(isPresented: $showFiles) {
                NavigationStack {
                    FileBrowserView(rootPath: filesRoot, initialPath: filesRoot.appendingPathComponent("var/senko"), rootLabel: "/")
                }
            }
            // Ask Senko's panel in the Home browser talks to the Browser chat (spec 2026-11-25 §4.2).
            .fullScreenCover(isPresented: $showBrowser, onDismiss: finishBrowserHandoff) {
                BrowserSheetView(pool: browserPool, isAgentBusy: browserPool.isAgentBrowsing,
                                 showsCloseButton: true, askTarget: .home,
                                 onShowChats: { showChatsAfterBrowser = true;showBrowser = false })
            }
            .onChange(of: deepLink.pendingSettingsTarget) { _ in receiveDeepLinks() }
            .onChange(of: deepLink.showEnvironmentVariables) { _ in receiveDeepLinks() }
            .onChange(of: deepLink.showPermissions) { _ in receiveDeepLinks() }
            .onChange(of: deepLink.pendingRootfsManagement) { _ in receiveDeepLinks() }
            .onChange(of: deepLink.showAlarmList) { _ in receiveDeepLinks() }
            .onChange(of: deepLink.showTerminal) { _ in receiveDeepLinks() }
            .onChange(of: deepLink.pendingSessionId) { _ in receiveDeepLinks() }
            .onChange(of: deepLink.pendingGroupInvite) { _ in receiveDeepLinks() }
            .modifier(PeopleChatPresentation(navigation: navigation, target: { windowContext.isTarget(origin: nil) }))
            .modifier(WebhookNoticePresentation(target: { windowContext.isTarget(origin: nil) }))
            .onChange(of: deepLink.pendingSearchQuery) { query in
                guard windowContext.isTarget(origin: nil), let query else { return }
                goHome();navigation.searchText = query;navigation.showSearchBar = true
            }
    }

    private var closeToolButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { Button("Done") { activeToolSheet = nil } }
    }

    private var deletionContent: some View {
        folderContent
            .sheet(isPresented: $commands.showDeleteConfirm, onDismiss: commands.finishDeletionSheet) {
                DeleteConfirmSheet(info: $commands.deleteInfo, isLoading: commands.isComputingDelete,
                                   onDelete: { commands.deleteSelectedSessions(deleting: $0) })
                    .senkoMacSheet(width: 480, height: 340)
            }
            .sheet(item: $commands.sessionToDelete, onDismiss: { commands.singleDeleteInfo = nil }) { session in
                DeleteConfirmSheet(info: $commands.singleDeleteInfo, isLoading: commands.singleDeleteInfo == nil,
                                   onDelete: { deleting in
                                       commands.deleteSession(session, info: commands.singleDeleteInfo, deleting: deleting)
                                       commands.sessionToDelete = nil
                                   })
                    .senkoMacSheet(width: 480, height: 340)
            }
            .sheet(item: $commands.sessionToEdit) { session in
                SessionEditSheet(session: session) { title, category in
                    commands.saveTitle(session: session, title: title, category: category)
                    commands.sessionToEdit = nil
                }.presentationDetents([.medium])
                    .senkoMacSheet(width: 460, height: 340)
            }
            .sheet(isPresented: $commands.showExportPreview) {
                ExportPreviewSheet(fileURL: commands.exportFileURL, previewURL: commands.exportPreviewURL,
                                   summary: commands.exportSummary)
                    .senkoMacSheet(width: 620, height: 540)
            }
            .overlay {
                if commands.isExporting {
                    VStack(spacing: SenkoSpace.s12) {
                        SenkoSpinner()
                        Text("Export")
                        if let progress = commands.exportProgress { Text("\(progress.done) / \(progress.total)").monospacedDigit() }
                    }.senkoType(.headline, plain: true).padding(SenkoSpace.s24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
                }
            }
            // The sync notes: "Pulling…" is held while the pull runs; the outcome replaces it and goes after 4 s.
            // Clearing takes away only the note shown here, so a newer note stays.
            .onChange(of: actions.forceSyncToast) { _, message in
                guard let message else {
                    if let shown = syncNote { SenkoPassingNote.dismiss(shown) }
                    syncNote = nil
                    return
                }
                syncNote = SenkoPassingNote.show(message, systemImage: "icloud.and.arrow.up",
                                                 duration: message == SyncToastText.pulling ? nil : .milliseconds(4000))
            }
            .onDisappear {
                if let shown = syncNote { SenkoPassingNote.dismiss(shown) }
                syncNote = nil
            }
    }

    private var folderContent: some View {
        layout
            .sheet(item: $folderPickerRequest, onDismiss: {
                if exitFolderSelectionOnDismiss { actions.selectedIds = [];actions.isSelecting = false }
                exitFolderSelectionOnDismiss = false
            }) { request in
                FolderPickerSheet(items: FolderPickerSheet.FolderItem.rows(folders: folders, sessions: sessions),
                                  sessionIds: Array(request.sessionIds), anyFiled: request.anyFiled) { choice in
                    moveSessions(request, choice: choice)
                }.presentationDetents([.medium, .large])
                    .senkoMacSheet(width: 460, height: 480)
            }
            .modifier(FolderAlertsModifier(folderToRename: $folderToRename,
                                           renameFolderText: $renameFolderText, renameFolderDesc: $renameFolderDesc,
                                           folderToDissolve: $folderToDissolve, allFolders: folders,
                                           memberCount: { id in sessions.filter { $0.folderId == id }.count },
                                           onRename: { folder, name, desc in
                                               Task { await ChatStore.shared.renameFolder(folder.id, name: name, desc: desc);navigation.refreshSessionList() }
                                           },
                                           onDissolve: { folder in
                                               Task { _ = await ChatStore.shared.dissolveFolder(folder.id);navigation.refreshSessionList() }
                                           }, onMergeInto: mergeFolders))
    }

    /// An open chat sees the same request and takes it, for a terminal in its own folder. Both opening one left a
    /// second terminal waiting behind the chat's, shown when that one closed.
    private func openLinkedTerminal() {
        Task { @MainActor in
            await Task.yield()
            guard deepLink.showTerminal else { return }
            deepLink.showTerminal = false
            showTerminal = true
        }
    }

    private func receiveDeepLinks() {
        guard windowContext.isTarget(origin: nil) else { return }
        if deepLink.pendingSettingsTarget != nil || deepLink.showEnvironmentVariables || deepLink.showPermissions {
            activeToolSheet = .settings
        }
        if deepLink.pendingRootfsManagement { deepLink.pendingRootfsManagement = false;activeToolSheet = .rootfsManagement }
        if deepLink.showAlarmList { deepLink.showAlarmList = false;showAlarmList = true }
        if deepLink.showTerminal { openLinkedTerminal() }
        if let code = deepLink.pendingGroupInvite {
            deepLink.pendingGroupInvite = nil
            PeopleChatStore.shared.openInvite(code)
        }
        if didInitialLoad, let id = deepLink.pendingSessionId {
            deepLink.pendingSessionId = nil
            if !commands.isSessionHighlighted(id) { navigation.switchToSession(id) }
        }
    }
    private func finishBrowserHandoff() {
        guard showChatsAfterBrowser else { return }
        showChatsAfterBrowser = false
        goHome();searchRequest += 1
    }
    private func selectionToolbar(perform: @escaping (@escaping () -> Void) -> Void) -> some View {
        SessionSelectionToolbar(hasSelection: !actions.selectedIds.isEmpty, syncEnabled: iCloudSyncEnabled,
                                syncing: actions.forceSyncInFlight, perform: perform,
                                onExport: { commands.exportSessions(ids: actions.selectedIds, format: $0) },
                                onMove: { apply(.pickFolder(for: actions.selectedIds, in: sessions)) },
                                onSync: { actions.runForceSyncOnSelection() },
                                onDelete: { commands.requestDelete(actions.selectedIds) })
    }
    private func apply(_ effect: SessionMenuEffect) {
        switch effect {
        case .togglePin(let id): Task { _ = await ChatStore.shared.toggleSessionPin(id);navigation.refreshSessionList() }
        case .export(let ids, let format): commands.exportSessions(ids: ids, format: format)
        case .edit(let session): commands.sessionToEdit = session
        case .regenerateTitle(let id): commands.regenerateTitle(sessionId: id)
        case .lock(let id): SessionLockStore.shared.lock(id)
        case .unlock(let id):
            Task { if await BiometricAuth.authenticate(reason: AppLocalized("Unlock")) { SessionLockStore.shared.unlockPermanently(id) } }
        case .duplicate(let id):
            Task {
                if let copy = await SessionForkManager.shared.duplicateSession(sessionId: id) {
                    navigation.refreshSessionList();navigation.switchToSession(copy.id)
                }
            }
        case .forceSync(let id): actions.runForceSyncOnSelection(singleSession: id)
        case .forcePull(let id): actions.runForcePullOnSession(id, refresh: navigation.refreshSessionList)
        case .select(let id): actions.isSelecting = true;actions.selectedIds = [id]
        case .pickFolder(let ids, let anyFiled, let multi):
            folderPickerRequest = .init(sessionIds: ids, fromMultiSelect: multi, anyFiled: anyFiled)
        case .confirmDelete(let session): commands.requestSingleDelete(session)
        }
    }
    private func folderAction(_ action: SenkoFolderAction, _ folder: ChatFolder) {
        switch action {
        case .pin: Task { _ = await ChatStore.shared.toggleFolderPin(folder.id);navigation.refreshSessionList() }
        case .rename: renameFolderText = folder.name;renameFolderDesc = folder.desc ?? "";folderToRename = folder
        case .newChat: navigation.newChatInFolder(folder.id)
        case .remove: folderToDissolve = folder
        case .delete: commands.requestDeleteFolderWithSessions(folder)
        }
    }
    private func moveSessions(_ request: FolderPickerRequest, choice: FolderPickerSheet.Choice) {
        Task {
            let folder: String?
            switch choice {
            case .existing(let id): folder = id
            case .create(let name, let desc):
                folder = await ChatStore.shared.createFolder(name: name, desc: desc).id
            case .removeFromFolder: folder = nil
            }
            await ChatStore.shared.setFolder(folder, forSessions: Array(request.sessionIds))
            navigation.refreshSessionList()
            exitFolderSelectionOnDismiss = request.fromMultiSelect
            folderPickerRequest = nil
        }
    }
    private func mergeFolders(_ source: ChatFolder, _ target: ChatFolder) {
        let ids = sessions.filter { $0.folderId == source.id }.map(\.id)
        Task {
            await ChatStore.shared.setFolder(target.id, forSessions: ids)
            _ = await ChatStore.shared.dissolveFolder(source.id)
            navigation.refreshSessionList()
        }
    }

private var filesRoot: URL {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = FileBrowserUITestFixture.root { return fixture }
        #endif
        return RuntimeBrowserFiles.root
    }

private func loadInitialContent() async {
        #if DEBUG && targetEnvironment(simulator)
        if FileBrowserUITestFixture.root != nil { showFiles = true }
        Task { await OffloadPermissionWindowRoot.showTourPrompt() }
        if ProcessInfo.processInfo.arguments.contains("--uitest-history") {
            // Isolated fixtures let the UI test confirm deletion without using
            // a person's saved chats or needing a configured AI provider.
            for session in await ChatStore.shared.listSessions() where session.source == "uitest-history" {
                await ChatStore.shared.deleteSessionLocalOnly(session.id)
            }
            for title in ["History test Alpha", "History test Beta", "History test Gamma"] {
                let session = await ChatStore.shared.createSession(modelId: "uitest", title: title, source: "uitest-history")
                await ChatStore.shared.appendMessage(RawMessage(
                    id: UUID().uuidString, sessionId: session.id, role: .user,
                    parts: [.text("A saved conversation for history navigation.")], createdAt: Date()))
            }
        }
        #endif
        sessions = await ChatStore.shared.listSessions()
        folders = await ChatStore.shared.listFolders()
        // A quick action that fired during launch opens its own chat: either
        // the router's trigger isn't consumed yet (.task runs before
        // .onAppear) or the workflow is already past idle.
        let workflowActive: Bool
        if case .idle = QuickActionWorkflow.shared.state { workflowActive = false } else { workflowActive = true }
        let crashLoop = CrashReporter.shared.shouldBypassSessionRestore
        let restored = windowRoute?.sessionId.flatMap { id in
            supportsMultipleWindows && !crashLoop && (DraftSessionID.isDraft(id) || sessions.contains { $0.id == id }) ? id : nil
        }
        let signals = LaunchDestination.Signals(
            deepLinkTarget: windowContext.isTarget(origin: nil) ? deepLink.pendingSessionId : nil,
            windowTarget: restored,
            notificationHandledRecently: NotificationNavigationStore.shared.handledRecently,
            quickActionPending: quickActionRouter.newChatTrigger != consumedQuickActionTrigger || workflowActive,
            shareAlreadyHandled: shareCoordinator.bufferVersion > 0,
            hasPendingShare: shareCoordinator.hasPendingShare,
            crashLoop: crashLoop,
            launchScreen: launchScreen,
            latest: sessions.first.map { ($0.id, $0.updatedAt) },
            isWideLayout: isWideLayout)
        let destination = LaunchDestination.resolve(signals) { NotificationNavigationStore.shared.takePending() }
        if case .stay = destination { bootAnimation.resolve(landsOnHome: true) } else { bootAnimation.resolve(landsOnHome: false) }
        shareLog.info("[Share] .task: launch destination=\(String(describing: destination)) launchScreen=\(launchScreen) sessions=\(sessions.count) quickActionPending=\(signals.quickActionPending) shareHandled=\(signals.shareAlreadyHandled) pendingShare=\(signals.hasPendingShare) bufferVersion=\(shareCoordinator.bufferVersion) workflowActive=\(workflowActive)")
        func openQuietly(_ id: String) {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) { openSession(id) }
        }
        switch destination {
        case .deepLink(let id):
            deepLink.pendingSessionId = nil
            openSession(id)
        case .open(let id):
            openQuietly(id)
        case .newChat:
            openQuietly(DraftSessionID.make())
        case .newChatForShare:
            // Nothing is on screen yet, so the share gets a new chat, stamped
            // on the buffer so a chat restored a moment later can't take it.
            processPendingShare()
            shareLog.info("[Share] .task: buffer stored, bufferVersion=\(shareCoordinator.bufferVersion) buffer=\(shareCoordinator.pendingShareBuffer != nil)")
            let target = DraftSessionID.make()
            shareCoordinator.setBufferTarget(target)
            shareLog.info("[Share] .task: cold launch — opening new session \(target.prefix(16)) for share")
            openQuietly(target)
        case .recoverFromCrashLoop:
            // [T-ios-session-crash-loop] A chat that crashes while loading
            // would reopen on every launch; land on the list instead.
            CrashReporter.shared.clearCrashLoopFlag()
            shareLog.warning("[Share] .task: crash-loop detected — skipping session restore, landing on the session list")
        case .stay:
            break
        }
        // A restored detached window may refer to a conversation deleted elsewhere.
        if windowRoute?.chatOnly == true, selectedSessionId == nil {
            openSession(DraftSessionID.make())
        }
        didInitialLoad = true
        drainSuggestionAction()
    }

    /// Acts on a suggestion tap buffered by the router. Waits for the initial load so Home does not fight the launch
    /// destination, and for the target window so another window does not take it.
    private func drainSuggestionAction() {
        guard didInitialLoad, windowContext.isTarget(origin: nil),
              let action = NotificationNavigationStore.shared.takePendingAction() else { return }
        switch action {
        case .routineEditor(let name, let prompt): prefilledAutomation = SenkoAutomation(name: name, prompt: prompt)
        case .home: goHome()
        }
    }

private func rememberWindowSession(_ sessionId: String?) {
        guard supportsMultipleWindows else { return }
        var route = windowRoute ?? SenkoWindowRoute(sessionId: sessionId)
        route.sessionId = sessionId
        windowRoute = route
    }
}

private enum RootToolSheet: String, Identifiable {
 case settings, rootfsManagement, browserManagement, syncMigrationDetail
 var id: String { rawValue }
}

/// Which kept terminal the root is showing.
private struct OpenTerminal: Identifiable {
    let id: String
}

/// Publishes window menu actions from inside the document/production presenters so menu commands can open Office and Production too.
private struct RootWindowActionsBridge: ViewModifier {
    let newChat: () -> Void
    let goHome: () -> Void
    let toggleSidebar: () -> Void
    let focusSearch: () -> Void
    let openSettings: () -> Void
    let openTerminal: () -> Void
    let openFiles: () -> Void
    let openBrowser: () -> Void
    let openVoice: () -> Void
    @Environment(\.showOfficeDocuments) private var showOfficeDocuments
    @Environment(\.showProduction) private var showProduction

    func body(content: Content) -> some View {
        let actions = SenkoWindowActions(
            newChat: newChat,
            goHome: goHome,
            toggleSidebar: toggleSidebar,
            focusSearch: focusSearch,
            openSettings: openSettings,
            openTerminal: openTerminal,
            openFiles: openFiles,
            openBrowser: openBrowser,
            openVoice: openVoice,
            openOffice: showOfficeDocuments,
            openProduction: showProduction
        )
        content
            .focusedSceneValue(\.senkoWindowActions, actions)
            .environment(\.senkoWindowActions, actions)
    }
}
