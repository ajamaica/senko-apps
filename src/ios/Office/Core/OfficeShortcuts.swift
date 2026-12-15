import Foundation

/// Every editor command a button, the ribbon, a menu or a shortcut can run (plan ruling 8).
/// Android mirror: office/core/OfficeShortcuts.kt.
enum OfficeCommand: String, CaseIterable {
    case bold, italic, underline, strikethrough, `subscript`, superscript
    case undo, redo, find, selectAll
    case alignLeft, alignCenter, alignRight, justify
    case bullets, numbering, indent, outdent
    case heading1, heading2, heading3, normal
    case nextCell, previousCell
}

/// The keyboard shortcuts (SPEC "Wide layout, ribbon, shortcuts and pointer" 7; plan rulings
/// 9–11). Pinned by shortcuts/cases.json. Android mirror: office/core/OfficeShortcuts.kt.
enum OfficeShortcuts {
    /// `primary` is ⌘ on iOS and Ctrl on Android; `alt` is ⌥. `control` is iOS's ⌃, distinct from ⌘
    /// there (the Sheets table's ⌃U); no Android key uses it.
    enum Modifier: String { case primary, shift, alt, control }
    /// The discoverability groups (the ⌘-hold overlay, Android's Meta+/ helper).
    enum Group: String, CaseIterable { case text, paragraph, styles, edit, table }
    /// `cell`: only while a table cell has focus.
    enum Scope: String { case anywhere, cell }

    struct Key: Equatable {
        /// The key's own character, lowercase, or "tab".
        var key: String
        var modifiers: Set<Modifier>
        /// An alternate that works but isn't listed.
        var hidden = false
        var platforms: Set<String> = ["ios", "android"]
    }

    struct Shortcut: Equatable {
        var command: OfficeCommand
        /// The English key; localized at display.
        var title: String
        var group: Group
        var keys: [Key]
        var scope: Scope = .anywhere
        /// The platform performs it (Select All).
        var native = false
    }

    static let all: [Shortcut] = [
        Shortcut(command: .bold, title: "Bold", group: .text, keys: [Key(key: "b", modifiers: [.primary])]),
        Shortcut(command: .italic, title: "Italic", group: .text, keys: [Key(key: "i", modifiers: [.primary])]),
        Shortcut(command: .underline, title: "Underline", group: .text, keys: [Key(key: "u", modifiers: [.primary])]),
        Shortcut(command: .strikethrough, title: "Strikethrough", group: .text,
                 keys: [Key(key: "x", modifiers: [.primary, .shift])]),
        Shortcut(command: .subscript, title: "Subscript", group: .text, keys: [Key(key: "=", modifiers: [.primary])]),
        Shortcut(command: .superscript, title: "Superscript", group: .text,
                 keys: [Key(key: "=", modifiers: [.primary, .shift]), Key(key: "+", modifiers: [.primary], hidden: true)]),
        Shortcut(command: .alignLeft, title: "Align Left", group: .paragraph, keys: [Key(key: "l", modifiers: [.primary])]),
        Shortcut(command: .alignCenter, title: "Center", group: .paragraph, keys: [Key(key: "e", modifiers: [.primary])]),
        Shortcut(command: .alignRight, title: "Align Right", group: .paragraph, keys: [Key(key: "r", modifiers: [.primary])]),
        Shortcut(command: .justify, title: "Justify", group: .paragraph, keys: [Key(key: "j", modifiers: [.primary])]),
        Shortcut(command: .bullets, title: "Bullets", group: .paragraph, keys: [Key(key: "l", modifiers: [.primary, .shift])]),
        // A command without a key (its button runs through perform like the others).
        Shortcut(command: .numbering, title: "Numbering", group: .paragraph, keys: []),
        Shortcut(command: .indent, title: "Increase Indent", group: .paragraph, keys: [Key(key: "]", modifiers: [.primary])]),
        Shortcut(command: .outdent, title: "Decrease Indent", group: .paragraph, keys: [Key(key: "[", modifiers: [.primary])]),
        Shortcut(command: .heading1, title: "Heading 1", group: .styles, keys: [Key(key: "1", modifiers: [.primary, .alt])]),
        Shortcut(command: .heading2, title: "Heading 2", group: .styles, keys: [Key(key: "2", modifiers: [.primary, .alt])]),
        Shortcut(command: .heading3, title: "Heading 3", group: .styles, keys: [Key(key: "3", modifiers: [.primary, .alt])]),
        Shortcut(command: .normal, title: "Normal", group: .styles,
                 keys: [Key(key: "n", modifiers: [.primary, .shift]), Key(key: "0", modifiers: [.primary, .alt], hidden: true)]),
        Shortcut(command: .undo, title: "Undo", group: .edit, keys: [Key(key: "z", modifiers: [.primary])]),
        Shortcut(command: .redo, title: "Redo", group: .edit,
                 keys: [Key(key: "z", modifiers: [.primary, .shift]), Key(key: "y", modifiers: [.primary], platforms: ["android"])]),
        Shortcut(command: .find, title: "Find and Replace", group: .edit, keys: [Key(key: "f", modifiers: [.primary])]),
        Shortcut(command: .selectAll, title: "Select All", group: .edit, keys: [Key(key: "a", modifiers: [.primary])], native: true),
        Shortcut(command: .nextCell, title: "Next Cell", group: .table, keys: [Key(key: "tab", modifiers: [])], scope: .cell),
        Shortcut(command: .previousCell, title: "Previous Cell", group: .table,
                 keys: [Key(key: "tab", modifiers: [.shift])], scope: .cell),
    ]

