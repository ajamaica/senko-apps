package com.usesenko.app.office.core

/** Every editor command a button, the ribbon, a menu or a shortcut can run (plan ruling 8). iOS mirror: Office/Core/OfficeShortcuts.swift. */
enum class OfficeCommand(val value: String) {
    BOLD("bold"), ITALIC("italic"), UNDERLINE("underline"), STRIKETHROUGH("strikethrough"), SUBSCRIPT("subscript"), SUPERSCRIPT("superscript"),
    UNDO("undo"), REDO("redo"), FIND("find"), SELECT_ALL("selectAll"),
    ALIGN_LEFT("alignLeft"), ALIGN_CENTER("alignCenter"), ALIGN_RIGHT("alignRight"), JUSTIFY("justify"),
    BULLETS("bullets"), NUMBERING("numbering"), INDENT("indent"), OUTDENT("outdent"),
    HEADING1("heading1"), HEADING2("heading2"), HEADING3("heading3"), NORMAL("normal"),
    NEXT_CELL("nextCell"), PREVIOUS_CELL("previousCell"),
}

/**
 * The keyboard shortcuts (SPEC "Wide layout, ribbon, shortcuts and pointer" 7; plan rulings
 * 9–11). Pinned by shortcuts/cases.json. iOS mirror: Office/Core/OfficeShortcuts.swift.
 */
object OfficeShortcuts {
    /**
     * [PRIMARY] is ⌘ on iOS and Ctrl on Android; [ALT] is ⌥. [CONTROL] is iOS's ⌃, distinct from ⌘ there (the Sheets
     * table's ⌃U); Android has no such key apart from Ctrl, so no Android key uses it.
     */
    enum class Modifier(val value: String) { PRIMARY("primary"), SHIFT("shift"), ALT("alt"), CONTROL("control") }

    /** The discoverability groups (the ⌘-hold overlay, Android's Meta+/ helper). */
    enum class Group(val value: String) { TEXT("text"), PARAGRAPH("paragraph"), STYLES("styles"), EDIT("edit"), TABLE("table") }

    /** [CELL]: only while a table cell has focus. */
    enum class Scope(val value: String) { ANYWHERE("anywhere"), CELL("cell") }

    data class Key(
        /** The key's own character, lowercase, or "tab". */
        val key: String,
        val modifiers: Set<Modifier>,
        /** An alternate that works but isn't listed. */
        val hidden: Boolean = false,
        val platforms: Set<String> = setOf("ios", "android"),
    )

    data class Shortcut(
        val command: OfficeCommand,
        /** The English title; localized at display. */
        val title: String,
        val group: Group,
        val keys: List<Key>,
        val scope: Scope = Scope.ANYWHERE,
        /** The platform performs it (Select All). */
        val native: Boolean = false,
    )

    private val PRIMARY = setOf(Modifier.PRIMARY)
    private val PRIMARY_SHIFT = setOf(Modifier.PRIMARY, Modifier.SHIFT)
    private val PRIMARY_ALT = setOf(Modifier.PRIMARY, Modifier.ALT)

