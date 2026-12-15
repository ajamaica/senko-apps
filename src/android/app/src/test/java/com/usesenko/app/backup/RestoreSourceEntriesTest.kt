package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The restore screen offers exactly two sources, Google Drive and a file, both through the system
 * document picker; the removed shared-folder and server sources stay gone. This reads the screen's
 * source and string files as text, relative to the app module (Gradle's working directory for unit tests).
 */
class RestoreSourceEntriesTest {
    private fun sourceText(relative: String): String {
        val file = File(relative)
        assertTrue("expected ${file.absolutePath} (run from the app module)", file.isFile)
        return file.readText()
    }

    private val screen by lazy { sourceText("src/main/java/com/usesenko/app/ui/settings/backup/BackupSettingsPage.kt") }

    /** From the RestoreEditor declaration to the next line starting with @Composable. */
    private val restoreEditor by lazy {
        val start = screen.indexOf("fun RestoreEditor(")
        assertTrue("RestoreEditor not found", start >= 0)
        val end = Regex("(?m)^@Composable").find(screen, start)?.range?.first ?: screen.length
        screen.substring(start, end)
    }

    private fun String.occurrences(of: String): Int = windowed(of.length) { it }.count { it == of }

    @Test fun twoSourcesDriveAndFile() {
        assertTrue(Regex("""RestoreSourceRow\(\s*Icons\.Outlined\.Cloud\s*,\s*"Google Drive"""").containsMatchIn(restoreEditor))
        assertTrue(Regex("""RestoreSourceRow\(\s*Icons\.Outlined\.Description\s*,\s*stringResource\(R\.string\.backup_history_file\)""").containsMatchIn(restoreEditor))
        assertEquals(2, restoreEditor.occurrences("RestoreSourceRow("))
        assertFalse(restoreEditor.contains("R.string.backup_choose_server"))
    }

    @Test fun bothSourcesOpenTheDocumentPicker() {
        assertEquals(2, restoreEditor.occurrences("{ picker.launch"))
        assertFalse(restoreEditor.contains("onChooseRestoreServer"))
    }

    @Test fun removedSourcesStayRemovedFromTheScreen() {
        for (gone in listOf("backup_choose_shared", "SharedFoldersDialog", "ServerRestoreDialog", "backup_server_empty")) {
            assertFalse(gone, screen.contains(gone))
        }
    }

    @Test fun removedSourceStringsStayRemoved() {
        for (folder in listOf("values", "values-zh", "values-es")) {
            val strings = sourceText("src/main/res/$folder/strings.xml")
            for (key in listOf("backup_choose_shared", "backup_shared_title", "backup_shared_empty")) {
                assertFalse("$folder declares $key", strings.contains("\"$key\""))
            }
        }
    }
}
