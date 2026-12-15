package com.usesenko.app.ui.chat.blocks

import androidx.compose.runtime.Composable
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class RichBlockRegistryTest {
    private object Probe : RichBlockRenderer {
        override val language = "probe"
        override val maxBytes = 8
        @Composable override fun Render(body: String): Boolean = true
    }

    private lateinit var saved: List<RichBlockRenderer>
    @Before fun setUp() { saved = RichBlockRegistry.renderers.toList(); RichBlockRegistry.renderers += Probe }
    @After fun tearDown() { RichBlockRegistry.renderers.clear(); RichBlockRegistry.renderers += saved }

    @Test fun mapIsRegistered() { assertSame(MapBlockRenderer, RichBlockRegistry.renderer("map")) }

    @Test fun oldHealthBlocksFallBackToCode() { assertNull(RichBlockRegistry.renderer("health")) }

    @Test fun documentIsRegistered() {
        assertSame(com.usesenko.app.ui.chat.blocks.document.DocumentBlockRenderer, RichBlockRegistry.renderer("document"))
    }

    @Test fun lookupIsCaseInsensitive() {
        assertSame(Probe, RichBlockRegistry.renderer("PROBE"))
        assertSame(MapBlockRenderer, RichBlockRegistry.renderer("Map"))
    }

    @Test fun unknownOrMissingLanguage() {
        assertNull(RichBlockRegistry.renderer("kotlin"))
        assertNull(RichBlockRegistry.renderer(null))
        assertNull(RichBlockRegistry.renderer(""))
    }

    @Test fun rejectsOversizeBody() {
        assertTrue(RichBlockRegistry.accepts(Probe, "12345678"))
        assertFalse(RichBlockRegistry.accepts(Probe, "123456789"))
        assertFalse(RichBlockRegistry.accepts(Probe, "ééééé")) // 10 UTF-8 bytes
    }
}
