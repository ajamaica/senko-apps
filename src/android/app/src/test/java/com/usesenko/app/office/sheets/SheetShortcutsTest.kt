package com.usesenko.app.office.sheets

import com.usesenko.app.office.core.OfficeShortcuts
import com.usesenko.app.office.core.OfficeShortcuts.SheetCommand
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/**
 * The Sheets shortcut table and its matching, pinned by src/shared/sheets/shortcuts.json (as Docs' table is by
 * src/shared/docs/shortcuts/cases.json), so iOS and Android list the same keys. iOS mirror: SheetShortcutsTests.swift.
 */
class SheetShortcutsTest {
    private val root: JSONObject = JSONObject(
        listOf(File("../../shared/sheets/shortcuts.json"), File("../../../shared/sheets/shortcuts.json")).first { it.isFile }.readText(),
    )

    private fun JSONArray.objects() = List(length()) { getJSONObject(it) }
    private fun JSONArray.strings() = List(length()) { getString(it) }

    private fun modifiers(a: JSONArray) = a.strings().map { m -> OfficeShortcuts.Modifier.entries.single { it.value == m } }.toSet()

    @Test fun tableMatchesTheSharedFile() {
        val expected = root.getJSONArray("shortcuts").objects().map { s ->
            OfficeShortcuts.SheetShortcut(
                command = SheetCommand.entries.single { it.value == s.getString("command") },
                title = s.getString("title"),
                group = OfficeShortcuts.SheetGroup.entries.single { it.value == s.getString("group") },
                keys = s.getJSONArray("keys").objects().map { k ->
                    OfficeShortcuts.Key(
                        key = k.getString("key"),
                        modifiers = modifiers(k.getJSONArray("modifiers")),
                        hidden = k.optBoolean("hidden", false),
                        platforms = (k.optJSONArray("platforms")?.strings() ?: listOf("ios", "android")).toSet(),
                    )
                },
            )
        }
        assertEquals(expected.size, OfficeShortcuts.SHEETS.size)
        for ((actual, wanted) in OfficeShortcuts.SHEETS.zip(expected)) assertEquals(wanted.command.value, wanted, actual)
        assertEquals("every command once", SheetCommand.entries.sortedBy { it.value }, OfficeShortcuts.SHEETS.map { it.command }.sortedBy { it.value })
        // Hidden alternates included: no key twice on a platform.
        for (platform in listOf("ios", "android")) {
            val seen = HashMap<String, SheetCommand>()
            for (s in OfficeShortcuts.SHEETS) for (k in s.keys.filter { platform in it.platforms }) {
                val id = k.key + "+" + k.modifiers.map { it.value }.sorted().joinToString("+")
                assertNull("$platform $id: ${seen[id]} and ${s.command}", seen.put(id, s.command))
            }
        }
        // Android has no Control key apart from Ctrl (Primary): no Android key uses it.
        assertEquals(emptyList<String>(), OfficeShortcuts.SHEETS.flatMap { s -> s.keys.filter { "android" in it.platforms && OfficeShortcuts.Modifier.CONTROL in it.modifiers }.map { s.title } })
    }

    @Test fun matchCases() {
        val cases = root.getJSONArray("match").objects()
        assertEquals(20, cases.size)
        for (c in cases) {
            val platforms = c.optString("platform").takeIf { it.isNotEmpty() }?.let { listOf(it) } ?: listOf("ios", "android")
            val expected = if (c.isNull("expected")) null else SheetCommand.entries.single { it.value == c.getString("expected") }
            for (platform in platforms) {
                assertEquals("${c.getString("name")} on $platform", expected,
                    OfficeShortcuts.matchSheet(c.getString("key"), modifiers(c.getJSONArray("modifiers")), platform))
            }
        }
    }

    /** I2: AltGr (Alt, or Ctrl+Alt) with a printable character types it; Ctrl alone, Meta and controls don't. */
    @Test fun altGrCharactersStartAnEdit() {
        fun t(code: Int, ctrl: Boolean = false, alt: Boolean = false, meta: Boolean = false) = SheetKeys.typed(code, ctrl, alt, meta)
        assertEquals("Ł", t('Ł'.code, alt = true))                 // Polish: AltGr+L
        assertEquals("€", t('€'.code, alt = true))                 // German, French, Spanish: AltGr+E
        assertEquals("@", t('@'.code, alt = true))                 // German: AltGr+Q
        assertEquals("@", t('@'.code, ctrl = true, alt = true))    // AltGr reported as Ctrl+Alt
        assertEquals("{", t('{'.code, alt = true))
        assertEquals("a", t('a'.code))
        assertEquals("A", t('A'.code))
        assertNull("Ctrl alone is a shortcut's", t('b'.code, ctrl = true))
        assertNull("Meta is the system's", t('b'.code, meta = true))
        assertNull("no character", t(0, alt = true))
        assertNull(t(0x1B))
        assertNull(t(0x7F))
    }
}
