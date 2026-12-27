import SwiftUI
import UIKit

// How an app shell and its editor take turns to present: one thing at a time over the editor's screen. What the editor
// uses reads the shell's environment, so it goes on a view inside a slot (one that is always there).

/// "Open in new window" beside Close, on iPad, for a screen that opts in: `route` is worked out as the button is tapped
/// (nil: nothing opens), then `leave` saves and closes the editor (false: it stays) before the window opens.
struct ShellWindow {
    let route: @MainActor () async -> SenkoAppWindowRoute?
    let leave: @MainActor () async -> Bool

    /// The same, leaving only once the tool panel's sheet has gone: an alert about a failed save can show then.
    func leaving(after afterPanel: ShellAfterPanel) -> ShellWindow {
        ShellWindow(route: route) {
            await withCheckedContinuation { continuation in afterPanel { continuation.resume() } }
            return await leave()
        }
    }
}

/// Runs an action clear of the tool panel's sheet, for whatever presents something (a picker, a form, an alert) or leaves
/// the editor: at once when no such sheet is up (the side panel stays open), otherwise the panel closes and the action
/// runs after the sheet has gone. Outside a shell it runs at once.
struct ShellAfterPanel {
    var perform: @MainActor (@escaping () -> Void) -> Void = { $0() }

    @MainActor func callAsFunction(_ action: @escaping () -> Void) { perform(action) }
}

/// Whether the editor wants to present something, what is on screen already included.
@MainActor final class ShellWanted {
    var isWanted = false

    nonisolated init() {}
}

extension EnvironmentValues {
    /// The rail tools the keyboard covers, set by the shell for its slots: an editor's keyboard bar shows them
    /// (`ShellKeyboardCluster`).
    @Entry var shellDroppedRailTools: [ShellRail.Tool] = []
    /// Sequences a presentation after the tool panel, set by the shell for its slots and panel bodies.
    @Entry var shellAfterPanel = ShellAfterPanel()
    /// The shell's menu is on screen, set by the shell for `ShellPanelGate`.
    @Entry var shellMenuUp = false
    /// Where `ShellPanelGate` tells the shell what the editor wants to present.
    @Entry var shellWanted: ShellWanted?
}

/// Opens once the tool panel's sheet and the shell's menu are out of the way of what the editor presents (`wanted`), and
/// shuts after it. The panel closes for it; the menu, which the user is in, is waited for.
struct ShellPanelGate: ViewModifier {
    let wanted: Bool
    @Binding var open: Bool
    @Environment(\.shellAfterPanel) private var afterPanel
    @Environment(\.shellMenuUp) private var menuUp
    @Environment(\.shellWanted) private var shellWanted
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

/// The view controller the shell is in, found from a view of its own, and what the shell last gave that view.
@MainActor final class ShellHost {
    fileprivate weak var view: ShellHostView?

    var form: ShellTopForm { view?.form ?? .phone }
    var afterPanel: ShellAfterPanel { view?.afterPanel ?? ShellAfterPanel() }

    /// Something is presented over the shell's screen, its dismissal included.
    var isPresenting: Bool { presented != nil }

    private var presented: UIViewController? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let controller = next as? UIViewController { return controller.presentedViewController }
            responder = next
        }
        return nil
    }

    /// An action waits for what was presented to go.
    private var isWaiting = false

    /// Dismisses what is presented over the shell's screen, then runs `action` in an update of its own; at once when
    /// nothing is, and not at all while an earlier one waits or when the editor has something else to show by then.
    func dismissPresented(unless wanted: ShellWanted, then action: @escaping () -> Void) {
        guard !isWaiting else { return }
        guard let leaving = presented else { return wanted.isWanted ? () : action() }
        isWaiting = true
        if !leaving.isBeingDismissed { leaving.presentingViewController?.dismiss(animated: true) }
        Task { [weak self, weak leaving] in
            // The editor stops wanting the sheet a moment after it has gone; what it wants still, it presents next.
            let end = ContinuousClock.now + .seconds(3)
            while let self, ContinuousClock.now < end, wanted.isWanted || isPresenting, presented == nil || presented === leaving {
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard let self else { return }
            isWaiting = false
            if presented == nil || presented === leaving { action() }
        }
    }

    /// Until nothing is presented over the shell's screen, but no longer than any dismissal takes: what can't be dismissed
    /// keeps its place.
    func waitUntilClear() async {
        let end = ContinuousClock.now + .seconds(3)
        while isPresenting, ContinuousClock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
    }
}

/// Keeps the shell's form and `afterPanel` as of its last update: the action knows whether the panel's sheet is up only as
/// of its own. They are the view's, not the state's: `afterPanel` holds the whole shell, its state and the editor's model
/// included, so the state would never let go of them, or of itself.
final class ShellHostView: UIView {
    fileprivate var form = ShellTopForm.phone
    fileprivate var afterPanel = ShellAfterPanel()
}

/// Finds `host` its view, and gives that view what the shell has with every update.
struct ShellHostReader: UIViewRepresentable {
    let host: ShellHost
    let form: ShellTopForm
    let afterPanel: ShellAfterPanel

    func makeUIView(context: Context) -> ShellHostView {
        let view = ShellHostView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        host.view = view
        return view
    }

    func updateUIView(_ view: ShellHostView, context: Context) {
        view.form = form
        view.afterPanel = afterPanel
    }
}
