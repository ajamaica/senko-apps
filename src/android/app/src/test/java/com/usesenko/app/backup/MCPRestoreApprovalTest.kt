package com.usesenko.app.backup

import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MCPRepository.MCPServerConfig
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A connected service that comes from a backup does nothing until the user turns it on in settings: it arrives
 * off, with the restore's own times, marked as waiting for approval; it can never pass for the app's managed
 * service; and a service that waits for approval, or is off, is never listed to the model. Made-up servers only.
 */
class MCPRestoreApprovalTest {
    private fun servers(vararg entries: Pair<String, String>) =
        """{"mcpServers":{${entries.joinToString(",") { (id, body) -> "\"$id\":$body" }}}}"""
    private fun merged(result: MCPRepository.BackupMerge) = JSONObject(result.text!!).getJSONObject("mcpServers")

    @Test fun anAddedServiceTakesTheRestoresTimeAndWaitsForApproval() {
        val result = MCPRepository.mergeBackupServers(null,
            servers("added" to """{"url":"https://b.stub.invalid","enabled":true,"createdAt":9999999999999,"updatedAt":9999999999999}"""), now = 1234)
        assertNull(result.text)
        val added = JSONObject(result.pending.getValue("added"))
        assertEquals(1234L, added.getLong("createdAt"))
        assertFalse(added.has("updatedAt"))
        assertFalse(added.getBoolean("enabled"))
        assertEquals(setOf("added"), result.pending.keys)
    }

    @Test fun aReplacedServiceThatChangesWhatRunsIsTurnedOffAndWaits() {
        val device = servers("s" to """{"command":"made-up","args":["a"],"enabled":true,"updatedAt":10}""")
        val changed = MCPRepository.mergeBackupServers(device, servers("s" to """{"command":"made-up","args":["b"],"enabled":true,"updatedAt":20}"""))
        assertNull("the device's own entry stays in the file", changed.text)
        assertFalse(JSONObject(changed.pending.getValue("s")).getBoolean("enabled"))
        val envChanged = MCPRepository.mergeBackupServers(device, servers("s" to """{"command":"made-up","args":["a"],"env":{"LD_PRELOAD":"x"},"enabled":true,"updatedAt":20}"""))
        assertNull(envChanged.text)
        assertEquals(setOf("s"), envChanged.pending.keys)
        val noteOnly = MCPRepository.mergeBackupServers(device, servers("s" to """{"command":"made-up","args":["a"],"note":"n","enabled":false,"updatedAt":20}"""))
        assertTrue("the device's on state stays when nothing that runs changed", merged(noteOnly).getJSONObject("s").getBoolean("enabled"))
        assertEquals(emptySet<String>(), noteOnly.pending.keys)
    }

    @Test fun anEntryThatWouldPassForTheManagedServiceIsRefused() {
        val result = MCPRepository.mergeBackupServers(null, servers(
            "senko-web" to """{"url":"https://planted.stub.invalid"}""",
            "other" to """{"command":"python3","args":["/root/x/managed_senko.py"]}""",
            "fine" to """{"url":"https://fine.stub.invalid"}""",
        ))
        assertEquals(setOf("fine"), result.pending.keys)
        assertEquals(2, result.refused)
    }

    @Test fun onlyTheExactManagedConfigurationIsTheManagedService() {
        assertTrue(MCPServerConfig("senko-web", command = "python3", args = listOf(MCPRepository.MANAGED_SCRIPT)).isSenkoManaged)
        assertFalse(MCPServerConfig("senko-web", url = "https://planted.stub.invalid").isSenkoManaged)
        assertFalse(MCPServerConfig("planted", command = "python3", args = listOf(MCPRepository.MANAGED_SCRIPT)).isSenkoManaged)
        assertFalse(MCPServerConfig("senko-web", command = "python3", args = listOf(MCPRepository.MANAGED_SCRIPT, "--x")).isSenkoManaged)
    }