    /// The command for a key on `platform` ("ios" / "android"), or nil. The key is its own
    /// character (lowercased here) and the modifiers must match exactly. Hidden alternates
    /// match; cell-scope commands only `inCell`, and body-scope commands match in a cell too.
    static func match(key: String, modifiers: Set<Modifier>, platform: String, inCell: Bool) -> OfficeCommand? {
        let key = key.lowercased()
        for shortcut in all where shortcut.scope == .anywhere || inCell {
            if shortcut.keys.contains(where: { $0.key == key && $0.modifiers == modifiers && $0.platforms.contains(platform) }) {
                return shortcut.command
            }
        }
        return nil
    }

    // MARK: Sheets (R3 Part 2): the grid's own table, beside Docs' `all`, with the same keys and match rule.

    /// Every grid command a Sheets shortcut can run. Android mirror: OfficeShortcuts.SheetCommand.
    enum SheetCommand: String, CaseIterable {
        case bold, italic, underline
        case cut, copy, paste, pasteValues
        case undo, redo
        case fillDown, fillRight, clear, editCell, cancel, selectAll
        case moveDown, moveUp, moveRight, moveLeft
        case extendDown, extendUp, extendRight, extendLeft
    }

    /// The Sheets groups of the discoverability overlay (the ⌘-hold menu, Android's Meta+/ helper).
    enum SheetGroup: String, CaseIterable { case format, clipboard, edit, move }

    /// One Sheets shortcut: the grid's command, its English title (localized at display), its group
    /// and keys. Key names beyond Docs' characters: "enter", "escape", "delete", "backspace", "f2",
    /// "up", "down", "left", "right".
    struct SheetShortcut: Equatable {
        var command: SheetCommand
        var title: String
        var group: SheetGroup
        var keys: [Key]
    }

