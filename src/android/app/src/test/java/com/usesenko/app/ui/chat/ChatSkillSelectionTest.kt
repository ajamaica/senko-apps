package com.usesenko.app.ui.chat

import org.junit.Assert.*
import org.junit.Test

class ChatSkillSelectionTest {
    private class Fixture {
        var rows = listOf(ChatSkillChoice("one", "Alpha", "Needle"), ChatSkillChoice("two", "Beta", "Other"), ChatSkillChoice("hidden", "Needle", "", managed = true))
        val flags = mutableMapOf("one" to true, "two" to false)
        val writes = mutableListOf<Pair<String, Boolean>>()
        val selection = ChatSkillSelection({ rows }, { flags[it] ?: false }, { id, enabled -> flags[id] = enabled; writes += id to enabled })
    }
    @Test fun searchTrimsAndMatchesNameOrDescriptionWithoutManagedSkills() {
        val fixture = Fixture()
        assertEquals(listOf("one"), fixture.selection.visible(" NEEDLE \n").map { it.id })
        assertEquals(listOf("two"), fixture.selection.visible("bEtA").map { it.id })
        assertEquals(listOf("one", "two"), fixture.selection.visible("  ").map { it.id })
        assertTrue(fixture.selection.visible("absent").isEmpty())
    }
    @Test fun bulkChangesOnlyFilteredRowsAndReadsCurrentOverrideState() {
        val fixture = Fixture()
        val scope = fixture.selection.visible("needle")
        assertTrue(fixture.selection.allEnabled(scope))
        fixture.selection.apply(scope, false)
        assertEquals(listOf("one" to false), fixture.writes)
        assertEquals(false, fixture.flags["two"])
        assertFalse(fixture.selection.allEnabled(scope))
        fixture.flags["one"] = true
        assertTrue(fixture.selection.enabled("one"))
        assertFalse(fixture.selection.allEnabled(emptyList()))
    }
    @Test fun removedOrManagedRowsCannotReceiveAnOverrideFromAStaleScope() {
        val fixture = Fixture()
        val previous = fixture.selection.visible("")
        fixture.rows = listOf(fixture.rows[0].copy(managed = true))
        fixture.selection.apply(previous, true)
        assertTrue(fixture.writes.isEmpty())
    }
    @Test fun duplicateRowsWriteOnceAndEmptyScopesDoNothing() {
        val fixture = Fixture()
        val row = fixture.rows.first()
        fixture.selection.apply(listOf(row, row), false)
        fixture.selection.apply(emptyList(), true)
        assertEquals(listOf("one" to false), fixture.writes)
    }
}
