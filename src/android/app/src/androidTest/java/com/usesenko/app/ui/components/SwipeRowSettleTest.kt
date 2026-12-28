package com.usesenko.app.ui.components

import androidx.compose.animation.core.TargetBasedAnimation
import androidx.compose.animation.core.VectorConverter
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.TouchInjectionScope
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeEntry
import com.usesenko.app.code.core.CodeFileTreeState
import com.usesenko.app.code.ui.FileRow
import com.usesenko.app.ui.sessions.HistorySwipeRow
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * The swipe rows follow the finger, resist past their ends and settle without passing the stop they come to rest at.
 * Offsets here are in dp in reading direction: positive toward the end edge.
 */
class SwipeRowSettleTest {
    @get:Rule val rule = createComposeRule()

    private var direction by mutableStateOf(LayoutDirection.Ltr)
    private var round by mutableIntStateOf(0)
    private var pinned by mutableStateOf(false)
    private var home = 0f
    private val density get() = rule.density.density
    private val towardEnd get() = if (direction == LayoutDirection.Rtl) -1f else 1f

    private fun show(reduceMotion: Boolean = false, content: @Composable () -> Unit) {
        rule.setContent {
            SenkoTheme {
                CompositionLocalProvider(LocalLayoutDirection provides direction, LocalReduceMotion provides reduceMotion) {
                    Box(Modifier.width(360.dp).height(64.dp).testTag("host")) { key(round) { content() } }
                }
            }
        }
        fresh(LayoutDirection.Ltr)
    }

    /** A new row at rest, laid out in [layout], with the clock stopped. */
    private fun fresh(layout: LayoutDirection) {
        rule.mainClock.autoAdvance = true
        rule.runOnUiThread { direction = layout; round++ }
        rule.waitForIdle()
        rule.mainClock.autoAdvance = false
        home = left()
    }

    private fun left() = rule.onNodeWithTag(ROW).fetchSemanticsNode().positionInRoot.x

    private fun offset(): Float = (left() - home) * towardEnd / density

    private fun touch(block: TouchInjectionScope.() -> Unit) = rule.onNodeWithTag("host").performTouchInput(block)

    /**
     * [dp] in [moves] that are not quite the same, as a finger's never are: Compose passes over a move that leaves the
     * finger at the same place on a row that has just moved as far.
     */
    private fun TouchInjectionScope.travel(dp: Float, moves: Int, millis: Long) = repeat(moves) {
        val uneven = if (moves % 2 == 1 && it == moves - 1) 1f else if (it % 2 == 0) 1.1f else 0.9f
        moveBy(Offset(dp * uneven * towardEnd * density / moves, 0f), delayMillis = millis)
    }

    /** [dp] at 6,000 dp a second, let go without a pause. */
    private fun hardFlick(dp: Float) = touch {
        down(center)
        travel(dp, moves = (abs(dp) / FLICK_STEP).toInt(), millis = FLICK_MILLIS)
        up()
    }

    /** [dp] in short slow moves, held still before it is let go, so only the place decides. */
    private fun slowDrag(dp: Float) = touch {
        down(center)
        travel(dp, moves = 20, millis = 16)
        advanceEventTime(200)
        up()
    }

    /** The row's offset on every frame until the settle is long over. */
    private fun settling(): List<Float> = List((SenkoMotion.SETTLE_RESPONSE * 4_000 / 16).toInt()) {
        rule.mainClock.advanceTimeByFrame()
        offset()
    }

    @Composable private fun historyRow() = HistorySwipeRow(true, pinned, onPin = {}, onMore = {}, onDelete = {}, onSelect = {}) { row() }

    @Composable private fun actionsRow() =
        SwipeRowActions(listOf(SwipeRowAction("Delete", Icons.Outlined.Delete, Color.Red, Color.White) {})) { row() }

    @Composable private fun row() = Box(Modifier.fillMaxWidth().height(64.dp).testTag(ROW)) { Text("Item") }

    @Composable private fun codeRow() = FileRow(
        CodeFileTreeState.Row(CodeEntry("a.kt", dir = false, ignored = false), depth = 0), expanded = false, active = false, onTap = {}, onAction = {})

