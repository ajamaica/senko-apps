import SwiftUI

/// What the Office app shell draws: plain values each editor fills in.

/// The shell's documented sizes, in points (docs/design/senko-style.md, "Office app shell").
enum OfficeShellMetrics {
    static let bar: CGFloat = 48, titleLine: CGFloat = 44, strip: CGFloat = 44, dock: CGFloat = 52, panelDetent: CGFloat = 320
    /// The keyboard bar, as tall as the Docs and Slides input accessory bars.
    static let keyboardBar: CGFloat = 60
    /// A button of the cluster in a UIKit keyboard bar, wide and tall: the minimum target, so the app's formatting buttons
    /// keep their room beside four of them on Duo.
    static let keyboardTool: CGFloat = 44
    /// Between two buttons on the folded rail, as `sideRailActions` stacks them.
    static let railGap: CGFloat = 12
    /// The top of the system's home indicator, measured from the bottom edge of Duo's cover screen (it has no API).
    static let homeIndicator: CGFloat = 13
    /// Folded: under the dock, or what is last without it, in place of the bottom safe area (34): clear of the home
    /// indicator. The dock's own 4 under its labels makes it 8 above the indicator.
    static let foldedBottom = homeIndicator + SenkoSpace.s4
}

/// The open document, as the title shows it.
struct OfficeShellDocument: Equatable {
    var app: SenkoEditorTitle.App
    var name: String
    var state: String
    var stateIsError = false
}

/// The commands every editor's shell offers: close, undo, redo and Ask Senko.
struct OfficeShellCommands {
    var close: () -> Void
    var undo: () -> Void
    var redo: () -> Void
    var canUndo: Bool
    var canRedo: Bool
    var ask: () -> Void
    var askWorking = false
    var askOpen = false
}

/// One group of tools in the dock.
struct OfficeToolGroup: Identifiable, Equatable {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    var enabled = true
}

/// One row of a shell menu.
struct OfficeMenuRow: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    var value: String? = nil
    var isOn: Bool? = nil
    var destructive = false
    let action: () -> Void
}

/// An editor's own action in the shell, with its menu rows when it opens one.
struct OfficeShellAction {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    var enabled = true
    let action: () -> Void
    var menu: [OfficeMenuRow] = []
}
