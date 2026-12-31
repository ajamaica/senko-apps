import SwiftUI
import UIKit

struct SenkoWindowRoute: Codable, Hashable {
    var id = UUID()
    var sessionId: String?
    // Optional so existing saved windows retain their original layout.
    var chatOnly: Bool? = nil
    /// The run that created this route. A route from an earlier run (or saved by an
    /// older version, so nil) belongs to a window restored after a full close.
    var launchId: UUID? = SenkoWindowRoute.currentLaunch

    static let currentLaunch = UUID()
}

// Navigation actions belong to a scene, even when two chats are visible together.
struct SenkoWindowActions {
    let newChat: () -> Void
    var goHome: (() -> Void)? = nil
    var toggleSidebar: (() -> Void)? = nil
    var focusSearch: (() -> Void)? = nil
    var openSettings: (() -> Void)? = nil
    var openTerminal: (() -> Void)? = nil
    var openFiles: (() -> Void)? = nil
    var openBrowser: (() -> Void)? = nil
    var openVoice: (() -> Void)? = nil
    var openOffice: (() -> Void)? = nil
    var openProduction: (() -> Void)? = nil
}

/// Read the focused window's actions here, never in `SenkoApp` itself.
///
/// ContentView publishes a fresh `SenkoWindowActions` (a closure, so never equal
/// to the last one) on every body pass. Read from `SenkoApp.body`, each new
/// value invalidated the scene, which re-rendered ContentView, which published
/// again: the root view graph re-rendered ~20 times a second. That was silent
/// until a menu opened, then every pass rebuilt the open menu, so it never
/// settled or took a tap. Isolated here, a new value only refreshes the command.
struct SenkoWindowCommands: Commands {
    @FocusedValue(\.senkoWindowActions) private var focusedWindowActions
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") {
                focusedWindowActions?.newChat()
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(focusedWindowActions == nil)

            #if targetEnvironment(macCatalyst)
            Button("New Window") {
                openWindow(value: SenkoWindowRoute())
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            #endif
        }

