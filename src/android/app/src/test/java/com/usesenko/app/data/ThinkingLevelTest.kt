package com.usesenko.app.data

import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ModelOverrides
import com.usesenko.app.data.model.ThinkingLevel
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Thinking levels read leniently: an unknown name never breaks a group or a model's overrides. */
class ThinkingLevelTest {
    // The provider store's settings.
    private val lenient = Json { ignoreUnknownKeys = true; encodeDefaults = true; coerceInputValues = true }

    @Test fun decodedTable() {
        val rows = mapOf(
            "MAX" to ThinkingLevel.MAX, "ULTRA" to ThinkingLevel.ULTRA, "HIGH" to ThinkingLevel.HIGH, "OFF" to ThinkingLevel.OFF,
            "SUPREME" to ThinkingLevel.XHIGH, "" to ThinkingLevel.XHIGH, "garbage-token" to ThinkingLevel.XHIGH,
        )
        for ((raw, expected) in rows) assertEquals(raw, expected, ThinkingLevel.decoded(raw))
    }

    @Test fun ranksFollowTheLevels() {
        assertEquals(
            mapOf(ThinkingLevel.OFF to 0, ThinkingLevel.XHIGH to 4, ThinkingLevel.MAX to 5, ThinkingLevel.ULTRA to 6),
            listOf(ThinkingLevel.OFF, ThinkingLevel.XHIGH, ThinkingLevel.MAX, ThinkingLevel.ULTRA).associateWith { it.rank },
        )
        assertEquals(ThinkingLevel.HIGH, minOf(ThinkingLevel.ULTRA, ThinkingLevel.HIGH, compareBy { it.rank }))
    }

    @Test fun anUnknownGroupDefaultBecomesNone() {
        val group = lenient.decodeFromString(ModelGroup.serializer(), """{"id":"g1","name":"G","memberEntryIds":[],"defaultThinkingLevel":"SUPREME"}""")
        assertNull(group.defaultThinkingLevel)
        assertEquals("G", group.name)
    }

    @Test fun anUnknownOverrideCapBecomesNone() {
        val overrides = lenient.decodeFromString(ModelOverrides.serializer(), """{"maxThinkingLevel":"SUPREME","displayName":"X"}""")
        assertNull(overrides.maxThinkingLevel)
        assertEquals("X", overrides.displayName)
    }

    @Test fun aKnownOverrideCapReads() {
        assertEquals(ThinkingLevel.MAX, lenient.decodeFromString(ModelOverrides.serializer(), """{"maxThinkingLevel":"MAX"}""").maxThinkingLevel)
    }
}
