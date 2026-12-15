package com.usesenko.app.ui.chat.blocks.checklist

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

class ChecklistTicksTest {
    private class MemoryStore : StringStore {
        var value: String? = null
        override fun read() = value
        override fun write(value: String) { this.value = value }
    }

    private fun store(backing: StringStore) = JsonChecklistTickStore(backing)

    @Test fun blockKeyIsSha256Hex() {
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", ChecklistTicks.blockKey("abc"))
    }

    @Test fun ticksPersistPerBodyAndIndex() {
        val backing = MemoryStore()
        val s = store(backing)
        assertEquals(emptyMap<Int, Boolean>(), s.overrides("A"))
        s.set("A", 2, true)
        s.set("A", 0, false)
        s.set("B", 0, true)
        assertEquals(mapOf(2 to true, 0 to false), store(backing).overrides("A"))
        assertEquals(mapOf(0 to true), store(backing).overrides("B"))
    }

    @Test fun evictsLeastRecentlyUsedBeyondLimit() {
        val backing = MemoryStore()
        val s = store(backing)
        for (i in 0 until ChecklistTicks.MAX_BLOCKS) s.set("body$i", 0, true)
        assertEquals(mapOf(0 to true), s.overrides("body0"))  // read refreshes body0
        s.set("body${ChecklistTicks.MAX_BLOCKS}", 0, true)
        assertEquals(ChecklistTicks.MAX_BLOCKS, JSONObject(backing.value!!).length())
        assertEquals(mapOf(0 to true), s.overrides("body0"))
        assertEquals(emptyMap<Int, Boolean>(), s.overrides("body1"))
        assertEquals(mapOf(0 to true), s.overrides("body${ChecklistTicks.MAX_BLOCKS}"))
    }

    @Test fun readingMostRecentBlockDoesNotRewrite() {
        var writes = 0
        val backing = object : StringStore {
            var value: String? = null
            override fun read() = value
            override fun write(value: String) { writes++; this.value = value }
        }
        val s = store(backing)
        s.set("A", 0, true)
        s.set("B", 0, true)
        val before = writes
        s.overrides("B")
        s.overrides("B")
        s.set("B", 0, true)
        assertEquals(before, writes)
        s.overrides("A") // A becomes most recent: one write
        assertEquals(before + 1, writes)
        s.overrides("A")
        assertEquals(before + 1, writes)
    }

    @Test fun recencySurvivesAcrossInstances() {
        val backing = MemoryStore()
        for (i in 0 until ChecklistTicks.MAX_BLOCKS) store(backing).set("body$i", 0, true)
        store(backing).overrides("body0")
        store(backing).set("new", 0, true)
        assertEquals(mapOf(0 to true), store(backing).overrides("body0"))
        assertEquals(emptyMap<Int, Boolean>(), store(backing).overrides("body1"))
    }

    @Test fun blockKeysMatchSharedFixture() {
        val path = "shared/blocks/checklist/fixtures/tick_keys.json"
        val file = File("../../$path").takeIf { it.exists() } ?: File("../../../$path")
        val cases = JSONObject(file.readText()).getJSONArray("cases")
        assertEquals(4, cases.length())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            assertEquals(c.getString(0), c.getString(1), ChecklistTicks.blockKey(c.getString(0)))
        }
    }

    @Test fun corruptStorageStartsEmpty() {
        val backing = MemoryStore().apply { value = "not json" }
        val s = store(backing)
        assertEquals(emptyMap<Int, Boolean>(), s.overrides("A"))
        s.set("A", 1, true)
        assertEquals(mapOf(1 to true), s.overrides("A"))
    }
}
