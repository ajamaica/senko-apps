package com.usesenko.app.ui.settings

import android.content.ActivityNotFoundException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The device-login dialog's verification page, opened on a phone that has no browser. */
class DeviceLoginDialogTest {
    @Test fun aVerificationPageWithNoBrowserToOpenItSaysSoInsteadOfCrashing() {
        var opened = 0
        assertTrue(openVerificationPage { opened++ })
        assertEquals(1, opened)
        assertFalse(openVerificationPage { throw ActivityNotFoundException("no browser") })
    }
}
