import SwiftUI
import UIKit

@MainActor enum PlayerPresentation {
    static func audio(_ url: URL) -> UIViewController? {
        guard presenter() != nil else { return nil }
        let controller = MediaPresentationController(rootView: SenkoAudioPreviewView(fileURL: url, startsPlayback: false))
        controller.modalPresentationStyle = .pageSheet
        controller.sheetPresentationController?.detents = [.large()]
        controller.sheetPresentationController?.prefersGrabberVisible = false
        schedule(controller)
        return controller
    }

    static func video(_ url: URL, channel: any PlayerVideoChannel, dismissed: @escaping () -> Void) -> UIViewController? {
        guard let player = channel.nativePlayer, presenter() != nil else { return nil }
        let controller = MediaPresentationController(rootView: SenkoVideoFullscreenPlayer(fileURL: url, externalPlayer: player))
        controller.didDismiss = dismissed
        controller.modalPresentationStyle = .overFullScreen
        controller.modalTransitionStyle = .crossDissolve
        schedule(controller)
        return controller
    }

    private static func schedule<Content: View>(_ controller: MediaPresentationController<Content>) {
        Task { @MainActor in
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            repeat {
                guard !controller.closeRequested else { return }
                if let presenter = presenter(), presenter.presentedViewController == nil,
                   !presenter.isBeingPresented, !presenter.isBeingDismissed,
                   presenter.transitionCoordinator == nil, presenter.viewIfLoaded?.window != nil,
                   (presenter as? any PlayerPresentationClosing)?.closeRequested != true {
                    presenter.present(controller, animated: true) { controller.closeWhenUncovered() }
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            } while ProcessInfo.processInfo.systemUptime < deadline
        }
    }

    static func close(_ controller: UIViewController?) {
        if let managed = controller as? any PlayerPresentationClosing { managed.requestClose() }
        else { controller?.dismiss(animated: true) }
    }

    private static func presenter() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let candidates = scenes.map { scene in
            let windows = scene.windows.filter { $0.rootViewController != nil }
            let state: PlayerSceneCandidate.Activation
            switch scene.activationState {
            case .foregroundActive: state = .active
            case .foregroundInactive: state = .inactive
            case .background: state = .background
            default: state = .unattached
            }
            return PlayerSceneCandidate(activation: state, hasKeyWindow: windows.contains(where: \.isKeyWindow), hasWindow: !windows.isEmpty)
        }
        guard let index = PlayerSceneSelection.index(in: candidates) else { return nil }
        let windows = scenes[index].windows.filter { $0.rootViewController != nil }
        guard var controller = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController else { return nil }
        while let next = controller.presentedViewController, !next.isBeingDismissed { controller = next }
        return controller.isBeingDismissed ? nil : controller
    }
}

@MainActor private protocol PlayerPresentationClosing: AnyObject {
    var closeRequested: Bool { get }
    func requestClose()
    func closeWhenUncovered()
}

@MainActor private final class MediaPresentationController<Content: View>: UIHostingController<Content>, UIAdaptivePresentationControllerDelegate, PlayerPresentationClosing {
    var didDismiss: (() -> Void)?
    private var dismissalStarted = false
    private(set) var closeRequested = false
    private var closing = false
    private weak var previousPresenter: UIViewController?

    func requestClose() {
        closeRequested = true
        closeWhenUncovered()
    }

    func closeWhenUncovered() {
        guard closeRequested, !closing, !isBeingPresented, !isBeingDismissed,
              presentedViewController == nil, presentingViewController != nil else { return }
        closing = true
        dismiss(animated: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        previousPresenter = presentingViewController
        presentationController?.delegate = self
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        closeWhenUncovered()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        previousPresenter = presentingViewController ?? previousPresenter
        dismissalStarted = isBeingDismissed
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if dismissalStarted || isBeingDismissed || presentingViewController == nil { ended() }
    }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        let closesThisController = presentingViewController != nil && presentedViewController == nil
        previousPresenter = presentingViewController ?? previousPresenter
        super.dismiss(animated: flag) { [weak self] in
            if closesThisController { self?.ended() }
            completion?()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { ended() }

    private func ended() {
        let callback = didDismiss
        didDismiss = nil
        callback?()
        // A stopped lower session must not dismiss a still-running upper one.
        // Once uncovered, the lower controller can finish its deferred close.
        let previous = previousPresenter
        Task { @MainActor in
            await Task.yield()
            (previous as? any PlayerPresentationClosing)?.closeWhenUncovered()
        }
    }
}
