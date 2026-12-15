import SwiftUI
import UIKit

/// UIKit owns external-screen scenes. The connected window receives audience content only.
@MainActor final class DeckExternalDisplay {
    static let shared = DeckExternalDisplay()
    private weak var model: DeckModel?
    private var windows: [String: UIWindow] = [:]
    func connect(_ scene: UIWindowScene) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        windows[scene.session.persistentIdentifier] = window
        configure(window)
        window.isHidden = false
        return window
    }
    func disconnect(_ scene: UIWindowScene) { windows.removeValue(forKey: scene.session.persistentIdentifier)?.isHidden = true }
    func start(_ model: DeckModel) {
        self.model = model
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) where scene.session.role == .windowExternalDisplayNonInteractive {
            if windows[scene.session.persistentIdentifier] == nil { _ = connect(scene) }
        }
        for window in windows.values { configure(window) }
    }
    func stop() { model = nil; for window in windows.values { configure(window) } }
    private func configure(_ window: UIWindow) {
        // style: exception (Camera and media overlays: the audience display shows the slide on black, as a projector does)
        if let model { window.rootViewController = UIHostingController(rootView: DeckShowCanvas(model: model, interactive: false).background(.black).ignoresSafeArea()) }
        else { window.rootViewController = UIHostingController(rootView: Text("Ready to present").senkoType(.display).foregroundStyle(SenkoColor.ink).frame(maxWidth: .infinity, maxHeight: .infinity).background(SenkoColor.paper)) }
    }
}
@MainActor final class DeckExternalSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let scene = scene as? UIWindowScene { window = DeckExternalDisplay.shared.connect(scene) }
    }
    func sceneDidDisconnect(_ scene: UIScene) { if let scene = scene as? UIWindowScene { DeckExternalDisplay.shared.disconnect(scene) }; window = nil }
}
