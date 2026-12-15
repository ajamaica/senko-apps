package com.usesenko.app.ui.chat.text

/**
 * Which actions the two selection toolbars offer, in which order. The composables map each [Action]
 * to its label and handler; the plans themselves are pure so the ordering rules are testable.
 */
internal object SelectionMenus {

    enum class Action {
        Copy,
        CopyFullText,
        CopyAsMarkdown,
        CopyAsRichText,
        CopyAsPlainText,
        ReadAloudGroup,
        ReadSelection,
        ReadFromStart,
        AddToInput,
        CopyTable,
        CopyTableImage,
        // Compose text-toolbar only: whole-message copies shown flat.
        CopyFullMarkdown,
        CopyFullRichText,
        CopyFullPlainText,
        // Always behind "⋯": flags the reply (Play AI-Generated Content policy).
        Report,
    }

    /** One bar entry; a non-empty [children] makes it a submenu. */
    data class Entry(val action: Action, val children: List<Entry> = emptyList())

    /** Entries that stay on the SenkoTextKit bar; the rest go behind "⋯" (iOS shows three too). */
    const val INLINE_COUNT = 3

    /**
     * The SenkoTextKit selection bar: Copy; "Copy Full Text" (markdown, rich text, plain text of the whole
     * message); read aloud (a group of "Read Selection" and "Read from Start", flattened when only one is
     * available); Add to Input; the table actions when the message has a table.
     */
    fun selectionBar(canReadSelection: Boolean, canReadFromStart: Boolean, canAddToInput: Boolean, hasTable: Boolean): List<Entry> = buildList {
        add(Entry(Action.Copy))
        add(Entry(Action.CopyFullText, listOf(Entry(Action.CopyAsMarkdown), Entry(Action.CopyAsRichText), Entry(Action.CopyAsPlainText))))
        val reads = listOfNotNull(
            Entry(Action.ReadSelection).takeIf { canReadSelection },
            Entry(Action.ReadFromStart).takeIf { canReadFromStart },
        )
        when (reads.size) {
            0 -> Unit
            1 -> add(reads.single())
            else -> add(Entry(Action.ReadAloudGroup, reads))
        }
        if (canAddToInput) add(Entry(Action.AddToInput))
        if (hasTable) {
            add(Entry(Action.CopyTable))
            add(Entry(Action.CopyTableImage))
        }
    }

    /**
     * The Compose text toolbar, one flat scrolling row: Copy, Add to Input, Read Aloud, Read from Start,
     * the three whole-message copies when the owning message is known, the table actions.
     */
    fun textToolbarRow(canAddToInput: Boolean, canReadAloud: Boolean, canReadFromStart: Boolean, knowsMessage: Boolean, hasTable: Boolean): List<Action> = buildList {
        add(Action.Copy)
        if (canAddToInput) add(Action.AddToInput)
        if (canReadAloud) add(Action.ReadSelection)
        if (canReadFromStart) add(Action.ReadFromStart)
        if (knowsMessage) addAll(listOf(Action.CopyFullMarkdown, Action.CopyFullRichText, Action.CopyFullPlainText))
        if (hasTable) addAll(listOf(Action.CopyTable, Action.CopyTableImage))
    }

    /** Suffix of a submenu label: closed, or expanded in place (overflow menu). */
    fun submenuMark(expanded: Boolean): String = if (expanded) "  ⌄" else "  ›"
}
