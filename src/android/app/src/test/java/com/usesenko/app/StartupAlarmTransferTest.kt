package com.usesenko.app

import com.usesenko.app.testing.MemoryPreferences
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test

class StartupAlarmTransferTest {
    private val now = 1_800_000_000_000L
    private fun preferences(raw: String) = MemoryPreferences().apply {
        edit().putString("alarms_json", raw).putString("unrelated", "keep").commit()
    }

    @Test fun partialFailureRetriesOnlyUntransferredRecords() {
        val prefs = preferences("""[
            {"id":"expired","triggerAtMs":1},
            {"id":"ok","label":"Accepted"},
            {"id":"retry","label":"Unavailable","repeatMode":"DAILY","extra":"preserve"}
        ]""")
        val attempted = mutableListOf<String>()
        SenkoAppAlarmTransfer.transfer(prefs, now) {
            attempted += it.label
            if (it.label == "Unavailable") throw IllegalStateException("Clock unavailable")
        }
        assertEquals(listOf("Accepted", "Unavailable"), attempted)
        val pending = JSONArray(prefs.getString("alarms_json", null))
        assertEquals(1, pending.length())
        assertEquals("retry", pending.getJSONObject(0).getString("id"))
        assertEquals("preserve", pending.getJSONObject(0).getString("extra"))
        attempted.clear()
        SenkoAppAlarmTransfer.transfer(prefs, now + 1000) { attempted += it.label }
        assertEquals(listOf("Unavailable"), attempted)
        assertFalse(prefs.contains("alarms_json"))
        assertEquals("keep", prefs.getString("unrelated", null))
    }

    @Test fun recurringAlarmsCarryClockWeekdaysEvenAfterOldDeadline() {
        val prefs = preferences("""[
            {"repeatMode":"DAILY","triggerAtMs":1,"hour":7,"minute":15},
            {"repeatMode":"WEEKDAYS","triggerAtMs":1,"hour":8,"minute":30},
            {"repeatMode":"ONCE","triggerAtMs":1}
        ]""")
        val requests = mutableListOf<SenkoAppAlarmTransfer.Request>()
        SenkoAppAlarmTransfer.transfer(prefs, now, requests::add)
        assertEquals(2, requests.size)
        assertEquals(listOf(1, 2, 3, 4, 5, 6, 7), requests[0].days)
        assertEquals(listOf(2, 3, 4, 5, 6), requests[1].days)
        assertEquals(7, requests[0].hour)
        assertEquals(30, requests[1].minute)
    }

    @Test fun retryUsesRemainingTimerTimeInsteadOfRestartingOriginalDuration() {
        val prefs = preferences("""[{"type":"timer","durationSec":500,"triggerAtMs":${now + 90_000}}]""")
        val durations = mutableListOf<Int?>()
        SenkoAppAlarmTransfer.transfer(prefs, now) { durations += it.timerSeconds; throw SecurityException() }
        SenkoAppAlarmTransfer.transfer(prefs, now + 30_000) { durations += it.timerSeconds }
        assertEquals(listOf(90, 60), durations)
        assertFalse(prefs.contains("alarms_json"))
    }

    @Test fun expiredFailedTimerIsNotRestartedOnLaterLaunch() {
        val prefs = preferences("""[{"type":"timer","durationSec":90,"triggerAtMs":${now + 1000}}]""")
        SenkoAppAlarmTransfer.transfer(prefs, now) { throw IllegalStateException() }
        SenkoAppAlarmTransfer.transfer(prefs, now + 1000) { fail("Expired timer was handed off") }
        assertFalse(prefs.contains("alarms_json"))
    }

    @Test fun invalidContainerIsRetainedWithoutClockRequests() {
        for (raw in listOf("not-json", "{}", "null", "[]")) {
            val prefs = preferences(raw)
            SenkoAppAlarmTransfer.transfer(prefs, now) { fail("Invalid container produced a handoff") }
            assertEquals(raw, prefs.getString("alarms_json", null))
        }
        for (raw in listOf(" [] ", "[null,7]")) {
            val prefs = preferences(raw)
            SenkoAppAlarmTransfer.transfer(prefs, now) { fail("Empty container produced a handoff") }
            assertFalse(prefs.contains("alarms_json"))
        }
    }

    @Test fun missingAndUnknownTypesKeepLegacyAlarmDefaults() {
        val prefs = preferences("""[{}, {"type":"unknown"}, {"type":"timer","durationSec":90}]""")
        val requests = mutableListOf<SenkoAppAlarmTransfer.Request>()
        SenkoAppAlarmTransfer.transfer(prefs, now, requests::add)
        assertEquals(SenkoAppAlarmTransfer.Request("Alarm"), requests[0])
        assertEquals(requests[0], requests[1])
        assertEquals(SenkoAppAlarmTransfer.Request("Timer", timerSeconds = 90), requests[2])
    }
}
