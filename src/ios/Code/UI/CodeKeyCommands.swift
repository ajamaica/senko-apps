import SwiftUI
import UIKit

/// Senko Code's hardware-keyboard shortcuts as the text view's key commands, listed in the ⌘-hold overlay with their
/// localized titles (the `OfficeKeyCommands` pattern). Each carries its `CodeCommandID` in `propertyList` and runs
/// through `CodeTextView.performCodeShortcut(_:)` → `CodeCommands.runKey`, so a shortcut does what its bar key or
/// palette row does. ⌘Z and ⇧⌘Z are UIKit's own (the view's `EngineUndoManager`), so they get no second key command.
/// A command that can't run now (a later phase, a read-only tab) stays listed, disabled. The text view lists them while
/// it has the keyboard, `CodeKeyHostView` otherwise. Android twin: code/ui/CodeKeys.kt.
@MainActor
enum CodeKeyCommands {
    /// The `propertyList` of the Escape command listed while find, Search, a completion list, the signature banner or the
    /// Info card shows.
    static let escape = "escape"
    /// ↑ and ↓ while a completion list shows (otherwise the arrows are the caret's own).
    static let listUp = "completion.up"
    static let listDown = "completion.down"

    static func commands(for commands: CodeCommands) -> [UIKeyCommand] {
        var keys = shortcuts(for: commands)
        let model = commands.model
        let popups = model.popupShowing || model.signature != nil || model.hover != nil
        if (commands.find.isOpen && commands.editorShows) || commands.search.shown || popups {
            let close = UIKeyCommand(title: AppLocalized("Close"), action: #selector(CodeTextView.performCodeShortcut(_:)),
                                     input: UIKeyCommand.inputEscape, modifierFlags: [], propertyList: escape, attributes: .hidden)
            close.wantsPriorityOverSystemBehavior = true
            keys.append(close)
        }
        // Return and Tab need no key command: while a list shows the editor's own Return and Tab accept it
        // (`CodeWorkspaceModel.perform`), and with none they stay what they are.
        if model.popupShowing {
            for (input, list) in [(UIKeyCommand.inputUpArrow, listUp), (UIKeyCommand.inputDownArrow, listDown)] {
                let key = UIKeyCommand(title: AppLocalized("Suggestions"), action: #selector(CodeTextView.performCodeShortcut(_:)),
                                       input: input, modifierFlags: [], propertyList: list, attributes: .hidden)
                key.wantsPriorityOverSystemBehavior = true
                keys.append(key)
            }
        }
        return keys
    }

    private static func shortcuts(for commands: CodeCommands) -> [UIKeyCommand] {
        CodeShortcuts.all.filter { $0.platforms.contains("ios") && !$0.system.contains("ios") }.compactMap { shortcut in
            guard let input = input(shortcut.key) else { return nil }
            let title = CodeShortcuts.title(shortcut.command)
            var attributes: UIMenuElement.Attributes = []
            if shortcut.hidden { attributes.insert(.hidden) }
            if !commands.canRun(shortcut.command) { attributes.insert(.disabled) }
            let command = UIKeyCommand(title: title, action: #selector(CodeTextView.performCodeShortcut(_:)), input: input,
                                       modifierFlags: flags(shortcut.modifiers), propertyList: shortcut.command.rawValue,
                                       attributes: attributes)
            command.discoverabilityTitle = title
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    /// The key command input for a table key: its character, or UIKit's arrow, F2 and F12 inputs.
    static func input(_ key: String) -> String? {
        switch key {
        case "up": UIKeyCommand.inputUpArrow
        case "down": UIKeyCommand.inputDownArrow
        case "left": UIKeyCommand.inputLeftArrow
        case "right": UIKeyCommand.inputRightArrow
        case "f12": UIKeyCommand.f12
        case "f2": UIKeyCommand.f2
        default: key.count == 1 ? key : nil
        }
    }

    /// primary → .command, shift → .shift, alt → .alternate.
    static func flags(_ modifiers: Set<CodeShortcuts.Modifier>) -> UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.primary) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.alt) { flags.insert(.alternate) }
        return flags
    }

    /// The command a key command carries (`propertyList`), if any.
    static func command(of sender: Any?) -> CodeCommandID? {
        ((sender as? UICommand)?.propertyList as? String).flatMap(CodeCommandID.init(rawValue:))
    }
}

/// The workspace's own key responder: an empty view that takes first responder whenever nothing else has it (a fresh
/// workspace, the Files tab, no tab or a binary tab, after Hide keyboard, after a sheet), so ⌘P, ⇧⌘P, ⌘W, ⌘S and the
/// tab keys work there too. Editing commands stay disabled unless an editable editor is shown (`CodeCommands.canRun`).
final class CodeKeyHostView: UIView {
    weak var commands: CodeCommands?

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        guard let commands else { return super.keyCommands }
        return (super.keyCommands ?? []) + CodeKeyCommands.commands(for: commands)
    }

    /// A Code key command (`CodeKeyCommands`): its command runs through `CodeCommands`.
    @objc func performCodeShortcut(_ sender: UIKeyCommand) {
        commands?.perform(key: sender)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        commands?.keyReleased()
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        commands?.keyReleased()
        super.pressesCancelled(presses, with: event)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { commands?.reclaimKeys() }
    }
}

/// `CodeKeyHostView` in SwiftUI, behind the workspace.
struct CodeKeyHost: UIViewRepresentable {
    let commands: CodeCommands

    func makeUIView(context: Context) -> CodeKeyHostView {
        let view = CodeKeyHostView(frame: .zero)
        view.isAccessibilityElement = false
        view.commands = commands
        commands.keyHost = view
        return view
    }

    func updateUIView(_ view: CodeKeyHostView, context: Context) {}
}
