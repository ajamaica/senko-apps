package com.usesenko.app.ui.settings.backup

import com.usesenko.app.backup.BackupImporter
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The restore result names the environment variables a backup added (never their values), ten at most. Made-up names. */
class BackupAddedNamesTest {
    private val more = { list: String, count: Int -> "$list +$count" }

    @Test fun upToTenNamesAreListedAndTheRestCounted() {
        assertEquals("GH_TOKEN, OPENAI_API_KEY", BackupReportLines.names(listOf("GH_TOKEN", "OPENAI_API_KEY"), ", ", more))
        val twelve = (1..12).map { "MADE_UP_${it}_TOKEN" }
        assertEquals(twelve.take(10).joinToString(", ") + " +2", BackupReportLines.names(twelve, ", ", more))
    }

    @Test fun theReportCarriesTheAddedNames() {
        val report = BackupImporter.CategoryReport("environment_variables")
        report.addedNames += "GH_TOKEN"
        assertEquals(listOf("GH_TOKEN"), report.addedNames)
    }

    @Test fun theLineIsInEveryLanguage() {
        val res = File("src/main/res")
        val folders = res.listFiles()!!.filter { File(it, "strings.xml").isFile && File(it, "strings.xml").readText().contains("name=\"backup_report_unreadable\"") }
        assertTrue(folders.size >= 23)
        for (folder in folders) {
            val line = File(folder, "strings.xml").readLines().singleOrNull { "name=\"backup_report_env_vars_added\"" in it }
            assertTrue(folder.name, line != null && "%1\$s" in line && "%2" !in line)
        }
    }
}
