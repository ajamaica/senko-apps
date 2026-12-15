package com.usesenko.app.ui.chat

import android.content.Context
import android.os.Build
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.usesenko.app.SenkoApp
import com.usesenko.app.config.confirm.ConfigConfirmationGate
import com.usesenko.app.config.confirm.ConfirmOutcome
import com.usesenko.app.config.confirm.PendingConfigChange
import com.usesenko.app.config.confirm.PendingConfigChangeItem
import com.usesenko.app.config.ConfigRisk
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.ui.components.ObscuredTouchGuard
import com.usesenko.app.ui.settings.ConfigConfirmDialogHost
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/**
 * The dialogs that let the agent use something drop taps that arrive through another app's window drawn over them,
 * hide such windows where Android allows it, and the tool prompt says which chat is asking.
 */
class ConsentDialogGuardTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val app get() = compose.activity.applicationContext as SenkoApp
    private val prefs get() = compose.activity.getSharedPreferences("offload_permissions", Context.MODE_PRIVATE)
    private var savedContacts: String? = null
    private val filtered = SemanticsMatcher.expectValue(ObscuredTouchGuard.Filtered, true)
    private val overlaysHidden = SemanticsMatcher.expectValue(ObscuredTouchGuard.OverlaysHidden, Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)

    @Before fun asksForContacts() {
        savedContacts = prefs.getString("level_contacts", null)
        prefs.edit().remove("level_contacts").commit()
    }

    @After fun restore() {
        prefs.edit().apply { if (savedContacts == null) remove("level_contacts") else putString("level_contacts", savedContacts) }.commit()
    }

    @Test fun theToolPromptIsGuardedAndNamesItsChat() {
        val session = runBlocking { app.chatRepository.createSession(modelId = "guard-fixture", title = "Guard fixture chat") }
        compose.setContent { OffloadPermissionPrompt() }
        val answer = CoroutineScope(Dispatchers.Default).async {
            OffloadPermissionManager.checkPermission("contacts", "android-contacts", session.id)
        }
        try {
            compose.waitUntil(10_000) { OffloadPermissionManager.pendingRequest.value != null }
            compose.waitUntil(10_000) { runCatching { compose.onNodeWithText("Guard fixture chat").assertExists() }.isSuccess }
            compose.onNodeWithText("android-contacts").assertExists()
            compose.onNode(filtered, useUnmergedTree = true).assertExists()
            compose.onNode(overlaysHidden, useUnmergedTree = true).assertExists()
            compose.onNodeWithTag("permission.deny").performClick()
            assertEquals(false, runBlocking { answer.await() })
        } finally {
            answer.cancel()
            OffloadPermissionManager.clearSessionGrants(session.id)
            runBlocking { app.chatRepository.deleteSession(session.id) }
        }
    }

    @Test fun theActionCardIsGuarded() {
        compose.setContent { ActionConfirmationPrompt() }
        val answer = CoroutineScope(Dispatchers.Default).async {
            OffloadPermissionManager.confirm(OffloadPermissionManager.ActionConfirmation("Reply", "Fixture app", "subject", "detail"), 10_000)
        }
        compose.waitUntil(10_000) { OffloadPermissionManager.pendingConfirmation.value != null }
        compose.onNode(filtered, useUnmergedTree = true).assertExists()
        compose.onNode(overlaysHidden, useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("confirmation.deny").performClick()
        assertEquals(false, runBlocking { answer.await() })
    }

    @Test fun theSettingsChangeConfirmationIsGuarded() {
        compose.setContent { ConfigConfirmDialogHost() }
        val change = PendingConfigChange(items = listOf(PendingConfigChangeItem(displayName = "Fixture", path = "fixture.path",
            oldDisplay = "a", newDisplay = "b", verb = "set", risk = ConfigRisk.NORMAL)), caption = null)
        val answer = CoroutineScope(Dispatchers.Default).async { ConfigConfirmationGate.requestConfirmation(change) }
        compose.waitUntil(10_000) { ConfigConfirmationGate.pending.value != null }
        compose.onNode(filtered, useUnmergedTree = true).assertExists()
        compose.onNode(overlaysHidden, useUnmergedTree = true).assertExists()
        ConfigConfirmationGate.userReject()
        assertEquals(ConfirmOutcome.Rejected, runBlocking { answer.await() })
    }
}
