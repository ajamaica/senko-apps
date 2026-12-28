package com.usesenko.app.ui.theme

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.SnapSpec
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.tween
import androidx.compose.ui.geometry.Offset
import com.usesenko.app.ui.chat.ManualFrameClock
import com.usesenko.app.ui.components.SenkoCheckDraw
import com.usesenko.app.ui.components.SenkoGlyphLayer
import com.usesenko.app.ui.components.SenkoGlyphSwapStyle
import com.usesenko.app.ui.components.SenkoRollDirection
import com.usesenko.app.ui.components.chevronDegrees
import com.usesenko.app.ui.components.checkDraw
import com.usesenko.app.ui.components.layers
import com.usesenko.app.ui.components.roll
import com.usesenko.app.ui.components.segmentedPill
import com.usesenko.app.ui.components.startsConfirmation
import com.usesenko.app.ui.components.senkoCheckPoints
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The values behind the micro-animation patterns, one section per pattern. */
class SenkoMicroMotionTest {
    // Press

    @Test
    fun pressAtRestIsUntouched() {
        for (dims in listOf(true, false)) {
            for (reduceMotion in listOf(true, false)) {
                assertEquals(
                    "dims $dims, reduceMotion $reduceMotion",
                    SenkoPressValues(scale = 1f, alpha = 1f),
                    SenkoMotion.press(pressed = false, dims = dims, reduceMotion = reduceMotion),
                )
            }
        }
    }

    @Test
    fun pressShrinksAndDims() {
        assertEquals(
            SenkoPressValues(scale = 0.975f, alpha = 0.85f),
            SenkoMotion.press(pressed = true, dims = true, reduceMotion = false),
        )
    }

    @Test
    fun pressWithoutDimmingOnlyShrinks() {
        assertEquals(
            SenkoPressValues(scale = 0.975f, alpha = 1f),
            SenkoMotion.press(pressed = true, dims = false, reduceMotion = false),
        )
    }

    @Test
    fun pressUnderReduceMotionKeepsOnlyTheDimming() {
        assertEquals(
            SenkoPressValues(scale = 1f, alpha = 0.85f),
            SenkoMotion.press(pressed = true, dims = true, reduceMotion = true),
        )
        assertEquals(
            SenkoPressValues(scale = 1f, alpha = 1f),
            SenkoMotion.press(pressed = true, dims = false, reduceMotion = true),
        )
    }

    @Test
    fun quickSpecSnapsUnderReduceMotion() {
        assertTrue(SenkoMotion.spec<Float>(SenkoMotion.QUICK, reduceMotion = true) is SnapSpec<Float>)
    }

    // Glyph swap

    private val shown = SenkoGlyphLayer(alpha = 1f, scale = 1f, degrees = 0f)

    @Test
    fun toggleOff() {
        assertEquals(
            shown to SenkoGlyphLayer(alpha = 0f, scale = 0.6f, degrees = 0f),
            SenkoGlyphSwapStyle.Toggle.layers(on = false, reduceMotion = false),
        )
    }

    @Test
    fun toggleOn() {
        assertEquals(
            SenkoGlyphLayer(alpha = 0f, scale = 1f, degrees = 0f) to shown,
            SenkoGlyphSwapStyle.Toggle.layers(on = true, reduceMotion = false),
        )
    }

    @Test
    fun replaceOff() {
        assertEquals(
            shown to SenkoGlyphLayer(alpha = 0f, scale = 0.5f, degrees = 0f),
            SenkoGlyphSwapStyle.Replace.layers(on = false, reduceMotion = false),
        )
    }

    @Test
    fun replaceOn() {
        assertEquals(
            SenkoGlyphLayer(alpha = 0f, scale = 0.5f, degrees = 90f) to shown,
            SenkoGlyphSwapStyle.Replace.layers(on = true, reduceMotion = false),
        )
    }

    @Test
    fun glyphSwapUnderReduceMotionOnlyChangesAlpha() {
        val hidden = SenkoGlyphLayer(alpha = 0f, scale = 1f, degrees = 0f)
        for (style in SenkoGlyphSwapStyle.entries) {
            assertEquals("$style off", shown to hidden, style.layers(on = false, reduceMotion = true))
            assertEquals("$style on", hidden to shown, style.layers(on = true, reduceMotion = true))
        }
    }

    @Test
    fun glyphSwapHasNoMemoryOfTheLastTap() {
        for (style in SenkoGlyphSwapStyle.entries) {
            val resting = style.layers(on = false, reduceMotion = false)
            style.layers(on = true, reduceMotion = false)
            assertEquals("$style", resting, style.layers(on = false, reduceMotion = false))
        }
    }

