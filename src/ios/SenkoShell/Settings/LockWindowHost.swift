import Combine
import SwiftUI
import UIKit

/// App Lock's screen, shown in a window of its own above every other window of each scene
/// (`AppLockWindows`): above the app's presented screens (an editor, Documents, a sheet, an alert)
/// and above the permission prompt's window, so nothing that is already open when the app locks
/// can show or be touched through it. While it shows, it is the key window and VoiceOver stays in it.
///
/// It shows the locked screen (Unlock) while `appIsLocked`, and a blank privacy cover while App Lock
/// is on and the scene isn't active (the task switcher), except right after an unlock that lands
/// while the Face ID prompt is still going away.
@MainActor
final class AppLockWindows {
    static let shared = AppLockWindows(store: .shared)

    /// Above the permission prompt's window (`.alert + 1`).
    static let level = UIWindow.Level.alert + 2

    enum Mode: Equatable { case hidden, locked, cover }

    private let store: SessionLockStore
    private var windows: [ObjectIdentifier: (scene: UIWindowScene, window: UIWindow, state: AppLockWindowState)] = [:]
    private var previousKey: [ObjectIdentifier: UIWindow] = [:]
    private var observers: [AnyCancellable] = []
    /// The last lock value published (`@Published` sends before it stores).
    private var locked: Bool
    /// Scenes that are not the active one (a prompt, the task switcher, the background). Kept from the
    /// scene notifications, which arrive before a scene's `activationState` has changed.
    private var inactive: Set<ObjectIdentifier> = []
    /// An unlock landed while a scene wasn't active: no privacy cover until its next change.
    private var justUnlocked = false
    /// The scene's other windows this lock hid from VoiceOver (W4), shown to it again on unlock.
    private var hiddenFromAccessibility: [ObjectIdentifier: [UIWindow]] = [:]

    /// Whether the lock screen asks for the device's biometrics as it appears (tests turn it off: the
    /// system prompt would take the test host's scene out of the foreground).
    private let authenticatesOnShow: Bool

