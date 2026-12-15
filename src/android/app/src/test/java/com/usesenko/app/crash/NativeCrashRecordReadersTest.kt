package com.usesenko.app.crash

import com.usesenko.app.ui.settings.LogInventory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * The Kotlin side of rule 19 of docs/cleanroom/android/native-crash-handler.md: what the app's
 * readers need from a native crash record. They find it by its name alone and never parse it,
 * so the record's name is the whole contract here. The readers that need a real Context are
 * covered on a device by NativeCrashHandlerContractTest.
 *
 * Run: cd src/android && ./gradlew :app:testDebugUnitTest \
 *   --tests 'com.usesenko.app.crash.NativeCrashRecordReadersTest'
 */
class NativeCrashRecordReadersTest {
    @get:Rule val temporary = TemporaryFolder()

    private val name = "native-crash-2026-01-02_03-04-05.log"

    // A record as rules 13 and 16 describe it; the wording of the remark lines is free.
    private val record = listOf(
        "=== Senko Native Crash ===",
        "Time: 2026-01-02 03:04:05",
        "Signal: 11 (SIGSEGV)",
        "si_code: 1",
        "Fault addr: 0x7ff0",
        "PID: 4321  TID: 4330  Thread: m.usesenko.app",
        "",
        "(The system keeps its own tombstone of this crash.)",
        "",
        "Backtrace:",
        "  #00 0x7562b5d46c",
        "  #01 0x7562b5d074",
    ).joinToString("\n", postfix = "\n")

    @Test
    fun rule19_theLogInventoryCountsARecordAsACrashReport() {
        val file = temporary.newFile(name).apply { writeText(record) }
        val daily = temporary.newFile("senko-2026-01-02.log").apply { writeText("x") }

        val inventory = LogInventory.fromFiles(listOf(daily, file))

        assertEquals(listOf(name), inventory.crashes.map { it.name })
        assertEquals(listOf("senko-2026-01-02.log"), inventory.daily.map { it.name })
        assertEquals(file.length(), inventory.crashes[0].sizeBytes)
    }

    @Test
    fun rule19_aRecordWithoutTheLogSuffixIsNotACrashReport() {
        val file = temporary.newFile("native-crash-2026-01-02_03-04-05.txt").apply { writeText(record) }
        assertTrue(LogInventory.fromFiles(listOf(file)).isEmpty)
    }

    @Test
    fun rule19_theShareLabelShowsTheRecordNameAndItsSize() {
        val file = temporary.newFile(name).apply { writeText(record) }
        assertEquals("$name  ·  ${file.length()}B", CrashReportFiles.label(file, dated = false))
    }
}