    // Drawn check

    @Test
    fun checkDrawsOverStandardAfterAQuickDelay() {
        assertEquals(SenkoCheckDraw(duration = 220, delay = 120), SenkoMotion.checkDraw(isOn = true, reduceMotion = false))
    }

    @Test
    fun checkLeavesQuicklyWithoutDelay() {
        assertEquals(SenkoCheckDraw(duration = 120, delay = 0), SenkoMotion.checkDraw(isOn = false, reduceMotion = false))
    }

    @Test
    fun checkDoesNotDrawUnderReduceMotion() {
        for (isOn in listOf(true, false)) {
            assertEquals("isOn $isOn", SenkoCheckDraw(duration = 0, delay = 0), SenkoMotion.checkDraw(isOn, reduceMotion = true))
        }
    }

    @Test
    fun checkPointsAreFractionsInsideTheUnitSquare() {
        val points = senkoCheckPoints()
        assertEquals(listOf(Offset(0.21f, 0.52f), Offset(0.40f, 0.71f), Offset(0.79f, 0.31f)), points)
        for (point in points) {
            assertTrue("$point", point.x in 0f..1f && point.y in 0f..1f)
        }
    }

    // Confirm in place

    @Test
    fun aConfirmationIsIgnoredWhileOneIsShowing() {
        assertTrue("nothing showing", startsConfirmation(showingUntil = null, now = 100L))
        assertFalse("one is showing", startsConfirmation(showingUntil = 101L, now = 100L))
        assertTrue("its time is up", startsConfirmation(showingUntil = 99L, now = 100L))
        assertTrue("its time is just up", startsConfirmation(showingUntil = 100L, now = 100L))
    }

    // Rolling count

    @Test
    fun countRollsUpWhenItGrows() {
        assertEquals(SenkoRollDirection.Up, SenkoMotion.roll(2, 3))
        assertEquals(SenkoRollDirection.Up, SenkoMotion.roll(9, 10))
        assertEquals(SenkoRollDirection.Up, SenkoMotion.roll(Int.MAX_VALUE - 1, Int.MAX_VALUE))
    }

    @Test
    fun countRollsDownWhenItShrinks() {
        assertEquals(SenkoRollDirection.Down, SenkoMotion.roll(3, 2))
        assertEquals(SenkoRollDirection.Down, SenkoMotion.roll(100, 99))
        assertEquals(SenkoRollDirection.Down, SenkoMotion.roll(0, -1))
    }

    @Test
    fun anUnchangedCountDoesNotRoll() {
        assertEquals(SenkoRollDirection.None, SenkoMotion.roll(5, 5))
    }

    // Reveal

    @Test
    fun aRevealClosesFasterThanItOpens() {
        assertEquals(SenkoMotion.STANDARD, SenkoMotion.exitOf(SenkoMotion.EMPHASIZED))
    }

    @Test
    fun chevronTurnsAQuarterToPointDown() {
        assertEquals(0f, SenkoMotion.chevronDegrees(open = false), 0f)
        assertEquals(90f, SenkoMotion.chevronDegrees(open = true), 0f)
    }

    // Staggered entrance

    @Test
    fun entranceDelaysStepByOrderAndStopAtTheSixthItem() {
        assertEquals(0, SenkoMotion.staggerDelay(0))
        assertEquals(45, SenkoMotion.staggerDelay(1))
        assertEquals(225, SenkoMotion.staggerDelay(5))
        assertEquals(225, SenkoMotion.staggerDelay(6))
        assertEquals(225, SenkoMotion.staggerDelay(40))
        assertEquals(0, SenkoMotion.staggerDelay(-3))
    }

    // Loops

    @Test
    fun loopsAreBuiltFromTheTokens() {
        assertEquals(infiniteRepeatable(tween<Float>(SenkoMotion.LOOP_CYCLE, easing = LinearEasing)), SenkoMotion.cycleLoop())
        assertEquals(infiniteRepeatable(tween<Float>(SenkoMotion.LOOP_PASS, easing = LinearEasing)), SenkoMotion.passLoop())
        assertEquals(
            infiniteRepeatable(tween<Float>(SenkoMotion.LOOP_PULSE, easing = SenkoMotion.Ease), RepeatMode.Reverse),
            SenkoMotion.pulseLoop(),
        )
        assertEquals(
            infiniteRepeatable(tween<Float>(SenkoMotion.ENTRANCE, 2 * SenkoMotion.QUICK, SenkoMotion.Ease), RepeatMode.Reverse),
            SenkoMotion.waveLoop(2),
        )
        assertEquals(SenkoMotion.waveLoop(0), SenkoMotion.waveLoop(-3))
        assertEquals(tween<Float>(SenkoMotion.LOOP_PASS, easing = LinearEasing), SenkoMotion.pass())
    }

