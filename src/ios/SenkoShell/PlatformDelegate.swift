import UIKit
import CoreLocation
#if !targetEnvironment(macCatalyst)
import BackgroundTasks
#endif
import WidgetKit

@MainActor final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // No preview can show a record's private copy yet.
        DispatchQueue.global(qos: .utility).async { SenkoOpenRecord.clearCopies() }
        // Creating a CLBackgroundActivitySession asks for location when the user has
        // never answered, and with no prior grant there is no leftover session to end.
        if #available(iOS 17.0, *), CLLocationManager().authorizationStatus != .notDetermined {
            let leftoverActivity = CLBackgroundActivitySession()
            leftoverActivity.invalidate()
        }
        // Old links that could leave the app's folders, removed on a worker queue before any
        // runtime boots (boot waits for it); a skill install from Settings needs no boot.
        SandboxKernel.shared.startLaunchLinkSweep()
        ShortcutNotificationDelegate.shared.register()
        SenkoWatchBridge.shared.activate()
        AppAppearance.install()
        #if targetEnvironment(macCatalyst)
        // Keep each Senko window standalone instead of injecting an unstyled AppKit tab strip.
        if let nsWindowClass = NSClassFromString("NSWindow") as? NSObject.Type {
            let selector = NSSelectorFromString("setAllowsAutomaticWindowTabbing:")
            if nsWindowClass.responds(to: selector) {
                typealias SetTabbingFn = @convention(c) (AnyObject, Selector, Bool) -> Void
                let fn = unsafeBitCast(nsWindowClass.method(for: selector), to: SetTabbingFn.self)
                fn(nsWindowClass, selector, false)
            }
        }
        #endif
        // A document chat in the chat list opens its editor with the Ask Senko panel.
        SlidesEditorDocuments.register()
        SheetsEditorDocuments.register()
        DocsEditorDocuments.register()
        ImagesEditorDocuments.register()
        VideosEditorDocuments.register()
        // Flag off, the catalog is today's.
        if CodeFeature.isEnabled { CodeEditorDocuments.register() }
        BrowserEditorDocuments.register(openHome: BrowserEditorDocuments.openHomeWithAsk)
        Task { @MainActor in
            QuickActionRouter.registerShortcutItems()
            SenkoWidgetAppBridge.install()
            // Cookie backups left plain by an older build are sealed now, not at the next browser use.
            CookieBackupStore.shared.sealPlainFiles()
            // A Lock Screen voice widget placed before its link carried the widget key draws it again.
            WidgetCenter.shared.reloadTimelines(ofKind: "SenkoVoiceShortcut")
            PlaceMonitor.shared.start()
            SenkoWidgetStore.sync(UserDefaults.standard.string(forKey: "homeTaskPinsV1") ?? SenkoHomeTask.defaultPins)
        }
        #if !targetEnvironment(macCatalyst)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: WaitScheduler.refreshTaskId, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in WaitScheduler.shared.handleRefresh(refresh) }
        }
        #endif
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = connectingSceneSession.role == .windowExternalDisplayNonInteractive
            ? DeckExternalSceneDelegate.self : SceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await PushRegistration.shared.received(token: deviceToken) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushRegistration.shared.failed(error)
    }
}

@MainActor final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        Task { @MainActor in
            if let windowScene = scene as? UIWindowScene {
                #if targetEnvironment(macCatalyst)
                windowScene.sizeRestrictions?.minimumSize = CGSize(width: 520, height: 520)
                if let titlebar = windowScene.titlebar {
                    titlebar.titleVisibility = .hidden
                    titlebar.toolbarStyle = .unified
                    titlebar.separatorStyle = .none
                }
                #endif
                AppLockWindows.shared.attach(to: windowScene)
            }
            if let shortcut = connectionOptions.shortcutItem { _ = QuickActionRouter.shared.handle(shortcut) }
            deliver(connectionOptions.urlContexts)
        }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor in completionHandler(QuickActionRouter.shared.handle(shortcutItem)) }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        Task { @MainActor in deliver(URLContexts) }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        Task { @MainActor in
            if let windowScene = scene as? UIWindowScene { AppLockWindows.shared.detach(windowScene) }
        }
    }

    private func deliver(_ contexts: Set<UIOpenURLContext>) {
        for context in contexts { IncomingURLGate.shared.deliver(context.url) }
    }
}
