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

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") {
                focusedWindowActions?.newChat()
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(focusedWindowActions == nil)
        }
    }
}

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
