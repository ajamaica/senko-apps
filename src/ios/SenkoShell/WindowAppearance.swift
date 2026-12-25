import UIKit

/// The colour theme, carried on every window. Colours read the theme from `SenkoAppTheme.current`; this trait is
/// what makes UIKit draw its dynamic colours again when the theme changes.
struct SenkoThemeTrait: UITraitDefinition {
    static let defaultValue = 0
    static let affectsColorAppearance = true
}

@MainActor enum AppAppearance {
    static let defaultsKey = "appearanceMode"
    private static var installed = false
    private static var applied: UIUserInterfaceStyle?
    private static var appliedTheme: Int?
    private static var observers: [NSObjectProtocol] = []

    static var style: UIUserInterfaceStyle {
        switch UserDefaults.standard.integer(forKey: defaultsKey) {
        case 1: return .light
        case 2: return .dark
        default: return .unspecified
        }
    }

    /// Reading an override that was never set is an error in UIKit, so ask first.
    private static func carry(_ theme: Int, on window: UIWindow) {
        if window.traitOverrides.contains(SenkoThemeTrait.self), window.traitOverrides[SenkoThemeTrait.self] == theme { return }
        window.traitOverrides[SenkoThemeTrait.self] = theme
        redraw(window)
    }

    /// For light and dark UIKit draws every view again by itself. For this trait it does not: a label, or a view
    /// that draws its own content, keeps the old theme's colours until something else makes it draw.
    private static func redraw(_ view: UIView) {
        view.setNeedsDisplay()
        for child in view.subviews { redraw(child) }
    }

    static func applyToAllWindows() {
        let requested = style
        let theme = SenkoAppTheme.current.rawValue
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows {
                if window.overrideUserInterfaceStyle != requested { window.overrideUserInterfaceStyle = requested }
                carry(theme, on: window)
            }
        }
        applied = requested
        appliedTheme = theme
    }

    static func install() {
        guard !installed else { return }
        installed = true
        applyToAllWindows()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                if applied != style || appliedTheme != SenkoAppTheme.current.rawValue { applyToAllWindows() }
            }
        })
        observers.append(center.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { notification in
            guard let window = notification.object as? UIWindow else { return }
            Task { @MainActor in
                if window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
                let theme = SenkoAppTheme.current.rawValue
                carry(theme, on: window)
            }
        })
    }
}
