import SwiftUI

// What an Office editor shares around its canvas slot; how it presents its own sheets and alerts is every app shell's
// (`SenkoShell/AppShell/ShellPresentation.swift`).

/// Copies the shell's layout from a slot, where the environment has it, to the editor around the shell (Ask Senko's panel
/// is placed there).
struct OfficeShellLayoutReader: ViewModifier {
    @Binding var layout: OfficeShellLayout
    @Environment(\.officeShellLayout) private var shown

    func body(content: Content) -> some View {
        content.onChange(of: shown, initial: true) { _, shown in layout = shown }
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
    /// The Office app shell's layout, set by the shell for its slots.
    @Entry var officeShellLayout: OfficeShellLayout = .phone
    /// Ask Senko's sheet and the keyboard are over the canvas (`OfficeCanvasUnderAsk`).
    @Entry var officeCanvasCovered = false
}

extension UIWindow {
    /// The document bar's leading end, where the title is: an iPad's print panel points at it, as the Document menu does.
    var officeShellTitleFrame: CGRect {
        let area = bounds.inset(by: safeAreaInsets)
        return CGRect(x: area.minX, y: area.minY, width: min(area.width, OfficeLayout.sidePanelWidth), height: ShellMetrics.bar)
    }
}
