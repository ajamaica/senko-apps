package com.usesenko.app.sandbox.offload

import android.os.Build
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The API 26 side of [OsCompat.oCloexec]. On the JVM the android.jar stubs report SDK_INT 0, so this runs the
 * fallback branch (the one API 26 takes, where OsConstants.O_CLOEXEC doesn't exist). The API 27+ branch reads
 * the platform constant, which the stubs don't carry: the instrumented senko-docs tests cover it on a device.
 */
class OsCompatCloexecTest {
    @Test fun linuxValueIsOctal02000000() {
        assertEquals("2000000".toInt(8), OsCompat.LINUX_O_CLOEXEC)
        assertEquals(1 shl 19, OsCompat.LINUX_O_CLOEXEC)
    }

    @Test fun belowApi27UsesTheLinuxValue() {
        assertEquals(0, Build.VERSION.SDK_INT)
        assertEquals(OsCompat.LINUX_O_CLOEXEC, OsCompat.oCloexec)
    }
}
