import SwiftUI
import CoreSpotlight

/// One window's launch decision. `@StateObject` builds it once per window identity, so
/// `init` re-evaluations never ask the shared policy again.
@MainActor final class LaunchWindowState: ObservableObject {
    /// Shared by every window of this run, so main is claimed at most once.
    static var policy = LaunchWindowPolicy()

    private static let log = AppLogger(category: "App window")

    static var supportsMultipleWindows: Bool {
        LaunchWindowPolicy.supportsMultipleWindows(idiom: UIDevice.current.userInterfaceIdiom,
                                                   scenesEnabled: UIApplication.shared.supportsMultipleScenes)
    }

    @Published var decision: LaunchWindowDecision
    /// Made with the decision, so a blank window is never registered as taking requests.
    let windowContext = SenkoWindowContext()

    init(route: SenkoWindowRoute?, supportsMultipleWindows: Bool? = nil) {
        decision = Self.policy.decide(route: route, supportsMultipleWindows: supportsMultipleWindows ?? Self.supportsMultipleWindows)
        windowContext.participates = decision == .keep
        windowContext.adopting = decision == .adopt
    }

    /// The window shows the app from now on.
    func finishAdoption() {
        windowContext.participates = true
        windowContext.adopting = false
        decision = .keep
    }

    /// Closes the restored windows that didn't connect at launch. Only the first call does anything.
    static func closeUnconnectedWindows() {
        let sessions = UIApplication.shared.openSessions
        let descriptors = sessions.map {
            LaunchSession(id: $0.persistentIdentifier, isAppWindow: $0.role == .windowApplication, isConnected: $0.scene != nil)
        }
        let closing = policy.sessionsToClose(descriptors, supportsMultipleWindows: supportsMultipleWindows)
        for session in sessions where closing.contains(session.persistentIdentifier) {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { error in
                log.warning("Unconnected window could not close: \(error.localizedDescription)")
            }
        }
    }
}

@MainActor struct AppWindowRoot: View {
    @Binding var windowRoute: SenkoWindowRoute?
    @ObservedObject var share: ShareCoordinator
    @ObservedObject private var locks = SessionLockStore.shared
    @ObservedObject private var confirmation = ConfigConfirmationGate.shared
    @ObservedObject private var backup = BackupOpenRouter.shared
    @ObservedObject private var clip = ClipInvocationRouter.shared
    @StateObject private var presentation = AppPresentationState()
    @StateObject private var launch: LaunchWindowState
    private let log = AppLogger(category: "App window")
    private var windowContext: SenkoWindowContext { launch.windowContext }

    init(windowRoute: Binding<SenkoWindowRoute?>, share: ShareCoordinator) {
        _windowRoute = windowRoute
        self.share = share
        // The autoclosure runs once, when the window first appears, so the binding is already filled.
        _launch = StateObject(wrappedValue: LaunchWindowState(route: windowRoute.wrappedValue))
    }

