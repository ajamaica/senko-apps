import SwiftUI

/// The form of an app shell's top (docs/design/senko-style.md, "App shell top"): the bar with every button, Duo folded's
/// title line beside the side rail, or the wide bar.
enum ShellTopForm: Equatable { case phone, folded, wide }

/// The folded rail's tools under ✕. The rail has no ⋯ slot: what the keyboard covers is dropped.
enum ShellRail {
    enum Tool: CaseIterable { case undo, redo, ask }

    /// The tools shown when they start at `toolsTop` (window coordinates), a step apart, and the keyboard's
    /// top is at `keyboardTop` (nil: no keyboard).
    static func shown(toolsTop: CGFloat, step: CGFloat, keyboardTop: CGFloat?) -> [Tool] {
        guard let keyboardTop else { return Tool.allCases }
        // Slots whose button ends above the keyboard (each step is the button and the gap under it).
        let slots = Int(((keyboardTop - toolsTop + ShellMetrics.railGap) / step).rounded(.down))
        return Array(Tool.allCases.prefix(max(0, slots)))
    }

    static func dropped(toolsTop: CGFloat, step: CGFloat, keyboardTop: CGFloat?) -> [Tool] {
        Array(Tool.allCases.dropFirst(shown(toolsTop: toolsTop, step: step, keyboardTop: keyboardTop).count))
    }

    /// The tools kept while Ask Senko is open.
    static func askOpenTools() -> [Tool] { [.undo] }
}

extension ShellRail {
    /// One rail button and the gap under it.
    @MainActor static var step: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + ShellMetrics.railGap
    }

    /// How far down the rail the shell's tools start: under ✕, and under the Ask Senko panel's Model and Minimize while
    /// it is open.
    @MainActor static func toolsTopInset(askOpen: Bool) -> CGFloat { step * (askOpen ? 3 : 1) }

    /// The `railTopInset` for the editor's Ask Senko panel (`EditorChatPanel`): its Model and Minimize go under the
    /// shell's ✕ on the folded rail; in the other layouts the shell has nothing on the rail.
    @MainActor static func askPanelTopInset(layout: ShellTopForm) -> CGFloat { layout == .folded ? step : 0 }
}
