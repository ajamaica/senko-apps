package com.usesenko.app.offload

import com.usesenko.app.offload.ShizukuManager.State
import org.junit.Assert.assertEquals
import org.junit.Test

class ShizukuBackendStateTest {
    private fun state(binder: Boolean, permission: Boolean, apk: Boolean) =
        ShizukuBackend.decideState(binderAlive = binder, permissionGranted = permission, managerApkInstalled = apk)

    @Test
    fun fullDecisionTable() {
        val table = listOf(
            Triple(true, true, true) to State.READY,
            Triple(true, true, false) to State.READY,
            Triple(true, false, true) to State.NEED_PERMISSION,
            Triple(true, false, false) to State.NEED_PERMISSION,
            Triple(false, true, true) to State.NOT_RUNNING,
            Triple(false, true, false) to State.NOT_INSTALLED,
            Triple(false, false, true) to State.NOT_RUNNING,
            Triple(false, false, false) to State.NOT_INSTALLED,
        )
        table.forEach { (inputs, expected) ->
            val (binder, permission, apk) = inputs
            assertEquals("binder=$binder permission=$permission apk=$apk", expected, state(binder, permission, apk))
        }
    }

    @Test
    fun liveBinderIgnoresTheApkFlag() {
        for (permission in listOf(true, false)) {
            assertEquals(state(true, permission, apk = true), state(true, permission, apk = false))
        }
    }
}