    private fun bothWays(check: (String) -> Unit) = listOf(LayoutDirection.Ltr, LayoutDirection.Rtl).forEach { fresh(it); check("$it") }

    // History

    @Test fun historyRowHardFlickNeverPassesItsStop() {
        show { historyRow() }
        bothWays { way ->
            hardFlick(-96f)
            val opening = settling()
            assertTrue("$way passed the last action: ${opening.min()}", opening.min() >= -HISTORY_END - 1f)
            assertEquals(way, -HISTORY_END, opening.last(), 1f)
        }
        bothWays { way ->
            hardFlick(72f)
            val opening = settling()
            assertTrue("$way passed Pin: ${opening.max()}", opening.max() <= HISTORY_START + 1f)
            assertEquals(way, HISTORY_START, opening.last(), 1f)
        }
    }

    /** Let go past the last action, the row comes back from there: the flick does not carry it further out. */
    @Test fun historyRowFlickedPastItsEndGoesNoFurther() {
        show { historyRow() }
        bothWays { way ->
            touch { down(center); travel(-240f, moves = 10, millis = FLICK_MILLIS) }
            rule.mainClock.advanceTimeByFrame()
            val released = offset()
            assertTrue("$way the row resists past its end: $released", released < -HISTORY_END - 5f && released > -200f)
            touch { up() }
            val back = settling()
            assertTrue("$way went on to ${back.min()} from $released", back.min() >= released - 1f)
            assertEquals(way, -HISTORY_END, back.last(), 1f)
        }
    }

    @Test fun historyRowCaughtWhileSettlingDoesNotJump() {
        show { historyRow() }
        bothWays { way ->
            slowDrag(-100f)
            repeat(3) { rule.mainClock.advanceTimeByFrame() }
            touch { down(center) }
            val caught = offset()
            assertTrue("$way still settling at $caught", caught > -HISTORY_END + 2f && caught < -92f)
            touch { travel(20f, moves = 1, millis = 0) }
            rule.mainClock.advanceTimeByFrame()
            val followed = offset()
            assertTrue("$way jumped from $caught to $followed", followed >= caught - 1f && followed <= caught + 21f)
            repeat(5) { rule.mainClock.advanceTimeByFrame() }
            assertEquals("$way the settle has stopped", followed, offset(), 0.5f)
            touch { travel(15f, moves = 1, millis = 16) }
            rule.mainClock.advanceTimeByFrame()
            assertEquals("$way follows the finger", followed + 15f, offset(), 1f)
            touch { advanceEventTime(200); up() }
            assertEquals(way, -HISTORY_END, settling().last(), 1f)
        }
    }

    /** The settle passes closed by a pixel or so: the actions of the other side stay away all the same. */
    @Test fun historyRowNeverShowsItsOtherSideAsItCloses() {
        show { historyRow() }
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val pin = context.getString(R.string.sessionlist_pin)
        val delete = context.getString(R.string.scheduled_task_menu_delete)
        fun closing(way: String, other: String) {
            repeat((SenkoMotion.SETTLE_RESPONSE * 4_000 / 16).toInt()) {
                rule.mainClock.advanceTimeByFrame()
                assertEquals("$way $other on frame $it at ${offset()}", 0, rule.onAllNodesWithText(other).fetchSemanticsNodes().size)
            }
            assertEquals(way, 0f, offset(), 0.5f)
            listOf(pin, delete).forEach { rule.onNodeWithText(it).assertDoesNotExist() }
        }
        bothWays { way ->
            hardFlick(-72f); settling()
            assertEquals(way, -HISTORY_END, offset(), 1f)
            hardFlick(72f); closing("$way flicked,", other = pin)
            hardFlick(48f); settling()
            assertEquals(way, HISTORY_START, offset(), 1f)
            hardFlick(-48f); closing("$way flicked,", other = delete)
            slowDrag(-30f); closing("$way let go,", other = pin)
            slowDrag(30f); closing("$way let go,", other = delete)
        }
    }

