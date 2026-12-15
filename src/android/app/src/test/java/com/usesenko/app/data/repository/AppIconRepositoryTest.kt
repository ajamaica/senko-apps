package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.AppIconRepository.Variant
import org.junit.Assert.*
import org.junit.Test

class AppIconRepositoryTest {
    @Test fun savedIdentifiersAndUnknownValuesRetainCompatibility() {
        for (variant in Variant.entries) assertEquals(variant, Variant.fromId(variant.id))
        assertEquals(Variant.Auto, Variant.fromId(null))
        assertEquals(Variant.Auto, Variant.fromId("removed"))
        assertEquals("com.usesenko.app.MainActivityIconLight", Variant.ClassicLight.aliasClass)
        assertEquals("com.usesenko.app.MainActivityIconDark", Variant.ClassicDark.aliasClass)
        assertEquals("com.usesenko.app.MainActivityIconAuto", Variant.Auto.aliasClass)
        assertEquals("com.usesenko.app.MainActivityIconSenko", Variant.Senko.aliasClass)
    }
    @Test fun enablePrecedesEveryDisableAndPersistenceIsLast() {
        val events = mutableListOf<String>()
        val result = AppIconRepository.apply(
            target = Variant.Senko, current = Variant.Auto,
            setEnabled = { variant, enabled -> events += "${variant.id}:$enabled" },
            persist = { events += "persist:${it.id}" },
            onSuccess = { events += "success" }, onFailure = { fail(it.message) })
        assertTrue(result)
        assertEquals(listOf("senko:true", "auto:false", "classic_light:false", "classic_dark:false", "persist:senko", "success"), events)
    }
    @Test fun partialFailureIsReportedWithoutRollbackOrPreferenceWrite() {
        val events = mutableListOf<String>()
        val failure = IllegalStateException("fixture")
        val result = AppIconRepository.apply(
            target = Variant.ClassicLight, current = Variant.Auto,
            setEnabled = { variant, enabled ->
                events += "${variant.id}:$enabled"
                if (!enabled) throw failure
            },
            persist = { fail("persist on failure") }, onSuccess = { fail("success") },
            onFailure = { assertSame(failure, it); events += "failed" })
        assertFalse(result)
        assertEquals(listOf("classic_light:true", "auto:false", "failed"), events)
    }
    @Test fun currentTargetDoesNotTouchPlatformOrStore() {
        assertFalse(AppIconRepository.apply(
            target = Variant.ClassicDark, current = Variant.ClassicDark,
            setEnabled = { _, _ -> fail("platform") }, persist = { fail("persist") },
            onSuccess = { fail("success") }, onFailure = { fail("failure") }))
    }
}
