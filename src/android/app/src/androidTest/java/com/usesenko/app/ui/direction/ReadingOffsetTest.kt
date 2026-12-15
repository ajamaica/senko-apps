package com.usesenko.app.ui.direction

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class ReadingOffsetTest {
    @get:Rule val rule = createComposeRule()

    /** Returns (baseline x, offset x) of two children rendered in one composition. */
    private fun childXs(direction: LayoutDirection): Pair<Float, Float> {
        var base = Float.NaN
        var moved = Float.NaN
        rule.setContent {
            CompositionLocalProvider(
                LocalLayoutDirection provides direction,
                LocalDensity provides Density(1f),
            ) {
                Column {
                    Box(Modifier.size(200.dp)) {
                        Box(Modifier.size(20.dp).onGloballyPositioned { base = it.positionInRoot().x })
                    }
                    Box(Modifier.size(200.dp)) {
                        Box(
                            Modifier
                                .readingOffset(10.dp)
                                .size(20.dp)
                                .onGloballyPositioned { moved = it.positionInRoot().x },
                        )
                    }
                }
            }
        }
        rule.waitForIdle()
        return base to moved
    }

    @Test
    fun ltrMovesPlusTen() {
        val (base, moved) = childXs(LayoutDirection.Ltr)
        assertEquals(10f, moved - base, 0.5f)
    }

    @Test
    fun rtlMovesMinusTen() {
        val (base, moved) = childXs(LayoutDirection.Rtl)
        assertEquals(-10f, moved - base, 0.5f)
    }
}
