package com.usesenko.app.ui.settings.backup

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The unpacked package is not deleted under a restore that is still reading it: it goes when the restore ends. */
class RestoreFolderLeaseTest {
    @Test fun closingThePageDuringARestoreLeavesTheFolderUntilTheRestoreEnds() {
        val lease = RestoreFolderLease()
        lease.begin()
        assertFalse("not while it runs", lease.close())
        assertTrue("when it ends", lease.end())
    }

    @Test fun closingThePageWithoutARestoreDeletesAtOnce() {
        val lease = RestoreFolderLease()
        assertTrue(lease.close())
        lease.begin()
        assertTrue(lease.end())
    }

    @Test fun aRestoreThatEndsWithThePageOpenLeavesItToThePage() {
        val lease = RestoreFolderLease()
        lease.begin()
        assertFalse(lease.end())
    }

    @Test fun theModelUsesIt() {
        val model = File("src/main/java/com/usesenko/app/ui/settings/backup/BackupSettingsModel.kt").readText()
        assertTrue("lease.close()" in model && "lease.end()" in model && "lease.begin()" in model)
    }
}
