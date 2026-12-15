package com.usesenko.app.ui.direction

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.AnchoredDraggableState
import androidx.compose.foundation.gestures.DraggableAnchors
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.anchoredDraggable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * Pins down what Compose already mirrors in RTL, so Task 6 converts only what it must:
 * placement (offset, Row, Box alignment) mirrors; coordinates (pointer positions, drag amounts,
 * positionInParent) and Canvas drawing stay physical; anchoredDraggable reverses itself, draggable does not.
 */
class DirectionPremisesTest {
    @get:Rule val rule = createComposeRule()

    private fun host(direction: LayoutDirection, content: @Composable () -> Unit) {
        rule.setContent {
            CompositionLocalProvider(LocalLayoutDirection provides direction, LocalDensity provides Density(1f)) {
                Box(Modifier.size(200.dp).testTag("host")) { content() }
            }
        }
        rule.waitForIdle()
    }

    @Test fun offsetLambdaMirrorsInRtl() {
        var x = Float.NaN
        host(LayoutDirection.Rtl) {
            Box(Modifier.offset { IntOffset(10, 0) }.size(20.dp).onGloballyPositioned { x = it.positionInRoot().x })
        }
        assertEquals(170f, x, 0.5f)
    }

    @Test fun offsetInsideAFillingKeepLtrIslandIsPhysical() {
        var x = Float.NaN
        host(LayoutDirection.Rtl) {
            KeepLtr {
                Box(Modifier.fillMaxSize()) {
                    Box(Modifier.offset { IntOffset(10, 0) }.size(20.dp).onGloballyPositioned { x = it.positionInRoot().x })
                }
            }
        }
        assertEquals(10f, x, 0.5f)
    }

    @Test fun readingDirectionRestoresTheAppDirectionInsideAnIsland() {
        var island: LayoutDirection? = null
        var restored: LayoutDirection? = null
        var nested: LayoutDirection? = null
        host(LayoutDirection.Rtl) {
            KeepLtr {
                island = LocalLayoutDirection.current
                ReadingDirection { restored = LocalLayoutDirection.current }
                KeepLtr { ReadingDirection { nested = LocalLayoutDirection.current } }
            }
        }
        assertEquals(LayoutDirection.Ltr, island)
        assertEquals(LayoutDirection.Rtl, restored)
        assertEquals(LayoutDirection.Rtl, nested)
    }

    @Test fun readingDirectionOutsideIslandsIsANoOp() {
        var seen: LayoutDirection? = null
        host(LayoutDirection.Rtl) { ReadingDirection { seen = LocalLayoutDirection.current } }
        assertEquals(LayoutDirection.Rtl, seen)
    }

    @Test fun keepLtrIslandRootIsStillPlacedByItsMirroredParent() {
        var x = Float.NaN
        host(LayoutDirection.Rtl) {
            KeepLtr { Box(Modifier.size(20.dp).onGloballyPositioned { x = it.positionInRoot().x }) }
        }
        // The island changes its subtree only: an island root smaller than its parent sits on the RTL start (right) edge.
        assertEquals(180f, x, 0.5f)
    }

    @Test fun absoluteOffsetStillStartsFromTheRtlStartEdge() {
        var x = Float.NaN
        host(LayoutDirection.Rtl) {
            Box(Modifier.absoluteOffset { IntOffset(10, 0) }.size(20.dp).onGloballyPositioned { x = it.positionInRoot().x })
        }
        // Box puts the child on its start (right) edge, then the absolute offset moves it physically right.
        assertEquals(190f, x, 0.5f)
    }

    @Test fun physicalPositionIgnoresTheRtlStartEdge() {
        var at = Offset.Unspecified
        host(LayoutDirection.Rtl) {
            Box(Modifier.physicalPosition { IntOffset(30, 5) }.size(20.dp).onGloballyPositioned { at = it.positionInRoot() })
        }
        assertEquals(Offset(30f, 5f), at)
    }

    @Test fun physicalPositionGetsTheContentSize() {
        var at = Offset.Unspecified
        host(LayoutDirection.Rtl) {
            // Centre a 20-wide box on x = 100.
            Box(Modifier.physicalPosition { size -> IntOffset(100 - size.width / 2, 0) }.size(20.dp).onGloballyPositioned { at = it.positionInRoot() })
        }
        assertEquals(90f, at.x, 0.5f)
    }

    @Test fun positionInParentIsPhysical() {
        var first = Float.NaN
        host(LayoutDirection.Rtl) {
            Row(Modifier.size(200.dp)) { Box(Modifier.size(20.dp).onGloballyPositioned { first = it.positionInParent().x }); Box(Modifier.size(20.dp)) }
        }
        // The first child sits on the right in RTL, and its position reads back in physical pixels.
        assertEquals(180f, first, 0.5f)
    }

    @Test fun tapPositionIsPhysical() {
        var tapped = Offset.Unspecified
        host(LayoutDirection.Rtl) {
            Box(Modifier.size(200.dp).testTag("pad").pointerInput(Unit) { detectTapGestures { tapped = it } })
        }
        rule.onNodeWithTag("pad").performTouchInput { click(Offset(30f, 10f)) }
        rule.waitForIdle()
        assertEquals(30f, tapped.x, 0.5f)
    }