    @Test fun historyRowClosesWhenItsDragIsCancelled() {
        show { historyRow() }
        touch { down(center); travel(-120f, moves = 5, millis = 16) }
        rule.mainClock.advanceTimeByFrame()
        assertTrue(offset() < -90f)
        touch { cancel() }
        assertEquals(0f, settling().last(), 0.5f)
    }

    @Test fun historyRowClosesWhenItIsPinnedUnderAFinger() {
        show { historyRow() }
        touch { down(center); travel(-120f, moves = 5, millis = 16) }
        rule.mainClock.advanceTimeByFrame()
        rule.runOnUiThread { pinned = true }
        assertEquals(0f, settling().last(), 0.5f)
        touch { travel(-30f, moves = 3, millis = 16) }
        assertEquals("the drag is over", 0f, settling().last(), 0.5f)
        touch { up() }
    }

    @Test fun underReduceMotionHistoryRowLandsAtOnce() {
        show(reduceMotion = true) { historyRow() }
        slowDrag(-100f)
        rule.mainClock.advanceTimeByFrame()
        assertEquals(-HISTORY_END, offset(), 1f)
    }

    /** A quick pull that stops before it lifts is not a flick: the place decides, and it is short of half an action. */
    @Test fun historyRowPulledFastThenHeldGoesByItsPlace() {
        show { historyRow() }
        bothWays { way ->
            touch { down(center); travel(-36f, moves = 3, millis = 2); advanceEventTime(200); up() }
            assertEquals(way, 0f, settling().last(), 0.5f)
        }
    }

    /** Two moves are enough: the touch itself counts as where the finger started. */
    @Test fun historyRowOpensOnAVeryShortFlick() {
        show { historyRow() }
        bothWays { way ->
            touch { down(center); travel(-36f, moves = 2, millis = 8); up() }
            assertEquals(way, -HISTORY_END, settling().last(), 1f)
        }
    }

    /** Moves that arrive together in one event count one by one. */
    @OptIn(ExperimentalTestApi::class)
    @Test fun historyRowOpensOnAFlickThatArrivesInOneEvent() {
        show { historyRow() }
        touch {
            down(center)
            updatePointerBy(0, Offset(-36f * density, 0f))
            moveWithHistory(listOf(-8L, -4L), listOf(center - Offset(12f * density, 0f), center - Offset(24f * density, 0f)), delayMillis = 12)
            up()
        }
        assertEquals(-HISTORY_END, settling().last(), 1f)
    }

    /** A second finger takes over when the first one lifts, and a quick drag it then holds still is not a flick either. */
    @Test fun historyRowIsHandedToASecondFinger() {
        show { historyRow() }
        touch {
            down(0, center)
            repeat(2) { moveBy(0, Offset(-(if (it % 2 == 0) 11f else 9f) * density, 0f), delayMillis = 4) }
            down(1, center + Offset(0f, 10f * density))
            up(0)
        }
        rule.mainClock.advanceTimeByFrame()
        val handed = offset()
        touch { repeat(4) { moveBy(1, Offset(-(if (it % 2 == 0) 6f else 4f) * density, 0f), delayMillis = 4) } }
        rule.mainClock.advanceTimeByFrame()
        assertEquals("the second finger moves it", handed - 20f, offset(), 1f)
        assertTrue("short of half an action: ${offset()}", offset() > -HISTORY_START / 2)
        touch { advanceEventTime(200); up(1) }
        assertEquals(0f, settling().last(), 0.5f)
    }

    // SwipeRowActions

    @Test fun swipeRowActionsHardFlickStaysInsideItsAnchors() {
        show { actionsRow() }
        bothWays { way ->
            hardFlick(-48f)
            val opening = settling()
            assertTrue("$way passed the actions: ${opening.min()}", opening.min() >= -ACTIONS_END - 1f)
            assertEquals(way, -ACTIONS_END, opening.last(), 1f)
            hardFlick(48f)
            val closing = settling()
            assertTrue("$way passed closed: ${closing.max()}", closing.max() <= 1f)
            assertEquals(way, 0f, closing.last(), 1f)
        }
    }