    val ALL: List<Shortcut> = listOf(
        Shortcut(OfficeCommand.BOLD, "Bold", Group.TEXT, listOf(Key("b", PRIMARY))),
        Shortcut(OfficeCommand.ITALIC, "Italic", Group.TEXT, listOf(Key("i", PRIMARY))),
        Shortcut(OfficeCommand.UNDERLINE, "Underline", Group.TEXT, listOf(Key("u", PRIMARY))),
        Shortcut(OfficeCommand.STRIKETHROUGH, "Strikethrough", Group.TEXT, listOf(Key("x", PRIMARY_SHIFT))),
        Shortcut(OfficeCommand.SUBSCRIPT, "Subscript", Group.TEXT, listOf(Key("=", PRIMARY))),
        Shortcut(OfficeCommand.SUPERSCRIPT, "Superscript", Group.TEXT, listOf(Key("=", PRIMARY_SHIFT), Key("+", PRIMARY, hidden = true))),
        Shortcut(OfficeCommand.ALIGN_LEFT, "Align Left", Group.PARAGRAPH, listOf(Key("l", PRIMARY))),
        Shortcut(OfficeCommand.ALIGN_CENTER, "Center", Group.PARAGRAPH, listOf(Key("e", PRIMARY))),
        Shortcut(OfficeCommand.ALIGN_RIGHT, "Align Right", Group.PARAGRAPH, listOf(Key("r", PRIMARY))),
        Shortcut(OfficeCommand.JUSTIFY, "Justify", Group.PARAGRAPH, listOf(Key("j", PRIMARY))),
        Shortcut(OfficeCommand.BULLETS, "Bullets", Group.PARAGRAPH, listOf(Key("l", PRIMARY_SHIFT))),
        // A command with its buttons (ribbon, sheet, keyboard bar) and no key, as in Word.
        Shortcut(OfficeCommand.NUMBERING, "Numbering", Group.PARAGRAPH, emptyList()),
        Shortcut(OfficeCommand.INDENT, "Increase Indent", Group.PARAGRAPH, listOf(Key("]", PRIMARY))),
        Shortcut(OfficeCommand.OUTDENT, "Decrease Indent", Group.PARAGRAPH, listOf(Key("[", PRIMARY))),
        Shortcut(OfficeCommand.HEADING1, "Heading 1", Group.STYLES, listOf(Key("1", PRIMARY_ALT))),
        Shortcut(OfficeCommand.HEADING2, "Heading 2", Group.STYLES, listOf(Key("2", PRIMARY_ALT))),
        Shortcut(OfficeCommand.HEADING3, "Heading 3", Group.STYLES, listOf(Key("3", PRIMARY_ALT))),
        Shortcut(OfficeCommand.NORMAL, "Normal", Group.STYLES, listOf(Key("n", PRIMARY_SHIFT), Key("0", PRIMARY_ALT, hidden = true))),
        Shortcut(OfficeCommand.UNDO, "Undo", Group.EDIT, listOf(Key("z", PRIMARY))),
        Shortcut(OfficeCommand.REDO, "Redo", Group.EDIT, listOf(Key("z", PRIMARY_SHIFT), Key("y", PRIMARY, platforms = setOf("android")))),
        Shortcut(OfficeCommand.FIND, "Find and Replace", Group.EDIT, listOf(Key("f", PRIMARY))),
        Shortcut(OfficeCommand.SELECT_ALL, "Select All", Group.EDIT, listOf(Key("a", PRIMARY)), native = true),
        Shortcut(OfficeCommand.NEXT_CELL, "Next Cell", Group.TABLE, listOf(Key("tab", emptySet())), scope = Scope.CELL),
        Shortcut(OfficeCommand.PREVIOUS_CELL, "Previous Cell", Group.TABLE, listOf(Key("tab", setOf(Modifier.SHIFT))), scope = Scope.CELL),
    )

    /**
     * The command for a key on [platform] ("ios" / "android"), or null. The key is its own
     * character (lowercased here) and the modifiers must match exactly. Hidden alternates
     * match; cell-scope commands only [inCell], and body-scope commands match in a cell too.
     */
    fun match(key: String, modifiers: Set<Modifier>, platform: String, inCell: Boolean): OfficeCommand? {
        val lower = key.lowercase()
        return ALL.firstOrNull { shortcut ->
            (shortcut.scope == Scope.ANYWHERE || inCell) &&
                shortcut.keys.any { it.key == lower && it.modifiers == modifiers && platform in it.platforms }
        }?.command
    }

    // Sheets (R3 Part 2): the grid's own table, beside Docs' [ALL] and with the same [Key]s and [match] rule.

    /** Every grid command a Sheets shortcut can run. iOS mirror: OfficeShortcuts.SheetCommand. */
    enum class SheetCommand(val value: String) {
        BOLD("bold"), ITALIC("italic"), UNDERLINE("underline"),
        CUT("cut"), COPY("copy"), PASTE("paste"), PASTE_VALUES("pasteValues"),
        UNDO("undo"), REDO("redo"),
        FILL_DOWN("fillDown"), FILL_RIGHT("fillRight"), CLEAR("clear"), EDIT_CELL("editCell"), CANCEL("cancel"), SELECT_ALL("selectAll"),
        MOVE_DOWN("moveDown"), MOVE_UP("moveUp"), MOVE_RIGHT("moveRight"), MOVE_LEFT("moveLeft"),
        EXTEND_DOWN("extendDown"), EXTEND_UP("extendUp"), EXTEND_RIGHT("extendRight"), EXTEND_LEFT("extendLeft"),
    }

