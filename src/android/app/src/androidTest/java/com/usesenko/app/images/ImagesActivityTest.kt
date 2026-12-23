package com.usesenko.app.images

import android.app.Application
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesActivity
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import java.util.UUID

/**
 * An image asked for by itself (a chat-list row, a card, the agent's `open`) shows in its editor with no library around
 * it: closing it finishes the activity, back to where it was asked for. iOS twin: ImagesPresenterTests.
 */
class ImagesActivityTest {
    @get:Rule val rule = createEmptyComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private lateinit var model: ImagesModel
    private val made = mutableListOf<ImageProject>()

    @Before fun setUp() {
        instrumentation.runOnMainSync { model = ImagesModel.get(app) }
        closeOpen()
    }

    @After fun tearDown() {
        closeOpen()
        made.forEach { instrumentation.runOnMainSync { model.delete(it) }; flush() }
        instrumentation.runOnMainSync { model.error(null) }
    }

    private fun flush() { model.submit {}.get(); instrumentation.waitForIdleSync() }
    private fun closeOpen() { flush(); instrumentation.runOnMainSync { model.library() }; flush() }
    private fun saved(title: String): UUID {
        instrumentation.runOnMainSync { model.create(title, 32, 32) }; flush()
        val project = checkNotNull(model.state.value.project)
        made += project
        closeOpen()
        return project.id
    }
    private fun exists(tag: String) = rule.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
    private fun waitForEditor(id: UUID) = rule.waitUntil(30_000) {
        assertFalse("the library never shows", exists("images.library.add"))
        model.state.value.project?.id == id && !model.state.value.busy && exists("images.editor.done")
    }
    private fun waitUntilFinished(scenario: ActivityScenario<ImagesActivity>) {
        // Through the rule: it owns the recomposition clock, so a plain sleep would never let the screen react.
        runCatching { rule.waitUntil(10_000) { scenario.state == Lifecycle.State.DESTROYED } }
        assertEquals("closing leaves the activity", Lifecycle.State.DESTROYED, scenario.state)
    }

    @Test fun closingAnImageOpenedFromAChatRowLeavesTheActivity() {
        val id = saved("Row")
        ActivityScenario.launch<ImagesActivity>(ImagesActivity.intent(app, id)).use { scenario ->
            waitForEditor(id)
            rule.onNodeWithTag("images.editor.done").performClick()
            waitUntilFinished(scenario)
            flush()
            assertNull(model.state.value.project)
        }
    }

    /** A card and the agent's `open` open the image in the shared model first; a rotation keeps the rule. */
    @Test fun closingAnImageOpenedFromACardLeavesTheActivityAfterARotationToo() {
        val id = saved("Card")
        model.submit { model.openForAgent(id) }.get()
        ActivityScenario.launch<ImagesActivity>(ImagesActivity.intent(app)).use { scenario ->
            waitForEditor(id)
            scenario.recreate()
            waitForEditor(id)
            rule.onNodeWithTag("images.editor.done").performClick()
            waitUntilFinished(scenario)
        }
    }

    /** The other image closes first, which must not read as this one closing. */
    @Test fun aRowOpensItsImageWhileAnotherOneIsOpen() {
        val first = saved("First")
        val second = saved("Second")
        model.submit { model.openForAgent(first) }.get()
        ActivityScenario.launch<ImagesActivity>(ImagesActivity.intent(app, second)).use { scenario ->
            waitForEditor(second)
            assertEquals(Lifecycle.State.RESUMED, scenario.state)
            rule.onNodeWithTag("images.editor.done").performClick()
            waitUntilFinished(scenario)
        }
    }

    /** An image that can't open says so, and dismissing that leaves too. */
    @Test fun aMissingImageShowsItsErrorAndLeaves() {
        ActivityScenario.launch<ImagesActivity>(ImagesActivity.intent(app, UUID.randomUUID())).use { scenario ->
            rule.waitUntil(30_000) { exists("images.error.dismiss") }
            assertFalse("no library behind the error", exists("images.library.add"))
            rule.onNodeWithTag("images.error.dismiss").performClick()
            waitUntilFinished(scenario)
        }
    }
}
