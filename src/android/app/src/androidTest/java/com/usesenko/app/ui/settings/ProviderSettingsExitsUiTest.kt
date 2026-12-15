package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ProviderSettingsExitsUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun repository(check: (ProviderRepository) -> Unit) {
        val context = compose.activity
        val name = "provider-exits-" + UUID.randomUUID()
        val database = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        try {
            check(ProviderRepository(context, context.getSharedPreferences(name, 0), database.providerConfigDao(), false))
        } finally {
            database.close()
            context.deleteSharedPreferences(name)
        }
    }

    @Test fun addCustomModelLeavesOnceWhenTheInstanceIsMissing() = repository { repo ->
        var backCount = 0
        compose.setContent { SenkoTheme { AddCustomModelScreen("missing-instance", repo, { backCount++ }) } }
        compose.waitUntil(5000) { backCount > 0 }
        compose.waitForIdle()
        assertEquals(1, backCount)
    }

    @Test fun addModelsLeavesOnceWhenTheGroupIsMissing() = repository { repo ->
        var backCount = 0
        compose.setContent { SenkoTheme { AddModelsToGroupScreen("missing-group", repo, { backCount++ }) } }
        compose.waitUntil(5000) { backCount > 0 }
        compose.waitForIdle()
        assertEquals(1, backCount)
    }

    @Test fun aPersistedDuplicateMemberDoesNotCrashTheGroupScreen() = repository { repo ->
        val group = ModelGroup(id = UUID.randomUUID().toString(), name = "Duplicates",
            memberEntryIds = mutableListOf("same-id", "same-id"))
        repo.addGroup(group)
        compose.setContent { SenkoTheme { ModelGroupDetailScreen(group.id, repo, {}, {}) } }
        // The page drew: its title and its name field both show the group's name.
        compose.onNode(hasText(group.name) and hasSetTextAction().not()).assertExists()
        compose.onNode(hasText(group.name) and hasSetTextAction()).assertExists()
    }

    @Test fun kimiCopiedStateClearsOnANewCode() {
        var code by mutableStateOf("AAAA-1111")
        compose.setContent { SenkoTheme { KimiDeviceLogin(code, "https://example.invalid", {}) } }
        val copied = SemanticsMatcher.expectValue(
            SemanticsProperties.StateDescription,
            compose.activity.getString(R.string.image_copied_toast),
        )
        compose.onNode(copied, useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithText("AAAA-1111").performClick()
        compose.onNode(copied, useUnmergedTree = true).assertExists()
        compose.runOnIdle { code = "BBBB-2222" }
        compose.onNodeWithText("BBBB-2222").assertExists()
        compose.onNode(copied, useUnmergedTree = true).assertDoesNotExist()
    }

    @Test fun kimiCopiedStateOutlivesRecreation() {
        val restoration = StateRestorationTester(compose)
        restoration.setContent { SenkoTheme { KimiDeviceLogin("CCCC-3333", "https://example.invalid", {}) } }
        val copied = SemanticsMatcher.expectValue(
            SemanticsProperties.StateDescription,
            compose.activity.getString(R.string.image_copied_toast),
        )
        compose.onNodeWithText("CCCC-3333").performClick()
        compose.onNode(copied, useUnmergedTree = true).assertExists()
        restoration.emulateSavedInstanceStateRestore()
        compose.onNode(copied, useUnmergedTree = true).assertExists()
    }
}

private fun SemanticsMatcher.not() = SemanticsMatcher("not ($description)") { !matches(it) }
