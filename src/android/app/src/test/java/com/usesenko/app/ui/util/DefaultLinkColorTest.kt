package com.usesenko.app.ui.util

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import org.junit.Assert.assertTrue
import org.junit.Test

class DefaultLinkColorTest {
    private fun contrast(a: Color, b: Color): Float {
        val (light, dark) = listOf(a.luminance(), b.luminance()).sortedDescending()
        return (light + 0.05f) / (dark + 0.05f)
    }

    /** The light and dark tool detail surfaces from `ChatColors`. */
    @Test fun readsOnBothThemes() {
        for (surface in listOf(Color(0xFFF7F3E9), Color(0xFFFFFCF6), Color(0xFF201E1A), Color(0xFF292620))) {
            assertTrue("$surface", contrast(DefaultLinkColor, surface) >= 3.5f)
        }
    }
}
