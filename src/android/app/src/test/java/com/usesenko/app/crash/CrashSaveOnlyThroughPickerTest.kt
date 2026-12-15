package com.usesenko.app.crash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.File

/**
 * A crash report is saved only where the user picks, through the system's save picker: the crash dialog has no way
 * left to write it straight to the shared Downloads folder, where other apps can read it.
 */
class CrashSaveOnlyThroughPickerTest {
    @Test fun theDispatchHasNoDownloadsWrite() {
        val names = CrashReportDispatch::class.java.declaredMethods.map { it.name }.toSet()
        assertFalse(names.any { it.startsWith("saveToDownloads") || it == "save" })
        val source = File("src/main/java/com/usesenko/app/crash/recovery/CrashReportDispatch.kt").readText()
        assertFalse(source.contains("MediaStore"))
        assertFalse(source.contains("DIRECTORY_DOWNLOADS"))
    }

    @Test fun theDialogIsShownOnlyFromThePlacesThatPassAPicker() {
        // Safe mode returns from the Application's start before its activity callbacks are registered, so the
        // dialog is shown by MainActivity's crash path only, which passes its CrashZipSaver.
        val roots = File("src/main/java")
        val callers = roots.walkTopDown().filter { it.isFile && it.extension == "kt" }
            .filter { it.readText().contains("maybeShowOnActivity(") && it.name != "CrashFrequencyDetector.kt" }
            .map { it.name }.toList()
        assertEquals(listOf("MainActivity.kt"), callers)
    }
}
