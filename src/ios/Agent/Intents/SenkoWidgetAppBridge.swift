import Combine
import Foundation

/// App-side half of the widget intents in `Shared/SenkoWidgetIntents.swift`.
/// Installed from `didFinishLaunching` so it is ready when the system launches
/// Senko in the background to run a widget button's intent.
@MainActor
enum SenkoWidgetAppBridge {
    private static var running: AnyCancellable?

    static func install() {
        guard running == nil else { return }
        SenkoWidgetActionBridge.handler = handle
        running = SessionActivityTracker.shared.$activeSessions
            .removeDuplicates()
            .sink { SenkoWidgetSessionStore.syncRunning($0) }
    }

    static func handle(_ route: SenkoWidgetRoute) {
        switch route {
        case .newChat:
            QuickActionRouter.shared.openWidget()
        case .voiceChat:
            QuickActionRouter.shared.openWidget(voice: true)
        case .task(let id):
            guard SenkoHomeTask.available.contains(where: { $0.id == id }) else { return }
            QuickActionRouter.shared.openWidget(taskID: id)
        case .session(let id):
            Task { @MainActor in
                guard await ChatStore.shared.getSession(id) != nil else { return }
                DeepLinkCoordinator.shared.pendingSessionId = id
            }
        case .stop(let id):
            // A run may have finished since the widget last refreshed. Never restart it.
            guard let vm = ViewModelCache.shared.get(for: id), vm.isProcessing || vm.isCompacting else { return }
            if let run = vm.intentRun { run.cancel() } else { vm.cancel() }
        }
    }
}
