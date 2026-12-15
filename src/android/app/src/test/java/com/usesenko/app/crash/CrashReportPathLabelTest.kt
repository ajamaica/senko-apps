package com.usesenko.app.crash

import com.usesenko.app.logging.LogPathRoots
import org.acra.ReportField
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A crash report file is a log file: the logcat the crash reporter collected and the stack trace get the same
 * path labels as every other line. Made-up values only.
 */
class CrashReportPathLabelTest {
    @Test fun theLogcatAndTheStackTraceOfACrashReportCarryLabelsNotHostPaths() {
        val before = LogPathRoots.connectedFolders
        try {
            LogPathRoots.sharedStorage = { listOf("/storage/emulated/0") }
            LogPathRoots.connectedFolders = { listOf("/storage/emulated/0/Made Up Taxes") }
            val fields = mapOf(
                ReportField.STACK_TRACE to "java.io.FileNotFoundException: /storage/emulated/0/Made Up Taxes/2025.xlsx (denied)\n\tat made.up.Reader.open(Reader.kt:12)",
                ReportField.LOGCAT to "01-01 00:00:00.000 I/Made(1): wrote /storage/emulated/0/Download/a.pdf\n01-01 00:00:00.001 W/Made(1): open /storage/emulated/0/Made Up Taxes/b.txt",
                ReportField.APP_VERSION_NAME to "0.0.0",
            )
            val report = CrashFileSender.reportText("2026-01-01_00-00-00", null) { fields[it].orEmpty() }
            assertEquals(emptyList<String>(), report.lines().filter { "/storage/emulated" in it || "Made Up Taxes" in it })
            assertTrue(report, report.contains("java.io.FileNotFoundException: <connected-folder>/2025.xlsx (denied)"))
            assertTrue(report, report.contains("\tat made.up.Reader.open(Reader.kt:12)"))
            assertTrue(report, report.contains("I/Made(1): wrote <shared-storage>/Download/a.pdf"))
            assertTrue(report, report.contains("W/Made(1): open <connected-folder>/b.txt"))
        } finally {
            LogPathRoots.connectedFolders = before
            LogPathRoots.sharedStorage = LogPathRoots.defaultSharedStorage
        }
    }

    @Test fun inTheCrashReportersOwnProcessTheSavedConnectedFoldersAreLabelledToo() {
        // Nothing sets the roots here, as nothing does in that process: the folder store's saved file is read.
        val files = java.nio.file.Files.createTempDirectory("made-up-files").toFile()
        try {
            java.io.File(files, "senko-config/mounted-folders.json").apply { parentFile!!.mkdirs() }.writeText(
                """[{"id":"a","name":"Taxes","sourceDisplayName":"Made Up Taxes","treeUri":"content://made.up/tree/a",""" +
                    """"resolvedHostPath":"/storage/emulated/0/Made Up Taxes"},""" +
                    """{"id":"b","name":"..","sourceDisplayName":"x","treeUri":"content://made.up/tree/b","resolvedHostPath":"/storage/emulated/0/Bad Name"},""" +
                    """{"id":"c","name":"Relative","sourceDisplayName":"x","treeUri":"content://made.up/tree/c","resolvedHostPath":"relative/path"}]""")
            val stack = "java.io.IOException: /storage/emulated/0/Made Up Taxes/2025.xlsx and /storage/emulated/0/Bad Name/x"
            val report = CrashFileSender.reportText("2026-01-01_00-00-00", files) { if (it == ReportField.STACK_TRACE) stack else "" }
            assertTrue(report, report.contains("java.io.IOException: <connected-folder>/2025.xlsx"))
            // An entry the store would not accept is not a root: shared storage's label covers it.
            assertTrue(report, report.contains("<shared-storage>/Bad Name/x"))
            // No store file, or one that does not read: no connected roots, and the report is still written.
            java.io.File(files, "senko-config/mounted-folders.json").writeText("not json")
            assertTrue(CrashFileSender.reportText("t", files) { if (it == ReportField.STACK_TRACE) stack else "" }.contains("<shared-storage>/Made Up Taxes/2025.xlsx"))
        } finally { files.deleteRecursively() }
    }
}
