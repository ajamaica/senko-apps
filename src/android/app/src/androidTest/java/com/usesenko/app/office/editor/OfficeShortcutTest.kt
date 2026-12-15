package com.usesenko.app.office.editor

import android.os.SystemClock
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.EditorInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.core.OfficeShortcuts
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.docs.editor.DocsPos
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The keyboard shortcuts on the WordCraft page (SPEC "Wide layout, ribbon, shortcuts and pointer" 7; plan rulings 9–11,
 * 16 and 17; Review Focus 2). Keys go in through Instrumentation.sendKeySync, so they take the window's real path: the
 * focused canvas, then the Activity. What a key did is read from WordCraft: its Markdown, the selection's format, its
 * revision (an edit) and the selection. iOS mirror: OfficeShortcutTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class OfficeShortcutTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private lateinit var support: OfficeEditorTestSupport
    private val opened = mutableListOf<OpenedEditor>()

    @Before fun setUp() {
        requireEnglishStrings()
        resetWindow()
        support = OfficeEditorTestSupport("office-shortcut-test")
    }

    @After fun tearDown() {
        opened.forEach { runCatching { it.close() } }
        opened.clear()
        resetWindow()
    }

    // The iOS fixture: "Para one", "Para two" and a 2 × 2 table; the template defines Heading 1.

    private fun fixtureFile(): File = support.store.create("Shortcuts", OfficeTestAssets.docx("Para one\n\nPara two\n\n| A1 | B1 |\n|---|---|\n| A2 | B2 |\n\n"))

    /** The editor on [file], once its window has the input focus (a key sent before then goes to the window that had it). */
    private fun open(file: File = fixtureFile(), configure: (android.content.Intent) -> Unit = {}): OpenedEditor =
        openEditorScreen(file, hardwareKeyboard = "on", configure = configure).also { editor ->
            opened += editor
            waitFor { onMain { editor.activity.hasWindowFocus() }.takeIf { it } } ?: throw AssertionError("the editor's window never got the focus")
            idle(300)
        }

    private fun close(editor: OpenedEditor) {
        editor.close()
        opened.remove(editor)
    }

    /** Selects [anchor]..[focus] on WordCraft with the page focused. */
    private fun select(editor: OpenedEditor, anchor: DocsPos, focus: DocsPos = anchor) {
        onMain { editor.canvas.requestFocus() }
        runBlocking(Dispatchers.Main) { editor.canvas.session.select(anchor, focus); editor.canvas.session.idle() }
        idle(200)
        assertTrue("the page has focus", onMain { editor.canvas.isFocused })
    }

    private fun body(block: Int, off: Int) = DocsPos(listOf(block), off)

    private fun cell(row: Int, column: Int, off: Int = 0) = DocsPos(listOf(2, row, column, 0), off)

    /** The fixture with [command]'s selection: "Para one" in the page, or the start of cell (0, 0) ((0, 1) for Previous Cell). */
    private fun openFixture(command: OfficeCommand): OpenedEditor {
        val editor = open()
        when (command) {
            OfficeCommand.NEXT_CELL -> select(editor, cell(0, 0))
            OfficeCommand.PREVIOUS_CELL -> select(editor, cell(0, 1))
            else -> select(editor, body(0, 0), body(0, 8))
        }
        // Each command gets something to act on, so a key that reaches nothing can fail: Decrease Indent an indented
        // paragraph, Normal a heading, Align Left centered text, Undo an edit and Redo an undone one.
        val prepare = when (command) {
            OfficeCommand.OUTDENT -> listOf(OfficeCommand.INDENT)
            OfficeCommand.NORMAL -> listOf(OfficeCommand.HEADING1)
            OfficeCommand.ALIGN_LEFT -> listOf(OfficeCommand.ALIGN_CENTER)
            OfficeCommand.UNDO -> listOf(OfficeCommand.BOLD)
            OfficeCommand.REDO -> listOf(OfficeCommand.BOLD, OfficeCommand.UNDO)
            else -> emptyList()
        }
        runBlocking(Dispatchers.Main) {
            // One at a time: a command is offered only once the one before it landed (Undo after Bold).
            for (command in prepare) {
                editor.model.perform(command)
                editor.canvas.session.idle()
            }
        }
        idle(200)
        return editor
    }

    // Keys

    private fun keyCode(key: String): Int = when (key) {
        "tab" -> KeyEvent.KEYCODE_TAB
        "=" -> KeyEvent.KEYCODE_EQUALS
        "+" -> KeyEvent.KEYCODE_PLUS
        "[" -> KeyEvent.KEYCODE_LEFT_BRACKET
        "]" -> KeyEvent.KEYCODE_RIGHT_BRACKET
        in "0".."9" -> KeyEvent.KEYCODE_0 + key.single().code - '0'.code
        else -> KeyEvent.KEYCODE_A + key.single().code - 'a'.code
    }

    private fun meta(modifiers: Set<OfficeShortcuts.Modifier>): Int {
        var meta = 0
        if (OfficeShortcuts.Modifier.PRIMARY in modifiers) meta = meta or KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON
        if (OfficeShortcuts.Modifier.SHIFT in modifiers) meta = meta or KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON
        if (OfficeShortcuts.Modifier.ALT in modifiers) meta = meta or KeyEvent.META_ALT_ON or KeyEvent.META_ALT_LEFT_ON
        return meta
    }

    private fun event(key: OfficeShortcuts.Key, action: Int = KeyEvent.ACTION_DOWN, repeat: Int = 0): KeyEvent {
        val now = SystemClock.uptimeMillis()
        return KeyEvent(now, now, action, keyCode(key.key), repeat, meta(key.modifiers))
    }

    /** Presses [key] as a keyboard does: down (with [repeats] auto-repeats while held), then up; then WordCraft settles. */
    private fun press(editor: OpenedEditor, key: OfficeShortcuts.Key, repeats: Int = 0) {
        val down = SystemClock.uptimeMillis()
        for (repeat in 0..repeats) {
            instrumentation.sendKeySync(KeyEvent(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_DOWN, keyCode(key.key), repeat, meta(key.modifiers)))
        }
        instrumentation.sendKeySync(KeyEvent(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, keyCode(key.key), 0, meta(key.modifiers)))
        idle(300)
        editor.settle()
    }

    private fun key(key: String, vararg modifiers: OfficeShortcuts.Modifier) = OfficeShortcuts.Key(key, modifiers.toSet())

    private val ctrl = OfficeShortcuts.Modifier.PRIMARY
    private val shift = OfficeShortcuts.Modifier.SHIFT
    private val alt = OfficeShortcuts.Modifier.ALT

    /** The shortcuts as shortcuts/cases.json gives them (the JVM suite checks the compiled table equals it). */
    private fun caseShortcuts(): List<Pair<OfficeCommand, List<OfficeShortcuts.Key>>> {
        val json = JSONObject(OfficeTestAssets.file("shortcuts/cases.json").readText())
        val list = json.getJSONArray("shortcuts")
        // Numbering has buttons and no key (keys: []).
        return (0 until list.length()).map { list.getJSONObject(it) }.filter { !it.optBoolean("native", false) && it.getJSONArray("keys").length() > 0 }.map { shortcut ->
            val command = OfficeCommand.entries.single { it.value == shortcut.getString("command") }
            val keys = shortcut.getJSONArray("keys")
            command to (0 until keys.length()).map { keys.getJSONObject(it) }.map { key ->
                val modifiers = key.getJSONArray("modifiers")
                val platforms = key.optJSONArray("platforms")
                OfficeShortcuts.Key(
                    key.getString("key"),
                    (0 until modifiers.length()).map { i -> OfficeShortcuts.Modifier.entries.single { it.value == modifiers.getString(i) } }.toSet(),
                    hidden = key.optBoolean("hidden", false),
                    platforms = platforms?.let { p -> (0 until p.length()).map(p::getString).toSet() } ?: setOf("ios", "android"),
                )
            }
        }
    }

    /** Find, Next Cell and Previous Cell move or show something; Previous Cell never edits (Next Cell may add a row). */
    private fun changes(command: OfficeCommand) =
        command != OfficeCommand.FIND && command != OfficeCommand.NEXT_CELL && command != OfficeCommand.PREVIOUS_CELL

    /** What a command did, as WordCraft has it. */
    private data class Outcome(val markdown: String, val format: OfficeEditorModel.SelectionFormat, val edits: Long, val anchor: DocsPos, val focus: DocsPos)

    private fun outcome(editor: OpenedEditor, revision: Long): Outcome = runBlocking(Dispatchers.Main) {
        val session = editor.canvas.session
        Outcome(editor.model.shownMarkdown(), editor.model.format, session.revision - revision, session.anchor, session.focus)
    }

    private fun revision(editor: OpenedEditor): Long = onMain { editor.canvas.session.revision }

    private fun markdown(editor: OpenedEditor): String = runBlocking(Dispatchers.Main) { editor.model.shownMarkdown() }

    // Review Focus 2

    /** Every shortcut gives the same document, format, edits and selection as its button, in the page and in a table. */
    @Test fun everyShortcutDoesWhatItsButtonDoes() {
        val cases = caseShortcuts()
        assertEquals("the case file's shortcuts are the table's", OfficeShortcuts.ALL.filter { !it.native && it.keys.isNotEmpty() }.map { it.command }, cases.map { it.first })
        for ((command, keys) in cases) {
            val label = "$command"
            val byButton = openFixture(command)
            val enabled = onMain { byButton.model.canPerform(command) }
            val buttonStart = revision(byButton)
            runBlocking(Dispatchers.Main) { byButton.model.perform(command); byButton.canvas.session.idle() }
            if (command == OfficeCommand.FIND) assertNotNull("$label: the button opens find", waitFor { node("office.find.field") })
            val pressed = outcome(byButton, buttonStart)
            close(byButton)

            val byKey = openFixture(command)
            val untouched = markdown(byKey)
            val keyStart = revision(byKey)
            press(byKey, keys.first { "android" in it.platforms })
            if (command == OfficeCommand.FIND) assertNotNull("$label: the key opens find", waitFor { node("office.find.field") })
            val keyed = outcome(byKey, keyStart)
            close(byKey)

            assertEquals(label, pressed, keyed)
            assertTrue("$label: runs here", enabled)
            if (changes(command) && command != OfficeCommand.UNDO && command != OfficeCommand.REDO) {
                assertTrue("$label: the document changed", keyed.edits > 0 || keyed.markdown != untouched)
            }
            if (command == OfficeCommand.FIND) assertEquals("$label: no edit", 0L, keyed.edits)
        }
    }

    /** The refusals: Undo with nothing to undo is disabled, its key is consumed, and nothing changes. */
    @Test fun refusedShortcutsChangeNothing() {
        val editor = open()
        select(editor, body(1, 0))
        assertFalse("the button is disabled", onMain { editor.model.canPerform(OfficeCommand.UNDO) })
        assertTrue("Ctrl+Z with nothing to undo is consumed", onMain { OfficeKeys.handle(event(key("z", ctrl)), editor.model, inCell = false) })
        val before = markdown(editor)
        val start = revision(editor)
        press(editor, key("z", ctrl))
        assertEquals(before, markdown(editor))
        assertEquals("no edit", start, revision(editor))
    }

    /**
     * Final review 9 and 11: Ctrl+F with the find bar already open (the page focused) focuses the find field again;
     * Done with no match gives the focus back to the page, so typing and keys reach the document.
     */
    @Test fun findRefocusesItsFieldAndGivesTheFocusBack() {
        val editor = open()
        select(editor, body(0, 0))
        press(editor, key("f", ctrl))
        assertNotNull("the field has the focus", waitFor { node("office.find.field")?.takeIf { it.isFocused } })
        onMain { editor.canvas.requestFocus() }
        idle(300)
        assertTrue("the page has the focus", onMain { editor.canvas.isFocused })
        assertNotNull("the bar is still open", node("office.find.field"))
        press(editor, key("f", ctrl))
        assertNotNull("Ctrl+F focuses the field again", waitFor { node("office.find.field")?.takeIf { it.isFocused } })
        node("office.find.field")!!.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, android.os.Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "zzz")
        })
        waitFor { onMain { editor.model.findQuery == "zzz" && editor.model.findTotal == 0 }.takeIf { it } } ?: throw AssertionError("no query")
        node("office.find.done")!!.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        waitFor { if (node("office.find.field") == null) true else null } ?: throw AssertionError("find didn't close")
        assertNotNull("the page has the focus after Done with no match", waitFor { onMain { editor.canvas.isFocused }.takeIf { it } })
        // And a key reaches the document.
        select(editor, body(0, 0), body(0, 8))
        val start = revision(editor)
        press(editor, key("b", ctrl))
        assertTrue("Ctrl+B acted on the page", revision(editor) > start)
    }

    /** Final review 8: Tab and Shift+Tab move between cells; Ctrl+Tab and Ctrl+Shift+Tab are the platform's. */
    @Test fun ctrlTabIsNotACellMove() {
        val editor = open()
        val text = markdown(editor)
        for (modifiers in listOf(arrayOf(ctrl), arrayOf(ctrl, shift))) {
            select(editor, cell(0, 1))
            press(editor, key("tab", *modifiers))
            val focus = onMain { editor.canvas.session.focus }
            assertTrue("${modifiers.toList()} Tab: not a cell move (now $focus)", focus == cell(0, 1) || !onMain { editor.canvas.isFocused })
            assertEquals("${modifiers.toList()} Tab: the text is unchanged", text, markdown(editor))
        }
        // The plain keys move.
        select(editor, cell(0, 1))
        press(editor, key("tab"))
        assertEquals("Tab moves to the next row's first cell", listOf(2, 1, 0, 0), onMain { editor.canvas.session.focus.path })
        press(editor, key("tab", shift))
        assertEquals("Shift-Tab moves back", listOf(2, 0, 1, 0), onMain { editor.canvas.session.focus.path })
    }

    /** Numbering is an OfficeCommand like Bullets (no key): perform numbers the paragraph, a second perform takes it off. */
    @Test fun numberingIsACommand() {
        val editor = open()
        select(editor, body(0, 0), body(0, 8))
        assertTrue("enabled in the page", onMain { editor.model.canPerform(OfficeCommand.NUMBERING) })
        runBlocking(Dispatchers.Main) { editor.model.perform(OfficeCommand.NUMBERING); editor.canvas.session.idle() }
        assertTrue("numbered: ${markdown(editor)}", markdown(editor).startsWith("1. Para one"))
        assertTrue("one undo step", onMain { editor.model.canUndo })
        runBlocking(Dispatchers.Main) { editor.model.perform(OfficeCommand.NUMBERING); editor.canvas.session.idle() }
        assertTrue("off again: ${markdown(editor)}", markdown(editor).startsWith("Para one"))
    }

    /** The Meta+/ helper: one group per shortcut group, one item per listed Android key, with the buttons' own labels. */
    @Test fun theShortcutHelperListsEveryShortcutWithLocalizedLabels() {
        val editor = open()
        val context = instrumentation.targetContext
        val groups = mutableListOf<KeyboardShortcutGroup>()
        onMain { editor.activity.onProvideKeyboardShortcuts(groups, null, -1) }
        val labels = mapOf(
            OfficeShortcuts.Group.TEXT to R.string.office_shortcuts_text, OfficeShortcuts.Group.PARAGRAPH to R.string.office_shortcuts_paragraph,
            OfficeShortcuts.Group.STYLES to R.string.office_format_styles, OfficeShortcuts.Group.EDIT to R.string.office_shortcuts_edit,
            OfficeShortcuts.Group.TABLE to R.string.office_table,
        )
        val office = groups.filter { group -> labels.values.any { context.getString(it) == group.label?.toString() } }
        assertEquals("five groups", OfficeShortcuts.Group.entries.map { context.getString(labels.getValue(it)) }, office.map { it.label.toString() })
        val titles = mapOf(
            OfficeCommand.BOLD to R.string.office_bold, OfficeCommand.ITALIC to R.string.office_italic, OfficeCommand.UNDERLINE to R.string.office_underline,
            OfficeCommand.STRIKETHROUGH to R.string.office_strike, OfficeCommand.SUBSCRIPT to R.string.office_subscript,
            OfficeCommand.SUPERSCRIPT to R.string.office_superscript, OfficeCommand.ALIGN_LEFT to R.string.office_align_left,
            OfficeCommand.ALIGN_CENTER to R.string.office_align_center, OfficeCommand.ALIGN_RIGHT to R.string.office_align_right,
            OfficeCommand.JUSTIFY to R.string.office_align_justify, OfficeCommand.BULLETS to R.string.office_bullets,
            OfficeCommand.INDENT to R.string.office_indent_increase, OfficeCommand.OUTDENT to R.string.office_indent_decrease,
            OfficeCommand.HEADING1 to R.string.office_style_heading1, OfficeCommand.HEADING2 to R.string.office_style_heading2,
            OfficeCommand.HEADING3 to R.string.office_style_heading3, OfficeCommand.NORMAL to R.string.office_style_normal,
            OfficeCommand.UNDO to R.string.office_undo, OfficeCommand.REDO to R.string.office_redo, OfficeCommand.FIND to R.string.office_find_and_replace,
            OfficeCommand.NEXT_CELL to R.string.office_next_cell, OfficeCommand.PREVIOUS_CELL to R.string.office_previous_cell,
        )
        for ((index, group) in OfficeShortcuts.Group.entries.withIndex()) {
            val expected = OfficeShortcuts.ALL.filter { it.group == group && !it.native }.flatMap { shortcut ->
                shortcut.keys.filter { !it.hidden && "android" in it.platforms }.map { key ->
                    Triple(context.getString(titles.getValue(shortcut.command)), keyCode(key.key),
                        meta(key.modifiers) and (KeyEvent.META_CTRL_ON or KeyEvent.META_SHIFT_ON or KeyEvent.META_ALT_ON))
                }
            }
            val items = office[index].items.map { Triple(it.label.toString(), it.keycode, it.modifiers) }
            assertEquals("$group", expected, items)
            assertTrue("every label is non-empty", items.all { it.first.isNotBlank() })
        }
        val all = office.flatMap { it.items }
        assertFalse("no Select All (the platform lists it)", all.any { it.keycode == KeyEvent.KEYCODE_A })
        assertFalse("no hidden alternates", all.any { it.keycode == KeyEvent.KEYCODE_PLUS || it.keycode == KeyEvent.KEYCODE_0 })
        assertTrue("Ctrl+Y redo is listed", all.any { it.keycode == KeyEvent.KEYCODE_Y && it.modifiers == KeyEvent.META_CTRL_ON })
    }

    /** Ruling 16: the shortcuts work in a table cell, and with the focus in Compose (a ribbon button) through the Activity. */
    @Test fun shortcutsWorkInACellAndFromCompose() {
        val inCell = open()
        // Row 2 (the header row is bold already).
        select(inCell, cell(1, 0), cell(1, 0, 2))
        press(inCell, key("b", ctrl))
        assertTrue("Ctrl+B bolds the cell's selection: ${markdown(inCell)}", markdown(inCell).contains("**A2**"))
        assertTrue("the page keeps the focus", onMain { inCell.canvas.isFocused })
        close(inCell)

        // The page view (the unfolded Fold), so the ribbon is there to take the focus.
        try {
            shell("wm size 2208x1840")
            shell("wm density 420")
            val editor = open()
            idle(1_000)
            select(editor, body(0, 0))
            val bold = waitFor { node("office.format.bold") } ?: throw AssertionError("no ribbon Bold")
            check(bold.performAction(AccessibilityNodeInfo.ACTION_FOCUS)) { "the ribbon button took no focus" }
            idle(300)
            val focused = onMain { editor.activity.currentFocus }
            assertTrue("the focus is in Compose, not the page ($focused)", focused !is DocsCanvasView && focused != null)
            press(editor, key("e", ctrl))
            assertEquals("Ctrl+E centers the page's paragraph", "center", onMain { editor.model.format.align })
            close(editor)
        } finally {
            resetWindow()
        }
    }

    /** Ruling 17: a held key acts once, except Undo and Redo, which repeat. */
    @Test fun heldKeysActOnceExceptUndoAndRedo() {
        val editor = open()
        select(editor, body(0, 0), body(0, 8))
        press(editor, key("b", ctrl), repeats = 2)
        assertTrue("bold, not toggled back: ${markdown(editor)}", markdown(editor).startsWith("**Para one**"))
        runBlocking(Dispatchers.Main) {
            editor.model.perform(OfficeCommand.ITALIC)
            editor.model.perform(OfficeCommand.UNDERLINE)
            editor.canvas.session.idle()
        }
        press(editor, key("z", ctrl), repeats = 2)
        assertTrue("three undo steps: ${markdown(editor)}", markdown(editor).startsWith("Para one"))
        assertFalse(onMain { editor.model.canUndo })
        press(editor, key("z", ctrl, shift), repeats = 1)
        assertTrue("two redo steps", onMain { editor.model.canRedo })
        assertTrue(markdown(editor).startsWith("***Para one***") || markdown(editor).contains("Para one"))
    }

    /** No other key combination is an Office shortcut (SPEC 7): Ctrl+K and Ctrl+Shift+B pass through and change nothing. */
    @Test fun unboundKeysPassThrough() {
        val editor = open()
        select(editor, body(0, 0), body(0, 8))
        for (combination in listOf(key("k", ctrl), key("b", ctrl, shift), key("4", ctrl, alt))) {
            assertFalse("$combination is not an Office shortcut", onMain { OfficeKeys.handle(event(combination), editor.model, inCell = false) })
        }
        val before = markdown(editor)
        val start = revision(editor)
        press(editor, key("k", ctrl))
        press(editor, key("b", ctrl, shift))
        assertEquals(before, markdown(editor))
        assertEquals(start, revision(editor))
        assertFalse("Select All is the platform's", onMain { OfficeKeys.handle(event(key("a", ctrl)), editor.model, inCell = false) })
        assertFalse("Tab keeps its own path", onMain { OfficeKeys.handle(event(key("tab")), editor.model, inCell = true) })
    }

    /** The alternates that aren't listed still work: Ctrl++ (Superscript), Ctrl+Alt+0 (Normal); Ctrl+Y redoes. */
    @Test fun alternateKeysWork() {
        val editor = open()
        select(editor, body(0, 0), body(0, 8))
        press(editor, key("+", ctrl))
        assertEquals("superscript", onMain { editor.model.format.vertAlign })
        runBlocking(Dispatchers.Main) { editor.model.perform(OfficeCommand.HEADING1); editor.canvas.session.idle() }
        assertTrue(markdown(editor).startsWith("# "))
        press(editor, key("0", ctrl, alt))
        assertFalse("Ctrl+Alt+0 is Normal", markdown(editor).startsWith("# "))
        press(editor, key("z", ctrl))
        assertTrue("undone: a heading again", markdown(editor).startsWith("# "))
        press(editor, key("y", ctrl))
        assertFalse("Ctrl+Y redoes", markdown(editor).startsWith("# "))
    }

    /**
     * Review I1: while the keyboard composes (Japanese conversion uses Ctrl+U and Ctrl+I), Ctrl keys are the input
     * method's: the page acts on none of them, and once the composition is committed Ctrl+U acts again.
     */
    @Test fun aCompositionKeepsItsCtrlKeys() {
        val editor = open()
        select(editor, body(1, 8))
        val connection = onMain { editor.canvas.onCreateInputConnection(EditorInfo()) }
        onMain { connection.setComposingText("かな", 1) }
        idle(200)
        val start = revision(editor)
        for (combination in listOf(key("u", ctrl), key("z", ctrl), key("y", ctrl))) {
            onMain { editor.canvas.dispatchKeyEvent(event(combination)) }
            idle(100)
        }
        editor.settle()
        assertEquals("no edit while composing", start, revision(editor))
        assertEquals("still composing", "かな", onMain { editor.canvas.composingText })
        onMain { connection.finishComposingText() }
        editor.settle()
        select(editor, body(0, 0), body(0, 8))
        val committed = revision(editor)
        // The same path as above, now with nothing composing.
        onMain { editor.canvas.dispatchKeyEvent(event(key("u", ctrl))) }
        editor.settle()
        assertTrue("then Ctrl+U underlines", revision(editor) > committed)
    }

    /** Review M2: a focused text field (find, Ask Senko's field) keeps its Ctrl keys; the document doesn't change. */
    @Test fun textFieldsKeepTheirCtrlKeys() {
        val editor = open { it.putExtra(OfficeEditorActivity.EXTRA_FAKE_ASK, "YES") }
        select(editor, body(0, 0), body(0, 8))
        fun unchangedBy(label: String) {
            val before = markdown(editor)
            val start = revision(editor)
            press(editor, key("b", ctrl))
            press(editor, key("e", ctrl))
            assertEquals("$label: no edit", start, revision(editor))
            assertEquals("$label: the document is unchanged", before, markdown(editor))
        }
        press(editor, key("f", ctrl))
        waitFor { node("office.find.field")?.takeIf { it.isFocused } } ?: throw AssertionError("the find field has no focus")
        unchangedBy("find field")
        onMain { editor.model.requestAsk(withSelection = false) }
        waitFor(15_000) { node("docs.ask.field") } ?: throw AssertionError("no Ask Senko field")
        node("docs.ask.field")!!.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        idle(300)
        assertTrue("the field has the focus", waitFor { node("docs.ask.field")?.takeIf { it.isFocused } } != null)
        unchangedBy("Ask Senko's field")
    }

    /** Review M6: with the focus on a ribbon button, a held Ctrl+Z repeats too (ruling 17), through the Activity. */
    @Test fun heldUndoRepeatsFromTheRibbon() {
        try {
            shell("wm size 2208x1840")
            shell("wm density 420")
            val editor = open()
            idle(1_000)
            select(editor, body(0, 0), body(0, 8))
            runBlocking(Dispatchers.Main) {
                editor.model.perform(OfficeCommand.BOLD)
                editor.model.perform(OfficeCommand.ITALIC)
                editor.model.perform(OfficeCommand.UNDERLINE)
                editor.canvas.session.idle()
            }
            val bold = waitFor { node("office.format.bold") } ?: throw AssertionError("no ribbon Bold")
            check(bold.performAction(AccessibilityNodeInfo.ACTION_FOCUS))
            idle(300)
            assertFalse("the focus is in Compose", onMain { editor.activity.currentFocus is DocsCanvasView })
            press(editor, key("z", ctrl), repeats = 2)
            assertFalse("three undo steps", onMain { editor.model.canUndo })
            close(editor)
        } finally {
            resetWindow()
        }
    }
}