    // Selection slides

    @Test
    fun segmentedPillSitsInsideItsSegment() {
        assertEquals(2f to 96f, segmentedPill(0f, 3, 300f, 2f))
        assertEquals(202f to 96f, segmentedPill(2f, 3, 300f, 2f))
        assertEquals(52f to 96f, segmentedPill(0.5f, 2, 200f, 2f))
    }

    // Settle

    /**
     * A hard flick would carry the surface past its stop, so the settle starts no faster than would cover the
     * distance left in the projection time. A gentler release keeps its speed.
     */
    @Test
    fun aHardFlickIsHeldToTheSpeedThatDoesNotPassTheStop() {
        assertEquals(400f, SenkoSettle.startVelocity(400f, 200f), 0f)
        assertEquals(1000f, SenkoSettle.startVelocity(1000f, 200f), 0.001f)
        assertEquals(1000f, SenkoSettle.startVelocity(4000f, 200f), 0.001f)
        assertEquals(100f, SenkoSettle.startVelocity(4000f, 20f), 0.001f)
        assertEquals(-1000f, SenkoSettle.startVelocity(-4000f, -200f), 0.001f)
    }

    /** Moving away from the target is not what passes it: that speed is kept. */
    @Test
    fun aReleaseMovingAwayFromItsTargetKeepsItsSpeed() {
        assertEquals(-4000f, SenkoSettle.startVelocity(-4000f, 200f), 0f)
        assertEquals(4000f, SenkoSettle.startVelocity(4000f, -200f), 0f)
    }

    @Test
    fun aSettleStartSpeedThatIsNotANumberCountsAsStill() {
        assertEquals(0f, SenkoSettle.startVelocity(Float.NaN, 200f), 0f)
        assertEquals(0f, SenkoSettle.startVelocity(Float.POSITIVE_INFINITY, 200f), 0f)
        assertEquals(0f, SenkoSettle.startVelocity(500f, 0f), 0f)
    }

    /**
     * The settle spring's own equation, stepped: started at the limit it passes its stop by under 1 % of the travel,
     * which is what it does from rest.
     */
    @Test
    fun theSettleSpringAtTheLimitDoesNotVisiblyPassItsStop() {
        val omega = 2 * Math.PI / SenkoMotion.SETTLE_RESPONSE
        fun passes(relative: Double): Double {
            var left = 1.0
            var speed = -relative
            var furthest = 0.0
            val step = 0.0001
            repeat(20_000) {
                speed += (-omega * omega * left - 2 * SenkoMotion.SETTLE_DAMPING * omega * speed) * step
                left += speed * step
                furthest = minOf(furthest, left)
            }
            return -furthest
        }
        val limit = SenkoSettle.startVelocity(Float.MAX_VALUE, 1f).toDouble()
        assertEquals(1.0 / SenkoSettle.PROJECTION_TIME, limit, 0.001)
        assertTrue(passes(limit) < 0.01)
        assertTrue("what a hard flick did before", passes(30.0) > 0.1)
    }

    @Test
    fun aSlowReleaseRestsAtTheNearestStop() {
        assertEquals(0f, SenkoSettle.target(100f, 0f, listOf(0f, 300f)), 0f)
    }

    @Test
    fun aFlickCarriesToTheStopItIsHeadingFor() {
        assertEquals(300f, SenkoSettle.target(100f, 400f, listOf(0f, 300f)), 0f)
    }

    @Test
    fun aTieGoesToTheLowerStopInAnyOrder() {
        assertEquals(0f, SenkoSettle.target(150f, 0f, listOf(0f, 300f)), 0f)
        assertEquals(0f, SenkoSettle.target(150f, 0f, listOf(300f, 0f, 300f, 0f)), 0f)
    }

    @Test
    fun withNoStopsTheSurfaceStaysWhereItIs() {
        assertEquals(50f, SenkoSettle.target(50f, 0f, emptyList()), 0f)
        assertEquals(50f, SenkoSettle.target(50f, 900f, emptyList()), 0f)
    }