    /** The Sheets groups of the discoverability overlay (the ⌘-hold menu, Android's Meta+/ helper). */
    enum class SheetGroup(val value: String) { FORMAT("format"), CLIPBOARD("clipboard"), EDIT("edit"), MOVE("move") }

    /**
     * One Sheets shortcut: the grid's [command], its English [title] (localized at display), its group and keys. Key
     * names beyond Docs' characters: "enter", "escape", "delete", "backspace", "f2", "up", "down", "left", "right".
     */
    data class SheetShortcut(val command: SheetCommand, val title: String, val group: SheetGroup, val keys: List<Key>)

    private val NONE = emptySet<Modifier>()
    private val SHIFT = setOf(Modifier.SHIFT)

    /**
     * The Sheets grid's shortcuts (task R3 Part 2, "Keyboard shortcuts"), pinned by src/shared/sheets/shortcuts.json
     * for both platforms. Ctrl+arrows (jump to the data edge) are left out: the grid only holds the cells near the
     * window, so the edge needs engine work. On Android Ctrl is Primary, so Ctrl+U is Underline and F2 alone edits
     * the cell; iOS also has ⌃U ([Modifier.CONTROL]) beside ⌘U.
     */
    val SHEETS: List<SheetShortcut> = listOf(
        SheetShortcut(SheetCommand.BOLD, "Bold", SheetGroup.FORMAT, listOf(Key("b", PRIMARY))),
        SheetShortcut(SheetCommand.ITALIC, "Italic", SheetGroup.FORMAT, listOf(Key("i", PRIMARY))),
        SheetShortcut(SheetCommand.UNDERLINE, "Underline", SheetGroup.FORMAT, listOf(Key("u", PRIMARY))),
        SheetShortcut(SheetCommand.CUT, "Cut", SheetGroup.CLIPBOARD, listOf(Key("x", PRIMARY))),
        SheetShortcut(SheetCommand.COPY, "Copy", SheetGroup.CLIPBOARD, listOf(Key("c", PRIMARY))),
        SheetShortcut(SheetCommand.PASTE, "Paste", SheetGroup.CLIPBOARD, listOf(Key("v", PRIMARY))),
        SheetShortcut(SheetCommand.PASTE_VALUES, "Paste Values", SheetGroup.CLIPBOARD, listOf(Key("v", PRIMARY_SHIFT))),
        SheetShortcut(SheetCommand.UNDO, "Undo", SheetGroup.EDIT, listOf(Key("z", PRIMARY))),
        SheetShortcut(SheetCommand.REDO, "Redo", SheetGroup.EDIT, listOf(Key("z", PRIMARY_SHIFT), Key("y", PRIMARY, platforms = setOf("android")))),
        SheetShortcut(SheetCommand.FILL_DOWN, "Fill Down", SheetGroup.EDIT, listOf(Key("d", PRIMARY))),
        SheetShortcut(SheetCommand.FILL_RIGHT, "Fill Right", SheetGroup.EDIT, listOf(Key("r", PRIMARY))),
        SheetShortcut(SheetCommand.CLEAR, "Clear Contents", SheetGroup.EDIT, listOf(Key("delete", NONE), Key("backspace", NONE, hidden = true))),
        SheetShortcut(SheetCommand.EDIT_CELL, "Edit Cell", SheetGroup.EDIT, listOf(Key("f2", NONE), Key("u", setOf(Modifier.CONTROL), platforms = setOf("ios")))),
        SheetShortcut(SheetCommand.CANCEL, "Cancel", SheetGroup.EDIT, listOf(Key("escape", NONE))),
        SheetShortcut(SheetCommand.SELECT_ALL, "Select All", SheetGroup.EDIT, listOf(Key("a", PRIMARY))),
        SheetShortcut(SheetCommand.MOVE_DOWN, "Move Down", SheetGroup.MOVE, listOf(Key("enter", NONE), Key("down", NONE))),
        SheetShortcut(SheetCommand.MOVE_UP, "Move Up", SheetGroup.MOVE, listOf(Key("enter", SHIFT), Key("up", NONE))),
        SheetShortcut(SheetCommand.MOVE_RIGHT, "Move Right", SheetGroup.MOVE, listOf(Key("tab", NONE), Key("right", NONE))),
        SheetShortcut(SheetCommand.MOVE_LEFT, "Move Left", SheetGroup.MOVE, listOf(Key("tab", SHIFT), Key("left", NONE))),
        SheetShortcut(SheetCommand.EXTEND_DOWN, "Extend Down", SheetGroup.MOVE, listOf(Key("down", SHIFT))),
        SheetShortcut(SheetCommand.EXTEND_UP, "Extend Up", SheetGroup.MOVE, listOf(Key("up", SHIFT))),
        SheetShortcut(SheetCommand.EXTEND_RIGHT, "Extend Right", SheetGroup.MOVE, listOf(Key("right", SHIFT))),
        SheetShortcut(SheetCommand.EXTEND_LEFT, "Extend Left", SheetGroup.MOVE, listOf(Key("left", SHIFT))),
    )

