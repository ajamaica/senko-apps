package com.usesenko.app.ui.browser

import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.lifecycle.lifecycleScope
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import java.text.NumberFormat
import kotlinx.coroutines.launch
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** The number in the browser's open-tabs square. */
class BrowserTabCountTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private lateinit var pool: BrowserTabPool

    @Before fun open() {
        instrumentation.runOnMainSync {
            pool = BrowserTabPool(context).apply { setSession(java.util.UUID.randomUUID().toString()); ensureTabForUI() }
        }
    }

    @After fun close() {
        instrumentation.runOnMainSync { pool.releaseAllTabs() }
    }

    private fun button() = ui.onNodeWithTag("browser.tabs", useUnmergedTree = true)

    private fun picture() = button().captureToImage().asAndroidBitmap()

    /** The pixels around the 18 dp square, with one more for its anti-aliased edge. */
    private fun around(image: android.graphics.Bitmap): List<Int> {
        val half = 9f * ui.density.density + 1f
        return (0 until image.width).flatMap { x ->
            (0 until image.height).filter { y ->
                kotlin.math.abs(x + 0.5f - image.width / 2f) > half || kotlin.math.abs(y + 0.5f - image.height / 2f) > half
            }.map { y -> image.getPixel(x, y) }
        }
    }

    private fun drawn(node: SemanticsNode): List<String> = node.children.flatMap { child ->
        child.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } + drawn(child)
    }

    private fun checkName(count: Int) {
        val node = button().fetchSemanticsNode()
        assertEquals(listOf(context.getString(R.string.browser_open_tabs, count)), node.config.getOrNull(SemanticsProperties.ContentDescription))
        ui.onAllNodesWithText(count.toString()).assertCountEquals(0)
        assertEquals("the number the square shows", listOf(NumberFormat.getIntegerInstance(context.resources.configuration.locales[0]).format(count)), drawn(node))
    }

    @Test fun tabCountRollsInsideItsSquare() {
        ui.mainClock.autoAdvance = false
        ui.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalReduceMotion provides false) { BrowserSheet(pool, onDismiss = {}) }
            }
        }
        repeat(4) { ui.mainClock.advanceTimeByFrame() }
        ui.mainClock.advanceTimeBy(SenkoMotion.STANDARD.toLong() * 4)
        checkName(1)
        val before = picture()
        ui.runOnUiThread { ui.activity.lifecycleScope.launch { pool.newTabFromUI() } }
        instrumentation.waitForIdleSync()
        assertEquals(2, pool.tabs.value.size)
        val steps = mutableListOf<android.graphics.Bitmap>()
        var elapsed = 0L
        while (elapsed <= SenkoMotion.STANDARD) {
            ui.mainClock.advanceTimeBy(32L)
            elapsed += 32L
            steps += picture()
        }
        ui.mainClock.advanceTimeBy(SenkoMotion.STANDARD.toLong())
        val after = picture()
        checkName(2)
        assertTrue("the number changed", !after.sameAs(before))
        assertTrue("the number rolls", steps.any { !it.sameAs(before) && !it.sameAs(after) })
        val resting = around(before)
        steps.forEachIndexed { step, image ->
            val outside = around(image).zip(resting).count { (now, then) -> now != then }
            assertEquals("pixels changed outside the square at step $step", 0, outside)
        }
    }
}