    @Test
    fun theOnlyStopAlwaysWins() {
        assertEquals(70f, SenkoSettle.target(50f, 900f, listOf(70f)), 0f)
    }

    @Test
    fun aVelocityThatIsNotANumberCountsAsStill() {
        for (velocity in listOf(Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY)) {
            assertEquals(300f, SenkoSettle.target(200f, velocity, listOf(0f, 300f)), 0f)
            assertEquals(0f, SenkoSettle.target(50f, velocity, listOf(0f, 300f)), 0f)
        }
    }

    @Test
    fun aDragPastAnEndIsResisted() {
        assertEquals(-3f, SenkoSettle.resisted(-10f, 0f, 300f), 0.001f)
        assertEquals(303f, SenkoSettle.resisted(310f, 0f, 300f), 0.001f)
        assertEquals(120f, SenkoSettle.resisted(120f, 0f, 300f), 0f)
    }

    @Test
    fun aResistedDragTakesItsEndsInEitherOrder() {
        for (position in listOf(-10f, 5f, 310f)) {
            assertEquals(SenkoSettle.resisted(position, 0f, 300f), SenkoSettle.resisted(position, 300f, 0f), 0f)
        }
    }

    /** A surface caught past an end goes on from where it is drawn: the finger's place that is drawn there. */
    @Test
    fun aDrawnPlacePastAnEndGivesBackTheFingersPlace() {
        for (finger in listOf(-10f, 0f, 120f, 300f, 310f)) {
            val drawn = SenkoSettle.resisted(finger, 0f, 300f)
            assertEquals(finger, SenkoSettle.unresisted(drawn, 0f, 300f), 0.001f)
            assertEquals(finger, SenkoSettle.unresisted(drawn, 300f, 0f), 0.001f)
        }
        assertEquals(-10f, SenkoSettle.unresisted(-3f, 0f, 300f), 0.001f)
        assertEquals(120f, SenkoSettle.unresisted(120f, 0f, 300f), 0f)
    }

    @Test
    fun reducedMotionLandsASettleWithoutWaitingForAFrame() = runTest {
        val value = Animatable(100f)
        // No frame clock here, so anything that animated would fail.
        value.senkoSettleTo(target = 300f, velocity = 500f, reduceMotion = true)
        assertEquals(300f, value.value, 0f)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun aSettleSpringsToTheTargetFromTheReleaseVelocity() = runTest {
        val clock = ManualFrameClock()
        val value = Animatable(100f)
        val settling = launch(clock) { value.senkoSettleTo(target = 300f, velocity = 500f, reduceMotion = false) }
        runCurrent()
        var frames = 0
        var early = 0f
        while (settling.isActive && frames < 300) {
            clock.frame(frames * 16_000_000L)
            runCurrent()
            if (frames == 1) early = value.value
            frames++
        }
        assertTrue("moves over several frames, was $early", early > 100f && early < 300f)
        assertTrue(settling.isCompleted)
        assertEquals(300f, value.value, 0f)
    }

    /** Every frame of a settle to [target] let go at [velocity]. */
    @OptIn(ExperimentalCoroutinesApi::class)
    private fun TestScope.settle(from: Float, target: Float, velocity: Float): List<Float> {
        val clock = ManualFrameClock()
        val value = Animatable(from)
        val settling = launch(clock) { value.senkoSettleTo(target, velocity, reduceMotion = false) }
        runCurrent()
        val drawn = mutableListOf<Float>()
        while (settling.isActive && drawn.size < 300) {
            clock.frame(drawn.size * 16_000_000L)
            runCurrent()
            drawn += value.value
        }
        assertEquals(target, value.value, 0f)
        return drawn
    }

    /** Let go past its stop and still moving away, the surface comes back from there and goes no further. */
    @Test
    fun aSettleDropsASpeedThatLeadsAwayFromItsStop() = runTest {
        val above = settle(from = 330f, target = 300f, velocity = 6000f)
        assertTrue("went on to ${above.max()}", above.max() <= 330f)
        val below = settle(from = -30f, target = 0f, velocity = -6000f)
        assertTrue("went on to ${below.min()}", below.min() >= -30f)
    }

    /** Let go exactly on its stop, the surface stays there however fast the finger was. */
    @Test
    fun aSettleThatIsAlreadyAtItsStopStaysThere() = runTest {
        for (velocity in listOf(6000f, -6000f)) {
            assertTrue(settle(from = 300f, target = 300f, velocity = velocity).all { it == 300f })
        }
    }
}
