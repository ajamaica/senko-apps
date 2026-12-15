import Observation
import UIKit

/// The system keyboard's height over the editor's canvas (the window when none is given), without
/// the current input accessory (OfficeLayout.Input.keyboard): 0 while it is hidden or undocked.
@MainActor @Observable final class OfficeKeyboard {
    private(set) var height: Double = 0
    @ObservationIgnored private var window: () -> UIWindow? = { nil }
    @ObservationIgnored private var accessoryHeight: () -> CGFloat = { 0 }
    /// The part of the window the keyboard is measured against (the canvas, in window coordinates);
    /// nil: the whole window.
    @ObservationIgnored private var area: () -> CGRect? = { nil }
    /// The last end frame (screen coordinates); nil while hidden.
    @ObservationIgnored private var frame: CGRect?
    @ObservationIgnored nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    /// Follows the keyboard from now on over `window` (the editor's own); `accessoryHeight` is the
    /// first responder's accessory. Both are read at each change.
    func start(window: @escaping () -> UIWindow?, area: @escaping () -> CGRect? = { nil },
               accessoryHeight: @escaping () -> CGFloat) {
        self.window = window
        self.area = area
        self.accessoryHeight = accessoryHeight
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil,
                                            queue: .main) { [weak self] notification in
            let end = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            MainActor.assumeIsolated { self?.changed(to: end) }
        })
        observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed(to: nil) }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// The window changed size (a rotation or resize): measure the last frame against it again.
    func refresh() {
        guard let frame, let window = window() else { return set(0) }
        // What the keyboard covers of the canvas, as the canvas's own inset measures it (Task 2 re-review Minor 2).
        set(max(0, Double(Self.covered(by: frame, in: window, of: area() ?? window.bounds) - accessoryHeight())))
    }

    private func changed(to end: CGRect?) {
        frame = end
        refresh()
    }

    private func set(_ value: Double) {
        if height != value { height = value }
    }

    /// How much of `area` (window coordinates) the keyboard at `frame` (screen coordinates) covers.
    /// Only a docked keyboard covers anything: one whose bottom reaches the window's bottom (within 1 pt);
    /// a floating or split keyboard leaves the page as it is.
    static func covered(by frame: CGRect, in window: UIWindow, of area: CGRect) -> CGFloat {
        let keyboard = inWindow(frame, window)
        guard keyboard.width > 0, keyboard.height > 0, keyboard.maxY >= window.bounds.maxY - 1 else { return 0 }
        return max(0, min(area.maxY, keyboard.maxY) - max(area.minY, keyboard.minY))
    }

    /// The keyboard's frame (screen coordinates) in `window`. A window outside any scene
    /// can't convert from the screen; it covers the screen, so the frame is kept as it is.
    static func inWindow(_ frame: CGRect, _ window: UIWindow) -> CGRect {
        guard window.windowScene != nil else { return frame }
        return window.convert(frame, from: window.screen.coordinateSpace)
    }
}
