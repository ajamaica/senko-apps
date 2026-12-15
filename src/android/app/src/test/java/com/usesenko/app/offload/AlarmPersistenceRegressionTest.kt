package com.usesenko.app.offload

import android.content.ContextWrapper
import android.content.SharedPreferences
import com.usesenko.app.testing.MemoryPreferences
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import java.util.Calendar

class AlarmPersistenceRegressionTest {
    private class Context(private val prefs: SharedPreferences) : ContextWrapper(null) {
        override fun getSharedPreferences(name: String, mode: Int) = prefs
    }
    private data class Registration(val id: String, val requestCode: Int, val at: Long, val daily: Boolean)
    private class Backend : AlarmBackend {
        val registered = mutableListOf<Registration>()
        override fun exact(id: String, requestCode: Int, label: String, triggerAtMs: Long) { registered.add(Registration(id, requestCode, triggerAtMs, false)) }
        override fun daily(id: String, requestCode: Int, label: String, triggerAtMs: Long) { registered.add(Registration(id, requestCode, triggerAtMs, true)) }
        override fun cancel(id: String, requestCode: Int, label: String) {}
    }
    private fun friday() = Calendar.getInstance().apply {
        set(2026, Calendar.OCTOBER, 9, 8, 0, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    @Test fun weekdayFireRearmsMondayUsingSamePersistedIdentity() {
        val prefs = MemoryPreferences()
        val backend = Backend()
        var now = friday()
        val manager = AlarmOffloadManager(Context(prefs), backend) { now }
        manager.scheduleAlarm("Work", 9, 0, RepeatMode.WEEKDAYS)
        val first = backend.registered.single()
        now = first.at
        // The receiver creates a fresh manager, rather than retaining the scheduling instance.
        AlarmOffloadManager(Context(prefs), backend) { now }.onAlarmFired(first.id)
        assertEquals(2, backend.registered.size)
        val next = backend.registered.last()
        assertEquals(first.id, next.id)
        assertEquals(first.requestCode, next.requestCode)
        val calendar = Calendar.getInstance().apply { timeInMillis = next.at }
        assertEquals(Calendar.MONDAY, calendar.get(Calendar.DAY_OF_WEEK))
        assertEquals(9, calendar.get(Calendar.HOUR_OF_DAY))
        assertEquals(next.at, JSONArray(prefs.getString("alarms_json", null)).getJSONObject(0).getLong("triggerAtMs"))
    }

    @Test fun reopeningAfterAlarmManagerResetRestoresEveryFutureSchedule() {
        val prefs = MemoryPreferences()
        val original = Backend()
        var now = friday()
        val manager = AlarmOffloadManager(Context(prefs), original) { now }
        manager.scheduleAlarm("Once", 10, 0, RepeatMode.ONCE)
        manager.scheduleAlarm("Daily", 11, 0, RepeatMode.DAILY)
        manager.scheduleAlarm("Weekdays", 12, 0, RepeatMode.WEEKDAYS)
        manager.scheduleTimer("Timer", 3600)
        val persisted = original.registered.toList()
        now += 1000
        // SharedPreferences survives boot; the system's registered alarms do not.
        val rebooted = Backend()
        AlarmOffloadManager(Context(prefs), rebooted) { now }.rescheduleAll()
        assertEquals(persisted.toSet(), rebooted.registered.toSet())
        assertEquals(4, JSONArray(prefs.getString("alarms_json", null)).length())
    }

    @Test fun bootDropsExpiredTimersAndPreservesFutureTimerDeadline() {
        val prefs = MemoryPreferences()
        val original = Backend()
        var now = friday()
        val context = Context(prefs)
        val manager = AlarmOffloadManager(context, original) { now }
        manager.scheduleTimer("Expired", 1)
        manager.scheduleTimer("Future", 3600)
        val future = original.registered.last()
        now += 2000
        val rebooted = Backend()
        AlarmOffloadManager(context, rebooted) { now }.rescheduleAll()
        assertEquals(listOf(future), rebooted.registered)
        assertEquals(1, JSONArray(prefs.getString("alarms_json", null)).length())
        now = future.at
        AlarmOffloadManager(context, rebooted) { now }.onAlarmFired(future.id)
        assertEquals(0, JSONArray(prefs.getString("alarms_json", null)).length())
    }
}
