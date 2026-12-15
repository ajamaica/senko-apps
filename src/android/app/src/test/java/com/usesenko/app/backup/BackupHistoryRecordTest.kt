package com.usesenko.app.backup

import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The backup history's stored records. The store itself needs a Context and is not built here; its
 * Json settings (ignore unknown keys, encode defaults) are repeated so the stored shape is what is read.
 */
class BackupHistoryRecordTest {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val records = ListSerializer(BackupHistory.Record.serializer())

    private fun ok(name: String) = BackupHistory.DestinationOutcome(name, succeeded = true)
    private fun failed(name: String, detail: String) = BackupHistory.DestinationOutcome(name, succeeded = false, detail = detail)

    private fun record(
        status: BackupHistory.Status = BackupHistory.Status.SUCCEEDED,
        destinations: List<BackupHistory.DestinationOutcome> = emptyList(),
        skippedFiles: Int = 0,
        startedAt: Long = 1_000_000L,
    ) = BackupHistory.Record(
        backupId = "abc123", startedAt = startedAt, finishedAt = startedAt + 5_000, status = status,
        categories = listOf("chats", "skills"), encrypted = true, totalBytes = 10_485_760, skippedFiles = skippedFiles,
        destinations = destinations,
    )

    @Test fun aRecordSurvivesTheStoreRoundTrip() {
        val original = record(destinations = listOf(ok("nas"), failed("offsite", "timeout")))
        assertEquals(listOf(original), json.decodeFromString(records, json.encodeToString(records, listOf(original))))
    }

    @Test fun aRecordFromAnOlderSchemaDecodes() {
        val decoded = json.decodeFromString(records, """[{"id":"x","backupId":"b","startedAt":1000,"status":"SUCCEEDED"}]""").single()
        assertEquals("b", decoded.backupId)
        assertEquals(BackupHistory.Status.SUCCEEDED, decoded.status)
        assertTrue(decoded.destinations.isEmpty())
        assertTrue(decoded.log.isEmpty())
        assertNull(decoded.finishedAt)
    }

    @Test fun anUnknownKeyIsIgnored() {
        val decoded = json.decodeFromString(records, """[{"id":"x","backupId":"b","startedAt":1000,"status":"FAILED","somethingNew":42}]""").single()
        assertEquals(BackupHistory.Status.FAILED, decoded.status)
    }

    @Test fun aPartlyDeliveredRunHasProblems() {
        val partial = record(BackupHistory.Status.COMPLETED_WITH_ISSUES, listOf(ok("nas"), failed("offsite", "unreachable")))
        assertTrue(partial.hasProblems)
        assertEquals(1, partial.destinations.count { it.succeeded })
        assertEquals(2, partial.destinations.size)
    }

    @Test fun skippedFilesAloneAreAProblem() {
        assertTrue(record(destinations = listOf(ok("nas")), skippedFiles = 3).hasProblems)
    }

    @Test fun aCleanRunHasNoProblems() {
        assertFalse(record(destinations = listOf(ok("nas"))).hasProblems)
    }

    @Test fun durationIsFinishedMinusStartedOrNullWhileRunning() {
        assertEquals(5_000L, record().durationMillis)
        assertNull(record().copy(finishedAt = null).durationMillis)
    }

    @Test fun retentionIsThirtyDays() {
        assertEquals(2_592_000_000L, BackupHistory.RETENTION_MS)
    }

    @Test fun anInterruptedRunIsMarkedWithAFixedWord() {
        assertEquals("interrupted", BackupHistory.INTERRUPTED_MARKER)
    }

    @Test fun aSkippedEntryShowsItsFileName() {
        assertEquals("huge video.mp4", BackupHistory.SkippedEntry("chats/session-1/files/huge video.mp4", 99_000_000).fileName)
    }
}