    /// The Sheets grid's shortcuts (task R3 Part 2, "Keyboard shortcuts"), pinned by
    /// src/shared/sheets/shortcuts.json for both platforms. ⌘-arrows (jump to the data edge) are left
    /// out: the grid holds only the cells near the window, so the edge needs engine work. ⌃U edits
    /// the cell on iOS beside F2 (⌘U is Underline).
    static let sheets: [SheetShortcut] = [
        SheetShortcut(command: .bold, title: "Bold", group: .format, keys: [Key(key: "b", modifiers: [.primary])]),
        SheetShortcut(command: .italic, title: "Italic", group: .format, keys: [Key(key: "i", modifiers: [.primary])]),
        SheetShortcut(command: .underline, title: "Underline", group: .format, keys: [Key(key: "u", modifiers: [.primary])]),
        SheetShortcut(command: .cut, title: "Cut", group: .clipboard, keys: [Key(key: "x", modifiers: [.primary])]),
        SheetShortcut(command: .copy, title: "Copy", group: .clipboard, keys: [Key(key: "c", modifiers: [.primary])]),
        SheetShortcut(command: .paste, title: "Paste", group: .clipboard, keys: [Key(key: "v", modifiers: [.primary])]),
        SheetShortcut(command: .pasteValues, title: "Paste Values", group: .clipboard, keys: [Key(key: "v", modifiers: [.primary, .shift])]),
        SheetShortcut(command: .undo, title: "Undo", group: .edit, keys: [Key(key: "z", modifiers: [.primary])]),
        SheetShortcut(command: .redo, title: "Redo", group: .edit,
                      keys: [Key(key: "z", modifiers: [.primary, .shift]), Key(key: "y", modifiers: [.primary], platforms: ["android"])]),
        SheetShortcut(command: .fillDown, title: "Fill Down", group: .edit, keys: [Key(key: "d", modifiers: [.primary])]),
        SheetShortcut(command: .fillRight, title: "Fill Right", group: .edit, keys: [Key(key: "r", modifiers: [.primary])]),
        SheetShortcut(command: .clear, title: "Clear Contents", group: .edit,
                      keys: [Key(key: "delete", modifiers: []), Key(key: "backspace", modifiers: [], hidden: true)]),
        SheetShortcut(command: .editCell, title: "Edit Cell", group: .edit,
                      keys: [Key(key: "f2", modifiers: []), Key(key: "u", modifiers: [.control], platforms: ["ios"])]),
        SheetShortcut(command: .cancel, title: "Cancel", group: .edit, keys: [Key(key: "escape", modifiers: [])]),
        SheetShortcut(command: .selectAll, title: "Select All", group: .edit, keys: [Key(key: "a", modifiers: [.primary])]),
        SheetShortcut(command: .moveDown, title: "Move Down", group: .move, keys: [Key(key: "enter", modifiers: []), Key(key: "down", modifiers: [])]),
        SheetShortcut(command: .moveUp, title: "Move Up", group: .move, keys: [Key(key: "enter", modifiers: [.shift]), Key(key: "up", modifiers: [])]),
        SheetShortcut(command: .moveRight, title: "Move Right", group: .move, keys: [Key(key: "tab", modifiers: []), Key(key: "right", modifiers: [])]),
        SheetShortcut(command: .moveLeft, title: "Move Left", group: .move, keys: [Key(key: "tab", modifiers: [.shift]), Key(key: "left", modifiers: [])]),
        SheetShortcut(command: .extendDown, title: "Extend Down", group: .move, keys: [Key(key: "down", modifiers: [.shift])]),
        SheetShortcut(command: .extendUp, title: "Extend Up", group: .move, keys: [Key(key: "up", modifiers: [.shift])]),
        SheetShortcut(command: .extendRight, title: "Extend Right", group: .move, keys: [Key(key: "right", modifiers: [.shift])]),
        SheetShortcut(command: .extendLeft, title: "Extend Left", group: .move, keys: [Key(key: "left", modifiers: [.shift])]),
    ]

    /// The Sheets command for a key on `platform`, as `match` does for Docs (exact modifiers; hidden
    /// alternates match). ⌥ and ⌃⌥ chords are never shortcuts: they type ("€", "@" on some layouts).
    static func matchSheet(key: String, modifiers: Set<Modifier>, platform: String) -> SheetCommand? {
        let key = key.lowercased()
        return sheets.first { shortcut in
            shortcut.keys.contains { $0.key == key && $0.modifiers == modifiers && $0.platforms.contains(platform) }
        }?.command
    }

    // MARK: Slides (S3): the canvas's own table, beside Docs' `all` and Sheets' `sheets`, with the same keys and match rule.

    /// Every canvas command a Slides shortcut can run. Android mirror: OfficeShortcuts.SlideCommand.
    enum SlideCommand: String, CaseIterable {
        case bold, italic, underline
        case cut, copy, paste, duplicate
        case undo, redo, selectAll, delete
        case nudgeLeft, nudgeRight, nudgeUp, nudgeDown, nudgeLeftFar, nudgeRightFar, nudgeUpFar, nudgeDownFar
        case group, ungroup
        case newSlide, play
    }

    /// The Slides groups (Android's Meta+/ helper groups by them; the ⌘-hold overlay lists titles).
    enum SlideGroup: String, CaseIterable { case format, clipboard, edit, arrange, slides }

    /// One Slides shortcut: its command, English title (localized at display), group and keys. Key names beyond
    /// Sheets': "f5".
    struct SlideShortcut: Equatable {
        var command: SlideCommand
        var title: String
        var group: SlideGroup
        var keys: [Key]
    }

