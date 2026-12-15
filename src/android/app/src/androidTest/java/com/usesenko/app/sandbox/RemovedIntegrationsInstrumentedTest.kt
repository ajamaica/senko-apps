package com.usesenko.app.sandbox

import android.content.pm.PackageManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RemovedIntegrationsInstrumentedTest {
    @Test fun installedAppRequestsNoHealthPermissions() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val permissions = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
            .requestedPermissions.orEmpty()
        assertFalse(permissions.any { it.startsWith("android.permission.health.") })
    }

    @Test fun installedAppDeclaresNoAccessibilityService() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val services = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_SERVICES)
            .services.orEmpty()
        assertFalse(services.any { it.permission == "android.permission.BIND_ACCESSIBILITY_SERVICE" })
    }

    @Test fun accessibilityCommandIsNotRegistered() {
        assertFalse(NativeOffloadServer.isRegistered("android-a11y-cli"))
    }

    @Test fun healthCommandIsNotRegistered() {
        assertFalse(NativeOffloadServer.isRegistered("android-health"))
    }
}
