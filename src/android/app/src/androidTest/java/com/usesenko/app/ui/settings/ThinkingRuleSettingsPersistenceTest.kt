package com.usesenko.app.ui.settings

import android.content.Context
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.thinking.*
import java.util.UUID
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.Rule
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ThinkingRuleSettingsPersistenceTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    @Test fun actualRepositoryPreservesConcurrentFieldsIdentityAndNativePrependOrder() {
        assumeTrue("Dedicated disposable app required", InstrumentationRegistry.getArguments().getString("senkoModelSettingsDisposable") == "true")
        val context = ApplicationProvider.getApplicationContext<Context>()
        val repo = ProviderRepository(context)
        val instance = UUID.randomUUID().toString()
        val owned = mutableListOf<String>()
        try {
            val seed = ThinkingRule(ThinkingRule.Kind.CUSTOM, ThinkingRule.Scope.AllModels,
                ThinkingWireFormat.CustomPath("a", mapOf(ThinkingLevel.HIGH to "high"), "off"), label = "seed")
            owned += repo.saveThinkingRule(instance, seed)
            owned += repo.saveThinkingRule(instance, seed.copy(label = "newer", wireFormat = null))
            val openingRows = repo.thinkingRulesForSettings(instance)
            assertEquals(owned.reversed(), openingRows.map { it.id })
            val runtimeRows = repo.thinkingRules(instance)
            assertEquals(listOf("", ""), runtimeRows.map { it.id })
            assertEquals(openingRows.map { it.copy(id = "") }, runtimeRows)
            val original = openingRows.last()
            val draft = ThinkingRuleDraft(ThinkingRuleEditorRequest(original.id, original, false)).copy(label = "edited")
            val remote = original.copy(wireFormat = ThinkingWireFormat.CustomPath("remote", mapOf(ThinkingLevel.HIGH to "high", ThinkingLevel.ULTRA to "hidden"), "remote off"),
                reasoningEcho = ReasoningEchoPolicy("remote", ReasoningEchoPolicy.Timing.NEVER))
            repo.saveThinkingRule(instance, remote, original.id)
            assertTrue(commitThinkingRule(draft, { repo.thinkingRulesForSettings(instance) }, { rule, id -> repo.saveThinkingRule(instance, rule, id) }))
            val reopened = ProviderRepository(context).thinkingRulesForSettings(instance)
            assertEquals(owned.reversed(), reopened.map { it.id })
            assertNull(reopened.first().wireFormat)
            assertEquals(remote.wireFormat, reopened.last().wireFormat)
            assertEquals(remote.reasoningEcho, reopened.last().reasoningEcho)
            assertEquals("edited", reopened.last().label)
            val copy = ThinkingRuleDraft(ThinkingRuleEditorRequest(null, reopened.last().copy(label = "copy"), true))
            assertTrue(commitThinkingRule(copy, { repo.thinkingRulesForSettings(instance) }, { rule, id ->
                assertNull(id)
                owned += repo.saveThinkingRule(instance, rule, id)
            }))
            val copied = ProviderRepository(context).thinkingRulesForSettings(instance).first()
            assertEquals(owned.last(), copied.id)
            assertNotEquals(original.id, copied.id)
            assertEquals(remote.wireFormat, copied.wireFormat)
            assertEquals(remote.reasoningEcho, copied.reasoningEcho)
            repo.deleteThinkingRule(instance, original.id)
            assertFalse(commitThinkingRule(draft, { repo.thinkingRulesForSettings(instance) }, { rule, id -> repo.saveThinkingRule(instance, rule, id) }))
            assertEquals(listOf(owned.last(), owned[1]), repo.thinkingRulesForSettings(instance).map { it.id })
        } finally { owned.forEach { repo.deleteThinkingRule(instance, it) } }
    }
    @Test fun actualSectionEditsReopensMovesAndDeletesPersistedIdentities() {
        assumeTrue("Dedicated disposable app required", InstrumentationRegistry.getArguments().getString("senkoModelSettingsDisposable") == "true")
        val repo = ProviderRepository(compose.activity)
        val namespace = UUID.randomUUID().toString()
        val instance = ProviderInstance(id = namespace, label = "Settings fixture", providerType = ProviderType.openAI,
            credentialType = ProviderCredential.apiKey)
        val earlier = "Earlier $namespace"
        val later = "Later $namespace"
        val edited = "Edited $namespace"
        val owned = mutableListOf<String>()
        try {
            val seed = ThinkingRule(ThinkingRule.Kind.CUSTOM, ThinkingRule.Scope.AllModels,
                ThinkingWireFormat.ReasoningEffort(null), label = earlier)
            owned += repo.saveThinkingRule(namespace, seed)
            owned += repo.saveThinkingRule(namespace, seed.copy(label = later))
            assertEquals(owned.reversed(), repo.thinkingRulesForSettings(namespace).map { it.id })
            compose.setContent {
                SenkoTheme {
                    Column(Modifier.verticalScroll(rememberScrollState())) { ThinkingRulesSection(instance, repo) }
                }
            }
            compose.onNodeWithText(earlier).assertExists()
            compose.onNodeWithText(later).performClick()
            compose.onNode(hasSetTextAction() and hasText(later)).performTextReplacement(edited)
            compose.onNodeWithText(compose.activity.getString(R.string.common_save)).performClick()
            compose.onNodeWithText(edited).assertExists()
            compose.runOnIdle {
                val rows = repo.thinkingRulesForSettings(namespace)
                assertEquals(owned.reversed(), rows.map { it.id })
                assertEquals(edited, rows.first().label)
            }
            compose.onNodeWithText(edited).performClick()
            compose.onNode(hasSetTextAction() and hasText(edited)).assertExists()
            compose.onNodeWithText(compose.activity.getString(R.string.common_cancel)).performClick()
            compose.onNodeWithContentDescription(compose.activity.getString(R.string.thinking_rules_move_down)).performClick()
            compose.runOnIdle { assertEquals(owned, repo.thinkingRulesForSettings(namespace).map { it.id }) }
            val deleteButtons = compose.onAllNodesWithContentDescription(compose.activity.getString(R.string.common_delete))
            deleteButtons.assertCountEquals(2)
            deleteButtons[1].performClick()
            // Fixed after the rewrite: Delete asks first; Cancel keeps the rule.
            compose.onNodeWithText(compose.activity.getString(R.string.thinking_rules_delete_confirm_text)).assertExists()
            compose.onNodeWithText(compose.activity.getString(R.string.common_cancel)).performClick()
            compose.runOnIdle { assertEquals(owned, repo.thinkingRulesForSettings(namespace).map { it.id }) }
            deleteButtons[1].performClick()
            compose.onNodeWithText(compose.activity.getString(R.string.common_delete)).performClick()
            compose.onNodeWithText(edited).assertDoesNotExist()
            compose.runOnIdle { assertEquals(listOf(owned.first()), repo.thinkingRulesForSettings(namespace).map { it.id }) }
        } finally { owned.forEach { repo.deleteThinkingRule(namespace, it) } }
    }

}
