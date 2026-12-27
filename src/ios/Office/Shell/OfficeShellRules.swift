import Foundation

/// The Office app shell's layout and visibility rules, shared by the Docs, Sheets and Slides editors
/// (docs/design/senko-style.md, "Office app shell"). Pure, so each rule is tested without a window.
enum OfficeShellLayout: Equatable {
    case phone, folded, wide

    /// Wide is a regular-width window of at least 600 × 480 whose editor has a wide view (`supportsWide`:
    /// Docs only in page mode). Otherwise the side rail means folded.
    static func resolve(width: Double, height: Double, regularWidth: Bool, hasSideRail: Bool,
                        supportsWide: Bool) -> OfficeShellLayout {
        if supportsWide, regularWidth, OfficeLayout.isWideWindow(width: width, height: height) { return .wide }
        return hasSideRail ? .folded : .phone
    }
}

/// The folded rail's tools under ✕. The shell has no ⋯ slot: what the keyboard covers is dropped.
enum OfficeShellRail {
    enum Tool: CaseIterable { case undo, redo, ask }

    /// The tools shown when they start at `toolsTop` (window coordinates), a step apart, and the keyboard's
    /// top is at `keyboardTop` (nil: no keyboard).
    static func shown(toolsTop: CGFloat, step: CGFloat, keyboardTop: CGFloat?) -> [Tool] {
        guard let keyboardTop else { return Tool.allCases }
        // Slots whose button ends above the keyboard (each step is the button and the gap under it).
        let slots = Int(((keyboardTop - toolsTop + OfficeShellMetrics.railGap) / step).rounded(.down))
        return Array(Tool.allCases.prefix(max(0, slots)))
    }

    static func dropped(toolsTop: CGFloat, step: CGFloat, keyboardTop: CGFloat?) -> [Tool] {
        Array(Tool.allCases.dropFirst(shown(toolsTop: toolsTop, step: step, keyboardTop: keyboardTop).count))
    }

    /// The tools kept while Ask Senko is open.
    static func askOpenTools() -> [Tool] { [.undo] }
}

enum OfficeShellRules {
    /// The bottom dock: never in the wide layout, while text is being edited (with or without a system
    /// keyboard) or while Ask Senko is open.
    static func showsDock(layout: OfficeShellLayout, isEditingText: Bool, askOpen: Bool) -> Bool {
        layout != .wide && !isEditingText && !askOpen
    }

    /// The tool panel sits beside the content, not under it, in a window at least 700 wide that isn't wide layout.
    static func panelIsSide(layout: OfficeShellLayout, width: Double) -> Bool {
        layout != .wide && width >= OfficeLayout.sidePanelMinWidth
    }

    /// The keyboard bar: only while text is edited, and then without a hardware keyboard, or with one when it holds
    /// something besides Hide Keyboard: a rail tool there is no room for (`dropped`), or the app's own buttons where they
    /// are nowhere else on screen (`hasAppTools`). Callers pass `softwareKeyboardUp` as "no hardware keyboard is attached"
    /// (`OfficeHardwareKeyboard`); the keyboard's frame isn't read.
    static func showsKeyboardBar(isEditingText: Bool, softwareKeyboardUp: Bool, dropped: [OfficeShellRail.Tool],
                                 hasAppTools: Bool) -> Bool {
        isEditingText && (softwareKeyboardUp || !dropped.isEmpty || hasAppTools)
    }
}
