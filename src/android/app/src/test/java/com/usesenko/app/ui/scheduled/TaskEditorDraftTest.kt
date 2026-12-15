package com.usesenko.app.ui.scheduled

import com.usesenko.app.scheduled.*
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

class TaskEditorDraftTest {
    private val models = listOf(ScheduledTasksViewModel.ModelOption("vendor/a\"b", "api-model", "Display", "Vendor"))
    private fun stored() = ScheduledTask(id = "saved", label = "Label", timeOfDayHour = 22, timeOfDayMinute = 45,
        repeatMode = ScheduledRepeatMode.DAILY, prompt = "Prompt", enabled = false, createdAt = 100,
        lastFiredAt = 200, lastResultPreview = "Result", lastResultSessionId = "result-id",
        runHistory = listOf(ScheduledRun(200, "result-id", "Result", true)))
    private fun access(task: ScheduledTask?) = TaskEditorAccess({ task },
        { listOf(ScheduledTasksViewModel.SessionOption("chat", "Chat", 1)) },
        { listOf(ScheduledTasksViewModel.MessageOption("message", "Preview", 1)) }, { models }, { "Binding name" },
        { null }, { _, _ -> }, {}, {}, {})

    @Test fun newDraftValidatesTargetsAndInvalidatesDependentChoices() {
        val d = TaskEditorDraft.fresh()
        assertTrue(d.task.enabled); assertEquals(9, d.task.timeOfDayHour); assertEquals(0, d.task.timeOfDayMinute)
        assertEquals(ScheduledRepeatMode.DAILY, d.task.repeatMode); assertFalse(d.ready)
        d.task = d.task.copy(prompt = "run")
        assertTrue(d.ready)
        d.changeTarget(TaskTarget.FOLLOW_UP); assertFalse(d.ready)
        d.chooseSession("one", "First"); assertTrue(d.ready)
        d.changeTarget(TaskTarget.RERUN); assertFalse(d.ready)
        d.chooseMessage("message", "Preview"); d.task = d.task.copy(prompt = "")
        assertTrue(d.ready)
        assertEquals(ScheduledTargetMode.RerunMessage("one", "message"), d.submission(models).targetMode)
        d.chooseSession("two", "Second"); assertNull(d.messageId); assertNull(d.messageTitle); assertFalse(d.ready)
        d.chooseMessage("other", "Other"); d.changeTarget(TaskTarget.FOLLOW_UP)
        assertNull(d.messageId); assertEquals("two", d.sessionId)
        d.changeTarget(TaskTarget.NEW); assertNull(d.sessionId); assertNull(d.sessionTitle)
    }

    @Test fun editingPreservesIdentityEnabledAndExecutionHistory() {
        val before = stored()
        val d = TaskEditorDraft(before)
        d.task = d.task.copy(label = "  Renamed  ", prompt = "  New prompt\n", customDays = setOf(2, 7))
        assertEquals(before.copy(label = "Renamed", prompt = "New prompt"), d.submission(models))
        d.task = d.task.copy(repeatMode = ScheduledRepeatMode.CUSTOM)
        assertEquals(setOf(2, 7), d.submission(models).customDays)
    }

    @Test fun bindingEncodingRetainsEscapedIdsAndLegacyModelCompatibility() {
        val d = TaskEditorDraft(stored())
        d.chooseModel("entry", models[0].entryId, "Display")
        assertEquals(models[0].entryId, JSONObject(d.task.modelBinding!!).getString("entryId"))
        assertEquals("api-model", d.submission(models).modelId)
        d.chooseModel("group", "group\"id", "Group")
        assertEquals("group\"id", JSONObject(d.task.modelBinding!!).getString("groupId"))
        assertNull(d.submission(models).modelId)
        d.chooseModel(null, null, null)
        assertNull(d.task.modelBinding); assertNull(d.submission(models).modelId)
        assertNull(TaskEditorDraft.parsedBinding("broken"))
        assertNull(TaskEditorDraft.parsedBinding("{}"))
    }

    @Test fun loaderResolvesLegacyModelAndExistingRerunPreview() = runBlocking {
        val task = stored().copy(modelId = "api-model", targetMode = ScheduledTargetMode.RerunMessage("chat", "message"))
        val d = access(task).draft(task.id)!!
        assertEquals("Display", d.modelTitle); assertEquals("Chat", d.sessionTitle); assertEquals("Preview", d.messageTitle)
        assertEquals("api-model", d.submission(models).modelId)
        assertEquals("entry" to models[0].entryId, TaskEditorDraft.parsedBinding(d.task.modelBinding))
        assertEquals(task.runHistory, d.submission(models).runHistory)
        val unknown = access(task.copy(modelId = "retired-model")).draft(task.id)!!
        assertEquals("retired-model", unknown.submission(models).modelId)
        unknown.chooseModel(null, null, null); assertNull(unknown.submission(models).modelId)
        assertNull(access(null).draft("missing"))
    }

    @Test fun datePickerRoundTripsCalendarDateAcrossTimezonesAndDst() {
        for (zone in listOf("America/Los_Angeles", "Pacific/Auckland", "Asia/Kolkata")) {
            for (date in listOf("2026-03-08", "2026-11-01", "2026-09-27")) {
                val day = LocalDate.parse(date); val tz = ZoneId.of(zone)
                val utc = day.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
                val local = day.atStartOfDay(tz).toInstant().toEpochMilli()
                assertEquals(local, TaskEditorDraft.localDate(utc, tz))
                assertEquals(utc, TaskEditorDraft.pickerDate(local, tz))
            }
        }
    }
}
