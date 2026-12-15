package com.usesenko.app.ui.chat.blocks.checklist

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.ZoneOffset

class ChecklistCardModelTest {
    private class MemoryStore : StringStore {
        var value: String? = null
        override fun read() = value
        override fun write(value: String) { this.value = value }
    }

    private val zone = ZoneOffset.UTC
    private val body = """{"v":1,"source":"apple-reminders","items":[
        {"id":"r1","title":"Milk","done":false},{"id":"r2","title":"Eggs","done":true},
        {"title":"Pay","due":"2026-10-03"},{"title":"Call","due":"2026-10-03T09:30:00Z"}]}"""
    private val block = ChecklistBlock.parse(body, zone)!!

    @Test fun togglePersistsLocallyEvenForRemindersBlocks() {
        val backing = MemoryStore()
        val model = ChecklistTickModel(block, body, JsonChecklistTickStore(backing))
        assertEquals(listOf(false, true, false, false), model.done.toList())
        model.toggle(0)
        model.toggle(1)
        assertEquals(listOf(true, false, false, false), model.done.toList())
        assertEquals(1, model.doneCount)
        // A fresh model over the same storage (card re-created, app restarted) sees the ticks.
        val again = ChecklistTickModel(block, body, JsonChecklistTickStore(backing))
        assertEquals(listOf(true, false, false, false), again.done.toList())
        // Other bodies are unaffected.
        val other = ChecklistTickModel(block, "$body ", JsonChecklistTickStore(backing))
        assertEquals(listOf(false, true, false, false), other.done.toList())
    }

    @Test fun toggleTwiceRestoresAndOutOfRangeIsIgnored() {
        val model = ChecklistTickModel(block, body, JsonChecklistTickStore(MemoryStore()))
        model.toggle(2)
        model.toggle(2)
        model.toggle(99)
        assertEquals(listOf(false, true, false, false), model.done.toList())
    }

    @Test fun dueTextOmitsTimeForDateOnlyDue() {
        val date = { ms: Long -> "D$ms" }
        val dateTime = { ms: Long -> "T$ms" }
        assertNull(ChecklistFormat.dueText(block.items[0], date, dateTime))
        val dateOnly = block.items[2]
        assertEquals("D${dateOnly.dueMs}", ChecklistFormat.dueText(dateOnly, date, dateTime))
        val timed = block.items[3]
        assertEquals("T${timed.dueMs}", ChecklistFormat.dueText(timed, date, dateTime))
    }
}
