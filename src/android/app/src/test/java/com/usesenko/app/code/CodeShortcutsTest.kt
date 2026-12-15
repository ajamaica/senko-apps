package com.usesenko.app.code

import com.usesenko.app.code.core.CodeBarKey
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodePaletteFilter
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeShortcuts
import com.usesenko.app.decks.office.SlidesSharedCases
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Senko Code's shortcut table, keyboard bar and palette filter (Phase 2 Task 9) against the shared files the app
 * bundles: src/shared/code/shortcuts/cases.json and src/shared/code/ui/keyboard-bar.json. iOS twin:
 * SenkoTests/Code/CodeShortcutsTests.swift.
 */
class CodeShortcutsTest {
    private val cases = SlidesSharedCases.read("shared/code/shortcuts/cases.json")
    private val barJson = SlidesSharedCases.read("shared/code/ui/keyboard-bar.json")
    private val table = CodeShortcutTable.parse(cases.toString())

    private fun modifiers(names: List<String>) = names.map { name -> CodeShortcuts.Modifier.entries.first { it.raw == name } }.toSet()

    private fun strings(json: JSONObject, key: String): List<String> =
        json.optJSONArray(key)?.let { array -> List(array.length()) { array.getString(it) } } ?: emptyList()

    @Test
    fun shortcutsMatchSharedCases() {
        val entries = cases.getJSONArray("shortcuts")
        assertTrue(entries.length() > 0)
        assertEquals(entries.length(), table.all.size)
        val chords = HashSet<String>()
        for (i in 0 until entries.length()) {
            val entry = entries.getJSONObject(i)
            val key = entry.getString("key")
            val mods = strings(entry, "modifiers")
            val command = CodeCommandID.of(entry.getString("command"))
            assertNotNull("${entry.getString("command")} is a CodeCommandID", command)
            assertEquals(mods.size, modifiers(mods).size)
            val platforms = strings(entry, "platforms").ifEmpty { listOf("ios", "android") }
            for (platform in platforms) {
                assertEquals("${entry.getString("id")} on $platform", command, table.match(key, modifiers(mods), platform))
                assertTrue("$key $mods is used twice on $platform", chords.add("$platform $key ${mods.sorted()}"))
            }
            if ("android" !in platforms) assertNull(table.match(key, modifiers(mods), "android"))
            else assertNotNull("$key has an Android key code", com.usesenko.app.code.ui.CodeKeys.keyCode(key))
        }
        assertEquals(
            listOf(CodeCommandID.QUICK_OPEN, CodeCommandID.COMMAND_PALETTE, CodeCommandID.PROJECT_SEARCH, CodeCommandID.FIND,
                CodeCommandID.REPLACE, CodeCommandID.TOGGLE_COMMENT, CodeCommandID.MOVE_LINE_UP, CodeCommandID.MOVE_LINE_DOWN,
                CodeCommandID.DUPLICATE_LINE, CodeCommandID.SELECT_NEXT_MATCH, CodeCommandID.INDENT, CodeCommandID.OUTDENT,
                CodeCommandID.SAVE, CodeCommandID.CLOSE_TAB, CodeCommandID.NEXT_TAB, CodeCommandID.PREVIOUS_TAB, CodeCommandID.UNDO,
                CodeCommandID.REDO, CodeCommandID.GO_TO_DEFINITION, CodeCommandID.FIND_REFERENCES, CodeCommandID.RENAME, CodeCommandID.CODE_ACTIONS,
                CodeCommandID.FORMAT_DOCUMENT, CodeCommandID.ORGANIZE_IMPORTS, CodeCommandID.ASK_SENKO),
            table.all.filter { !it.hidden }.map { it.command },
        )
        // Android lists Ctrl+Shift+] for the next tab; the shifted character is iOS's alternate only.
        assertEquals(CodeCommandID.NEXT_TAB, table.match("]", setOf(CodeShortcuts.Modifier.PRIMARY, CodeShortcuts.Modifier.SHIFT), "android"))
        assertNull(table.match("}", setOf(CodeShortcuts.Modifier.PRIMARY, CodeShortcuts.Modifier.SHIFT), "android"))
    }

