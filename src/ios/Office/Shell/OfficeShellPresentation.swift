import SwiftUI

// What an editor on the shell shares to present its own sheets and alerts: both read the shell's environment, so they
// go on a view inside a slot (the canvas, which is always there).

/// Copies the shell's layout from a slot, where the environment has it, to the editor around the shell (Ask Senko's panel
/// is placed there).
struct OfficeShellLayoutReader: ViewModifier {
    @Binding var layout: OfficeShellLayout
    @Environment(\.officeShellLayout) private var shown

    func body(content: Content) -> some View {
        content.onChange(of: shown, initial: true) { _, shown in layout = shown }
    }
}

/// Opens once the tool panel's sheet and the Document menu are out of the way of what the editor presents (`wanted`), and
/// shuts after it. The panel closes for it; the menu, which the user is in, is waited for.
struct OfficeShellPanelGate: ViewModifier {
    let wanted: Bool
    @Binding var open: Bool
    @Environment(\.officeShellAfterPanel) private var afterPanel
    @Environment(\.officeShellMenuUp) private var menuUp
    @Environment(\.officeShellWanted) private var shellWanted
    @State private var latest = Latest()

    /// What is wanted when the panel has gone, not when it was asked to go.
    private final class Latest { var wanted = false }

    func body(content: Content) -> some View {
        content.onChange(of: wanted, initial: true) { _, wanted in shellWanted?.isWanted = wanted }
            .onChange(of: wanted && !menuUp, initial: true) { _, wanted in
                latest.wanted = wanted
                guard wanted else {
                    open = false
                    return
                }
                afterPanel { open = latest.wanted }
            }
    }
}

/// The canvas under Ask Senko's sheet: with the keyboard up the sheet lies over the canvas, whose objects or cells would
/// otherwise answer VoiceOver where the message field and Send are. A UIKit canvas with elements of its own reads
/// `officeCanvasCovered` and hides them itself.
struct OfficeCanvasUnderAsk: ViewModifier {
    let covered: Bool
    @State private var keyboardUp = false

    func body(content: Content) -> some View {
        content.accessibilityHidden(covered && keyboardUp)
            .environment(\.officeCanvasCovered, covered && keyboardUp)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
}

extension EnvironmentValues {
    /// Ask Senko's sheet and the keyboard are over the canvas (`OfficeCanvasUnderAsk`).
    @Entry var officeCanvasCovered = false
}

extension UIWindow {
    /// The document bar's leading end, where the title is: an iPad's print panel points at it, as the Document menu does.
    var officeShellTitleFrame: CGRect {
        let area = bounds.inset(by: safeAreaInsets)
        return CGRect(x: area.minX, y: area.minY, width: min(area.width, OfficeLayout.sidePanelWidth), height: OfficeShellMetrics.bar)
    }
}
