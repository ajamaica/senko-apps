import SwiftUI
import UIKit

extension View {
    /// Joins a screen's Close button with "Open in new window" in one control, as a desktop window's controls sit
    /// together: the window button leaves the screen (`leave`, or dismissing it), then opens `route` in a window of
    /// its own. Only where a second window can show and the screen isn't in one already: iPad's bar. The button is
    /// unchanged everywhere else (iPhone, iPhone Duo's side rail, macOS, where every app has its window already).
    ///
    /// In such a window on iPad, a Close with no `leave` of its own closes the window instead.
    ///
    /// `ownsSurface` false leaves the capsule to the bar: for plain bar items the system draws on its own glass.
    func opensInWindow(_ route: SenkoAppWindowRoute, ownsSurface: Bool = true,
                       leave: (@MainActor () async -> Bool)? = nil) -> some View {
        modifier(OpensInWindow(route: { route }, ownsSurface: ownsSurface, leave: leave))
    }

    /// As above, for a route worked out as the button is tapped, before the screen is left (nil: nothing opens and
    /// the screen stays).
    func opensInWindow(ownsSurface: Bool = true, leave: (@MainActor () async -> Bool)? = nil,
                       route: @escaping @MainActor () async -> SenkoAppWindowRoute?) -> some View {
        modifier(OpensInWindow(route: route, ownsSurface: ownsSurface, leave: leave))
    }
}

private struct OpensInWindow: ViewModifier {
    let route: @MainActor () async -> SenkoAppWindowRoute?
    let ownsSurface: Bool
    let leave: (@MainActor () async -> Bool)?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoCloseWindow) private var closeWindow
    @Environment(\.isInSideRail) private var inSideRail
    @State private var leaving = false

    static var deviceOpensWindows: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        LaunchWindowState.supportsMultipleWindows
        #endif
    }

    func body(content: Content) -> some View {
        if Self.deviceOpensWindows, let closeWindow {
            if leave == nil {
                // The screen's own Close dismisses a cover; here it is drawn as it is and closes the window.
                Button { closeWindow() } label: { content.allowsHitTesting(false).accessibilityHidden(true) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
            } else {
                content
            }
        } else if Self.deviceOpensWindows, !inSideRail {
            SenkoJoinedControl("macwindow.on.rectangle", label: "Open in new window", identifier: "window.open",
                               ownsSurface: ownsSurface, action: open) { content }
        } else {
            content
        }
    }

    private func open() {
        guard !leaving else { return }
        leaving = true
        Task { @MainActor in
            defer { leaving = false }
            guard let route = await route() else { return }
            if let leave {
                guard await leave() else { return }
            } else {
                dismiss()
            }
            openWindow(value: route)
        }
    }
}
