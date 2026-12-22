package com.usesenko.app.suggestions

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Minimal in-memory SharedPreferences; booleans and strings are all SuggestionSettings uses. */
private class SettingsFakePrefs : SharedPreferences {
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
        override fun putString(key: String?, value: String?) = apply { pending[key!!] = value }
        override fun putStringSet(key: String?, values: MutableSet<String>?) = apply { pending[key!!] = values }
        override fun putInt(key: String?, value: Int) = apply { pending[key!!] = value }
        override fun putLong(key: String?, value: Long) = apply { pending[key!!] = value }
        override fun putFloat(key: String?, value: Float) = apply { pending[key!!] = value }
        override fun putBoolean(key: String?, value: Boolean) = apply { pending[key!!] = value }
        override fun remove(key: String?) = apply { pending[key!!] = null }
        override fun clear() = apply { map.clear() }
        override fun commit(): Boolean {
            pending.forEach { (k, v) -> if (v == null) map.remove(k) else map[k] = v }
            return true
        }
        override fun apply() { commit() }
    }
}

class SuggestionSettingsTest {
    private val prefs = SettingsFakePrefs()
    private val settings = SuggestionSettings(prefs)

    @Test fun offByDefaultWithNoEnabledKinds() {
        assertFalse(settings.enabled)
        assertTrue(settings.enabledKinds.isEmpty())
        // Each kind is on by default, so the master switch alone decides.
        assertTrue(settings.isOn(SuggestionKind.FOLLOW_UP))
    }

    @Test fun enabledKindsOmitsAKindTurnedOff() {
        settings.enabled = true
        assertEquals(SuggestionKind.active.toSet(), settings.enabledKinds)
        settings.set(SuggestionKind.FOLLOW_UP, on = false)
        assertFalse(settings.isOn(SuggestionKind.FOLLOW_UP))
        assertEquals(SuggestionKind.active.toSet() - SuggestionKind.FOLLOW_UP, settings.enabledKinds)
        settings.set(SuggestionKind.FOLLOW_UP, on = true)
        assertTrue(SuggestionKind.FOLLOW_UP in settings.enabledKinds)
        settings.enabled = false
        assertTrue(settings.enabledKinds.isEmpty())
    }

    @Test fun usesTheDocumentedKeys() {
        settings.enabled = true
        settings.set(SuggestionKind.TOMORROW_BRIEF, on = false)
        assertEquals(true, prefs.map["enabled"])
        assertEquals(true, prefs.map["kind_off_tomorrow-brief"])
    }

    @Test fun historyRoundTrips() {
        assertEquals(SuggestionHistory(), settings.history)
        val history = SuggestionHistory(
            deliveries = listOf(
                SuggestionHistory.Delivery(SuggestionKind.MAKE_ROUTINE, 1_000L, key = "agenda", tapped = true, settled = true),
                SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, 2_000L),
            ),
            misses = mapOf("try-this" to 1), pausedUntil = mapOf("pick-up" to 9_000L),
        )
        settings.history = history
        assertEquals(history, settings.history)
        assertTrue(prefs.map.containsKey("history_v1"))
    }

    @Test fun plannedRoundTrips() {
        assertTrue(settings.planned.isEmpty())
        val planned = listOf(
            PlannedSuggestion(SuggestionKind.TOMORROW_BRIEF, 5_000L, eventCount = 3),
            PlannedSuggestion(SuggestionKind.PICK_UP, 6_000L, sessionId = "s1", sessionTitle = "Trip"),
            PlannedSuggestion(SuggestionKind.MAKE_ROUTINE, 7_000L, taskId = "agenda", usualHour = 8, usualMinute = 5),
        )
        settings.planned = planned
        assertEquals(planned, settings.planned)
        settings.planned = emptyList()
        assertTrue(settings.planned.isEmpty())
        assertTrue(prefs.map.containsKey("planned_v1"))
    }

    @Test fun corruptStoredJsonReadsAsEmpty() {
        prefs.map["history_v1"] = "not json"
        prefs.map["planned_v1"] = "{"
        assertEquals(SuggestionHistory(), settings.history)
        assertTrue(settings.planned.isEmpty())
    }

    @Test fun oneUnreadableRowIsSkippedNotTheWholeList() {
        prefs.map["history_v1"] = """{"deliveries":[
            {"kind":"make-routine","fireAt":1000,"key":"agenda","tapped":true,"settled":true},
            {"kind":"from-a-newer-version","fireAt":1500},
            {"kind":"pick-up","fireAt":"soon"},
            {"kind":"try-this","fireAt":2000,"key":"web"}
        ],"misses":{"try-this":1},"pausedUntil":{}}"""
        prefs.map["planned_v1"] = """[
            {"kind":"tomorrow-brief","fireAt":5000,"eventCount":3},
            {"kind":"from-a-newer-version","fireAt":5500},
            {"kind":"pick-up"},
            {"kind":"pick-up","fireAt":6000,"sessionId":"s1"}
        ]"""
        assertEquals(
            SuggestionHistory(
                deliveries = listOf(
                    SuggestionHistory.Delivery(SuggestionKind.MAKE_ROUTINE, 1_000L, key = "agenda", tapped = true, settled = true),
                    SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, 2_000L, key = "web"),
                ),
                misses = mapOf("try-this" to 1),
            ),
            settings.history,
        )
        assertEquals(
            listOf(
                PlannedSuggestion(SuggestionKind.TOMORROW_BRIEF, 5_000L, eventCount = 3),
                PlannedSuggestion(SuggestionKind.PICK_UP, 6_000L, sessionId = "s1"),
            ),
            settings.planned,
        )
    }

    @Test fun clearPauseResetsMissesAndKeepsWhatWasDeclined() {
        val later = 1_800_000_000_000L
        settings.history = SuggestionHistory(
            misses = mapOf("follow-up" to 1),
            pausedUntil = mapOf("follow-up" to later, "make-routine" to later),
        )
        settings.decline("trip")
        settings.clearPause(SuggestionKind.FOLLOW_UP)
        assertFalse("follow-up" in settings.history.misses)
        assertFalse("follow-up" in settings.history.pausedUntil)
        assertEquals(later, settings.history.pausedUntil["make-routine"])

        settings.clearPause()
        assertTrue(settings.history.pausedUntil.isEmpty())
        assertEquals(setOf("trip"), settings.history.declinedTopics)
    }

    @Test fun followUpsAreReplacedByTopicAndDeclineRemovesThem() {
        val trip = SuggestionFollowUp("trip", 1L, "t", "p", "n", "f", "c")
        settings.followUps.save(trip)
        settings.followUps.save(trip.copy(fireAt = 2L))
        settings.followUps.save(trip.copy(topic = "exam"))
        assertEquals(listOf("trip" to 2L, "exam" to 1L), settings.followUps.all.map { it.topic to it.fireAt })
        settings.decline("trip")
        assertEquals(listOf("exam"), settings.followUps.all.map { it.topic })
    }

    @Test fun nextPlannedReturnsEarliestFutureSuggestion() {
        val now = 1_800_000_000_000L
        val past = PlannedSuggestion(SuggestionKind.TRY_THIS, now - 60_000L, taskId = "web")
        val soon = PlannedSuggestion(SuggestionKind.PICK_UP, now + 3_600_000L, sessionId = "c1")
        val later = PlannedSuggestion(SuggestionKind.TOMORROW_BRIEF, now + 7_200_000L, eventCount = 2)
        settings.planned = listOf(later, past, soon)
        assertEquals(soon, settings.nextPlanned(now))
    }
}