    /** The Sheets command for a key on [platform], as [match] does for Docs (exact modifiers; hidden alternates match). */
    fun matchSheet(key: String, modifiers: Set<Modifier>, platform: String): SheetCommand? {
        val lower = key.lowercase()
        return SHEETS.firstOrNull { shortcut ->
            shortcut.keys.any { it.key == lower && it.modifiers == modifiers && platform in it.platforms }
        }?.command
    }

    // Slides (S3): the canvas's own table, beside Docs' [ALL] and Sheets' [SHEETS], with the same [Key]s and match rule.

    /** Every canvas command a Slides shortcut can run. iOS mirror: OfficeShortcuts.SlideCommand. */
    enum class SlideCommand(val value: String) {
        BOLD("bold"), ITALIC("italic"), UNDERLINE("underline"),
        CUT("cut"), COPY("copy"), PASTE("paste"), DUPLICATE("duplicate"),
        UNDO("undo"), REDO("redo"), SELECT_ALL("selectAll"), DELETE("delete"),
        NUDGE_LEFT("nudgeLeft"), NUDGE_RIGHT("nudgeRight"), NUDGE_UP("nudgeUp"), NUDGE_DOWN("nudgeDown"),
        NUDGE_LEFT_FAR("nudgeLeftFar"), NUDGE_RIGHT_FAR("nudgeRightFar"), NUDGE_UP_FAR("nudgeUpFar"), NUDGE_DOWN_FAR("nudgeDownFar"),
        GROUP("group"), UNGROUP("ungroup"),
        NEW_SLIDE("newSlide"), PLAY("play"),
    }

    /** The Slides groups of Android's Meta+/ helper (iOS's ⌘-hold overlay lists titles). */
    enum class SlideGroup(val value: String) { FORMAT("format"), CLIPBOARD("clipboard"), EDIT("edit"), ARRANGE("arrange"), SLIDES("slides") }

    /** One Slides shortcut: its command, English title (localized at display), group and keys. Key names beyond Sheets': "f5". */
    data class SlideShortcut(val command: SlideCommand, val title: String, val group: SlideGroup, val keys: List<Key>)

    private val PRIMARY_ALT_SHIFT = setOf(Modifier.PRIMARY, Modifier.ALT, Modifier.SHIFT)
    private val ON_IOS = setOf("ios")
    private val ON_ANDROID = setOf("android")

