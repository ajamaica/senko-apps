package com.usesenko.app.ui.settings

import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.auth.OAuthManager
import com.usesenko.app.config.ConfigValue
import com.usesenko.app.config.audit.ConfigAuditActor
import com.usesenko.app.config.audit.ConfigAuditEntry
import com.usesenko.app.config.audit.ConfigAuditLog
import com.usesenko.app.config.audit.ConfigAuditStatus
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Drives the manual bearer token rows described in
 * docs/cleanroom/android/settings-providers-holes.md (hole 11) on a device,
 * with a made-up provider in a private store and a made-up token. Nothing here
 * reaches a network: no sign-in is started and no request is sent.
 */
@RunWith(AndroidJUnit4::class)
class SettingsProvidersHolesUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val activity get() = compose.activity
    private fun string(id: Int) = activity.getString(id)
    private fun text(id: Int) = compose.onNodeWithText(string(id))
    private fun count(id: Int) = compose.onAllNodesWithText(string(id)).fetchSemanticsNodes().size
    private fun inDialog(id: Int) = compose.onNode(hasText(string(id)) and hasAnyAncestor(isDialog()))
    private fun dialogs() = compose.onAllNodes(isDialog()).fetchSemanticsNodes().size

    private fun everyNode(): List<SemanticsNode> {
        val found = mutableListOf<SemanticsNode>()
        fun walk(node: SemanticsNode) { found += node; node.children.forEach(::walk) }
        compose.onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes().forEach(::walk)
        return found
    }

    /**
     * What the masked fields on screen draw, one entry per field: a password field that draws nothing but dots.
     * A password field stays one to the system while its eye shows the text, so the drawn text is what tells.
     */
    private fun maskedFields(): List<String> = everyNode()
        .filter { it.config.contains(SemanticsProperties.Password) }
        .map { it.config.getOrNull(SemanticsProperties.EditableText)?.text.orEmpty() }
        .filter { drawn -> drawn.isNotEmpty() && drawn.all { it == '\u2022' } }

    private fun isShownNowhere(secret: String) = everyNode().none { node ->
        listOfNotNull(
            node.config.getOrNull(SemanticsProperties.Text)?.joinToString("\n") { it.text },
            node.config.getOrNull(SemanticsProperties.EditableText)?.text,
            node.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString("\n"),
        ).any { it.contains(secret) }
    }

    private fun pressBack() {
        compose.waitForIdle()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitForIdle()
    }

    /** A sign-in provider that was never signed in, shown on its page; its token store is emptied afterwards. */
    private fun signInProvider(block: (OAuthManager) -> Unit) {
        val name = "holes-provider-" + UUID.randomUUID()
        val database = Room.inMemoryDatabaseBuilder(activity, ProviderDatabase::class.java).build()
        val repository = ProviderRepository(activity, activity.getSharedPreferences(name, 0), database.providerConfigDao(), false)
        val instance = ProviderInstance(name, "Made-up provider", ProviderType.anthropic, ProviderCredential.oauth,
            isEnabled = false, createdAt = 123)
        repository.addInstance(instance)
        val manager = OAuthManager.forInstance(activity, instance)!!
        try {
            compose.setContent { SenkoTheme { ProviderDetailScreen(instance.id, repository, {}) } }
            block(manager)
        } finally {
            manager.deleteManualBearerToken()
            repository.removeInstance(instance.id)
            database.close()
            activity.deleteSharedPreferences(name)
        }
    }

    // Hole 11: the token is masked while it is typed

    @Test fun hole11_theBearerTokenIsMaskedUntilShown() = signInProvider { manager ->
        val token = "made-up-token-${UUID.randomUUID()}"
        text(R.string.provider_detail_set_manual_bearer_token).performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNode(hasSetTextAction() and hasText(string(R.string.provider_detail_paste_bearer_token)))
            .performScrollTo().performTextReplacement(token)
        compose.waitForIdle()
        assertEquals(listOf(token.length), maskedFields().map { it.length })
        assertTrue(maskedFields().single().all { it == '•' })
        assertTrue("the token is in no text or description", isShownNowhere(token))

        compose.onNodeWithContentDescription(string(R.string.show)).performClick()
        compose.waitForIdle()
        assertTrue(maskedFields().isEmpty())
        assertTrue(everyNode().any { it.config.getOrNull(SemanticsProperties.EditableText)?.text == token })
        compose.onNodeWithContentDescription(string(R.string.hide)).performClick()
        compose.waitForIdle()
        assertEquals(1, maskedFields().size)

        // What is saved is what was typed, not what was drawn.
        text(R.string.provider_detail_save_token).performScrollTo().performClick()
        compose.runOnIdle { assertEquals(token, manager.loadManualBearerToken()) }
        assertTrue(isShownNowhere(token))
    }

    // Hole 11: Remove asks first

    @Test fun hole11_removeAsksAndOnlyItsConfirmationRemoves() = signInProvider { manager ->
        manager.saveManualBearerToken("made-up-token-000")
        // The page read the store before the token was put there; open the editor and leave it to read again.
        text(R.string.provider_detail_set_manual_bearer_token).performScrollTo().performClick()
        compose.onNode(hasSetTextAction() and hasText(string(R.string.provider_detail_paste_bearer_token)))
            .performScrollTo().performTextReplacement("made-up-token-000")
        text(R.string.provider_detail_save_token).performScrollTo().performClick()
        compose.waitForIdle()
        text(R.string.provider_detail_token_configured).performScrollTo().assertExists()

        // Cancel leaves the token.
        text(R.string.common_remove).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(1, dialogs())
        inDialog(R.string.provider_detail_remove_bearer_token_title).assertExists()
        compose.runOnIdle { assertEquals("made-up-token-000", manager.loadManualBearerToken()) }
        inDialog(android.R.string.cancel).performClick()
        compose.waitForIdle()
        assertEquals(0, dialogs())
        compose.runOnIdle { assertEquals("made-up-token-000", manager.loadManualBearerToken()) }

        // Back leaves the token.
        text(R.string.common_remove).performScrollTo().performClick()
        compose.waitForIdle()
        pressBack()
        assertEquals(0, dialogs())
        compose.runOnIdle { assertEquals("made-up-token-000", manager.loadManualBearerToken()) }
        text(R.string.provider_detail_token_configured).assertExists()

        // Only the dialog's Remove removes.
        text(R.string.common_remove).performScrollTo().performClick()
        compose.waitForIdle()
        inDialog(R.string.common_remove).performClick()
        compose.waitForIdle()
        assertEquals(0, dialogs())
        compose.runOnIdle { assertNull(manager.loadManualBearerToken()) }
        assertEquals(0, count(R.string.provider_detail_token_configured))
        text(R.string.provider_detail_set_manual_bearer_token).assertExists()
    }

    // A provider's Share: the exported file holds the key and the tokens

    @Test fun share_aProvidersExportIsStagedInItsOwnSweptFolder() = signInProvider { manager ->
        manager.saveManualBearerToken("made-up-token-000")
        val folder = SharedSecretFiles.folder(activity.cacheDir, SharedSecretFiles.Kind.Provider)
        val earlier = File(folder, "made-up-earlier.json").apply { parentFile!!.mkdirs(); writeText("{}") }
        compose.onNodeWithContentDescription(string(R.string.provider_detail_export)).performClick()
        try {
            val staged = File(folder, "Made-up_provider.json")
            compose.waitUntil(5_000) { staged.exists() }
            assertTrue("the export is this provider's", staged.readText().contains("Made-up provider"))
            assertTrue("the file of an earlier share is gone", !earlier.exists())
            assertTrue("nothing is written straight into the shared folder any more",
                !File(activity.cacheDir, "shared/Made-up_provider.json").exists())
        } finally {
            val output = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("input keyevent KEYCODE_BACK")
            android.os.ParcelFileDescriptor.AutoCloseInputStream(output).use { it.readBytes() }
            SharedSecretFiles.sweep(activity.cacheDir)
        }
    }

    // Kept bug 20, fixed: the history shows a URL redacted, and an entry recorded with a hidden part has no Revert

    @Test fun bug20_theHistoryShowsAUrlRedactedAndRevertIsOffWhereTheEarlierValueHasAHiddenPart() {
        val mask = "\u2022\u2022\u2022"
        val log = ConfigAuditLog.get()
        log.clearAll()
        fun entry(key: String, old: String, new: String) = ConfigAuditEntry(UUID.randomUUID().toString(), System.currentTimeMillis(),
            ConfigAuditActor.AGENT, null, "providers", key, ConfigValue.Str(old).jsonString(), ConfigValue.Str(new).jsonString(),
            System.currentTimeMillis(), ConfigAuditStatus.APPLIED, null, null)
        try {
            // One as the history records it now, one as a file from before the fix holds it.
            log.append(entry("providers.made-up-new.customBaseURL", "https://$mask@api.stub.invalid/v1?key=$mask", "https://api.stub.invalid/v2"))
            log.append(entry("providers.made-up-old.customBaseURL", "https://api.stub.invalid/v0",
                "https://made-up-user:made-up-pass@api.stub.invalid/v1?key=test-key-1234567890"))
            val revert = AuditRevertState { AuditRevertOutcome(true) }
            compose.setContent { SenkoTheme { ConfigAuditScreen(revert) } }
            compose.waitUntil(5_000) { count(R.string.logs_config_revert_chip) == 2 }

            assertTrue(isShownNowhere("test-key-1234567890"))
            assertTrue(isShownNowhere("made-up-pass"))
            // The stored value of the older entry is redacted on the way to the screen.
            compose.onAllNodesWithText("https://$mask@api.stub.invalid/v1?key=$mask").assertCountEquals(2)

            val chips = compose.onAllNodesWithText(string(R.string.logs_config_revert_chip))
            val enabled = chips.fetchSemanticsNodes().map { !it.config.contains(SemanticsProperties.Disabled) }
            assertEquals("one entry can be reverted, the one recorded with a hidden part cannot", listOf(false, true), enabled.sorted())
            assertEquals(1, count(R.string.logs_config_revert_hidden_part))
        } finally { log.clearAll() }
    }
}
