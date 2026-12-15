package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import com.usesenko.app.sandbox.offload.ShizukuHelp

/**
 * The capability rows name literal `android-shizuku-cli` words, so they must
 * track the documented command groups. The paired command harness verifies
 * dispatch; `exec`, the raw shell passthrough, deliberately has no settings row.
 */
class ShizukuCapabilitiesTest {
    private fun acceptedSubcommands(): Set<String> = ShizukuHelp.pages.keys - "main"

    @Test fun everySubcommandExceptExecHasARow() {
        val accepted = acceptedSubcommands()
        assertTrue("exec" in accepted)
        assertEquals(accepted - "exec", ShizukuCapabilities.map { it.name }.toSet())
    }

    @Test fun rowsKeepTheirOrderAndAreUnique() {
        assertEquals(
            listOf(
                "package", "permission", "activity", "display", "settings", "user",
                "network", "input", "notification", "file", "device", "service",
            ),
            ShizukuCapabilities.map { it.name },
        )
    }

    @Test fun everyRowHasItsOwnDescription() {
        assertEquals(ShizukuCapabilities.size, ShizukuCapabilities.map { it.descriptionRes }.toSet().size)
    }
}