    /**
     * The Slides canvas's shortcuts (spec §5.3; S3 plan rulings 1–7), pinned by src/shared/decks/ui/shortcuts.json. Group and
     * Ungroup are Ctrl+G / Ctrl+Shift+G here (PowerPoint for Windows; Ctrl+Alt is AltGr) and ⌥⌘G / ⇧⌥⌘G on iOS. Android
     * lists Delete; the iPad lists ⌫.
     */
    val SLIDES: List<SlideShortcut> = listOf(
        SlideShortcut(SlideCommand.BOLD, "Bold", SlideGroup.FORMAT, listOf(Key("b", PRIMARY))),
        SlideShortcut(SlideCommand.ITALIC, "Italic", SlideGroup.FORMAT, listOf(Key("i", PRIMARY))),
        SlideShortcut(SlideCommand.UNDERLINE, "Underline", SlideGroup.FORMAT, listOf(Key("u", PRIMARY))),
        SlideShortcut(SlideCommand.CUT, "Cut", SlideGroup.CLIPBOARD, listOf(Key("x", PRIMARY))),
        SlideShortcut(SlideCommand.COPY, "Copy", SlideGroup.CLIPBOARD, listOf(Key("c", PRIMARY))),
        SlideShortcut(SlideCommand.PASTE, "Paste", SlideGroup.CLIPBOARD, listOf(Key("v", PRIMARY))),
        SlideShortcut(SlideCommand.DUPLICATE, "Duplicate", SlideGroup.CLIPBOARD, listOf(Key("d", PRIMARY))),
        SlideShortcut(SlideCommand.UNDO, "Undo", SlideGroup.EDIT, listOf(Key("z", PRIMARY))),
        SlideShortcut(SlideCommand.REDO, "Redo", SlideGroup.EDIT, listOf(Key("z", PRIMARY_SHIFT), Key("y", PRIMARY, platforms = ON_ANDROID))),
        SlideShortcut(SlideCommand.SELECT_ALL, "Select All", SlideGroup.EDIT, listOf(Key("a", PRIMARY))),
        SlideShortcut(SlideCommand.DELETE, "Delete", SlideGroup.EDIT, listOf(
            Key("backspace", NONE, platforms = ON_IOS), Key("delete", NONE, hidden = true, platforms = ON_IOS),
            Key("delete", NONE, platforms = ON_ANDROID), Key("backspace", NONE, hidden = true, platforms = ON_ANDROID),
        )),
        SlideShortcut(SlideCommand.NUDGE_LEFT, "Nudge Left", SlideGroup.ARRANGE, listOf(Key("left", NONE))),
        SlideShortcut(SlideCommand.NUDGE_RIGHT, "Nudge Right", SlideGroup.ARRANGE, listOf(Key("right", NONE))),
        SlideShortcut(SlideCommand.NUDGE_UP, "Nudge Up", SlideGroup.ARRANGE, listOf(Key("up", NONE))),
        SlideShortcut(SlideCommand.NUDGE_DOWN, "Nudge Down", SlideGroup.ARRANGE, listOf(Key("down", NONE))),
        SlideShortcut(SlideCommand.NUDGE_LEFT_FAR, "Nudge Left ×10", SlideGroup.ARRANGE, listOf(Key("left", SHIFT))),
        SlideShortcut(SlideCommand.NUDGE_RIGHT_FAR, "Nudge Right ×10", SlideGroup.ARRANGE, listOf(Key("right", SHIFT))),
        SlideShortcut(SlideCommand.NUDGE_UP_FAR, "Nudge Up ×10", SlideGroup.ARRANGE, listOf(Key("up", SHIFT))),
        SlideShortcut(SlideCommand.NUDGE_DOWN_FAR, "Nudge Down ×10", SlideGroup.ARRANGE, listOf(Key("down", SHIFT))),
        SlideShortcut(SlideCommand.GROUP, "Group", SlideGroup.ARRANGE, listOf(Key("g", PRIMARY_ALT, platforms = ON_IOS), Key("g", PRIMARY, platforms = ON_ANDROID))),
        SlideShortcut(SlideCommand.UNGROUP, "Ungroup", SlideGroup.ARRANGE, listOf(Key("g", PRIMARY_ALT_SHIFT, platforms = ON_IOS), Key("g", PRIMARY_SHIFT, platforms = ON_ANDROID))),
        SlideShortcut(SlideCommand.NEW_SLIDE, "New Slide", SlideGroup.SLIDES, listOf(Key("enter", PRIMARY))),
        SlideShortcut(SlideCommand.PLAY, "Play from Start", SlideGroup.SLIDES, listOf(Key("enter", PRIMARY_SHIFT), Key("f5", NONE))),
    )

    /** The Slides command for a key on [platform], as [matchSheet] (exact modifiers; hidden alternates match). */
    fun matchSlide(key: String, modifiers: Set<Modifier>, platform: String): SlideCommand? {
        val lower = key.lowercase()
        return SLIDES.firstOrNull { shortcut ->
            shortcut.keys.any { it.key == lower && it.modifiers == modifiers && platform in it.platforms }
        }?.command
    }
}