    /** Let go standing still, the row is on every frame where the shared spring is. */
    @Test fun swipeRowActionsSettleOnTheSharedSpring() {
        show { actionsRow() }
        slowDrag(-70f)
        val released = offset()
        val moving = settling().dropWhile { abs(it - released) < 0.1f }
        val spring = TargetBasedAnimation(SenkoMotion.settle(), Float.VectorConverter, released, -ACTIONS_END)
        for (frame in 0 until 15) {
            assertEquals("frame $frame of $moving", spring.getValueFromNanos((frame + 1) * 16_000_000L), moving[frame], 1f)
        }
        assertEquals(-ACTIONS_END, moving.last(), 1f)
    }

    @Test fun underReduceMotionSwipeRowActionsLandAtOnce() {
        show(reduceMotion = true) { actionsRow() }
        slowDrag(-70f)
        // The library's fling takes a frame to start.
        repeat(2) { rule.mainClock.advanceTimeByFrame() }
        assertEquals(-ACTIONS_END, offset(), 1f)
    }

    // Code file row

    /** The actions' width: where a row left open rests. */
    private fun codeOpen(): Float { slowDrag(-300f); return settling().last() }

    @Test fun codeRowHardFlickNeverPassesItsStop() {
        show { codeRow() }
        bothWays { way ->
            val open = codeOpen()
            assertTrue("$way opens: $open", open < -200f)
            fresh(direction)
            hardFlick(-168f)
            val opening = settling()
            assertTrue("$way passed the actions: ${opening.min()} of $open", opening.min() >= open - 1.5f)
            assertEquals(way, open, opening.last(), 1f)
            fresh(direction)
            // Short of half, it comes back however fast it was let go.
            hardFlick(-96f)
            val closing = settling()
            assertTrue("$way went on to ${closing.min()}", closing.min() >= -97f)
            assertEquals(way, 0f, closing.last(), 1f)
        }
    }

    @Test fun codeRowResistsPastItsActionsAndPastClosed() {
        show { codeRow() }
        bothWays { way ->
            val open = codeOpen()
            fresh(direction)
            touch { down(center); travel(open - 60f, moves = 20, millis = 16) }
            rule.mainClock.advanceTimeByFrame()
            val pulled = offset()
            assertTrue("$way past the actions: $pulled of $open", pulled < open - 10f && pulled > open - 60 * SenkoMotion.DRAG_RESISTANCE - 1f)
            touch { cancel() }
            fresh(direction)
            touch { down(center); travel(60f, moves = 5, millis = 16) }
            rule.mainClock.advanceTimeByFrame()
            val pushed = offset()
            assertTrue("$way past closed: $pushed", pushed > 10f && pushed < 60 * SenkoMotion.DRAG_RESISTANCE + 1f)
            touch { cancel() }
            assertEquals(way, 0f, settling().last(), 0.5f)
        }
    }

    @Test fun codeRowCaughtWhileSettlingDoesNotJump() {
        show { codeRow() }
        slowDrag(-140f)
        repeat(3) { rule.mainClock.advanceTimeByFrame() }
        touch { down(center) }
        val caught = offset()
        assertTrue("still settling at $caught", caught < -132f && caught > -200f)
        touch { travel(20f, moves = 1, millis = 0) }
        rule.mainClock.advanceTimeByFrame()
        val followed = offset()
        assertTrue("jumped from $caught to $followed", followed >= caught - 1f && followed <= caught + 21f)
        repeat(5) { rule.mainClock.advanceTimeByFrame() }
        assertEquals("the settle has stopped", followed, offset(), 0.5f)
        touch { up() }
    }

    @Test fun underReduceMotionCodeRowLandsAtOnce() {
        show(reduceMotion = true) { codeRow() }
        val open = codeOpen()
        fresh(LayoutDirection.Ltr)
        slowDrag(-150f)
        rule.mainClock.advanceTimeByFrame()
        assertEquals(open, offset(), 1f)
    }

    private companion object {
        const val ROW = "code.files.row.a.kt"
        /** Pin's width, and More's and Delete's together. */
        const val HISTORY_START = 76f
        const val HISTORY_END = 152f
        const val ACTIONS_END = 88f
        /** 24 dp every 4 ms is 6,000 dp a second. */
        const val FLICK_STEP = 24f
        const val FLICK_MILLIS = 4L
    }
}
