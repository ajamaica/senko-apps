package com.usesenko.app.ui.settings

import java.io.File
import java.io.Reader
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class DiagnosticsPresentationTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun inventoryCapsCombinedCrashesBeforeReadingMetadata() {
        val files = mutableListOf<File>()
        repeat(105) { index ->
            files += temporary.newFile("senko-%03d.log".format(index)).apply { writeText("abc") }
            files += temporary.newFile("crash-%03d.log".format(index)).apply { writeText("abc") }
        }
        files += temporary.newFile("native-crash-999.log").apply { writeText("abc") }
        files += temporary.newFile("minis-old.log").apply { writeText("ignored") }
        files += temporary.newFile("other.txt").apply { writeText("ignored") }
        files += temporary.newFile("senko-999.txt").apply { writeText("ignored") }
        val inventory = LogInventory.fromFiles(files.shuffled())
        assertEquals(100, inventory.daily.size)
        assertEquals(100, inventory.crashes.size)
        assertEquals("senko-104.log", inventory.daily.first().name)
        assertEquals("native-crash-999.log", inventory.crashes.first().name)
        assertEquals(600L, inventory.totalBytes)
    }

    @Test fun excludedAndCappedFilesAreNotStatted() {
        class UnreadableMeta(name: String) : File(name) {
            override fun length(): Long = error("Excluded file was statted: $name")
            override fun lastModified(): Long = error("Excluded file was statted: $name")
        }
        val listed = (1..100).map { temporary.newFile("senko-%03d.log".format(it)).apply { writeText("abc") } }
        val inventory = LogInventory.fromFiles(listed + listOf(UnreadableMeta("senko-000.log"), UnreadableMeta("minis-old.log")))
        assertEquals(300L, inventory.totalBytes)
        assertTrue(inventory.crashes.isEmpty())
    }

    @Test fun displayDecodesOnlyActualJsonStrings() {
        assertEquals("line\n\"quote\"\\", auditDisplayJSON("\"line\\n\\\"quote\\\"\\\\\""))
        assertEquals("", auditDisplayJSON("\"\""))
        assertEquals("🙂", auditDisplayJSON("\"\\uD83D\\uDE42\""))
        for (raw in listOf("false", "42", "null", "{\"a\":1}", "[\"x\"]", "\"broken", "\"bad\\q\"")) {
            assertEquals(raw, auditDisplayJSON(raw))
        }
        assertEquals("—", auditDisplayJSON(""))
    }

    @Test fun normalizesEveryUnsupportedTabToLogs() {
        assertEquals("config-audit", diagnosticsTab("config-audit"))
        for (raw in listOf("logs", "crashes", "unknown", "", null)) assertEquals("logs", diagnosticsTab(raw))
    }

    @Test fun calendarYesterdayAcrossSpringAndFallDst() {
        val calendar = Calendar.getInstance(TimeZone.getTimeZone("America/Los_Angeles"))
        val format = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).apply { timeZone = calendar.timeZone }
        fun at(text: String) = format.parse(text)!!.time
        val spring = at("2026-03-09 00:30:00")
        for (text in listOf("2026-03-08 01:30:00", "2026-03-08 23:59:00")) {
            assertEquals(AuditAge.Yesterday, auditAge(at(text), spring, calendar))
        }
        val fall = at("2026-11-02 00:30:00")
        assertEquals(AuditAge.Yesterday, auditAge(at("2026-11-01 00:01:00"), fall, calendar))
        assertEquals(AuditAge.Yesterday, auditAge(at("2026-11-01 23:59:00"), fall, calendar))
        assertEquals(AuditAge.Date, auditAge(at("2026-10-31 23:59:00"), fall, calendar))
        assertEquals(AuditAge.Now, auditAge(spring + 1_000, spring, calendar))
        val noon = at("2026-03-09 12:00:00")
        for ((seconds, expected) in listOf(59 to AuditAge.Now, 60 to AuditAge.Minutes(1), 3599 to AuditAge.Minutes(59), 3600 to AuditAge.Hours(1))) {
            assertEquals(expected, auditAge(noon - seconds * 1_000L, noon, calendar))
        }
        assertEquals(AuditAge.Date, auditAge(at("2026-03-07 23:59:00"), spring, calendar))
    }

    @Test fun shareFallbackReadsAtMostOneHundredThousandUtf16Characters() {
        var read = 0
        val source = object : Reader() {
            override fun read(buffer: CharArray, offset: Int, length: Int): Int {
                assertTrue("Fallback read past its limit", read + length <= 100_000)
                buffer.fill('é', offset, offset + length)
                read += length
                return length
            }
            override fun close() = Unit
        }
        assertEquals("é".repeat(100_000), readLogShareText(source))
        assertEquals(100_000, read)
        assertEquals("short🙂", readLogShareText("short🙂".reader()))
    }
}
