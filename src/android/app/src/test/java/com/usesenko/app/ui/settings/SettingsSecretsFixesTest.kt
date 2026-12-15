package com.usesenko.app.ui.settings

import com.usesenko.app.data.repository.MCPRepository.MCPServerConfig
import com.usesenko.app.mcp.oauth.MCPOAuthController
import com.usesenko.app.ui.chat.core.SlashCatalog
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The secret-handling fixes made after the rewrite, as far as a JVM test can
 * reach them: the logic behind the connected services screen, with made-up
 * values, temporary folders and stand-ins for the stores. The device side is in
 * SettingsFoldersServicesHolesUiTest. Each test names the known bug it closes
 * (docs/cleanroom/android/settings-folders-services-holes.md, "Fixed after the
 * rewrite").
 */
class SettingsSecretsFixesTest {

    // S4: the files "Share JSON" and a provider's Share hand to another app

    private fun cache(): File = Files.createTempDirectory("made-up-cache").toFile()
    private val service = SharedSecretFiles.Kind.Service
    private val provider = SharedSecretFiles.Kind.Provider
    private val hour = 60 * 60 * 1000L

    @Test fun s4_aShareWritesItsFileIntoItsOwnFolderUnderTheSharedPath() {
        val cache = cache()
        try {
            val file = SharedSecretFiles.stage(cache, service, SharedSecretFiles.serviceFileName("made up/service"), "{\"made-up\":1}")
            assertEquals(File(cache, "shared/mcp-export/made_up_service-mcp.json"), file)
            assertEquals("{\"made-up\":1}", file!!.readText())
            assertEquals("mcp-server-mcp.json", SharedSecretFiles.serviceFileName("  "))
            // A provider's export holds its key and tokens: it is staged the same way, in its own folder.
            val export = SharedSecretFiles.stage(cache, provider, SharedSecretFiles.providerFileName("Made up/provider"), "{\"apiKey\":\"made-up\"}")
            assertEquals(File(cache, "shared/provider-export/Made_up_provider.json"), export)
            assertEquals("provider.json", SharedSecretFiles.providerFileName(""))
        } finally { cache.deleteRecursively() }
    }

    @Test fun s4_aNewShareRemovesTheFilesOfEarlierSharesOfBothKinds() {
        val cache = cache()
        try {
            val first = SharedSecretFiles.stage(cache, service, "first-mcp.json", "{\"made-up\":1}")!!
            val export = SharedSecretFiles.stage(cache, provider, "made-up.json", "{\"apiKey\":\"made-up\"}")!!
            assertFalse("the earlier share's file is gone", first.exists())
            val second = SharedSecretFiles.stage(cache, service, "second-mcp.json", "{\"made-up\":2}")!!
            assertFalse("the provider export is gone with the next share", export.exists())
            assertTrue(second.exists())
            assertEquals(listOf("second-mcp.json"), SharedSecretFiles.folder(cache, service).list()!!.toList())
            assertTrue(SharedSecretFiles.folder(cache, provider).list().isNullOrEmpty())
        } finally { cache.deleteRecursively() }
    }

    @Test fun s4_theSweepAtStartRemovesOnlyFilesOlderThanAnHour() {
        val cache = cache()
        try {
            val now = 10 * hour
            fun aged(file: File, age: Long) = file.apply { parentFile!!.mkdirs(); writeText("{}"); setLastModified(now - age) }
            val shared = File(cache, "shared")
            // A share made just before the process was restarted: its target may still be about to read it.
            val fresh = aged(File(SharedSecretFiles.folder(cache, service), "fresh-mcp.json"), 5 * 60 * 1000L)
            val freshExport = aged(File(SharedSecretFiles.folder(cache, provider), "fresh.json"), hour - 1000)
            val stale = aged(File(SharedSecretFiles.folder(cache, service), "stale-mcp.json"), hour + 1000)
            val staleExport = aged(File(SharedSecretFiles.folder(cache, provider), "stale.json"), 3 * hour)
            // Older versions wrote both kinds straight into the shared folder.
            val oldService = aged(File(shared, "made-up-mcp.json"), 2 * hour)
            val oldExport = aged(File(shared, "Made_up.json"), 2 * hour)
            val recentOldExport = aged(File(shared, "Recent.json"), 1000)
            // Other exports use the same folder; they are not these screens' to remove.
            val chat = aged(File(shared, "made-up-chat.zip"), 5 * hour)
            val unrelated = aged(File(cache, "made-up.tmp"), 5 * hour)

            assertEquals(4, SharedSecretFiles.sweepAtStart(cache, now))
            for (gone in listOf(stale, staleExport, oldService, oldExport)) assertFalse(gone.path, gone.exists())
            for (kept in listOf(fresh, freshExport, recentOldExport, chat, unrelated)) assertTrue(kept.path, kept.exists())
            // Nothing left that is old enough; a cache without the folder is not an error.
            assertEquals(0, SharedSecretFiles.sweepAtStart(cache, now))
            assertEquals(0, SharedSecretFiles.sweepAtStart(File(cache, "missing"), now))
            // A new share still removes every earlier file, whatever its age.
            SharedSecretFiles.stage(cache, service, "new-mcp.json", "{}")
            for (gone in listOf(fresh, freshExport, recentOldExport)) assertFalse(gone.path, gone.exists())
            assertTrue(chat.exists())
        } finally { cache.deleteRecursively() }
    }

    @Test fun s4_aFolderThatCannotBeWrittenGivesNoFile() {
        val cache = cache()
        try {
            // A file where the folder should be: nothing can be staged.
            File(cache, "shared").writeText("not a folder")
            assertNull(SharedSecretFiles.stage(cache, service, "made-up-mcp.json", "{}"))
        } finally { cache.deleteRecursively() }
    }

    // S5: "Authorize" on a service that is not saved

    private val oauthDraft = MCPDraft(
        name = "made-up", url = "http://10.0.2.2:9", oauthClientId = "made-up-client",
        oauthClientSecret = "made-up-secret", oauthAuthEndpoint = "http://10.0.2.2:9/a",
        oauthTokenEndpoint = "http://10.0.2.2:9/t",
    )

    /** A stand-in for the encrypted store: what is stored under which name. */
    private class Store {
        val secrets = linkedMapOf<String, String?>()
        val purged = mutableListOf<String>()
        fun set(id: String, value: String?) { secrets[id] = value }
        fun purge(id: String) { purged += id; secrets.remove(id) }
    }

    @Test fun s5_leavingTheFormWithoutSavingPurgesWhatAuthorizeStored() = runTest {
        val store = Store()
        val unsaved = UnsavedServiceCredentials(isSaved = { false }, purge = store::purge)
        for (answer in listOf(
            MCPOAuthController.Result.Success, MCPOAuthController.Result.Cancelled,
            MCPOAuthController.Result.Failed("made-up failure"),
        )) {
            store.purged.clear()
            oauthDraft.authorize(oauthDraft.config { 1L }, secret = unsaved.tracking(store::set), authorize = { _, _, _ -> answer })
            assertEquals("the sign-in needs the secret in the store", mapOf("made-up" to "made-up-secret"), store.secrets)
            unsaved.discard()
            assertEquals(listOf("made-up"), store.purged)
            assertTrue(store.secrets.isEmpty())
        }
        // Nothing is purged twice, and a form that never authorized purges nothing.
        store.purged.clear()
        unsaved.discard()
        UnsavedServiceCredentials(isSaved = { false }, purge = store::purge).discard()
        assertTrue(store.purged.isEmpty())
    }

    @Test fun s5_savingKeepsTheSavedNameAndPurgesTheOtherNamesTried() = runTest {
        val store = Store()
        val unsaved = UnsavedServiceCredentials(isSaved = { false }, purge = store::purge)
        for (name in listOf("first try", "second try")) {
            val draft = oauthDraft.copy(name = name)
            draft.authorize(draft.config { 1L }, secret = unsaved.tracking(store::set), authorize = { _, _, _ ->
                MCPOAuthController.Result.Success
            })
        }
        unsaved.saved("second try")
        unsaved.discard()
        assertEquals(listOf("first try"), store.purged)
        assertEquals(mapOf("second try" to "made-up-secret"), store.secrets)
    }

    @Test fun s5_aNameThatASavedServiceHasIsNeverPurged() = runTest {
        val store = Store()
        val unsaved = UnsavedServiceCredentials(isSaved = { it == "stored" }, purge = store::purge)
        val draft = oauthDraft.copy(name = "stored")
        draft.authorize(draft.config { 1L }, secret = unsaved.tracking(store::set), authorize = { _, _, _ ->
            MCPOAuthController.Result.Cancelled
        })
        unsaved.discard()
        assertTrue("an edited service keeps its credentials when its sheet is cancelled", store.purged.isEmpty())
    }

    @Test fun s5_tokensStoredJustAfterTheFormWasLeftArePurgedWhenTheSignInEnds() {
        val store = Store()
        val unsaved = UnsavedServiceCredentials(isSaved = { it == "stored" }, purge = store::purge)
        val write = unsaved.tracking(store::set)
        // While the form is open, a sign-in that ends purges nothing: the user may still save.
        write("made-up", "made-up-secret")
        unsaved.signInEnded("made-up")
        assertTrue(store.purged.isEmpty())

        // The form is left while the sign-in is still exchanging its code; the exchange stores tokens a moment later.
        unsaved.discard()
        assertEquals(listOf("made-up"), store.purged)
        store.set("made-up", "made-up tokens that arrived late")
        unsaved.signInEnded("made-up")
        assertEquals(listOf("made-up", "made-up"), store.purged)
        assertTrue("nothing is left under a name no service has", store.secrets.isEmpty())

        // A name a saved service has keeps what the late sign-in stored.
        store.set("stored", "made-up tokens")
        unsaved.signInEnded("stored")
        assertEquals(mapOf<String, String?>("stored" to "made-up tokens"), store.secrets)
    }

    // S6: deleting a service

    @Test fun s6_deletingAServiceRemovesItThenPurgesItsCredentials() {
        val events = mutableListOf<String>()
        deleteServiceWithCredentials("made-up", delete = { events += "delete:$it"; true }, purge = { events += "purge:$it" })
        assertEquals(listOf("delete:made-up", "purge:made-up"), events)
    }

    @Test fun s6b_aRefusedDeleteKeepsTheServiceAndItsCredentials() {
        val events = mutableListOf<String>()
        assertFalse(deleteServiceWithCredentials("made-up", delete = { events += "delete:$it"; false }, purge = { events += "purge:$it" }))
        assertEquals(listOf("delete:made-up"), events)
    }

    // S7: what the list row shows of a service

    @Test fun s7_theRowShowsAnAddressWithoutUserInfoAndWithoutQueryValues() {
        val row = serviceRowSummary(MCPServerConfig(id = "made-up",
            url = "https://made-up-user:made-up-pass@mcp.stub.invalid/sse?api_key=made-up-key-000&v=1"))
        assertEquals("https://\u2022\u2022\u2022@mcp.stub.invalid/sse?api_key=\u2022\u2022\u2022&v=\u2022\u2022\u2022", row)
        assertEquals("http://10.0.2.2:9", serviceRowSummary(MCPServerConfig(id = "made-up", url = "http://10.0.2.2:9")))
        assertEquals("", serviceRowSummary(MCPServerConfig(id = "made-up")))
    }

    @Test fun s7_theRowShowsACommandLineWithoutSecretValues() {
        val row = serviceRowSummary(MCPServerConfig(id = "made-up", command = "made-up-command",
            args = listOf("--api-key", "made-up-arg-000", "--port", "80", "--token=made-up-arg-111", "MADE_UP=made-up-arg-222"),
            // The address of a command service is not what its row shows.
            url = "https://mcp.stub.invalid/?k=made-up-key-000"))
        assertEquals("made-up-command --api-key \u2022\u2022\u2022 --port 80 --token=\u2022\u2022\u2022 MADE_UP=\u2022\u2022\u2022", row)
        // The stored service is untouched: only the row's text is masked.
        assertEquals("made-up-command --one", serviceRowSummary(MCPServerConfig(id = "made-up", command = "made-up-command", args = listOf("--one"))))
    }

    @Test fun s7_theSummaryEveryScreenShowsIsRedactedAtItsSource() {
        // The chat's service sheet and slash list read the service's own summary, not the settings row's function.
        val remote = MCPServerConfig(id = "made-up", url = "https://made-up-user:made-up-pass@mcp.stub.invalid/sse?api_key=made-up-key-000")
        assertEquals("https://\u2022\u2022\u2022@mcp.stub.invalid/sse?api_key=\u2022\u2022\u2022", remote.transportSummary)
        val local = MCPServerConfig(id = "made-up", command = " made-up-command ", args = listOf("--api-key", "made-up-arg-000"))
        assertEquals("made-up-command --api-key \u2022\u2022\u2022", local.transportSummary)
        assertEquals(serviceRowSummary(remote), remote.transportSummary)
        assertEquals(serviceRowSummary(local), local.transportSummary)
        // What is stored and sent is untouched.
        assertEquals("https://made-up-user:made-up-pass@mcp.stub.invalid/sse?api_key=made-up-key-000", remote.url)
        assertEquals(listOf("--api-key", "made-up-arg-000"), local.args)
        val subtitle = SlashCatalog.mcpSubtitle(SlashCatalog.McpSource(remote.id, null, remote.transportSummary))
        assertFalse(subtitle, subtitle.contains("made-up-key-000") || subtitle.contains("made-up-pass"))
    }
}
