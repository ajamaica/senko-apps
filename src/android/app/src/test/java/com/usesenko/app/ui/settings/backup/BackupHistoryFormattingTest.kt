package com.usesenko.app.ui.settings.backup

import com.usesenko.app.backup.BackupHistory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** What a backup record's destination row and duration row read. */
class BackupHistoryFormattingTest {
    private fun outcome(kind: String?, path: String?) =
        BackupHistory.DestinationOutcome(name = "HomeLab", succeeded = true, kind = kind, path = path)

    @Test fun kindAndPathJoinWithTheKindUppercased() {
        assertEquals("SMB · /backups", destinationSubtitle(outcome("smb", "/backups")))
    }

    @Test fun kindAlone() {
        assertEquals("WEBDAV", destinationSubtitle(outcome("webdav", null)))
    }

    @Test fun pathAloneIsTheTrimmedPath() {
        assertEquals("/backups", destinationSubtitle(outcome(null, " /backups ")))
        assertEquals("backups", destinationSubtitle(outcome(null, "backups")))
    }

    @Test fun neitherIsNull() {
        assertNull(destinationSubtitle(outcome(null, null)))
    }

    @Test fun blankValuesCountAsAbsent() {
        assertNull(destinationSubtitle(outcome("  ", "\t")))
        assertEquals("SMB", destinationSubtitle(outcome(" smb ", " ")))
    }

    @Test fun oldRelativePathGainsItsLeadingSlash() {
        assertEquals("SMB · /backups", destinationSubtitle(outcome("smb", "backups")))
    }

    @Test fun contentUriIsNotGivenALeadingSlash() {
        val uri = "content://com.android.externalstorage.documents/tree/primary%3ABackups"
        assertEquals("DOCUMENT · $uri", destinationSubtitle(outcome("document", uri)))
    }

    @Test fun durationUnderAMinuteIsSeconds() {
        assertEquals("0s", durationText(0))
        assertEquals("59s", durationText(59_000))
        assertEquals("59s", durationText(59_999))
    }

    @Test fun durationFromAMinuteHasMinutesAndSeconds() {
        assertEquals("1m 0s", durationText(60_000))
        assertEquals("3m 53s", durationText(233_000))
    }

    @Test fun longRunsStayInMinutes() {
        assertEquals("125m 0s", durationText(7_500_000))
    }

    @Test fun negativeDurationFromAClockChangeClampsToZero() {
        assertEquals("0s", durationText(-1))
        assertEquals("0s", durationText(-90_000))
        assertEquals("0s", durationText(Long.MIN_VALUE))
    }
}
