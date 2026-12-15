package com.usesenko.app.ui.scheduled

import com.usesenko.app.R
import com.usesenko.app.scheduled.ScheduledRepeatMode
import com.usesenko.app.scheduled.ScheduledRun
import com.usesenko.app.scheduled.ScheduledTask
import com.usesenko.app.ui.scheduled.ScheduledTasksViewModel.RunNowState
import com.usesenko.app.ui.scheduled.ScheduledTasksViewModel.RunStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.text.DateFormatSymbols
import java.util.Locale

class ScheduledTasksLogicTest {
    private val task = ScheduledTask(id = "task", label = "Task", timeOfDayHour = 7, timeOfDayMinute = 5,
        repeatMode = ScheduledRepeatMode.DAILY, prompt = "Prompt", enabled = false)

    private fun parts(vararg items: String) = items.joinToString(",", "[", "]")
    private fun textPart(value: String) = """{"type":"text","value":"$value"}"""

    @Test fun previewJoinsOnlyTextParts() {
        assertEquals("Hello there", messagePreview(parts(textPart("Hello "), """{"type":"image","value":"x"}""", "7", textPart("there"))))
    }

    @Test fun previewTreatsBrokenJsonAsEmpty() {
        for (broken in listOf("", "not json", "{}", "null", "[{")) assertEquals(broken, "", messagePreview(broken))
    }

    @Test fun previewNeverShowsTheWordNullForAMissingValue() {
        assertEquals("", messagePreview(parts("""{"type":"text","value":null}""", """{"type":"text"}""")))
    }

    @Test fun previewIsOneTrimmedLine() {
        assertEquals("one two three  four", messagePreview(parts(textPart("  one\\ntwo\\r\\nthree\\n\\nfour\\n "))))
    }

    @Test fun previewCapsAtEightyCharacters() {
        assertEquals("a".repeat(80), messagePreview(parts(textPart("a".repeat(200)))))
    }

    @Test fun clippingNeverSplitsASurrogatePair() {
        val emoji = "😀"
        assertEquals("abc", clipText("abc$emoji", 4))
        assertEquals("abc$emoji", clipText("abc$emoji", 5))
        assertEquals("ab", clipText("ab", 40))
        assertEquals("", clipText(emoji, 1))
        assertEquals("a".repeat(79), messagePreview(parts(textPart("a".repeat(79) + emoji + "tail"))))
    }

    private fun name(json: String?) = bindingName(json, { if (it == "g") "Group" else null }, { if (it == "e") "Entry" else null })

    @Test fun bindingNamesResolveByType() {
        assertEquals("Group", name("""{"type":"group","groupId":"g"}"""))
        assertEquals("Entry", name("""{"type":"entry","entryId":"e"}"""))
    }

    @Test fun bindingsThatCannotBeReadHaveNoName() {
        for (json in listOf(null, "", "   ", "broken", "[]", "{}", """{"type":"voice","voiceId":"g"}""", """{"type":"group"}""",
            """{"type":"group","groupId":""}""", """{"type":"group","groupId":"missing"}""", """{"type":"entry","groupId":"g"}""")) {
            assertNull(json, name(json))
        }
    }

    private fun summary(value: ScheduledTask, days: Array<String> = DateFormatSymbols(Locale.US).shortWeekdays) =
        scheduleSummary(value, 0L, Locale.US, days, { if (it == R.string.scheduled_task_repeat_custom) "Custom" else "Daily" }) { "next $it" }

    @Test fun summaryIgnoresCorruptStoredDays() {
        val custom = task.copy(repeatMode = ScheduledRepeatMode.CUSTOM, customDays = setOf(0, 2, 8, -1, 6))
        assertEquals("Mon,Fri 07:05", summary(custom))
    }

    @Test fun summaryFallsBackWhenNoStoredDayIsUsable() {
        assertEquals("Custom 07:05", summary(task.copy(repeatMode = ScheduledRepeatMode.CUSTOM, customDays = setOf(0, 9))))
        assertEquals("Custom 07:05", summary(task.copy(repeatMode = ScheduledRepeatMode.CUSTOM)))
    }

