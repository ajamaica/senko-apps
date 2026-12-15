package com.usesenko.app.mcp

import android.database.sqlite.SQLiteDatabase
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.data.repository.MCPRepository
import java.io.File
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A connected service a restore brought in waits in the app's own database, not in the `servers.json` the guest
 * reads, until the user approves it; then it is written into the file. Declining deletes it. The database opens
 * from each older version and from a newer one. Made-up servers only; everything made here is removed.
 */
@RunWith(AndroidJUnit4::class)
class MCPRestoreApprovalDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val id = "made-up-restored"
    private val other = "made-up-declined"
    private val file get() = File(context.filesDir, "senko-global/mcp-servers/servers.json")
    private fun entry(url: String) = JSONObject().put("url", url).put("note", "made-up note").put("enabled", false).put("createdAt", 1).toString()
    private fun fileHas(name: String) = file.isFile && JSONObject(file.readText()).optJSONObject("mcpServers")?.has(name) == true

    @After fun tearDown() {
        runCatching { MCPRepository(context).delete(id) }
        runCatching { MCPRepository(context).delete(other) }
    }

    @Test fun aRestoredServiceStaysOutOfTheGuestsFileUntilTheUserApprovesIt() {
        MCPRepository.storePending(context, mapOf(id to entry("https://made-up.stub.invalid")))
        val repository = MCPRepository(context)
        assertFalse("not in the file before approval", fileHas(id))
        assertTrue(repository.servers.value.none { it.id == id })
        assertEquals("https://made-up.stub.invalid", repository.pendingEntries.value.getValue(id).url)
        assertFalse(repository.isEnabledForSession(id, "made-up-session"))
        assertFalse(repository.mcpPromptFragment("made-up-session").orEmpty().contains(id))
        // A new repository (as after a restart) still has it waiting.
        assertTrue(id in MCPRepository(context).pendingEntries.value)

        val waiting = repository.pendingEntries.value.getValue(id)
        // Another entry than the one waiting (the user saw something else) writes nothing.
        assertFalse(repository.approve(id, waiting.copy(url = "https://other.stub.invalid")))
        assertFalse("not in the file after a refused approval", fileHas(id))
        assertTrue(repository.approve(id, waiting))
        // Approving it again (it no longer waits) turns nothing on.
        assertFalse(repository.approve(id, waiting))
        assertTrue("in the file after approval", fileHas(id))
        repository.setEnabled(id, true)
        assertTrue(repository.isEnabledForSession(id, "made-up-session"))
        assertTrue(repository.mcpPromptFragment("made-up-session").orEmpty().contains(id))
        assertFalse(id in MCPRepository(context).pendingApproval.value)
    }

    @Test fun aWaitingServiceWithACommandAndAnAddressIsNeverApproved() {
        MCPRepository.storePending(context, mapOf(other to JSONObject().put("command", "made-up").put("url", "https://made-up.stub.invalid")
            .put("enabled", false).toString()))
        val repository = MCPRepository(context)
        val waiting = repository.pendingEntries.value.getValue(other)
        assertFalse(repository.approve(other, waiting))
        assertFalse(fileHas(other))
        assertTrue(other in MCPRepository(context).pendingApproval.value)
    }

    @Test fun savingAWaitingServicesFormKeepsItWaiting() {
        MCPRepository.storePending(context, mapOf(other to entry("https://made-up.stub.invalid")))
        val repository = MCPRepository(context)
        val edited = repository.pendingEntries.value.getValue(other).copy(url = "https://edited.stub.invalid", enabled = true)
        assertTrue(repository.update(edited))
        assertFalse("not written into the guest's file", fileHas(other))
        assertTrue(other in repository.pendingApproval.value)
        assertFalse(repository.isEnabledForSession(other, "made-up-session"))
        // After a restart it still waits, with the edited entry, off: only the review turns it on.
        val again = MCPRepository(context).pendingEntries.value.getValue(other)
        assertEquals("https://edited.stub.invalid", again.url)
        assertFalse(again.enabled)
    }

    @Test fun decliningAWaitingServiceDeletesIt() {
        MCPRepository.storePending(context, mapOf(other to entry("https://declined.stub.invalid")))
        val repository = MCPRepository(context)
        assertTrue(repository.delete(other))
        assertFalse(other in MCPRepository(context).pendingEntries.value)
        assertFalse(fileHas(other))
    }

    private fun legacyDatabase(version: Int, withMarks: Boolean) {
        context.deleteDatabase("mcp.db")
        SQLiteDatabase.openOrCreateDatabase(context.getDatabasePath("mcp.db"), null).use { db ->
            db.execSQL("CREATE TABLE mcp_session_overrides(session_id TEXT NOT NULL,mcp_id TEXT NOT NULL,is_enabled INTEGER NOT NULL,PRIMARY KEY(session_id,mcp_id))")
            if (withMarks) {
                db.execSQL("CREATE TABLE mcp_awaiting_approval(mcp_id TEXT PRIMARY KEY NOT NULL)")
                db.execSQL("INSERT INTO mcp_awaiting_approval(mcp_id) VALUES('made-up-old-mark')")
            }
            db.version = version
        }
    }

    @Test fun theDatabaseOpensFromEachOlderVersionAndFromANewerOne() {
        legacyDatabase(1, withMarks = false)
        MCPRepository.storePending(context, mapOf(id to entry("https://v1.stub.invalid")))
        assertEquals("https://v1.stub.invalid", MCPRepository(context).pendingEntries.value.getValue(id).url)

        legacyDatabase(2, withMarks = true)
        MCPRepository.storePending(context, mapOf(id to entry("https://v2.stub.invalid")))
        val upgraded = MCPRepository(context)
        assertEquals(setOf("made-up-old-mark", id), upgraded.pendingApproval.value)
        assertEquals("https://v2.stub.invalid", upgraded.pendingEntries.value.getValue(id).url)

        // A rollback build meets a newer database: it opens instead of crashing.
        context.deleteDatabase("mcp.db")
        SQLiteDatabase.openOrCreateDatabase(context.getDatabasePath("mcp.db"), null).use { db ->
            db.execSQL("CREATE TABLE mcp_session_overrides(session_id TEXT NOT NULL,mcp_id TEXT NOT NULL,is_enabled INTEGER NOT NULL,PRIMARY KEY(session_id,mcp_id))")
            db.execSQL("CREATE TABLE mcp_awaiting_approval(mcp_id TEXT PRIMARY KEY NOT NULL, entry TEXT, extra TEXT)")
            db.version = MCPRepository.DATABASE_VERSION + 1
        }
        MCPRepository(context).isEnabledForSession("made-up", "made-up-session")
        context.deleteDatabase("mcp.db")
    }
}
