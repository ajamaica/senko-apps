import SwiftUI

/// What the shared top of the app shells draws (docs/design/senko-style.md, "App shell top"): plain values each editor
/// fills in.

/// The shared top's documented sizes, in points.
enum ShellMetrics {
    static let bar: CGFloat = 48, titleLine: CGFloat = 44
    /// The keyboard bar, as tall as the Docs and Slides input accessory bars.
    static let keyboardBar: CGFloat = 60
    /// A button of the cluster in a UIKit keyboard bar, wide and tall: the minimum target, so the app's formatting buttons
    /// keep their room beside four of them on Duo.
    static let keyboardTool: CGFloat = 44
    /// The menu's popover, on wide.
    static let menuWidth: CGFloat = 320
    /// Between two buttons on the folded rail, as `sideRailActions` stacks them.
    static let railGap: CGFloat = 12
    /// The top of the system's home indicator, measured from the bottom edge of Duo's cover screen (it has no API).
    static let homeIndicator: CGFloat = 13
    /// Folded: under what is last on the screen, in place of the bottom safe area (34): clear of the home indicator. A
    /// dock's own 4 under its labels makes it 8 above the indicator.
    static let foldedBottom = homeIndicator + SenkoSpace.s4
}

/// The open document, as the title shows it.
struct ShellDocument: Equatable {
    var app: SenkoEditorTitle.App
    var name: String
    /// A few words between the name and the state (Code: the Git branch).
    var detail: String? = nil
    var state: String
    var stateIsError = false
}

/// The commands every editor's shell offers: close, undo, redo and Ask Senko.
struct ShellCommands {
    var close: () -> Void
    /// Off while closing would lose something still being made (Videos: a voice-over recording).
    var canClose = true
    var undo: () -> Void
    var redo: () -> Void
    var canUndo: Bool
    var canRedo: Bool
    /// Off while the app has nothing to ask about yet, or Senko couldn't work (Videos: a voice-over recording).
    var canAsk = true
    var ask: () -> Void
    var askWorking = false
    var askOpen = false
    /// Ask Senko also puts the open panel away (Code), so its pill looks on while the panel is open.
    var askToggles = false
    /// The open panel covers the stage in the shell's own window (Code on phones), not on a sheet: the shell keeps above the
    /// panel's keyboard with it.
    var askCovers = false
}

/// The accessibility identifiers of the top's controls, the same in the bar, on the rail and, for the action, in the dock.
/// `menu` and `keyboard` are the beginnings of the menu's and the keyboard cluster's (`"\(menu).share"`).
struct ShellIDs: Equatable {
    var close, title, undo, redo, ask, action, menu, keyboard: String

    static let office = ShellIDs(close: "office.close", title: "office.title", undo: "office.undo", redo: "office.redo",
                                 ask: "office.ask", action: "office.action", menu: "office.menu",
                                 keyboard: "office.keyboard")
}

/// One row of a shell menu.
struct ShellMenuRow: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    var value: String? = nil
    var isOn: Bool? = nil
    var destructive = false
    /// Off, the row stays in its place, dimmed.
    var enabled = true
    let action: () -> Void
}

/// An editor's own action in the shell, with its menu rows when it opens one.
struct ShellAction {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    var enabled = true
    let action: () -> Void
    var menu: [ShellMenuRow] = []
}
