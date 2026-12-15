package com.usesenko.app.sandbox.offload

import com.usesenko.app.sandbox.offload.ShizukuOffloadHandler.Companion.SHIZUKU_BOOLEAN_FLAGS
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OffloadArgsTest {
    @Test fun negativeNumberIsAValue() {
        val a = OffloadArgs(listOf("report", "--lat", "19.43", "--lon", "-99.13"))
        assertEquals(-99.13, a.getDouble("lon")!!, 1e-9)
        assertFalse(a.hasFlag("lon"))
        assertEquals(listOf("report"), a.positional)
    }

    @Test fun negativeIntegerAndLeadingDotAreValues() {
        val a = OffloadArgs(listOf("--offset", "-5", "--x", "-.5"))
        assertEquals(-5, a.getInt("offset"))
        assertEquals(-0.5, a.getDouble("x")!!, 1e-9)
    }

    @Test fun realFlagsStillWork() {
        val a = OffloadArgs(listOf("--block", "--label", "Home", "-q"))
        assertTrue(a.hasFlag("block"))
        assertEquals("Home", a.get("label"))
        assertTrue(a.hasFlag("q"))
    }

    @Test fun dashWordIsStillAFlag() {
        val a = OffloadArgs(listOf("--title", "-x"))
        assertTrue(a.hasFlag("title"))
        assertTrue(a.hasFlag("x"))
    }

    @Test fun declaredBooleanFlagNeverConsumesANumber() {
        val a = OffloadArgs(listOf("--all-day", "-1"), booleanFlags = setOf("all-day"))
        assertTrue(a.hasFlag("all-day"))
    }

    @Test fun shizukuNumericFlagNotConsumedAsValue() {
        // Regression test for T30: --disabled -3 should parse as two flags,
        // not as disabled="-3" (which would consume the -3 as a value).
        val a = OffloadArgs(
            listOf("package", "list", "--disabled", "-3"),
            booleanFlags = SHIZUKU_BOOLEAN_FLAGS
        )
        assertTrue(a.hasFlag("disabled"))
        assertTrue(a.hasFlag("3"))
        assertEquals(listOf("package", "list"), a.positional)
    }

    @Test fun shizukuDataFlagIsNotBoolean() {
        // Regression test: activity start uses --data as a value flag,
        // not a boolean flag. Ensure it's not consumed as a boolean.
        val a = OffloadArgs(
            listOf("activity", "start", "--data", "content://x"),
            booleanFlags = SHIZUKU_BOOLEAN_FLAGS
        )
        assertEquals("content://x", a.get("data"))
        assertFalse(a.hasFlag("data"))
        assertEquals(listOf("activity", "start"), a.positional)
    }
}