    var body: some View {
        Group {
            // A window that will be adopted or dismissed stays blank, so ContentView's launch work never runs.
            if launch.decision == .keep { content } else { SenkoColor.paper.ignoresSafeArea() }
        }
            .background(SenkoWindowReader(context: windowContext).frame(width: 0, height: 0))
            .environment(\.senkoWindow, windowContext)
            .environment(\.opensSeparateWindows, LaunchWindowState.supportsMultipleWindows)
            .overlay(alignment: .top) { BackgroundInterruptionNotice() }
            .overlay(alignment: .top) { AudioPiPCapsule() }
            .sheet(item: Binding(get: { owned("confirmation", confirmation.pending) }, set: { _ in })) { _ in
                ConfigConfirmSheet(gate: confirmation)
            }
            .sheet(item: backupBinding) { package in
                NavigationStack {
                    BackupAndRestoreView(initialTab: .restore, initialPackageURL: package.url)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { backup.pendingPackage = nil }
                            }
                        }
                }
            }
            .sheet(item: Binding(get: { owned("clip", clip.artifact) }, set: { clip.artifact = $0 })) { _ in
                NavigationStack {
                    ClipExperienceView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { clip.artifact = nil }
                            }
                        }
                }
            }
            .fullScreenCover(item: $presentation.webApp) { webApp in
                WebAppWebViewScreen(shortcut: webApp.shortcut, resolved: webApp.resolved)
                    .statusBarHidden(true)
            }
            .alert(AppLocalized("Source file no longer exists"), isPresented: $presentation.webAppMissing) {
                Button(AppLocalized("OK")) {}
            } message: {
                Text(AppLocalized("The file backing this shortcut was moved or deleted."))
            }
            .onOpenURL { IncomingURLGate.shared.deliver($0) }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { clip.handle($0) }
            .onContinueUserActivity(CSSearchableItemActionType, perform: openActivity)
            .onContinueUserActivity(SenkoSpotlightIndex.chatActivityType, perform: openActivity)
            .onReceive(NotificationCenter.default.publisher(for: .openWebAppDeepLink).receive(on: DispatchQueue.main)) { event in
                guard windowContext.isTarget(origin: nil) else { return }
                if let shortcut = event.userInfo?["shortcut"] as? WebAppShortcut { presentation.openWebApp(shortcut) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dismissAllImmersivePresentations).receive(on: DispatchQueue.main)) { _ in
                presentation.dismissImmersive()
            }
            .onChange(of: locks.isLockDueNow) { _, locked in
                // A publish sheet under the lock cannot be answered, so its command is told Cancel.
                if locked { PublishConsentCoordinator.shared.dismissAll() } else { presentation.unlocked(share: share) }
            }
            .onAppear {
                AppLockWindows.shared.attachAll()
                AppLaunchSequence.appear(share: share)
            }
            .task { await resolveLaunch() }
            .task {
                SenkoPurchases.shared.start()
                await SenkoSessionStore.shared.prepare()
                await SenkoPurchases.shared.recover()
                #if DEBUG
                await AppLaunchSequence.exportAccountDiagnosticIfRequested()
                #endif
            }
            .environmentObject(share)
            .appFontScale()
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-message-list") {
            MessageListTestView()
        } else if EditorChatPlaygroundLaunch.isRequested {
            EditorChatPlayground()
        } else if let gallery = PublishDebugGallery.requested {
            gallery
        } else if let file = DocsPrototypeScreen.launchRequest, !presentation.docsPrototypeClosed {
            DocsPrototypeScreen(file: file) { presentation.docsPrototypeClosed = true }
        } else { ContentView(windowRoute: shownRoute, windowContext: windowContext) }
        #else
        ContentView(windowRoute: shownRoute, windowContext: windowContext)
        #endif
    }

    /// What ContentView reads and writes: the saved route, made plain where a second window can't show.
    private var shownRoute: Binding<SenkoWindowRoute?> {
        Binding(get: { LaunchWindowPolicy.shown(windowRoute, supportsMultipleWindows: LaunchWindowState.supportsMultipleWindows) },
                set: { windowRoute = $0 })
    }

    private func resolveLaunch() async {
        // A turn later, so the windows launching together have connected.
        DispatchQueue.main.async { LaunchWindowState.closeUnconnectedWindows() }
        switch launch.decision {
        case .keep:
            return
        case .adopt:
            adoptWindow()
        case .dismiss:
            // The scene is known once the window reader attaches. Only this window's own scene is
            // destroyed, and the loop ends if the view goes away (the task is cancelled).
            for _ in 0..<100 {
                guard !Task.isCancelled else { return }
                if let scene = windowContext.window?.windowScene {
                    let registry = windowContext.registry
                    let decision = LaunchWindowState.policy.finalize(.dismiss, keptWindowExists: registry.hasKeptWindow(besides: windowContext))
                    guard decision == .dismiss else { return adoptWindow() }
                    UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil) { error in
                        Task { @MainActor in
                            log.warning("Window could not close, keeping it: \(error.localizedDescription)")
                            adoptWindow()
                        }
                    }
                    return
                }
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
            }
            log.warning("Window never attached to a scene, keeping it")
            adoptWindow()
        }
    }

    /// Turns this restored window into the main window and lets it show.
    private func adoptWindow() {
        if let route = windowRoute { windowRoute = LaunchWindowPolicy.adopted(route) }
        launch.finishAdoption()
    }

    /// A shared sheet shows in one window, the one that first showed it, and moves only if that window closes.
    private func owned<Value>(_ name: String, _ value: Value?) -> Value? {
        Self.owned(name, value, in: windowContext)
    }

    static func owned<Value>(_ name: String, _ value: Value?, in window: SenkoWindowContext) -> Value? {
        window.registry.owns(window, presentation: name, active: value != nil) ? value : nil
    }

    private var backupBinding: Binding<BackupOpenRouter.PendingPackage?> {
        let base = presentation.backupBinding(router: backup, locks: locks)
        return Binding(get: { owned("backup", base.wrappedValue) }, set: { base.wrappedValue = $0 })
    }

    private func openActivity(_ activity: NSUserActivity) {
        if let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
            presentation.openSearch(identifier)
        } else if let session = activity.userInfo?["sessionId"] as? String {
            presentation.openSearch("senko.chat." + session)
        } else if let identifier = activity.persistentIdentifier {
            presentation.openSearch(identifier)
        }
    }
}
