import Observation
import UIKit

/// The system keyboard's frame against an editor's window.
@MainActor enum OfficeKeyboard {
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

/// The docked keyboard's top in the editor's window, its input bar included: nil while it is hidden, undocked or
/// floating. The shell drops from the folded rail what the keyboard would cover.
@MainActor @Observable final class OfficeKeyboardTop {
    private(set) var top: CGFloat?
    @ObservationIgnored nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init() {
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

    private func changed(to end: CGRect?) {
        var value: CGFloat?
        if let end, let window = WindowMetrics.keyWindow {
            let frame = OfficeKeyboard.inWindow(end, window)
            // Docked only: its bottom on the window's bottom (OfficeKeyboard.covered).
            if frame.height > 0, frame.maxY >= window.bounds.maxY - 1, frame.minY < window.bounds.maxY { value = frame.minY }
        }
        if top != value { top = value }
    }
}