    @Test
    fun languageServerCommandsAreListedAndAvailable() {
        // Phase 5's language-server keys are listed and run (each says so itself when no server runs): F12, Shift+F12, F2,
        // Ctrl+., Alt+Shift+F, Alt+Shift+O. Nothing is held back as a later phase any more.
        assertTrue(CodeShortcuts.UNAVAILABLE.isEmpty())
        for (id in listOf(CodeCommandID.GO_TO_DEFINITION, CodeCommandID.FIND_REFERENCES, CodeCommandID.RENAME, CodeCommandID.CODE_ACTIONS,
            CodeCommandID.FORMAT_DOCUMENT, CodeCommandID.ORGANIZE_IMPORTS, CodeCommandID.NAVIGATE_BACK, CodeCommandID.NAVIGATE_FORWARD)) {
            assertTrue("$id runs", CodeShortcuts.isAvailable(id))
        }
        val shift = setOf(CodeShortcuts.Modifier.SHIFT)
        val altShift = setOf(CodeShortcuts.Modifier.ALT, CodeShortcuts.Modifier.SHIFT)
        assertEquals(CodeCommandID.FIND_REFERENCES, table.match("f12", shift, "android"))
        assertEquals(CodeCommandID.RENAME, table.match("f2", emptySet(), "android"))
        assertEquals(CodeCommandID.FORMAT_DOCUMENT, table.match("f", altShift, "android"))
        assertEquals(CodeCommandID.ORGANIZE_IMPORTS, table.match("o", altShift, "android"))
        assertEquals(CodeCommandID.CODE_ACTIONS, table.match(".", setOf(CodeShortcuts.Modifier.PRIMARY), "android"))
        assertEquals(android.view.KeyEvent.KEYCODE_F2, com.usesenko.app.code.ui.CodeKeys.keyCode("f2"))
        // Back and forward have no chord (Ctrl+[ is Outdent): the palette and the definition key's long press.
        assertNull(table.listed(CodeCommandID.NAVIGATE_BACK, "android"))
        for (id in CodeCommandID.entries) assertTrue("$id has a title", com.usesenko.app.code.ui.CodeKeys.title(id) != 0)
        // Phase 3: Ask Senko (Ctrl+K, the palette row) runs.
        assertNotNull(table.listed(CodeCommandID.ASK_SENKO, "android"))
        for (id in listOf(CodeCommandID.TOGGLE_COMMENT, CodeCommandID.QUICK_OPEN, CodeCommandID.COMMAND_PALETTE, CodeCommandID.SAVE,
            CodeCommandID.FIND, CodeCommandID.REPLACE, CodeCommandID.PROJECT_SEARCH, CodeCommandID.ASK_SENKO)) {
            assertTrue(CodeShortcuts.isAvailable(id))
        }
        val english = CodeShortcuts.KeyNames("Ctrl", "Alt", "Shift")
        assertEquals("Ctrl+Shift+P", CodeShortcuts.label(table.listed(CodeCommandID.COMMAND_PALETTE, "android")!!, english))
        assertEquals("Alt+Shift+↓", CodeShortcuts.label(table.listed(CodeCommandID.DUPLICATE_LINE, "android")!!, english))
        assertEquals("F12", CodeShortcuts.label(table.listed(CodeCommandID.GO_TO_DEFINITION, "android")!!, english))
        assertEquals("F2", CodeShortcuts.label(table.listed(CodeCommandID.RENAME, "android")!!, english))
        assertEquals("Shift+F12", CodeShortcuts.label(table.listed(CodeCommandID.FIND_REFERENCES, "android")!!, english))
        assertEquals("Alt+Shift+F", CodeShortcuts.label(table.listed(CodeCommandID.FORMAT_DOCUMENT, "android")!!, english))
        // The modifier names are the locale's (Task 12): German keyboards print Strg and Umschalt.
        val german = CodeShortcuts.KeyNames("Strg", "Alt", "Umschalt")
        assertEquals("Strg+Umschalt+P", CodeShortcuts.label(table.listed(CodeCommandID.COMMAND_PALETTE, "android")!!, german))
    }