    @Test fun summaryNamesTheNextFireFromTheGivenTime() {
        val line = summary(task.copy(enabled = true))
        assertTrue(line, line.startsWith("Daily 07:05 · next "))
    }

    @Test fun runKeysStayUniqueForRunsWithTheSameTimestamp() {
        val runs = List(3) { ScheduledRun(5L, null, null, true) }
        assertEquals(3, runs.mapIndexed(::runKey).toSet().size)
    }

    private class Dispatch {
        val gate = CompletableDeferred<String?>()
        var calls = 0
        suspend fun run(): String? { calls++; return gate.await() }
    }

    @Test fun aSecondTapBeforeTheFirstFinishesStartsNothing() = runTest(UnconfinedTestDispatcher()) {
        val dispatch = Dispatch()
        val launcher = RunNowLauncher(this, coroutineContext[kotlin.coroutines.ContinuationInterceptor]!!) { dispatch.run() }
        launcher.start(task); launcher.start(task); launcher.start(task)
        assertEquals(1, dispatch.calls)
        assertEquals(RunNowState("task", RunStatus.RUNNING), launcher.state.value)
        dispatch.gate.complete("session")
        assertEquals(RunNowState("task", RunStatus.STARTED, "session"), launcher.state.value)
    }

    @Test fun dismissingTheFeedbackDoesNotReopenTheGuard() = runTest(UnconfinedTestDispatcher()) {
        val dispatch = Dispatch()
        val launcher = RunNowLauncher(this, coroutineContext[kotlin.coroutines.ContinuationInterceptor]!!) { dispatch.run() }
        launcher.start(task)
        launcher.clear()
        assertNull(launcher.state.value)
        launcher.start(task)
        assertEquals(1, dispatch.calls)
        dispatch.gate.complete("session")
        assertEquals(RunStatus.STARTED, launcher.state.value?.status)
    }

    @Test fun aFinishedRunCanRunAgain() = runTest(UnconfinedTestDispatcher()) {
        var calls = 0
        val launcher = RunNowLauncher(this, coroutineContext[kotlin.coroutines.ContinuationInterceptor]!!) { calls++; "s$calls" }
        launcher.start(task); launcher.start(task)
        assertEquals(2, calls)
        assertEquals("s2", launcher.state.value?.sessionId)
    }

    @Test fun noSessionOrAnErrorIsAFailure() = runTest(UnconfinedTestDispatcher()) {
        val interceptor = coroutineContext[kotlin.coroutines.ContinuationInterceptor]!!
        val none = RunNowLauncher(this, interceptor) { null }
        none.start(task)
        assertEquals(RunNowState("task", RunStatus.FAILED), none.state.value)
        val failing = RunNowLauncher(this, interceptor) { error("no provider") }
        failing.start(task)
        assertEquals(RunNowState("task", RunStatus.FAILED), failing.state.value)
    }

    @Test fun leavingTheScreenDoesNotCancelTheDispatch() = runTest(UnconfinedTestDispatcher()) {
        val interceptor = coroutineContext[kotlin.coroutines.ContinuationInterceptor]!!
        val screen = CoroutineScope(Job() + interceptor)
        val dispatch = Dispatch()
        val launcher = RunNowLauncher(screen, interceptor) { dispatch.run() }
        launcher.start(task)
        screen.cancel()
        dispatch.gate.complete("session")
        assertEquals(RunNowState("task", RunStatus.STARTED, "session"), launcher.state.value)
    }

    @Test fun aCancellationFromInsideTheRunReleasesTheGuard() = runTest(UnconfinedTestDispatcher()) {
        var calls = 0
        val launcher = RunNowLauncher(CoroutineScope(Job()), coroutineContext[kotlin.coroutines.ContinuationInterceptor]!!) {
            calls++
            throw CancellationException("stopped")
        }
        launcher.start(task)
        assertEquals(RunStatus.FAILED, launcher.state.value?.status)
        launcher.start(task)
        assertEquals(2, calls)
        assertFalse(launcher.state.value?.status == RunStatus.RUNNING)
    }
}