    /// The Slides canvas's shortcuts (spec §5.3; S3 plan rulings 1–7), pinned by src/shared/decks/ui/shortcuts.json.
    /// Group and Ungroup are PowerPoint for Mac's ⌥⌘G / ⇧⌥⌘G on iOS and PowerPoint for Windows' Ctrl+G / Ctrl+Shift+G
    /// on Android, where Ctrl+Alt is AltGr. The iPad lists ⌫ as Delete; Android lists Delete.
    static let slides: [SlideShortcut] = [
        SlideShortcut(command: .bold, title: "Bold", group: .format, keys: [Key(key: "b", modifiers: [.primary])]),
        SlideShortcut(command: .italic, title: "Italic", group: .format, keys: [Key(key: "i", modifiers: [.primary])]),
        SlideShortcut(command: .underline, title: "Underline", group: .format, keys: [Key(key: "u", modifiers: [.primary])]),
        SlideShortcut(command: .cut, title: "Cut", group: .clipboard, keys: [Key(key: "x", modifiers: [.primary])]),
        SlideShortcut(command: .copy, title: "Copy", group: .clipboard, keys: [Key(key: "c", modifiers: [.primary])]),
        SlideShortcut(command: .paste, title: "Paste", group: .clipboard, keys: [Key(key: "v", modifiers: [.primary])]),
        SlideShortcut(command: .duplicate, title: "Duplicate", group: .clipboard, keys: [Key(key: "d", modifiers: [.primary])]),
        SlideShortcut(command: .undo, title: "Undo", group: .edit, keys: [Key(key: "z", modifiers: [.primary])]),
        SlideShortcut(command: .redo, title: "Redo", group: .edit,
                      keys: [Key(key: "z", modifiers: [.primary, .shift]), Key(key: "y", modifiers: [.primary], platforms: ["android"])]),
        SlideShortcut(command: .selectAll, title: "Select All", group: .edit, keys: [Key(key: "a", modifiers: [.primary])]),
        SlideShortcut(command: .delete, title: "Delete", group: .edit, keys: [
            Key(key: "backspace", modifiers: [], platforms: ["ios"]), Key(key: "delete", modifiers: [], hidden: true, platforms: ["ios"]),
            Key(key: "delete", modifiers: [], platforms: ["android"]), Key(key: "backspace", modifiers: [], hidden: true, platforms: ["android"]),
        ]),
        SlideShortcut(command: .nudgeLeft, title: "Nudge Left", group: .arrange, keys: [Key(key: "left", modifiers: [])]),
        SlideShortcut(command: .nudgeRight, title: "Nudge Right", group: .arrange, keys: [Key(key: "right", modifiers: [])]),
        SlideShortcut(command: .nudgeUp, title: "Nudge Up", group: .arrange, keys: [Key(key: "up", modifiers: [])]),
        SlideShortcut(command: .nudgeDown, title: "Nudge Down", group: .arrange, keys: [Key(key: "down", modifiers: [])]),
        SlideShortcut(command: .nudgeLeftFar, title: "Nudge Left ×10", group: .arrange, keys: [Key(key: "left", modifiers: [.shift])]),
        SlideShortcut(command: .nudgeRightFar, title: "Nudge Right ×10", group: .arrange, keys: [Key(key: "right", modifiers: [.shift])]),
        SlideShortcut(command: .nudgeUpFar, title: "Nudge Up ×10", group: .arrange, keys: [Key(key: "up", modifiers: [.shift])]),
        SlideShortcut(command: .nudgeDownFar, title: "Nudge Down ×10", group: .arrange, keys: [Key(key: "down", modifiers: [.shift])]),
        SlideShortcut(command: .group, title: "Group", group: .arrange, keys: [
            Key(key: "g", modifiers: [.primary, .alt], platforms: ["ios"]), Key(key: "g", modifiers: [.primary], platforms: ["android"]),
        ]),
        SlideShortcut(command: .ungroup, title: "Ungroup", group: .arrange, keys: [
            Key(key: "g", modifiers: [.primary, .alt, .shift], platforms: ["ios"]), Key(key: "g", modifiers: [.primary, .shift], platforms: ["android"]),
        ]),
        SlideShortcut(command: .newSlide, title: "New Slide", group: .slides, keys: [Key(key: "enter", modifiers: [.primary])]),
        SlideShortcut(command: .play, title: "Play from Start", group: .slides,
                      keys: [Key(key: "enter", modifiers: [.primary, .shift]), Key(key: "f5", modifiers: [])]),
    ]

    /// The Slides command for a key on `platform`, as `matchSheet` (exact modifiers; hidden alternates match).
    static func matchSlide(key: String, modifiers: Set<Modifier>, platform: String) -> SlideCommand? {
        let key = key.lowercased()
        return slides.first { shortcut in
            shortcut.keys.contains { $0.key == key && $0.modifiers == modifiers && $0.platforms.contains(platform) }
        }?.command
    }
}
