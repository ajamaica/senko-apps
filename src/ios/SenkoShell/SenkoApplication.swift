import SwiftUI
import UIKit

@main
@MainActor struct SenkoApp: App {
    // This must precede wrappers that can initialize a store or open the database.
    private let migratedStorage: Void = LegacyStorageMigration.runAtLaunch()
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var share = ShareCoordinator.shared
    @AppStorage("appLanguage") private var language = ""
    @AppStorage(SenkoAppTheme.defaultsKey) private var colorTheme = 0
    @Environment(\.scenePhase) private var phase
    static let processLaunchedAt = Date()
    #if DEBUG
    private let debugServer = DebugServer()
    #endif

    init() {
        UncaughtExceptionLogger.install()
        UserDefaults.standard.register(defaults: ["autoGroupingEnabled": true])
        _ = Self.processLaunchedAt
        #if DEBUG
        try? debugServer.start(port: 8321)
        #endif
        NSTextContainerSetSizeGuard.install()
        SenkoType.appSizeCategory = { FontSettings.shared.appCategory }
        #if DEBUG
        AttributeQueryRecorder.install()
        #endif
        Bundle.enableLanguageOverride()
        Bundle.setLanguage(UserDefaults.standard.string(forKey: "appLanguage"))
        AppDirection.apply(Self.direction(for: UserDefaults.standard.string(forKey: "appLanguage") ?? ""))
        SoulStore.refreshCache()
        BiometricAuth.prewarm()
        AgentLiveActivityManager.shared.cleanupStaleActivities(source: "SenkoApp.init")
        Task { @MainActor in KeepScreenAwakeController.shared.start() }
    }

    /// Senko's direction override for its own language, or nil to follow the system (AppDirection).
    private static func direction(for language: String) -> LayoutDirection? {
        AppDirection.layoutDirection(appLanguage: language, shipsLocalization: AppDirection.shipsLocalization)
    }

    /// A new language or colour theme rebuilds each window's views: text and resolved colours are not re-read
    /// by views that are already on screen.
    private var treeIdentity: String { "\(language)|\(colorTheme)" }

    var body: some Scene {
        WindowGroup("Senko", for: SenkoWindowRoute.self) { route in
            AppWindowRoot(windowRoute: route, share: share)
                .tracksWindowSize()
                #if targetEnvironment(macCatalyst)
                .textFieldStyle(.plain)
                #endif
                .id(treeIdentity)
                .environment(\.locale, language.isEmpty ? .current : Locale(identifier: language))
                .appDirection(Self.direction(for: language))
                // At launch `apply` ran before this window's scene connected: give the scene its trait now (none while
                // following the system), so sheets presented in it follow Senko's language too.
                .onAppear { AppDirection.apply(Self.direction(for: language)) }
                .onChange(of: language) { _, value in
                    Bundle.setLanguage(value)
                    AppDirection.apply(Self.direction(for: value))
                }
                .onChange(of: phase) { _, value in
                    if value == .active {
                        Task { await SenkoPurchases.shared.recover() }
                        PushRegistration.shared.refresh()
                    }
                    #if DEBUG
                    SceneLifecycle.shared.handle(value, share: share) { debugServer.restartIfDead(port: 8321) }
                    #else
                    SceneLifecycle.shared.handle(value, share: share)
                    #endif
                }
        }
        .defaultSize(width: 1180, height: 780)
        .commands { SenkoWindowCommands() }

        // Every app window on macOS; on iPad the ones a screen's window button opens (`opensInWindow`).
        WindowGroup(for: SenkoAppWindowRoute.self) { $route in
            if let route {
                SenkoAppWindowRoot(route: route)
                    .tracksWindowSize()
                    #if targetEnvironment(macCatalyst)
                    .textFieldStyle(.plain)
                    #endif
                    .id(treeIdentity)
                    .environment(\.locale, language.isEmpty ? .current : Locale(identifier: language))
                    .appDirection(Self.direction(for: language))
            }
        }
        .defaultSize(width: 1060, height: 760)
    }
}
