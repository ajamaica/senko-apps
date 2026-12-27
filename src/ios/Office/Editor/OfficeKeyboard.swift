import UIKit

/// The system keyboard's frame against an editor's window.
@MainActor enum OfficeKeyboard {
    /// How much of `area` (window coordinates) the keyboard at `frame` (screen coordinates) covers.
    /// Only a docked keyboard covers anything: one whose bottom reaches the window's bottom (within 1 pt);
    /// a floating or split keyboard leaves the page as it is.
    static func covered(by frame: CGRect, in window: UIWindow, of area: CGRect) -> CGFloat {
        let keyboard = ShellKeyboardTop.inWindow(frame, window)
        guard keyboard.width > 0, keyboard.height > 0, keyboard.maxY >= window.bounds.maxY - 1 else { return 0 }
        return max(0, min(area.maxY, keyboard.maxY) - max(area.minY, keyboard.minY))
    }
}
