package com.usesenko.app.backup

import com.usesenko.app.ui.settings.backup.BackupViewModel
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * A run counts as delivered everywhere (so the local package can go) only when it had at least one
 * destination and every one of them succeeded.
 */
class BackupLocalCleanupTest {
    private fun delivered(vararg destinations: Pair<String, Boolean>): Boolean = BackupViewModel.RunResult(
        totalBytes = 0, skippedFiles = 0,
        destinations = destinations.map { (name, ok) -> BackupHistory.DestinationOutcome(name, ok) },
    ).allDelivered

    @Test fun deliveryTable() {
        val rows = listOf(
            listOf("nas" to true) to true,
            listOf("nas" to true, "offsite" to true) to true,
            listOf("nas" to true, "offsite" to false) to false,
            listOf("nas" to false) to false,
            emptyList<Pair<String, Boolean>>() to false,
        )
        for ((destinations, expected) in rows) {
            assertEquals(destinations.toString(), expected, delivered(*destinations.toTypedArray()))
        }
    }
}
