package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ProviderDetailUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private fun text(id: Int) = compose.activity.getString(id)
    private fun tap(id: Int) = compose.onNodeWithText(text(id)).performScrollTo().performClick()
    private fun field(id: Int, value: String) = compose.onNode(hasSetTextAction() and hasText(text(id)))
        .performScrollTo().performTextReplacement(value)

    private fun fixture(block: (ProviderRepository, ProviderInstance) -> Unit) {
        val context = compose.activity
        val name = "provider-ui-" + UUID.randomUUID()
        val db = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(context, context.getSharedPreferences(name, 0), db.providerConfigDao(), false)
        val instance = ProviderInstance(name, "Fixture Provider", ProviderType.openAI, ProviderCredential.apiKey,
            isEnabled = false, createdAt = 123, customBaseURL = "https://fixture.invalid/v2", appendV1Suffix = false,
            customUserAgent = "Fixture/1", imageEndpointResolved = ImageEndpointMode.chatCompletions, azureMode = true)
        repo.addInstance(instance)
        try { block(repo, instance) }
        finally { repo.removeInstance(instance.id); db.close(); context.deleteSharedPreferences(name) }
    }

    @Test fun editsPreserveOtherSettingsAndCredentialCancelDoesNotSave() = fixture { repo, instance ->
        repo.saveApiKey(instance.id, "synthetic-original")
        compose.setContent { SenkoTheme { ProviderDetailScreen(instance.id, repo, {}) } }
        field(R.string.provider_detail_label, "  Renamed fixture  ")
        compose.runOnIdle { repo.updateInstance(repo.instance(instance.id)!!.copy(isEnabled = true)) }
        tap(R.string.common_save)
        compose.runOnIdle { assertEquals("  Renamed fixture  ", repo.instance(instance.id)!!.label) }
        // An address that is not a web address is refused with its message, and nothing is written.
        field(R.string.provider_detail_custom_api_base, "proxy.invalid/path")
        tap(R.string.provider_detail_save_url_settings)
        compose.onNodeWithText(text(R.string.provider_detail_url_invalid)).assertExists()
        compose.runOnIdle { assertEquals("https://fixture.invalid/v2", repo.instance(instance.id)!!.customBaseURL) }
        field(R.string.provider_detail_custom_api_base, " https://proxy.invalid/path ")
        field(R.string.provider_detail_custom_user_agent, " Fixture/2 ")
        tap(R.string.provider_detail_save_url_settings)
        tap(R.string.provider_detail_responses_api)
        compose.runOnIdle {
            val saved = repo.instance(instance.id)!!
            assertTrue(saved.useResponsesAPI && saved.isEnabled && saved.azureMode)
            // Stored without the white space at the ends.
            assertEquals("https://proxy.invalid/path", saved.customBaseURL)
            assertEquals("Fixture/2", saved.customUserAgent)
            assertFalse(saved.appendV1Suffix); assertEquals(123L, saved.createdAt)
        }
        compose.onNodeWithText(text(R.string.provider_detail_enabled)).performScrollTo().assertIsOn()
        tap(R.string.common_edit)
        field(R.string.provider_list_api_key, "synthetic-discarded")
        tap(R.string.common_cancel)
        compose.runOnIdle { assertEquals("synthetic-original", repo.loadApiKey(instance.id)) }
        tap(R.string.common_edit)
        field(R.string.provider_list_api_key, "synthetic-saved")
        tap(R.string.provider_detail_save_key)
        compose.runOnIdle { assertEquals("synthetic-saved", repo.loadApiKey(instance.id)) }
    }

    @Test fun modelHideDeleteAndProviderDeleteRequireTheirExplicitActions() = fixture { repo, instance ->
        repo.addEntry(ModelEntry(instance.id, LLMModel("fixture-custom", "Custom fixture", "Fixture"), isCustom = true))
        val entry = repo.entriesFor(instance.id).single { it.baseModel.id == "fixture-custom" }
        var backCount = 0
        var visible by mutableStateOf(true)
        compose.setContent {
            SenkoTheme {
                if (visible) ProviderDetailScreen(instance.id, repo, { backCount++; visible = false })
            }
        }
        fun menu() = compose.onNodeWithText("Custom fixture").performScrollTo().performTouchInput { longClick() }
        menu()
        compose.onNodeWithText(text(R.string.provider_detail_hide_model)).performClick()
        compose.runOnIdle {
            val saved = repo.entriesFor(instance.id).firstOrNull { it.id == entry.id }
            assertNotNull("Hide must preserve the stored entry ID; actual entries: ${repo.entriesFor(instance.id).map { it.id to it.baseModel.id }}", saved)
            assertTrue(saved!!.isHidden)
        }
        menu(); compose.onNodeWithText(text(R.string.common_delete)).performClick()
        compose.onNodeWithText(text(R.string.common_cancel)).performClick()
        compose.runOnIdle { assertTrue(repo.entriesFor(instance.id).any { it.id == entry.id }) }
        menu(); compose.onNodeWithText(text(R.string.common_delete)).performClick()
        compose.onNodeWithText(text(R.string.common_delete)).performClick()
        compose.runOnIdle { assertFalse(repo.entriesFor(instance.id).any { it.id == entry.id }) }
        tap(R.string.provider_detail_delete_provider)
        compose.onNodeWithText(text(R.string.common_cancel)).performClick()
        compose.runOnIdle { assertNotNull(repo.instance(instance.id)); assertEquals(0, backCount) }
        tap(R.string.provider_detail_delete_provider)
        compose.onNodeWithText(text(R.string.common_delete)).performClick()
        compose.runOnIdle { assertNull(repo.instance(instance.id)); assertEquals(1, backCount) }
    }

    @Test fun switchingInstanceDropsOldDraftAndMissingInstanceDismissesOnce() = fixture { repo, instance ->
        val second = instance.copy(id = instance.id + "-second", label = "Second fixture")
        repo.addInstance(second)
        try {
            var selected by mutableStateOf(instance.id)
            var backCount = 0
            compose.setContent { SenkoTheme { ProviderDetailScreen(selected, repo, { backCount++ }) } }
            field(R.string.provider_detail_label, "Unsaved first-provider draft")
            compose.runOnIdle { selected = second.id }
            compose.onNode(hasSetTextAction() and hasText(text(R.string.provider_detail_label))).assert(hasText("Second fixture"))
            compose.runOnIdle {
                assertEquals("Fixture Provider", repo.instance(instance.id)!!.label)
                selected = "missing-provider"
            }
            compose.waitUntil(5000) { backCount == 1 }
            compose.waitForIdle()
            assertEquals(1, backCount)
        } finally { repo.removeInstance(second.id) }
    }
}
