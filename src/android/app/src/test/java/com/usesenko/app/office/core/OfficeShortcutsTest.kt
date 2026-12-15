package com.usesenko.app.office.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The shortcut table and its matching (SPEC "Wide layout, ribbon, shortcuts and pointer" 7),
 * pinned by shortcuts/cases.json. iOS mirror: OfficeShortcutsTests.swift.
 */
class OfficeShortcutsTest {
    @Suppress("UNCHECKED_CAST")
    private fun root() = OfficeFixtures.json("shortcuts/cases.json") as Map<String, Any?>

    private fun command(value: String) = OfficeCommand.entries.single { it.value == value }

    @Suppress("UNCHECKED_CAST")
    private fun modifiers(value: Any?) =
        (value as List<String>).map { m -> OfficeShortcuts.Modifier.entries.single { it.value == m } }.toSet()

    @Suppress("UNCHECKED_CAST")
    @Test fun tableMatchesTheCaseFile() {
        val expected = (root()["shortcuts"] as List<Map<String, Any?>>).map { s ->
            OfficeShortcuts.Shortcut(
                command = command(s["command"] as String),
                title = s["title"] as String,
                group = OfficeShortcuts.Group.entries.single { it.value == s["group"] },
                keys = (s["keys"] as List<Map<String, Any?>>).map { k ->
                    OfficeShortcuts.Key(
                        key = k["key"] as String, modifiers = modifiers(k["modifiers"]),
                        hidden = k["hidden"] as Boolean? ?: false,
                        platforms = (k["platforms"] as List<String>? ?: listOf("ios", "android")).toSet(),
                    )
                },
                scope = (s["scope"] as String?)?.let { v -> OfficeShortcuts.Scope.entries.single { it.value == v } } ?: OfficeShortcuts.Scope.ANYWHERE,
                native = s["native"] as Boolean? ?: false,
            )
        }
        assertEquals(expected.size, OfficeShortcuts.ALL.size)
        for ((actual, wanted) in OfficeShortcuts.ALL.zip(expected)) assertEquals(wanted.command.value, wanted, actual)
        // Every command appears exactly once.
        assertEquals(OfficeCommand.entries.sortedBy { it.value }, OfficeShortcuts.ALL.map { it.command }.sortedBy { it.value })
        // No two listed keys on one platform share a key and modifier set.
        for (platform in listOf("ios", "android")) {
            val seen = mutableMapOf<String, OfficeCommand>()
            for (shortcut in OfficeShortcuts.ALL) {
                for (key in shortcut.keys.filter { !it.hidden && platform in it.platforms }) {
                    val id = key.key + "+" + key.modifiers.map { it.value }.sorted().joinToString("+")
                    assertNull("$platform $id: ${seen[id]} and ${shortcut.command}", seen[id])
                    seen[id] = shortcut.command
                }
            }
        }
        // Hidden alternates included: no key can be shadowed by another where both are active
        // (the body: anywhere-scope keys; a cell: those and the cell-scope keys), per platform.
        for (platform in listOf("ios", "android")) {
            for (inCell in listOf(false, true)) {
                val seen = mutableMapOf<String, OfficeCommand>()
                for (shortcut in OfficeShortcuts.ALL.filter { it.scope == OfficeShortcuts.Scope.ANYWHERE || inCell }) {
                    for (key in shortcut.keys.filter { platform in it.platforms }) {
                        val id = key.key + "+" + key.modifiers.map { it.value }.sorted().joinToString("+")
                        assertNull("$platform inCell $inCell $id: ${seen[id]} and ${shortcut.command}", seen[id])
                        seen[id] = shortcut.command
                    }
                }
            }
        }
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun matchCases() {
        val cases = root()["match"] as List<Map<String, Any?>>
        assertEquals(20, cases.size)
        for (c in cases) {
            val name = c["name"] as String
            val platforms = (c["platform"] as String?)?.let { listOf(it) } ?: listOf("ios", "android")
            val expected = (c["expected"] as String?)?.let(::command)
            for (platform in platforms) {
                val command = OfficeShortcuts.match(c["key"] as String, modifiers(c["modifiers"]), platform, c["inCell"] as Boolean? ?: false)
                assertEquals("$name on $platform", expected, command)
            }
        }
    }
}
