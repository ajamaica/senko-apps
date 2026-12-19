package com.usesenko.app.suggestions

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Minimal in-memory SharedPreferences; only strings are used by TaskUseLog. */
private class FakePrefs : SharedPreferences {
    val map = mutableMapOf<String, Any?>()
    override fun getAll(): MutableMap<String, *> = map
    override fun getString(key: String?, defValue: String?): String? = map[key] as? String ?: defValue
    @Suppress("UNCHECKED_CAST")
    override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? = map[key] as? MutableSet<String> ?: defValues
    override fun getInt(key: String?, defValue: Int): Int = map[key] as? Int ?: defValue
    override fun getLong(key: String?, defValue: Long): Long = map[key] as? Long ?: defValue
    override fun getFloat(key: String?, defValue: Float): Float = map[key] as? Float ?: defValue
    override fun getBoolean(key: String?, defValue: Boolean): Boolean = map[key] as? Boolean ?: defValue
    override fun contains(key: String?): Boolean = map.containsKey(key)
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) {}
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) {}
    override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
        private val pending = mutableMapOf<String, Any?>()
        private var clear = false
        override fun putString(key: String?, value: String?) = apply { pending[key!!] = value }
        override fun putStringSet(key: String?, values: MutableSet<String>?) = apply { pending[key!!] = values }
        override fun putInt(key: String?, value: Int) = apply { pending[key!!] = value }
        override fun putLong(key: String?, value: Long) = apply { pending[key!!] = value }
        override fun putFloat(key: String?, value: Float) = apply { pending[key!!] = value }
        override fun putBoolean(key: String?, value: Boolean) = apply { pending[key!!] = value }
        override fun remove(key: String?) = apply { pending[key!!] = null }
        override fun clear() = apply { clear = true }
        override fun commit(): Boolean {
            if (clear) map.clear()
            pending.forEach { (k, v) -> if (v == null) map.remove(k) else map[k] = v }
            return true
        }
        override fun apply() { commit() }
    }
}

class TaskUseLogTest {
    private val dayMs = 86_400_000L

    @Test fun factsMatchSharedTable() {
        assertEquals(TaskAccess.CALENDAR, SuggestionTaskFacts.access("agenda"))
        assertTrue(SuggestionTaskFacts.unattended("agenda"))
        assertEquals(TaskAccess.CALENDAR, SuggestionTaskFacts.access("event"))
        assertFalse(SuggestionTaskFacts.unattended("event"))
        assertEquals(TaskAccess.LOCATION, SuggestionTaskFacts.access("weather"))
        assertTrue(SuggestionTaskFacts.unattended("weather"))
        assertEquals(TaskAccess.LOCATION, SuggestionTaskFacts.access("location"))
        assertTrue(SuggestionTaskFacts.unattended("location"))
        assertEquals(TaskAccess.CONTACTS, SuggestionTaskFacts.access("contacts"))
        assertFalse(SuggestionTaskFacts.unattended("contacts"))
        assertEquals(TaskAccess.NONE, SuggestionTaskFacts.access("device"))
        assertTrue(SuggestionTaskFacts.unattended("device"))
        assertEquals(TaskAccess.NONE, SuggestionTaskFacts.access("rewrite"))
        assertFalse(SuggestionTaskFacts.unattended("rewrite"))
        assertEquals(TaskAccess.HOMEKIT, SuggestionTaskFacts.access("home"))
        assertEquals(TaskAccess.HOMEKIT, SuggestionTaskFacts.access("scene"))
        assertFalse(SuggestionTaskFacts.unattended("home"))
        assertEquals(TaskAccess.NONE, SuggestionTaskFacts.access("no-such-task"))
        assertFalse(SuggestionTaskFacts.unattended("no-such-task"))
        assertEquals(listOf("agenda", "weather", "web", "research", "flappy", "translate", "rewrite"), SuggestionTaskFacts.tryThisOrder)
    }

    @Test fun recordThreeUsesReturnsThreeTimes() {
        val log = TaskUseLog(FakePrefs())
        val now = 1_800_000_000_000L
        for (offset in 0 until 3) log.record("agenda", now + offset * 1000L)
        assertEquals(3, log.uses(now - 60_000)["agenda"]?.size)
        assertEquals(setOf("agenda"), log.everUsed())
    }

    @Test fun oldUseIsTrimmedButStaysEverUsed() {
        val log = TaskUseLog(FakePrefs())
        val now = 1_800_000_000_000L
        log.record("weather", now - 15 * dayMs)
        log.record("agenda", now)
        assertNull(log.uses(now - 30 * dayMs)["weather"])
        assertEquals(1, log.uses(now - 30 * dayMs)["agenda"]?.size)
        assertEquals(setOf("weather", "agenda"), log.everUsed())
    }

    @Test fun persistsAcrossInstancesOnSamePrefs() {
        val prefs = FakePrefs()
        TaskUseLog(prefs).record("web", 1_800_000_000_000L)
        assertEquals(setOf("web"), TaskUseLog(prefs).everUsed())
        assertTrue(prefs.contains("task_uses_v1") && prefs.contains("task_ever_used_v1"))
    }

    @Test fun inferredRoutineTaskIdMatchesReadOnlyAsksOnly() {
        assertEquals("weather", SuggestionTaskFacts.inferredRoutineTaskId("What's the weather today?"))
        assertEquals("agenda", SuggestionTaskFacts.inferredRoutineTaskId("Check my schedule for today"))
        assertEquals("device", SuggestionTaskFacts.inferredRoutineTaskId("How much battery do I have?"))
        assertEquals("location", SuggestionTaskFacts.inferredRoutineTaskId("Where am I right now?"))
        assertEquals(
            "custom-1",
            SuggestionTaskFacts.inferredRoutineTaskId("Morning digest", listOf("custom-1" to "Morning digest")),
        )
        assertNull(SuggestionTaskFacts.inferredRoutineTaskId("Add a dentist appointment to my calendar"))
        assertNull(SuggestionTaskFacts.inferredRoutineTaskId("Write me a poem about rain"))
    }

    @Test fun recordFromChatDeduplicatesRecentChipTap() {
        val log = TaskUseLog(FakePrefs())
        val now = 1_800_000_000_000L
        log.record("agenda", now)
        log.recordFromChat("agenda", now + 30_000L)
        assertEquals(1, log.uses(now - 60_000L)["agenda"]?.size)
        log.recordFromChat("agenda", now + 10 * 60_000L)
        assertEquals(2, log.uses(now - 60_000L)["agenda"]?.size)
    }
}
