package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.auth.OAuthManager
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
class ProviderSetupUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private fun text(id: Int) = compose.activity.getString(id)
    private fun tap(id: Int) = compose.onNodeWithText(text(id)).performScrollTo().performClick()
    private fun field(id: Int, value: String) = compose.onNode(hasSetTextAction() and hasText(text(id)))
        .performScrollTo().performTextReplacement(value)
    private fun fixture(block: (ProviderRepository) -> Unit) {
        val context = compose.activity
        val name = "setup-ui-" + UUID.randomUUID()
        val db = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(context, context.getSharedPreferences(name, 0), db.providerConfigDao(), false)
        try { block(repo) }
        finally {
            repo.instances.forEach { repo.removeInstance(it.id) }
            db.close(); context.deleteSharedPreferences(name)
        }
    }

    @Test fun keylessSaveKeepsEditedNameAndReturnsExactIdentity() = fixture { repo ->
        var created: ProviderInstance? = null
        val effects = ProviderSetupSession.Effects(login = { _, _ -> error("No live login") },
            discard = repo::deleteApiKey, save = { plan ->
                repo.addInstance(plan.instance)
                plan.key?.let { repo.saveApiKey(plan.instance.id, it) }
                repo.addInstance(plan.instance.copy(id = "concurrent-provider", label = "Concurrent provider"))
            })
        compose.setContent {
            val config by repo.config.collectAsState()
            SenkoTheme { ProviderSetupForm(ProviderType.openAI, ProviderCredential.apiKey, config.instances,
                effects, onBack = {}, onSaved = { created = it }) }
        }
        field(R.string.add_provider_name_header, " 中文 🙂 ")
        compose.runOnIdle { repo.addInstance(ProviderInstance("external", "OpenAI", ProviderType.openAI, ProviderCredential.apiKey)) }
        compose.onNode(hasSetTextAction() and hasText(text(R.string.add_provider_name_header))).assert(hasText(" 中文 🙂 "))
        tap(R.string.add_provider_connection_options)
        field(R.string.add_provider_custom_api_base_optional, " https://fixture.invalid/api ")
        tap(R.string.provider_detail_responses_api)
        tap(R.string.provider_list_add_provider)
        compose.runOnIdle {
            val value = created!!
            assertNotEquals("concurrent-provider", value.id)
            assertEquals(value, repo.instance(value.id))
            assertEquals(" 中文 🙂 ", value.label)
            assertTrue(value.useResponsesAPI)
            assertEquals("https://fixture.invalid/api", value.customBaseURL)
            assertNull(repo.loadApiKey(value.id))
        }
    }

    @Test fun manualBearerUsesExistingAndroidStorageContract() = fixture { repo ->
        var created: ProviderInstance? = null
        val effects = ProviderSetupSession.Effects(login = { _, _ -> error("No live login") },
            discard = repo::deleteApiKey, save = { plan ->
                repo.addInstance(plan.instance); plan.key?.let { repo.saveApiKey(plan.instance.id, it) }
            })
        compose.setContent { SenkoTheme {
            ProviderSetupForm(ProviderType.anthropic, ProviderCredential.oauth, emptyList(), effects,
                onBack = {}, onSaved = { created = it })
        } }
        tap(R.string.add_provider_use_token_instead)
        field(R.string.add_provider_bearer_token, "  synthetic token  ")
        field(R.string.add_provider_custom_api_base_optional, " https://relay.invalid/anthropic ")
        tap(R.string.provider_list_add_provider)
        compose.runOnIdle {
            val value = created!!
            assertEquals(ProviderCredential.oauth, value.credentialType)
            assertEquals("synthetic token", repo.loadApiKey(value.id))
            assertEquals("https://relay.invalid/anthropic", value.customBaseURL)
        }
    }

    @Test fun singleMethodAndVoiceTemplatesReturnToServiceSelection() = fixture { repo ->
        var closed = 0
        compose.setContent { SenkoTheme { AddProviderScreen(repo, { closed++ }, {}) } }
        compose.onNodeWithText("Google Gemini").performScrollTo().performClick()
        compose.onNode(hasSetTextAction() and hasText(text(R.string.add_provider_name_header))).assertExists()
        compose.activityRule.scenario.onActivity { it.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithText("OpenAI").assertExists()
        tap(R.string.add_provider_voice_services)
        compose.onNodeWithText("ElevenLabs").performScrollTo().performClick()
        tap(R.string.add_provider_connection_options)
        compose.onNode(hasSetTextAction() and hasText(text(R.string.add_provider_custom_api_base_optional)))
            .performScrollTo().assert(hasText("https://api.elevenlabs.io"))
        compose.activityRule.scenario.onActivity { it.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithText("OpenAI").assertExists()
        compose.runOnIdle { assertEquals(0, closed); assertTrue(repo.instances.isEmpty()) }
    }

    @Test fun nativeCleanupRemovesOnlyThePendingCredentialIncludingResponsesAlias() = fixture { repo ->
        val context = compose.activity
        val retained = ProviderInstance("retained-" + UUID.randomUUID(), "Retained", ProviderType.openAI, ProviderCredential.oauth)
        val retainedAuth = OAuthManager.forInstance(context, retained)!!
        retainedAuth.saveManualBearerToken("synthetic-retained")
        try {
            for (type in listOf(ProviderType.anthropic, ProviderType.openAI, ProviderType.openAIResponses, ProviderType.xAI, ProviderType.kimiCode, ProviderType.openRouter)) {
                val id = "pending-" + UUID.randomUUID()
                val instance = ProviderInstance(id, "Pending", if (type == ProviderType.openAIResponses) ProviderType.openAI else type, ProviderCredential.oauth)
                val auth = OAuthManager.forInstance(context, instance)
                try {
                    auth?.saveManualBearerToken("synthetic-pending")
                    repo.saveApiKey(id, "synthetic-mirror")
                    providerSetupEffects(context, type, repo).discard(id)
                    assertFalse(OAuthManager.hasStoredCredential(context, id))
                    assertNull(repo.loadApiKey(id))
                    assertEquals("synthetic-retained", retainedAuth.loadManualBearerToken())
                } finally { auth?.logout(); repo.deleteApiKey(id) }
            }
        } finally { retainedAuth.logout() }
    }
}
