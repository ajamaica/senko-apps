package com.usesenko.app.backup

import com.usesenko.app.data.repository.MCPRepository
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * Restoring connected services merges by id, as the restore page says: nothing on the device is deleted, a
 * device's copy is replaced only by a newer one, and a service only the backup has arrives turned off.
 * Made-up servers only.
 */
class MCPServersRestoreMergeTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun servers(vararg entries: Pair<String, String>) =
        """{"mcpServers":{${entries.joinToString(",") { (id, body) -> "\"$id\":$body" }}}}"""

    private fun merged(result: MCPRepository.BackupMerge) = JSONObject(result.text).getJSONObject("mcpServers")

    @Test fun aServiceOnlyOnTheDeviceStays() {
        val result = MCPRepository.mergeBackupServers(
            servers("device-only" to """{"url":"https://device.stub.invalid","enabled":true,"createdAt":1}"""),
            servers("backup-only" to """{"url":"https://backup.stub.invalid","enabled":true,"createdAt":2}"""),
        )
        // The device's file is not touched: the backup's service waits in the app's database.
        assertNull(result.text)
        assertEquals(setOf("backup-only"), result.pending.keys)
    }

    @Test fun aServiceOnlyInTheBackupIsAddedTurnedOff() {
        val result = MCPRepository.mergeBackupServers(null,
            servers("backup-only" to """{"command":"made-up","enabled":true,"createdAt":2}""", "no-flag" to """{"url":"https://b.stub.invalid"}"""))
        assertNull(result.text)
        assertFalse(JSONObject(result.pending.getValue("backup-only")).getBoolean("enabled"))
        assertFalse(JSONObject(result.pending.getValue("no-flag")).getBoolean("enabled"))
        assertEquals(2, result.added)
    }

    @Test fun aServiceInBothKeepsTheDevicesCopyWithoutEditTimes() {
        val result = MCPRepository.mergeBackupServers(
            servers("shared" to """{"url":"https://device.stub.invalid","enabled":false,"createdAt":1}"""),
            servers("shared" to """{"url":"https://backup.stub.invalid","enabled":true,"createdAt":999}"""),
        )
        assertNull("the device's file is left as it is", result.text)
        assertEquals(1, result.kept)
        assertEquals(0, result.replaced)
    }

    @Test fun aServiceInBothIsReplacedOnlyByANewerEditTime() {
        val newer = MCPRepository.mergeBackupServers(
            servers("shared" to """{"url":"https://device.stub.invalid","updatedAt":10,"createdAt":1}"""),
            servers("shared" to """{"url":"https://backup.stub.invalid","updatedAt":20,"createdAt":5}"""),
        )
        // What it reaches changed: the device's copy stays in the file and the backup's waits for approval.
        assertNull(newer.text)
        assertEquals("https://backup.stub.invalid", JSONObject(newer.pending.getValue("shared")).getString("url"))
        assertEquals(1L, JSONObject(newer.pending.getValue("shared")).getLong("createdAt"))
        assertEquals(1, newer.replaced)
        val older = MCPRepository.mergeBackupServers(
            servers("shared" to """{"url":"https://device.stub.invalid","updatedAt":30}"""),
            servers("shared" to """{"url":"https://backup.stub.invalid","updatedAt":20}"""),
        )
        assertNull(older.text)
        assertEquals(1, older.kept)
    }

    @Test fun anUnreadableBackupEntryIsCountedAndChangesNothing() {
        val result = MCPRepository.mergeBackupServers(servers("a" to """{"url":"https://a.stub.invalid"}"""), servers("bad" to "7"))
        assertEquals(1, result.unreadable)
        assertNull(result.text)
        assertEquals(1, MCPRepository.mergeBackupServers(null, "not json").unreadable)
    }

    @Test fun theRestoreMergesIntoTheFileAndNeverWritesOverOneItDidNotRead() {
        val folder = tmp.newFolder("mcp-servers")
        val file = File(folder, "servers.json")
        file.writeText(servers("device-only" to """{"url":"https://device.stub.invalid","enabled":true}"""))
        val backup = servers("backup-only" to """{"url":"https://backup.stub.invalid","enabled":true}""")
        val before = file.readText()
        val written = BackupImporter.restoreMCPServers(folder, backup.toByteArray())
        assertEquals(1, written?.added)
        assertEquals("the guest's file holds nothing unapproved", before, file.readText())
        // A change that keeps what runs (a note) is written into the file.
        file.writeText(servers("same" to """{"url":"https://same.stub.invalid","updatedAt":1}"""))
        val noteOnly = servers("same" to """{"url":"https://same.stub.invalid","note":"made-up","updatedAt":2}""")
        assertEquals(1, BackupImporter.restoreMCPServers(folder, noteOnly.toByteArray())?.replaced)
        assertEquals("made-up", JSONObject(file.readText()).getJSONObject("mcpServers").getJSONObject("same").getString("note"))
        // A link at the name is never read or written through: what it points at stays as it was.
        val outside = tmp.newFile("outside.json").apply { writeText(servers("same" to """{"url":"https://same.stub.invalid","updatedAt":1}""")) }
        file.delete()
        java.nio.file.Files.createSymbolicLink(file.toPath(), outside.toPath())
        BackupImporter.restoreMCPServers(folder, noteOnly.toByteArray())
        assertTrue(outside.readText().contains("updatedAt\":1"))
        assertFalse(outside.readText().contains("made-up"))
        // A servers.json that is there but was not read (here a folder at its name) is never written over.
        file.delete()
        file.mkdirs()
        assertNull(BackupImporter.restoreMCPServers(folder, backup.toByteArray()))
        assertTrue(file.isDirectory)
    }
}
