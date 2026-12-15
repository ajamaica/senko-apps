import UIKit

/// The hardware-keyboard shortcuts as responder key commands (SPEC "Wide layout, ribbon, shortcuts and
/// pointer" 7; plan rulings 9–12 and 16). `DocsCanvasView` lists the page's. Every command carries its
/// `OfficeCommand` in `propertyList` and runs through the canvas's `performOfficeShortcut(_:)`, so a
/// shortcut does exactly what its button does (`model.perform`).
/// Android mirror: office/editor/OfficeKeys.kt.
@MainActor
enum OfficeKeyCommands {
    /// One UIKeyCommand per iOS key of each shortcut in `scope` (native ones excluded): title and
    /// discoverabilityTitle are the localized title, propertyList is the command's raw value, hidden
    /// alternates are `.hidden`, and a command `model` can't perform now is `.disabled`.
    static func commands(scope: OfficeShortcuts.Scope, model: OfficeEditorModel?) -> [UIKeyCommand] {
        OfficeShortcuts.all.filter { !$0.native && $0.scope == scope }.flatMap { shortcut in
            shortcut.keys.filter { $0.platforms.contains("ios") }.map { key in
                let title = Self.title(shortcut.command)
                var attributes: UIMenuElement.Attributes = []
                if key.hidden { attributes.insert(.hidden) }
                if model?.canPerform(shortcut.command) != true { attributes.insert(.disabled) }
                let command = UIKeyCommand(title: title, action: #selector(DocsCanvasView.performOfficeShortcut(_:)), input: input(key.key),
                                           modifierFlags: flags(key.modifiers), propertyList: shortcut.command.rawValue,
                                           attributes: attributes)
                command.discoverabilityTitle = title
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }
    }

    /// The modifier flags for a case's modifiers (primary → .command, alt → .alternate, control → .control).
    static func flags(_ modifiers: Set<OfficeShortcuts.Modifier>) -> UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.primary) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.alt) { flags.insert(.alternate) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return flags
    }

    /// The command a key command carries (`propertyList`), if any.
    static func command(of sender: Any?) -> OfficeCommand? {
        ((sender as? UICommand)?.propertyList as? String).flatMap(OfficeCommand.init(rawValue:))
    }

    /// The standard actions iPadOS's main menu binds to a table key, and the command each runs instead
    /// of UIKit's own (which the editor's text views disable: they don't edit text attributes, and the
    /// system find panel can't see the cells). ⌘B, ⌘I, ⌘U: toggleBoldface:, toggleItalics:,
    /// toggleUnderline:. ⌘F: find:. ⌥⌘F: findAndReplace: (the same find bar).
    static func command(forStandardAction action: Selector) -> OfficeCommand? {
        switch action {
        case #selector(UIResponderStandardEditActions.toggleBoldface(_:)): .bold
        case #selector(UIResponderStandardEditActions.toggleItalics(_:)): .italic
        case #selector(UIResponderStandardEditActions.toggleUnderline(_:)): .underline
        case #selector(UIResponderStandardEditActions.find(_:)),
             #selector(UIResponderStandardEditActions.findAndReplace(_:)): .find
        default: nil
        }
    }

    /// How a command reached the editor: the responder's key command, or a standard action.
    enum Path { case keyCommand, standardAction }

    /// The last command a key ran, the path it came by (kept for diagnosis), and when (system uptime).
    private static var lastRun: (command: OfficeCommand, path: Path, time: TimeInterval)?

    /// Runs `command` for a key. Nothing runs while `model` is composing (marked text): the key is
    /// the input method's. With the software keyboard up, iPadOS delivers ⌘B, ⌘I and ⌘U (and ⌘F)
    /// more than once for one press (the responder's key command, and the keyboard's shortcuts bar and
    /// main menu; the iPad and the phone runs showed a further delivery can come by either path):
    /// any further delivery of one of those four within 50 ms of the first is that same press and is dropped. No
    /// other command is ever dropped, so a held ⌘Z (or any other held key) always repeats.
    static func run(_ command: OfficeCommand, on model: OfficeEditorModel?, via path: Path) {
        guard let model, !model.isComposing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Every further delivery within 50 ms of the first is the same press (the phone delivers three).
        if let lastRun, lastRun.command == command, now - lastRun.time < 0.05, doublyDelivered.contains(command) { return }
        lastRun = (command, path, now)
        model.perform(command)
    }

    /// The commands iPadOS can deliver by both paths for one press.
    private static let doublyDelivered: Set<OfficeCommand> = [.bold, .italic, .underline, .find]

    /// The localized title (the ⌘-hold overlay), from the table's English key.
    static func title(_ command: OfficeCommand) -> String {
        switch command {
        case .bold: AppLocalized("Bold")
        case .italic: AppLocalized("Italic")
        case .underline: AppLocalized("Underline")
        case .strikethrough: AppLocalized("Strikethrough")
        case .subscript: AppLocalized("Subscript")
        case .superscript: AppLocalized("Superscript")
        case .undo: AppLocalized("Undo")
        case .redo: AppLocalized("Redo")
        case .find: AppLocalized("Find and Replace")
        case .selectAll: AppLocalized("Select All")
        case .alignLeft: AppLocalized("Align Left")
        case .alignCenter: AppLocalized("Center")
        case .alignRight: AppLocalized("Align Right")
        case .justify: AppLocalized("Justify")
        case .bullets: AppLocalized("Bullets")
        case .numbering: AppLocalized("Numbering")
        case .indent: AppLocalized("Increase Indent")
        case .outdent: AppLocalized("Decrease Indent")
        case .heading1: AppLocalized("Heading 1")
        case .heading2: AppLocalized("Heading 2")
        case .heading3: AppLocalized("Heading 3")
        case .normal: AppLocalized("Normal")
        case .nextCell: AppLocalized("Next Cell")
        case .previousCell: AppLocalized("Previous Cell")
        }
    }

    private static func input(_ key: String) -> String { key == "tab" ? "\t" : key }
}
