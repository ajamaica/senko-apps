package com.usesenko.app.config

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UnavailableFieldTest {
    private val liveUpdates = object : ConfigField {
        override val path = "background.dynamicIsland"
        override val displayName = "Live Updates (dynamic island)"
        override val description = "Show agent progress in the Live Updates chip."
        override val valueSchema: ConfigSchema = ConfigSchema.Bool
        override val access = ConfigAccess.READWRITE
        override val risk = ConfigRisk.NORMAL
        override val revertable = true
        override fun read(): ConfigValue = ConfigValue.Bool(false)
        override fun write(value: ConfigValue) = Unit
    }

    @Test
    fun ordinaryFieldsHaveNoUnavailableReason() {
        assertNull(liveUpdates.unavailableReason)
    }

    @Test
    fun wrapperReportsItsReason() {
        assertEquals("needs Android 16", UnavailableField(liveUpdates, "needs Android 16").unavailableReason)
    }

    @Test
    fun wrapperKeepsTheDelegateDescription() {
        val wrapped = UnavailableField(liveUpdates, "unsupported")
        assertEquals(liveUpdates.path, wrapped.path)
        assertEquals(liveUpdates.displayName, wrapped.displayName)
        assertEquals(liveUpdates.description, wrapped.description)
        assertEquals(liveUpdates.access, wrapped.access)
        assertEquals(liveUpdates.risk, wrapped.risk)
        assertEquals(liveUpdates.revertable, wrapped.revertable)
        assertEquals("background", wrapped.scope)
    }

    @Test
    fun unavailableEnvelopeNamesTheFieldAndReason() {
        val envelope = ConfigBridge.unavailableErrorEnvelope("background.dynamicIsland", "needs Android 16")
        assertFalse(envelope.getBoolean("ok"))
        assertEquals("feature_unavailable", envelope.getString("error"))
        assertEquals("needs Android 16", envelope.getString("reason"))
        val message = envelope.getString("user_message")
        assertTrue(message, message.contains("background.dynamicIsland"))
        assertTrue(message, message.contains("needs Android 16"))
    }
}
