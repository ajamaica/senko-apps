package com.usesenko.app.ui.scheduled

import androidx.activity.ComponentActivity
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.scheduled.*
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.CompletableDeferred
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class TaskEditorUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private fun node(tag: String) = compose.onNodeWithTag("task.$tag")
    private fun tap(tag: String) = node(tag).performScrollTo().performClick()
    private fun fill(tag: String, text: String) = node(tag).performScrollTo().performTextReplacement(text)
    private fun text(id: Int) = compose.activity.getString(id)
    private val model = ScheduledTasksViewModel.ModelOption("vendor/model", "model", "Fixture model", "Fixture vendor")
    private fun task() = ScheduledTask(id = "stored", label = "Saved", timeOfDayHour = 22, timeOfDayMinute = 45,
        repeatMode = ScheduledRepeatMode.CUSTOM, customDays = setOf(2, 6), prompt = "Run", enabled = false,
        createdAt = 10, lastFiredAt = 20, lastResultPreview = "Result", lastResultSessionId = "result",
        runHistory = listOf(ScheduledRun(20, "result", "Result", true)))

    private inner class Fixture(val stored: ScheduledTask? = null, repository: ProviderRepository? = null) {
        val id = mutableStateOf(stored?.id)
        val feedback = mutableStateOf<ScheduledTasksViewModel.RunNowState?>(null)
        val saved = mutableListOf<Pair<ScheduledTask, Boolean>>()
        val runs = mutableListOf<ScheduledTask>()
        val deleted = mutableListOf<String>()
        val opened = mutableListOf<String>()
        var backs = 0
        var saveGate: CompletableDeferred<Unit>? = null
        var loadGate: CompletableDeferred<Unit>? = null
        var saveError = false
        val access = TaskEditorAccess({ loadGate?.await(); stored }, {
            listOf(ScheduledTasksViewModel.SessionOption("first", "First chat", 1), ScheduledTasksViewModel.SessionOption("second", "Second chat", 2))
        }, { sid -> listOf(ScheduledTasksViewModel.MessageOption("message-$sid", "Message $sid", 1)) },
            { listOf(model) }, { "Fixture model" }, { repository },
            { task, fresh -> if (saveError) error("Fixture write failure"); saved += task to fresh; saveGate?.await() },
            { deleted += it }, { runs += it; feedback.value = ScheduledTasksViewModel.RunNowState(it.id, ScheduledTasksViewModel.RunStatus.RUNNING) },
            { feedback.value = null })
        fun show() { compose.setContent { SenkoTheme { NativeTaskEditor(id.value, access, feedback.value, { backs++ }, { opened += it }) } } }
    }

    @Test fun repeatChoicesAreOnceDailyWeekdaysCustomInThatOrder() {
        val f = Fixture(); f.show()
        val order = listOf(ScheduledRepeatMode.ONCE, ScheduledRepeatMode.DAILY, ScheduledRepeatMode.WEEKDAYS, ScheduledRepeatMode.CUSTOM)
        val labels = listOf(
            R.string.scheduled_task_repeat_once, R.string.scheduled_task_repeat_daily,
            R.string.scheduled_task_repeat_weekdays, R.string.scheduled_task_repeat_custom,
        )
        node("repeat.ONCE").performScrollTo()
        val places = order.zip(labels).map { (mode, label) ->
            val chip = node("repeat.$mode")
            chip.assert(hasText(text(label)))
            chip.getUnclippedBoundsInRoot().let { it.top.value to it.left.value }
        }
        // A flow row: later chips sit to the right on the same line or on a lower line.
        for (i in 1 until places.size) {
            val (top, left) = places[i]
            val (previousTop, previousLeft) = places[i - 1]
            assertTrue("chip $i after chip ${i - 1}", top > previousTop + 1f || (kotlin.math.abs(top - previousTop) <= 1f && left > previousLeft))
        }
        assertEquals(4, compose.onAllNodes(hasTestTagStartingWith("task.repeat.")).fetchSemanticsNodes().size)
    }

    private fun hasTestTagStartingWith(prefix: String) = SemanticsMatcher("test tag starts with $prefix") { node ->
        androidx.compose.ui.semantics.SemanticsProperties.TestTag in node.config &&
            node.config[androidx.compose.ui.semantics.SemanticsProperties.TestTag].startsWith(prefix)
    }

    @Test fun newTaskGatesSaveAndSubmitsOnceAfterPersistence() {
        val f = Fixture(); f.saveGate = CompletableDeferred(); f.show()
        node("save").assertIsNotEnabled()
        fill("label", "  Daily check  "); fill("prompt", "  Check the weather  ")
        tap("save")
        node("save").assertIsNotEnabled()
        compose.runOnIdle {
            assertEquals(1, f.saved.size); assertEquals(0, f.backs)
            val (task, fresh) = f.saved.single()
            assertTrue(fresh); assertEquals("Daily check", task.label); assertEquals("Check the weather", task.prompt)
            assertEquals(9, task.timeOfDayHour); assertEquals(ScheduledRepeatMode.DAILY, task.repeatMode)
            assertTrue(task.enabled); assertTrue(task.targetMode is ScheduledTargetMode.NewSession)
            f.saveGate!!.complete(Unit)
        }
        compose.waitUntil { f.backs == 1 }
    }

    @Test fun rerunChoosesExactMessageAndChangingSessionInvalidatesIt() {
        val f = Fixture(); f.show()
        tap("target.RERUN")
        node("message").assertIsNotEnabled(); node("save").assertIsNotEnabled(); node("prompt").assertDoesNotExist()
        tap("session"); node("option.first").performClick()
        tap("message"); node("option.message-first").performClick()
        node("save").assertIsEnabled()
        tap("session"); node("option.second").performClick()
        node("save").assertIsNotEnabled()
        tap("message"); node("option.message-second").performClick()
        tap("save")
        compose.runOnIdle { assertEquals(ScheduledTargetMode.RerunMessage("second", "message-second"), f.saved.single().first.targetMode) }
    }

    @Test fun compactTimeAndCustomWeekdaysReachTheSubmittedTask() {
        val f = Fixture(); f.show()
        node("time").performScrollTo()
        val fields = compose.onAllNodes(hasSetTextAction() and hasAnyAncestor(hasTestTag("task.time")), useUnmergedTree = true)
        fields[0].performTextReplacement("14")
        fields[1].performTextReplacement("37")
        tap("repeat.CUSTOM"); tap("day.2"); tap("day.1")
        fill("prompt", "Run"); tap("save")
        compose.runOnIdle {
            val task = f.saved.single().first
            assertEquals(14, task.timeOfDayHour); assertEquals(37, task.timeOfDayMinute)
            assertEquals(setOf(2, 1), task.customDays)
        }
    }

    @Test fun existingFormLoadsTimeRetainsMetadataAndClearsDatesAndModel() {
        val day = LocalDate.of(2026, 10, 21).atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val original = task().copy(startDateMs = day, endDateMs = day, modelBinding = TaskEditorDraft.binding("entry", model.entryId))
        val f = Fixture(original); f.show()
        compose.waitUntil { compose.onAllNodesWithTag("task.label").fetchSemanticsNodes().isNotEmpty() }
        node("label").assertTextContains("Saved")
        tap("start"); node("date.confirm").performClick()
        tap("clear.end"); tap("clear.model")
        tap("repeat.WEEKDAYS")
        tap("save")
        compose.runOnIdle {
            assertEquals(original.copy(repeatMode = ScheduledRepeatMode.WEEKDAYS, customDays = emptySet(), endDateMs = null, modelBinding = null), f.saved.single().first)
            assertFalse(f.saved.single().second)
        }
    }

    @Test fun runFeedbackDoesNotSaveAndOpensExactStartedChat() {
        val f = Fixture(); f.show(); fill("prompt", "Run it"); tap("run")
        compose.onNodeWithText(text(R.string.scheduled_task_run_now_starting)).assertExists()
        node("feedback.confirm").performClick()
        compose.runOnIdle { assertEquals(1, f.runs.size); assertTrue(f.saved.isEmpty()); assertEquals(0, f.backs) }
        compose.runOnIdle { f.feedback.value = ScheduledTasksViewModel.RunNowState("task", ScheduledTasksViewModel.RunStatus.STARTED, "exact-session") }
        node("feedback.confirm").performClick()
        compose.runOnIdle { assertEquals(listOf("exact-session"), f.opened) }
        compose.runOnIdle { f.feedback.value = ScheduledTasksViewModel.RunNowState("task", ScheduledTasksViewModel.RunStatus.FAILED) }
        compose.onNodeWithText(text(R.string.scheduled_task_run_now_failed)).assertExists()
        node("feedback.confirm").performClick()
        compose.runOnIdle { assertNull(f.feedback.value) }
    }

    @Test fun failedSaveKeepsDraftAndDeleteDispatchesStoredId() {
        val f = Fixture(task()); f.saveError = true; f.show()
        compose.waitUntil { compose.onAllNodesWithTag("task.save").fetchSemanticsNodes().isNotEmpty() }
        tap("save")
        compose.onNodeWithText(text(R.string.memory_save_error).replace("%1\$s", "Fixture write failure")).assertExists()
        compose.onNodeWithText(text(R.string.ok)).performClick()
        compose.runOnIdle { assertEquals(0, f.backs); assertTrue(f.saved.isEmpty()) }
        tap("delete")
        compose.runOnIdle { assertEquals(listOf("stored"), f.deleted); assertEquals(1, f.backs) }
    }

    @Test fun missingTaskReturnsAndLoadingDoesNotExposeAnEmptyEditor() {
        val f = Fixture(); f.id.value = "missing"; f.loadGate = CompletableDeferred(); f.show()
        node("label").assertDoesNotExist()
        compose.runOnIdle { assertEquals(0, f.backs); f.loadGate!!.complete(Unit) }
        compose.waitUntil { f.backs == 1 }
    }

    @Test fun nativeModelPickerPersistsGroupAndIndividualBindings() {
        val context = compose.activity
        val name = "scheduled-editor-" + UUID.randomUUID()
        val db = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(context, context.getSharedPreferences(name, 0), db.providerConfigDao(), false)
        val vendor = ProviderInstance("vendor", "Fixture vendor", ProviderType.openAI, ProviderCredential.apiKey)
        repo.addInstance(vendor)
        repo.addEntry(ModelEntry("vendor", LLMModel("model", "Fixture model", "fixture")))
        repo.addGroup(ModelGroup("fixture-group", "Fixture group", mutableListOf("vendor/model")))
        try {
            val f = Fixture(repository = repo); f.show(); fill("prompt", "Run")
            tap("model"); compose.onNodeWithText("Fixture group").performClick()
            tap("run"); node("feedback.confirm").performClick()
            compose.runOnIdle {
                assertEquals("fixture-group", JSONObject(f.runs.last().modelBinding!!).getString("groupId"))
                assertNull(f.runs.last().modelId)
            }
            tap("clear.model"); tap("model")
            // The Style search field: its placeholder is a separate Text; the editable node carries it as its description.
            compose.onNode(hasContentDescription(text(R.string.model_picker_search_placeholder)) and hasSetTextAction()).performTextInput("Fixture model")
            compose.onNode(hasText("Fixture model") and !hasSetTextAction()).performClick()
            tap("save")
            compose.runOnIdle {
                assertEquals("vendor/model", JSONObject(f.saved.single().first.modelBinding!!).getString("entryId"))
                assertEquals("model", f.saved.single().first.modelId)
            }
        } finally { db.close(); context.deleteSharedPreferences(name) }
    }
}