    @Test fun horizontalDragAmountIsPhysical() {
        var total = 0f
        host(LayoutDirection.Rtl) {
            Box(Modifier.size(200.dp).testTag("pad").pointerInput(Unit) { detectHorizontalDragGestures { _, amount -> total += amount } })
        }
        rule.onNodeWithTag("pad").performTouchInput { swipe(Offset(40f, 100f), Offset(160f, 100f)) }
        rule.waitForIdle()
        assertTrue("dragging physically right must report a positive amount, got $total", total > 50f)
    }

    @Test fun draggableDoesNotReverseInRtl() {
        var total = 0f
        host(LayoutDirection.Rtl) {
            Box(Modifier.size(200.dp).testTag("pad").draggable(rememberDraggableState { total += it }, Orientation.Horizontal))
        }
        rule.onNodeWithTag("pad").performTouchInput { swipe(Offset(40f, 100f), Offset(160f, 100f)) }
        rule.waitForIdle()
        assertTrue("draggable reports physical deltas, got $total", total > 50f)
    }

    @Test fun anchoredDraggableReversesInRtl() {
        lateinit var state: AnchoredDraggableState<Boolean>
        host(LayoutDirection.Rtl) {
            state = remember { AnchoredDraggableState(false) }
            SideEffect { state.updateAnchors(DraggableAnchors { false at 0f; true at -100f }) }
            Box(Modifier.size(200.dp).testTag("pad").anchoredDraggable(state, Orientation.Horizontal))
        }
        // Physically right in RTL = toward the end (left is the end edge) reversed: offset goes negative.
        rule.onNodeWithTag("pad").performTouchInput { swipe(Offset(20f, 100f), Offset(180f, 100f)) }
        rule.waitForIdle()
        assertEquals(true, state.settledValue)
    }

    @Test fun canvasDrawingIsPhysical() {
        host(LayoutDirection.Rtl) {
            Canvas(Modifier.size(200.dp).testTag("canvas")) { drawRect(Color.Red, Offset.Zero, Size(20f, 200f)) }
        }
        val pixels = rule.onNodeWithTag("canvas").captureToImage().toPixelMap()
        assertEquals(Color.Red, pixels[5, 100])
        assertTrue(pixels[195, 100] != Color.Red)
    }

    @Test fun mirrorInRtlFlipsCanvasDrawing() {
        host(LayoutDirection.Rtl) {
            Canvas(Modifier.size(200.dp).mirrorInRtl().testTag("canvas")) { drawRect(Color.Red, Offset.Zero, Size(20f, 200f)) }
        }
        val pixels = rule.onNodeWithTag("canvas").captureToImage().toPixelMap()
        assertEquals(Color.Red, pixels[195, 100])
        assertTrue(pixels[5, 100] != Color.Red)
    }

    @Test fun autoMirroredHomeArrowFlipsInRtl() {
        rule.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f)) {
                Row {
                    for (direction in listOf(LayoutDirection.Ltr, LayoutDirection.Rtl)) {
                        CompositionLocalProvider(LocalLayoutDirection provides direction) {
                            // Black ink on white: the capture's background is opaque, so ink is told apart by colour.
                            Icon(painterResource(R.drawable.home_arrow), null, Modifier.size(48.dp).background(Color.White).testTag("arrow.$direction"), tint = Color.Black)
                        }
                    }
                }
            }
        }
        fun ink(direction: LayoutDirection): Set<Pair<Int, Int>> {
            val pixels = rule.onNodeWithTag("arrow.$direction").captureToImage().toPixelMap()
            return (0 until pixels.width).flatMap { x -> (0 until pixels.height).filter { y -> pixels[x, y].let { it.alpha > 0.5f && it.red < 0.5f } }.map { x to it } }.toSet()
        }
        fun Set<Pair<Int, Int>>.flipped() = map { (x, y) -> 47 - x to y }.toSet()
        val ltr = ink(LayoutDirection.Ltr)
        val rtl = ink(LayoutDirection.Rtl)
        assertTrue(ltr.isNotEmpty())
        // The head is on the right in LTR, so the drawing is not symmetric and the flip comparison means something.
        assertTrue(ltr != ltr.flipped())
        // Antialiasing can differ by a pixel at the edges: require near-total overlap with the mirror image.
        val overlap = rtl.intersect(ltr.flipped()).size.toFloat() / ltr.size
        assertTrue("RTL arrow should be the LTR arrow mirrored (overlap $overlap)", overlap > 0.9f)
    }

    @Test fun inReadingDirectionMirrorsOnlyTheBlock() {
        host(LayoutDirection.Rtl) {
            Canvas(Modifier.size(200.dp).testTag("canvas")) {
                drawRect(Color.Blue, Offset.Zero, Size(20f, 200f))
                inReadingDirection { drawRect(Color.Red, Offset.Zero, Size(20f, 200f)) }
            }
        }
        val pixels = rule.onNodeWithTag("canvas").captureToImage().toPixelMap()
        assertEquals(Color.Blue, pixels[5, 100])
        assertEquals(Color.Red, pixels[195, 100])
    }

    @Test fun mirrorInRtlLeavesLtrAlone() {
        host(LayoutDirection.Ltr) {
            Canvas(Modifier.size(200.dp).mirrorInRtl().testTag("canvas")) { drawRect(Color.Red, Offset.Zero, Size(20f, 200f)) }
        }
        val pixels = rule.onNodeWithTag("canvas").captureToImage().toPixelMap()
        assertEquals(Color.Red, pixels[5, 100])
    }
}