        #if targetEnvironment(macCatalyst)
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                focusedWindowActions?.openSettings?()
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(focusedWindowActions?.openSettings == nil)
        }

        CommandGroup(after: .sidebar) {
            Button("Toggle Sidebar") {
                focusedWindowActions?.toggleSidebar?()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(focusedWindowActions?.toggleSidebar == nil)

            Button("Home") {
                focusedWindowActions?.goHome?()
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(focusedWindowActions?.goHome == nil)

            Button("Search History") {
                focusedWindowActions?.focusSearch?()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(focusedWindowActions?.focusSearch == nil)
        }

        CommandMenu("Tools") {
            Button("Terminal") {
                focusedWindowActions?.openTerminal?()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(focusedWindowActions?.openTerminal == nil)

            Button("Files") {
                focusedWindowActions?.openFiles?()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(focusedWindowActions?.openFiles == nil)

            Button("Browser") {
                focusedWindowActions?.openBrowser?()
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .disabled(focusedWindowActions?.openBrowser == nil)

            Button("Voice") {
                focusedWindowActions?.openVoice?()
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .disabled(focusedWindowActions?.openVoice == nil)

            Divider()

            Button("Office") {
                focusedWindowActions?.openOffice?()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(focusedWindowActions?.openOffice == nil)

            Button("Production") {
                focusedWindowActions?.openProduction?()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(focusedWindowActions?.openProduction == nil)
        }
        #endif
    }
}

extension View {
    /// Gives modal sheets comfortable desktop dimensions on Mac Catalyst without altering iPhone or iPad sizing.
    @ViewBuilder
    func senkoMacSheet(width: CGFloat, height: CGFloat, minWidth: CGFloat? = nil, minHeight: CGFloat? = nil) -> some View {
        #if targetEnvironment(macCatalyst)
        self
            .frame(minWidth: minWidth ?? min(width, 460), idealWidth: width,
                   minHeight: minHeight ?? min(height, 360), idealHeight: height)
            .presentationSizing(.fitted)
        #else
        self
        #endif
    }
}

extension EnvironmentValues {
    /// True when an app screen (Files, Browser, Office, Production, Terminal, Voice, etc.)
    /// is hosted in its own standalone macOS window rather than a full-screen cover. The window's own controls
    /// close it, so the screen shows no Close. (An iPad app window keeps the screen's Close: a full-screen window
    /// there has no controls of its own.)
    @Entry var senkoIsStandaloneWindow = false
    /// Whether this device shows Senko in more than one window (iPad and Mac). SwiftUI's own
    /// `supportsMultipleWindows` is also true on iPhone Duo, which shows one window: a second one
    /// there replaces the app with a chat that has no way back to Home.
    @Entry var opensSeparateWindows = false
    /// Closes the current standalone app window when invoked.
    @Entry var senkoCloseWindow: (@MainActor () -> Void)? = nil
}

/// Identifies each standalone window for Senko's built-in apps and editors: every one on macOS, and on iPad the ones
/// opened from a screen's window button (`opensInWindow`).
enum SenkoAppWindowRoute: Codable, Hashable {
    case browser
    case chatBrowser(sessionId: String)
    case files(rootPath: String? = nil, initialPath: String? = nil, rootLabel: String? = nil, chatId: String? = nil)
    case terminal(keptId: String? = nil, sessionId: String? = nil, initCommand: String? = nil)
    case voice
    case office
    case officeDocument(url: URL)
    case deck(projectId: UUID?, opensAsk: Bool)
    case production
    case images(projectURL: URL? = nil)
    case videos(projectId: UUID? = nil, sharedMediaURL: URL? = nil)
    case code(projectURL: URL? = nil)
    case camera(requestId: UUID)

    var windowTitle: String {
        switch self {
        case .browser, .chatBrowser: return AppLocalized("Browser") + " — Senko"
        case .files: return AppLocalized("Files") + " — Senko"
        case .terminal(let keptId, _, _):
            if let keptId, let name = MainActor.assumeIsolated({ TerminalSessions.shared.title(of: keptId) }), !name.isEmpty {
                return "\(name) — Senko"
            }
            return AppLocalized("Terminal") + " — Senko"
        case .voice: return AppLocalized("Voice") + " — Senko"
        case .office: return AppLocalized("Office") + " — Senko"
        case .officeDocument(let url): return "\(url.deletingPathExtension().lastPathComponent) — Senko"
        case .deck: return AppLocalized("Slides (Office tab)") + " — Senko"
        case .production: return AppLocalized("Production") + " — Senko"
        case .images: return AppLocalized("Images") + " — Senko"
        case .videos: return AppLocalized("Videos") + " — Senko"
        case .code: return AppLocalized("Code (app name)") + " — Senko"
        case .camera: return AppLocalized("Camera") + " — Senko"
        }
    }

    var defaultSize: CGSize {
        switch self {
        case .browser, .chatBrowser: return CGSize(width: 1120, height: 780)
        case .files: return CGSize(width: 960, height: 680)
        case .terminal: return CGSize(width: 920, height: 620)
        case .voice: return CGSize(width: 620, height: 740)
        case .office: return CGSize(width: 1060, height: 760)
        case .officeDocument: return CGSize(width: 1120, height: 800)
        case .deck: return CGSize(width: 1180, height: 800)
        case .production: return CGSize(width: 1080, height: 780)
        case .images, .videos, .code: return CGSize(width: 1180, height: 800)
        case .camera: return CGSize(width: 860, height: 680)
        }
    }

    var minSize: CGSize {
        switch self {
        case .voice: return CGSize(width: 460, height: 560)
        case .terminal: return CGSize(width: 560, height: 400)
        case .camera: return CGSize(width: 620, height: 500)
        case .files: return CGSize(width: 620, height: 480)
        default: return CGSize(width: 680, height: 520)
        }
    }
}

extension SenkoAppWindowRoute {
    /// A Files route's folder: a file path, or a whole URL for a folder inside the runtime (its own scheme, which a
    /// path alone would lose).
    static func filesLocation(_ text: String) -> URL {
        if text.contains("://"), let url = URL(string: text) { return url }
        return URL(fileURLWithPath: text)
    }
}

/// Bridges non-Codable runtime objects (browser pools, camera callbacks) between
/// the main Senko workspace window and standalone macOS app windows.
@MainActor
final class MacAppWindowBridge {
    static let shared = MacAppWindowBridge()

    let homeBrowserPool = BrowserTabPool()
    var onShowChatsFromBrowser: (() -> Void)?

    struct ChatBrowserContext {
        let pool: BrowserTabPool
        let askTarget: BrowserAskModel.Target?
        let onTakeover: () -> Void
        /// The window closed: the browser goes back to the chat's turn.
        let onTakeoverDone: () -> Void
    }

    private var chatBrowsers: [String: ChatBrowserContext] = [:]
    private var cameraHandlers: [UUID: (String, InputAttachment) -> Void] = [:]
    private var terminalMountHandlers: [String: () -> Void] = [:]

    func registerChatBrowser(sessionId: String, pool: BrowserTabPool, askTarget: BrowserAskModel.Target?,
                             onTakeover: @escaping () -> Void, onTakeoverDone: @escaping () -> Void = {}) {
        chatBrowsers[sessionId] = ChatBrowserContext(pool: pool, askTarget: askTarget, onTakeover: onTakeover,
                                                     onTakeoverDone: onTakeoverDone)
    }

    func chatBrowser(for sessionId: String) -> ChatBrowserContext? {
        chatBrowsers[sessionId]
    }

    func registerTerminalMount(sessionId: String, handler: @escaping () -> Void) {
        terminalMountHandlers[sessionId] = handler
    }

    func runTerminalMount(for sessionId: String) {
        terminalMountHandlers[sessionId]?()
    }

    func registerCameraTask(handler: @escaping (String, InputAttachment) -> Void) -> UUID {
        let id = UUID()
        cameraHandlers[id] = handler
        return id
    }

    func deliverCameraTask(requestId: UUID, prompt: String, attachment: InputAttachment) {
        let handler = cameraHandlers.removeValue(forKey: requestId)
        handler?(prompt, attachment)
    }

    func cancelCameraTask(requestId: UUID) {
        cameraHandlers.removeValue(forKey: requestId)
    }
}

/// Root container for every standalone app window (`SenkoAppWindowRoute`).
@MainActor
struct SenkoAppWindowRoot: View {
    let route: SenkoAppWindowRoute
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @State private var officeInbox: URL?
    @State private var imagesInbox: URL?
    @State private var videosInbox: UUID?
    @State private var videosSharedMedia: URL?
    @State private var codeInbox: URL?
    @State private var seededInboxes = false
    #if !targetEnvironment(macCatalyst)
    @State private var windowBox = VoiceWindowBox()
    #endif

    var body: some View {
        content
            #if targetEnvironment(macCatalyst)
            .background(
                MacAppWindowSceneBridge(title: route.windowTitle, defaultSize: route.defaultSize, minSize: route.minSize)
                    .frame(width: 0, height: 0)
            )
            .environment(\.senkoIsStandaloneWindow, true)
            #else
            .background(VoiceWindowReader(box: windowBox).frame(width: 0, height: 0))
            #endif
            .environment(\.senkoCloseWindow, { close() })
            .tint(SenkoColor.ember)
            .appFontScale()
            .onAppear { seedInboxesIfNeeded() }
    }

    /// A screen's Close in its own window. On iPad a window showing the app itself takes the screen first (a new one
    /// when none is left): a window closed while it holds the screen leaves the Home Screen behind, as if Senko had
    /// closed. The window is then closed for good, not kept in the background where it would come back later.
    private func close() {
        #if targetEnvironment(macCatalyst)
        dismissWindow()
        #else
        guard let own = windowBox.window?.windowScene?.session else { return dismissWindow() }
        UIApplication.shared.requestSceneSessionActivation(SenkoWindowRegistry.shared.workspaceSession, userActivity: nil,
                                                           options: nil, errorHandler: nil)
        // Once the other window has the screen.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            UIApplication.shared.requestSceneSessionDestruction(own, options: nil, errorHandler: nil)
        }
        #endif
    }

    /// An iPad window keeps the screen's Close; a macOS one closes with its own controls.
    private static var screensShowClose: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        true
        #endif
    }

    private func seedInboxesIfNeeded() {
        guard !seededInboxes else { return }
        seededInboxes = true
        switch route {
        case .images(let url): imagesInbox = url
        case .videos(let id, let media): videosInbox = id; videosSharedMedia = media
        case .code(let url): codeInbox = url
        default: break
        }
    }

    @ViewBuilder
    private var content: some View {
        switch route {
        case .browser:
            let pool = MacAppWindowBridge.shared.homeBrowserPool
            BrowserSheetView(pool: pool, isAgentBusy: pool.isAgentBrowsing,
                             showsCloseButton: Self.screensShowClose, askTarget: .home,
                             onShowChats: { MacAppWindowBridge.shared.onShowChatsFromBrowser?() })

        case .chatBrowser(let sessionId):
            if let ctx = MacAppWindowBridge.shared.chatBrowser(for: sessionId) {
                BrowserSheetView(pool: ctx.pool, isAgentBusy: ctx.pool.isAgentBrowsing,
                                 showsCloseButton: Self.screensShowClose, askTarget: ctx.askTarget,
                                 onTakeover: ctx.onTakeover)
                    .onDisappear(perform: ctx.onTakeoverDone)
            } else {
                let pool = MacAppWindowBridge.shared.homeBrowserPool
                BrowserSheetView(pool: pool, isAgentBusy: pool.isAgentBrowsing,
                                 showsCloseButton: Self.screensShowClose, askTarget: .home)
            }

        case .files(let rootPath, let initialPath, let rootLabel, _):
            let root = rootPath.map(SenkoAppWindowRoute.filesLocation) ?? RuntimeBrowserFiles.root
            let initial = initialPath.map(SenkoAppWindowRoute.filesLocation) ?? root.appendingPathComponent("var/senko")
            NavigationStack {
                FileBrowserView(rootPath: root, initialPath: initial, rootLabel: rootLabel ?? "/")
            }

        case .terminal(let keptId, let sessionId, let initCommand):
            NavigationStack {
                if let keptId, let session = TerminalSessions.shared.session(for: keptId) {
                    LinuxTerminalView(session: session, title: TerminalSessions.shared.title(of: keptId) ?? "",
                                      showCloseButton: Self.screensShowClose) { TerminalSessions.shared.saveOutput() }
                        .window(route)
                } else {
                    LinuxTerminalView(sessionId: sessionId, showCloseButton: Self.screensShowClose, initCommand: initCommand)
                        .window(route)
                        .onAppear {
                            if let sessionId { MacAppWindowBridge.shared.runTerminalMount(for: sessionId) }
                        }
                        .onDisappear { DeepLinkCoordinator.shared.terminalInitCommand = nil }
                }
            }

        case .voice:
            SenkoVoiceView()

        case .office:
            OfficeDocumentsView(inbox: $officeInbox) { DeepLinkCoordinator.shared.pendingOfficeDocument = nil }

        case .officeDocument(let url):
            OfficeFileScreen(url: url) { close() }
                .siriOnScreen(SenkoSiriOnScreen.officeEntity(for: url), title: url.deletingPathExtension().lastPathComponent)
                .onDisappear {
                    if DeepLinkCoordinator.shared.pendingOfficeDocument == url {
                        DeepLinkCoordinator.shared.pendingOfficeDocument = nil
                    }
                }

        case .deck(let projectId, let opensAsk):
            DeckScreen(initialProject: projectId, audioSession: DeckPresenter.appAudioSession, opensAsk: opensAsk)

        case .production:
            ProductionScreen { terminalId in
                openWindow(value: SenkoAppWindowRoute.terminal(keptId: terminalId, sessionId: nil, initCommand: nil))
            }

        case .images(let url):
            Group {
                if url == nil { ImagesLibraryView(inbox: $imagesInbox) }
                else { ImagesProjectScreen(inbox: $imagesInbox) { close() } }
            }
                .onDisappear { DeepLinkCoordinator.shared.pendingImageProject = nil }

        case .videos(let id, let media):
            Group {
                if id == nil, media == nil { VideosScreen(inbox: $videosInbox, sharedMedia: $videosSharedMedia) }
                else { VideosScreen(inbox: $videosInbox, sharedMedia: $videosSharedMedia) { close() } }
            }
                .onDisappear { DeepLinkCoordinator.shared.pendingVideoProject = nil }

        case .code(let url):
            Group {
                if url == nil { CodeLibraryView(inbox: $codeInbox) }
                else { CodeProjectScreen(inbox: $codeInbox) { close() } }
            }
                .onDisappear { DeepLinkCoordinator.shared.pendingCodeProject = nil }

        case .camera(let requestId):
            SenkoCameraTaskView { prompt, attachment in
                MacAppWindowBridge.shared.deliverCameraTask(requestId: requestId, prompt: prompt, attachment: attachment)
                close()
            }
            .onDisappear { MacAppWindowBridge.shared.cancelCameraTask(requestId: requestId) }
        }
    }
}

#if targetEnvironment(macCatalyst)
private struct MacAppWindowSceneBridge: UIViewRepresentable {
    let title: String
    let defaultSize: CGSize
    let minSize: CGSize

    final class BridgeView: UIView {
        var title = ""
        var defaultSize = CGSize(width: 1020, height: 740)
        var minSize = CGSize(width: 640, height: 480)
        private var didConfigure = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            configure()
        }

        func configure() {
            guard let windowScene = window?.windowScene else { return }
            windowScene.title = title
            windowScene.sizeRestrictions?.minimumSize = minSize
            if let titlebar = windowScene.titlebar {
                titlebar.titleVisibility = .hidden
                titlebar.toolbarStyle = .unified
                titlebar.separatorStyle = .none
            }
            guard !didConfigure else { return }
            didConfigure = true
            let current = windowScene.effectiveGeometry.systemFrame
            let target = CGRect(x: current.origin.x + 28, y: current.origin.y + 20,
                                width: defaultSize.width, height: defaultSize.height)
            windowScene.requestGeometryUpdate(.Mac(systemFrame: target))
        }
    }

    func makeUIView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.isUserInteractionEnabled = false
        view.title = title
        view.defaultSize = defaultSize
        view.minSize = minSize
        return view
    }

    func updateUIView(_ uiView: BridgeView, context: Context) {
        uiView.title = title
        uiView.defaultSize = defaultSize
        uiView.minSize = minSize
        uiView.configure()
    }
}
#endif

private struct SenkoWindowActionsKey: EnvironmentKey {
    static let defaultValue: SenkoWindowActions? = nil
}

extension EnvironmentValues {
    var senkoWindowActions: SenkoWindowActions? {
        get { self[SenkoWindowActionsKey.self] }
        set { self[SenkoWindowActionsKey.self] = newValue }
    }
}

private struct SenkoFocusedWindowActionsKey: FocusedValueKey {
    typealias Value = SenkoWindowActions
}

extension FocusedValues {
    var senkoWindowActions: SenkoWindowActions? {
        get { self[SenkoFocusedWindowActionsKey.self] }
        set { self[SenkoFocusedWindowActionsKey.self] = newValue }
    }
}

@MainActor
final class SenkoWindowContext: ObservableObject {
    let id = UUID()
    weak var window: UIWindow?
    /// False while the window is blank at launch (adopting or about to close), so requests never target it.
    var participates = true
    /// Blank for now, but about to show the app. Windows it replaces can close.
    var adopting = false
    /// Chats this window currently shows.
    var sessionIds: Set<String> = []
    /// The registry this window is tracked by. Replaced in tests.
    var registry = SenkoWindowRegistry.shared

    /// Replaces the chat this window shows and republishes the list of visible chats.
    func showChat(_ id: String?) {
        sessionIds = id.map { [$0] } ?? []
        registry.publishVisibleChats()
    }

    func isTarget(origin: String?) -> Bool {
        registry.isTarget(self, origin: origin)
    }
}

struct SenkoWindowReader: UIViewRepresentable {
    let context: SenkoWindowContext
    final class WindowView: UIView {
        var context: SenkoWindowContext?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            sync(window)
        }
        func sync(_ window: UIWindow?) {
            guard let context else { return }
            context.window = window
            if window != nil {
                context.registry.register(context)
            } else {
                context.registry.unregister(context)
            }
        }
    }
    func makeUIView(context: Context) -> WindowView {
        let view = WindowView()
        view.context = self.context
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView: WindowView, context: Context) {
        uiView.context = self.context
        uiView.sync(uiView.window)
    }
}
