import UIKit

@MainActor enum AppAppearance {
    static let defaultsKey = "appearanceMode"
    private static var installed = false
    private static var applied: UIUserInterfaceStyle?
    private static var observers: [NSObjectProtocol] = []

    static var style: UIUserInterfaceStyle {
        switch UserDefaults.standard.integer(forKey: defaultsKey) {
        case 1: return .light
        case 2: return .dark
        default: return .unspecified
        }
    }

    static func applyToAllWindows() {
        let requested = style
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows where window.overrideUserInterfaceStyle != requested {
                window.overrideUserInterfaceStyle = requested
            }
        }
        applied = requested
    }

    static func install() {
        guard !installed else { return }
        installed = true
        applyToAllWindows()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                if applied != style { applyToAllWindows() }
            }
        })
        observers.append(center.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { notification in
            guard let window = notification.object as? UIWindow else { return }
            Task { @MainActor in
                if window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
            }
        })
    }
}
