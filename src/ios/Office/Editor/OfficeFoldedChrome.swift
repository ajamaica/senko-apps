import SwiftUI
import UIKit

/// The editors' folded shell (iPhone Duo's outer display; the shell canvas's Docs, Slides and Sheets "folded"
/// artboards), as Photos and Videos: the title row on top, the app's own bar, the content, a bottom tool bar with the
/// ribbon's tabs, and the rail holding ✕, then Undo, Redo, Ask Senko, Share and ⋯ (EditorHeaderRules' order). The
/// editors put the rail's buttons there themselves (`sideRailActions`), not as toolbar items: with the keyboard up
/// the system gathered the items it could not fit above the keyboard into a floating overflow capsule over the page.
enum OfficeFoldedRail {
    /// The rail's tools in order, before ⋯, which is always last.
    enum Tool: CaseIterable { case undo, redo, ask, share }

    /// The tools shown on the rail, ⋯ apart, when the tools start at `toolsTop` (window coordinates), a step apart, and
    /// the keyboard's top (its input bar included) is at `keyboardTop` (nil: no keyboard). ⋯ takes the slot under the
    /// last shown tool, so it always fits; whatever doesn't fit goes inside it.
    static func shown(toolsTop: CGFloat, step: CGFloat, keyboardTop: CGFloat?) -> [Tool] {
        guard let keyboardTop else { return Tool.allCases }
        // Slots whose button ends above the keyboard (each step is the button and the 12 under it).
        let slots = Int(((keyboardTop - toolsTop + 12) / step).rounded(.down))
        return Array(Tool.allCases.prefix(max(0, slots - 1)))
    }
}

extension OfficeFoldedRail {
    /// Ask Senko's row in ⋯ when the rail has no room for it: the Senko mark, never a stand-in symbol.
    @MainActor static var askLabel: some View {
        Label {
            Text(AppLocalized("Ask Senko"))
        } icon: {
            if let mark = SenkoMark.uiImage(size: .control) { Image(uiImage: mark) }
        }
    }
}

/// The docked keyboard's top in the editor's window, its input bar included: nil while it is hidden, undocked or
/// floating. The folded rail moves into ⋯ what the keyboard would cover, and the bottom tool bar steps aside.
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

/// The editors' name for `SenkoToolDock` until they move onto the Office app shell.
typealias OfficeToolBar = SenkoToolDock