    @Test
    fun paletteFilterMatchesSharedCases() {
        val entries = cases.getJSONArray("palette")
        assertTrue(entries.length() > 0)
        for (i in 0 until entries.length()) {
            val entry = entries.getJSONObject(i)
            val query = entry.getString("query")
            val title = entry.getString("title")
            val found = CodePaletteFilter.score(query, title)
            if (entry.isNull("score")) {
                assertNull("$query doesn't match $title", found)
            } else {
                assertEquals("$query in $title", entry.getInt("score"), found?.score)
                val hits = entry.getJSONArray("hits")
                assertEquals("$query in $title", List(hits.length()) { hits.getInt(it) }, found?.hits)
            }
        }
        val titles = mapOf(CodeCommandID.TOGGLE_COMMENT to "Toggle comment", CodeCommandID.CLOSE_TAB to "Close tab",
            CodeCommandID.NEXT_TAB to "Next tab")
        val ids = titles.keys.toList()
        assertEquals(ids, CodePaletteFilter.filter("", ids) { titles.getValue(it) })
        assertEquals(listOf(CodeCommandID.NEXT_TAB, CodeCommandID.CLOSE_TAB), CodePaletteFilter.filter("tab", ids) { titles.getValue(it) })
    }

    @Test
    fun keyboardBarFollowsSharedOrderAndHidesPhase5() {
        val rows = barJson.getJSONArray("keys")
        val keys = CodeKeyboardBarLayout.parse(barJson.toString())
        val ids = List(rows.length()) { rows.getJSONObject(it).getString("id") }
        assertEquals(ids, keys.map { it.id })
        assertEquals(listOf("tab", "braceOpen", "braceClose", "parenOpen", "parenClose", "bracketOpen", "bracketClose", "quote",
            "semicolon", "left", "right", "up", "down", "undo", "redo", "find", "definition", "hover"), ids)
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            assertTrue("${row.getString("id")} inserts or runs a command", row.has("insert") != row.has("command"))
            assertNotNull(CodeCommandID.of(row.optString("command").ifEmpty { row.getString("id") }))
        }
        val shown: List<CodeBarKey> = CodeKeyboardBarLayout.shown(keys)
        // Phase 5 shows the keys of phase 5 whose command runs: go to definition (Android-C) and hover (Android-B).
        assertEquals(5, CodeShortcuts.PHASE)
        assertEquals(keys.filter { it.phase <= CodeShortcuts.PHASE && CodeShortcuts.isAvailable(it.command) }.map { it.id }, shown.map { it.id })
        assertTrue(shown.any { it.id == "definition" })
        assertEquals("hover is the last key shown", "hover", shown.last().id)
        assertEquals(CodeCommandID.HOVER, keys.first { it.id == "hover" }.command)
        assertTrue(CodeShortcuts.isAvailable(CodeCommandID.HOVER))
        assertEquals("(", keys.first { it.id == "parenOpen" }.insert)
        assertEquals(CodeCommandID.PAREN_OPEN, keys.first { it.id == "parenOpen" }.command)
        assertEquals(CodeCommandID.TAB, keys.first { it.id == "tab" }.command)
        // Opening keys carry their closer (insertPair); closers and the semicolon are one character.
        assertEquals(mapOf("braceOpen" to "}", "parenOpen" to ")", "bracketOpen" to "]", "quote" to "\""),
            keys.filter { it.close != null }.associate { it.id to it.close })
        assertNull(keys.first { it.id == "parenClose" }.close)
    }
}
