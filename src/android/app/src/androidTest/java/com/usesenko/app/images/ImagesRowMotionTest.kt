package com.usesenko.app.images

import android.app.Application
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.R
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The Images library: a confirmation moves the rows below it at once; a removed image lets them slide up. */
class ImagesRowMotionTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-row-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)

    @After fun tearDown() { model.shutdown(); root.deleteRecursively() }

    private fun drain() = model.submit {}.get()

    private fun top(title: String) = rule.onNodeWithTag("images.project.$title").fetchSemanticsNode().positionInRoot.y

    private fun frame() {
        rule.mainClock.advanceTimeByFrame()
        rule.waitForIdle()
    }

    @Test fun aConfirmationMovesRowsAtOnceAndARemovalSlidesThem() {
        val titles = listOf("One", "Two", "Three")
        titles.forEach { drain(); model.create(it, 64, 64, "white"); drain(); model.library(); drain() }
        rule.setContent { SenkoTheme {
            CompositionLocalProvider(LocalReduceMotion provides false) { ImagesScreen(model, emptyList()) {} }
        } }
        drain(); rule.waitForIdle()
        val (first, second) = titles.sortedBy(::top)
        val target = top(first)
        val closed = top(second)
        rule.onAllNodesWithContentDescription(app.getString(R.string.images_more_actions)).onFirst().performClick()
        rule.waitForIdle()
        rule.mainClock.autoAdvance = false

        rule.onNodeWithText(app.getString(R.string.images_delete_action)).performClick()
        frame(); frame()
        val open = top(second)
        rule.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED + 32L)
        assertTrue("$open px did not clear the confirmation", open > closed + 1f)
        assertEquals("still moving a frame after the confirmation opened", top(second), open, 1f)

        // The worker is held, so the confirmation closes well before the image goes.
        val gate = CountDownLatch(1)
        model.submit { gate.await(10, TimeUnit.SECONDS) }
        rule.onNodeWithText(app.getString(R.string.images_confirm_delete)).performClick()
        frame(); frame()
        // Measured from the row above: a busy library sits a little lower as a whole.
        assertEquals("still moving a frame after the confirmation closed", closed - target, top(second) - top(first), 1f)
        gate.countDown(); drain(); rule.waitForIdle()
        frame(); frame()
        rule.onNodeWithTag("images.project.$first").assertDoesNotExist()
        assertTrue("${top(second)} px has already reached $target", top(second) > target + 1f)
        rule.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED + 32L)
        assertEquals(target, top(second), 1f)
    }
}
