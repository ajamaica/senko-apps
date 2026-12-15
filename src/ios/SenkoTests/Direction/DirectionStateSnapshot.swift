import SwiftUI
import UIKit
@testable import Senko

/// Everything `AppDirection.apply` changes, captured in `setUp` and put back in `tearDown`, so a direction test leaves
/// the host app (and the next test) as it found it: Senko's override, the three appearance proxies and each connected
/// scene's layout-direction trait override.
@MainActor
struct DirectionStateSnapshot {
    private let forced: LayoutDirection?
    private let view: UISemanticContentAttribute
    private let navigationBar: UISemanticContentAttribute
    private let toolbar: UISemanticContentAttribute
    /// Each scene's layout-direction override (nil: none).
    private let scenes: [(UIWindowScene, UITraitEnvironmentLayoutDirection?)]

    init() {
        forced = AppDirection.forced
        view = UIView.appearance().semanticContentAttribute
        navigationBar = UINavigationBar.appearance().semanticContentAttribute
        toolbar = UIToolbar.appearance().semanticContentAttribute
        scenes = Self.connectedScenes.map { scene in
            (scene, scene.traitOverrides.contains(UITraitLayoutDirection.self) ? scene.traitOverrides.layoutDirection : nil)
        }
    }

    func restore() {
        AppDirection.apply(forced)
        UIView.appearance().semanticContentAttribute = view
        UINavigationBar.appearance().semanticContentAttribute = navigationBar
        UIToolbar.appearance().semanticContentAttribute = toolbar
        for (scene, direction) in scenes {
            if let direction { scene.traitOverrides.layoutDirection = direction }
            else if scene.traitOverrides.contains(UITraitLayoutDirection.self) { scene.traitOverrides.remove(UITraitLayoutDirection.self) }
        }
    }

    static var connectedScenes: [UIWindowScene] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    }
}