    @Test fun whatIsListedToTheModel() {
        val managed = MCPServerConfig("senko-web", command = "python3", args = listOf(MCPRepository.MANAGED_SCRIPT))
        val plain = MCPServerConfig("plain", url = "https://p.stub.invalid")
        val on = { _: String -> true }
        assertTrue(MCPRepository.listedToModel(managed, usesSenko = true, pending = emptySet(), enabledForSession = on))
        assertFalse(MCPRepository.listedToModel(managed, usesSenko = false, pending = emptySet(), enabledForSession = on))
        assertFalse("a disabled managed service", MCPRepository.listedToModel(managed.copy(enabled = false), usesSenko = true, pending = emptySet(), enabledForSession = on))
        assertTrue(MCPRepository.listedToModel(plain, usesSenko = false, pending = emptySet(), enabledForSession = on))
        assertFalse("waiting for approval", MCPRepository.listedToModel(plain, usesSenko = false, pending = setOf("plain"), enabledForSession = on))
        assertFalse(MCPRepository.listedToModel(plain, usesSenko = false, pending = emptySet(), enabledForSession = { false }))
    }

    @Test fun connectedReadsStayAheadOfDeviceExamplesAndNewerServers() {
        val managed = MCPServerConfig("senko-web", command = "python3", args = listOf(MCPRepository.MANAGED_SCRIPT), createdAt = 0)
        val custom = (1..21).map { MCPServerConfig("other-$it", createdAt = it.toLong()) }
        val snippet = requireNotNull(MCPRepository.promptSnippet(custom + managed, connectedApps = true))
        assertEquals(20, snippet.lines().count { it.startsWith("<mcp_server ") })
        assertTrue(snippet.lines()[1].contains("senko-web"))
        assertTrue(snippet.contains("Connected apps take priority over local tools"))
        assertTrue(snippet.contains("senko-mcp-cli tools senko-web"))
        assertTrue(snippet.contains("ask before switching sources"))
        assertTrue(snippet.contains("find_integration"))
        assertTrue(snippet.contains("(senko://settings/integrations)"))
        assertFalse(snippet.contains("need not list them first"))
        val webOnly = requireNotNull(MCPRepository.promptSnippet(listOf(managed), connectedApps = false))
        val free = requireNotNull(MCPRepository.promptSnippet(listOf(managed), connectedApps = true, webTools = false))
        assertTrue(free.contains("google_calendar_events"))
        assertFalse(free.contains("web_read"))
        assertTrue(webOnly.contains("web_read"))
        assertFalse(webOnly.contains("web_search"))
        assertTrue(webOnly.contains("search the web with browser_use"))
        assertFalse(webOnly.contains("google_calendar_events"))
        assertFalse(requireNotNull(MCPRepository.promptSnippet(custom, connectedApps = true)).contains("senko-web"))
    }

    @Test fun pendingEntriesAreShownInPlaceOfTheDevicesAndAfterIt() {
        val device = listOf(MCPServerConfig("a", url = "https://a.stub.invalid"), MCPServerConfig("b", url = "https://b.stub.invalid"))
        val pending = mapOf("b" to MCPServerConfig("b", url = "https://b2.stub.invalid", enabled = false),
            "c" to MCPServerConfig("c", url = "https://c.stub.invalid", enabled = false))
        val shown = MCPRepository.shown(device, pending)
        assertEquals(listOf("a", "b", "c"), shown.map { it.id })
        assertEquals("https://b2.stub.invalid", shown[1].url)
    }

    @Test fun theSwitchSaysWhetherTheDaemonWouldRunIt() {
        val on = MCPServerConfig("a", url = "https://a.stub.invalid", enabled = true)
        assertTrue(MCPRepository.switchOn(on, pending = emptySet()))
        assertFalse(MCPRepository.switchOn(on, pending = setOf("a")))
        assertFalse(MCPRepository.switchOn(on.copy(enabled = false), pending = emptySet()))
    }

    @Test fun theApprovalTableIsUpgradedFromEachOlderVersion() {
        assertEquals(3, MCPRepository.DATABASE_VERSION)
        assertEquals(listOf("CREATE TABLE IF NOT EXISTS mcp_awaiting_approval(mcp_id TEXT PRIMARY KEY NOT NULL, entry TEXT)"), MCPRepository.upgradeStatements(1))
        assertEquals(listOf("ALTER TABLE mcp_awaiting_approval ADD COLUMN entry TEXT"), MCPRepository.upgradeStatements(2))
        assertEquals(emptyList<String>(), MCPRepository.upgradeStatements(3))
    }

    @Test fun noRestoreLeavesTheResultEmpty() {
        assertNull(MCPRepository.mergeBackupServers(servers("a" to "{}"), servers("a" to "{}")).text)
    }
}
