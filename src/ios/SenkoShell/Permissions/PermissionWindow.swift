import SwiftUI
import Combine
import UIKit

// Existing Senko window hosting; it also shows for action cards (`pendingConfirmation`). App Lock (W3) is unchanged.
@MainActor
final class OffloadPermissionWindow {
    static let shared = OffloadPermissionWindow()

    private var window: UIWindow?
    private weak var previousKey: UIWindow?
    private var observer: AnyCancellable?

    func install() {
        guard observer == nil else { return }
        // Shown for a permission request or an action card (they share one queue, so one at a time).
        let manager = OffloadPermissionManager.shared
        observer = manager.$pendingRequest.map { $0 != nil }
            .combineLatest(manager.$pendingConfirmation.map { $0 != nil })
            .map { $0 || $1 }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] pending in
                MainActor.assumeIsolated { pending ? self?.show() : self?.hideSoon() }
            }
    }

    /// Whether the prompt's window is up (tests).
    var isShowing: Bool { window?.isHidden == false }

    private func show() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        previousKey = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        let host = UIHostingController(rootView: OffloadPermissionWindowRoot())
        host.view.backgroundColor = .clear
        window.rootViewController = host
        // W3: under App Lock the prompt waits below the lock without key status, so the keyboard and the
        // hardware keys stay on the lock; the lock hands key status to it on unlock.
        if SessionLockStore.shared.isLockDueNow {
            window.isHidden = false
        } else {
            window.makeKeyAndVisible()
        }
        self.window = window
    }

    /// After the sheet's dismissal has played; a new request in the meantime keeps the window.
    private func hideSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            let manager = OffloadPermissionManager.shared
            guard manager.pendingRequest == nil, manager.pendingConfirmation == nil, let window else { return }
            window.isHidden = true
            self.window = nil
            previousKey?.makeKey()
        }
    }
}