    init(store: SessionLockStore, authenticatesOnShow: Bool = true) {
        self.store = store
        self.authenticatesOnShow = authenticatesOnShow
        locked = store.appIsLocked
        store.$appIsLocked.removeDuplicates().sink { [weak self] value in
            Self.onMain {
                guard let self else { return }
                if self.locked && !value { self.justUnlocked = !self.inactive.isEmpty }
                self.locked = value
                self.updateAll()
            }
        }.store(in: &observers)
        let center = NotificationCenter.default
        for name in [UIScene.didActivateNotification, UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification,
                     UIScene.willEnterForegroundNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] note in
                MainActor.assumeIsolated {
                    if let scene = note.object as? UIWindowScene { self?.sceneChanged(name, scene) } else { self?.updateAll() }
                }
            }.store(in: &observers)
        }
        // UserDefaults announces its changes on whichever thread wrote them.
        center.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.updateAll() }
        }.store(in: &observers)
        // W3: while locked, another window of the scene (the agent's permission prompt) never keeps key
        // status: hardware keys and Full Keyboard Access stay on the lock.
        center.publisher(for: UIWindow.didBecomeKeyNotification).receive(on: DispatchQueue.main).sink { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? UIWindow else { return }
                self.keyChanged(window)
            }
        }.store(in: &observers)
    }

    /// A window became key: while its scene is locked, the lock takes key status back.
    func keyChanged(_ window: UIWindow) {
        guard let scene = window.windowScene, let entry = windows[ObjectIdentifier(scene)], entry.window !== window,
              mode(for: scene) == .locked, Self.isInteractive(scene) else { return }
        entry.window.makeKey()
    }

    /// An external display that takes no touches (Slides' presenter screen) shows the cover, never an
    /// Unlock button nobody can tap, and never takes key status (W6).
    static func isInteractive(_ scene: UIWindowScene) -> Bool {
        scene.session.role != .windowExternalDisplayNonInteractive
    }

    /// A scene's activation changed (`name` is the UIScene notification): its lock window follows.
    func sceneChanged(_ name: Notification.Name, _ scene: UIWindowScene) {
        let id = ObjectIdentifier(scene)
        attach(to: scene)  // a scene seen for the first time gets its window (and its state read)
        if name == UIScene.didActivateNotification { inactive.remove(id) } else { inactive.insert(id) }
        if name == UIScene.didActivateNotification || name == UIScene.didEnterBackgroundNotification { justUnlocked = false }
        // W1: a scene coming back to the foreground decides the lock now (the scene is active, so this
        // evaluates and publishes), before its window can come off on the value from before the spell.
        if name == UIScene.didActivateNotification { _ = store.refreshedAppLock() }
        updateAll()
    }

    /// Runs `body` on the main actor now, or on the next main-queue turn from another thread.
    private nonisolated static func onMain(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { body() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
        }
    }

    /// Gives every connected scene its lock window (the app's launch, a new iPad window).
    func attachAll() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) { attach(to: scene) }
    }

    /// Gives `scene` its lock window, if it has none, and shows or hides it for the current state.
    func attach(to scene: UIWindowScene) {
        let id = ObjectIdentifier(scene)
        if windows[id] == nil {
            let state = AppLockWindowState(store: store, authenticatesOnShow: authenticatesOnShow)
            let window = UIWindow(windowScene: scene)
            window.windowLevel = Self.level
            window.backgroundColor = .clear
            let host = UIHostingController(rootView: AppLockWindowRoot(state: state))
            host.view.backgroundColor = .clear
            // VoiceOver stays inside the lock while it shows.
            host.view.accessibilityViewIsModal = true
            window.rootViewController = host
            window.isHidden = true
            window.accessibilityIdentifier = "appLock.window"
            windows[id] = (scene, window, state)
            if scene.activationState != .foregroundActive { inactive.insert(id) }
        }
        update(id)
    }

    func detach(_ scene: UIWindowScene) {
        let id = ObjectIdentifier(scene)
        windows[id]?.window.isHidden = true
        windows[id] = nil
        previousKey[id] = nil
        inactive.remove(id)
    }

    /// What the scene's lock window shows now.
    func mode(for scene: UIWindowScene) -> Mode {
        // W1: a lock that is due counts as locked, even before an evaluation has published it. (Once
        // evaluated, the published value decides: `@Published` sends before it stores.)
        if locked || (store.needsEvaluation && store.isLockDueNow) { return Self.isInteractive(scene) ? .locked : .cover }
        if store.appLockEnabled && inactive.contains(ObjectIdentifier(scene)) && !justUnlocked { return .cover }
        return .hidden
    }

    /// The scene's lock window (tests).
    func window(for scene: UIWindowScene) -> UIWindow? { windows[ObjectIdentifier(scene)]?.window }

    private func updateAll() {
        for id in Array(windows.keys) { update(id) }
    }

    private func update(_ id: ObjectIdentifier) {
        guard let entry = windows[id] else { return }
        let mode = mode(for: entry.scene)
        let previousMode = entry.state.mode
        entry.state.mode = mode
        let window = entry.window
        if mode != .locked { showToAccessibility(id) }
        if mode == .hidden {
            guard !window.isHidden else { return }
            let wasKey = window.isKeyWindow
            window.isHidden = true
            if wasKey || previousKey[id] != nil {
                // W6: the window that was key in this scene, unless a prompt came up meanwhile (the
                // permission window, above the app's): that one gets key status.
                let others = entry.scene.windows.filter { $0 !== window && !$0.isHidden && $0.windowLevel < Self.level }
                let prompt = others.filter { $0.windowLevel > .normal }.max { $0.windowLevel < $1.windowLevel }
                let back = prompt ?? previousKey[id] ?? others.first { $0.windowLevel == .normal }
                back?.makeKey()
            }
            previousKey[id] = nil
            return
        }
        let wasHidden = window.isHidden
        if wasHidden {
            previousKey[id] = entry.scene.windows.first { $0.isKeyWindow && $0 !== window }
            window.isHidden = false
        }
        if mode == .locked {
            // W2: whatever was being typed under the lock ends, so no keyboard shows over or through it.
            for other in entry.scene.windows where other !== window { other.endEditing(true) }
            // W4: the windows under the lock are hidden from VoiceOver too, not only covered.
            hideFromAccessibility(id, entry.scene, except: window)
            // Key, so the keyboard and the hardware keys reach the lock and not what is under it (W5: only
            // when it isn't already, and VoiceOver moves to the lock once, when it comes up).
            if !window.isKeyWindow { window.makeKey() }
            if wasHidden || previousMode != .locked {
                UIAccessibility.post(notification: .screenChanged, argument: window.rootViewController?.view)
            }
        }
    }

    private func hideFromAccessibility(_ id: ObjectIdentifier, _ scene: UIWindowScene, except lock: UIWindow) {
        for other in scene.windows where other !== lock && !other.accessibilityElementsHidden {
            other.accessibilityElementsHidden = true
            hiddenFromAccessibility[id, default: []].append(other)
        }
    }

    private func showToAccessibility(_ id: ObjectIdentifier) {
        for window in hiddenFromAccessibility[id] ?? [] { window.accessibilityElementsHidden = false }
        hiddenFromAccessibility[id] = nil
    }
}

/// What a lock window's view shows.
@MainActor
final class AppLockWindowState: ObservableObject {
    @Published var mode = AppLockWindows.Mode.hidden
    let store: SessionLockStore
    let authenticatesOnShow: Bool
    init(store: SessionLockStore, authenticatesOnShow: Bool) {
        self.store = store
        self.authenticatesOnShow = authenticatesOnShow
    }
}

private struct AppLockWindowRoot: View {
    @ObservedObject var state: AppLockWindowState

    var body: some View {
        switch state.mode {
        case .locked: AppLockOverlay(store: state.store, authenticatesOnShow: state.authenticatesOnShow)
        case .cover: SenkoColor.paper.ignoresSafeArea().accessibilityHidden(true)
        case .hidden: Color.clear
        }
    }
}

/// One Face ID (or passcode) prompt at a time across the app's windows (W6): each locked window's
/// lock screen asks as it appears, and only the first ask runs.
@MainActor
enum AppLockAuthentication {
    static var inFlight = false
}

/// The locked screen: Unlock with the device's biometrics.

