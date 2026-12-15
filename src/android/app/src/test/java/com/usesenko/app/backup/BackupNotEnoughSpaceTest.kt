package com.usesenko.app.backup

import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Running out of room says so, in the user's language, instead of a size limit nobody set. Made-up data. */
class BackupNotEnoughSpaceTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun aFullDiskIsItsOwnFailure() {
        try {
            BackupRestoreLimits.ensureSpace(tmp.root, 10, free = { 5 }); fail()
        } catch (error: BackupRestoreLimits.NotEnoughSpaceException) { }
        val zip = tmp.newFile().apply {
            ZipOutputStream(outputStream()).use { it.putNextEntry(ZipEntry("a")); it.write(ByteArray(2000)); it.closeEntry() }
        }
        try {
            BackupZipReader.extract(zip, tmp.newFolder(), null, maxEntries = 10, maxBytes = 1000); fail()
        } catch (error: BackupRestoreLimits.NotEnoughSpaceException) { }
    }

    @Test fun theFailureIsShownInTheUsersWords() {
        assertEquals("made-up words", BackupImporter.failureText(BackupRestoreLimits.NotEnoughSpaceException(), "made-up words"))
        assertEquals("other", BackupImporter.failureText(BackupException("other"), "made-up words"))
    }

    @Test fun theTextIsInEveryLanguage() {
        val folders = File("src/main/res").listFiles()!!.filter { File(it, "strings.xml").isFile && File(it, "strings.xml").readText().contains("name=\"backup_report_unreadable\"") }
        assertTrue(folders.size >= 23)
        for (folder in folders) assertTrue(folder.name, File(folder, "strings.xml").readText().contains("name=\"backup_error_not_enough_space\""))
    }
}
