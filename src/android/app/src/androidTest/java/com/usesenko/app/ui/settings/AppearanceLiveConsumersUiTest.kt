package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.SenkoApp
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatScreen
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/** In-memory completed message in the actual ChatScreen; never sends or seeds a database row. */
@RunWith(AndroidJUnit4::class)
class AppearanceLiveConsumersUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun mountedChatMessageRespondsToFontPreferenceAndResets() {
        val activity = compose.activity
        val application = activity.application as SenkoApp
        compose.waitUntil(30_000) {
            application.chatRepositoryOrNull != null && application.providerRepositoryOrNull != null
        }
        val repository = requireNotNull(application.chatRepositoryOrNull)
        val providers = requireNotNull(application.providerRepositoryOrNull)
        val sessionId = "__new__appearance-${UUID.randomUUID()}"
        val prefs = getAppearancePrefs(activity)
        val keys = listOf(KEY_FONT_CHAT_INPUT, KEY_FONT_MESSAGE, KEY_FONT_APP_BASE)
        val previous = keys.associateWith { prefs.all[it] }
        val mounted = mutableStateOf(true)
        var vm: ChatViewModel? = null
        fun assertNotPersisted() = runBlocking {
            assertNull(repository.getSession(sessionId))
            assertEquals(0, repository.messageCount(sessionId))
        }
        assertNotPersisted()
        try {
            assertTrue(prefs.edit().apply { keys.forEach { putInt(it, 0) } }.commit())
            compose.runOnUiThread {
                vm = ViewModelProvider(
                    ChatViewModelStore.ownerFor(sessionId),
                    ChatViewModel.factory(sessionId, repository, providers, activity.applicationContext,
                        memoryRepository = null, skillRepository = null),
                )[ChatViewModel::class.java]
            }
            val viewModel = requireNotNull(vm)
            compose.waitUntil(20_000) { viewModel.sessionLoaded.value }
            val message = ChatMessage(
                id = "appearance-message-${UUID.randomUUID()}", role = "assistant",
                content = "Appearance live **message** sample.", isStreaming = false,
            )
            compose.runOnUiThread { viewModel._messages.value = listOf(message) }
            compose.setContent {
                SenkoTheme {
                    if (mounted.value) ChatScreen(sessionId, repository, providers, onBack = {})
                }
            }
            val renderedText = "Appearance live message sample."
            compose.waitUntil(20_000) {
                compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult))
                    .fetchSemanticsNodes().any { node ->
                        node.config.getOrElse(androidx.compose.ui.semantics.SemanticsProperties.Text) { emptyList() }
                            .any { it.text == renderedText }
                    }
            }
            fun layout(): TextLayoutResult {
                val results = mutableListOf<TextLayoutResult>()
                compose.onNodeWithText(renderedText, useUnmergedTree = true)
                    .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(results)) }
                assertEquals(1, results.size)
                return results.single()
            }
            val input = compose.onNode(hasSetTextAction())
            val inputBefore = input.fetchSemanticsNode()
            val baseline = layout()
            val messageNodeId = compose.onNodeWithText(renderedText, useUnmergedTree = true).fetchSemanticsNode().id
            fun assertSameHostAndContent() {
                assertSame(activity, compose.activity)
                assertEquals(messageNodeId, compose.onNodeWithText(renderedText, useUnmergedTree = true).fetchSemanticsNode().id)
                compose.runOnUiThread {
                    assertSame(viewModel, ViewModelProvider(ChatViewModelStore.ownerFor(sessionId),
                        ChatViewModel.factory(sessionId, repository, providers, activity.applicationContext,
                            memoryRepository = null, skillRepository = null))[ChatViewModel::class.java])
                }
                assertSame(message, viewModel.messages.value.single())
                assertEquals("Appearance live **message** sample.", viewModel.messages.value.single().content)
                assertFalse(viewModel.messages.value.single().isStreaming)
                assertEquals(0, prefs.getInt(KEY_FONT_CHAT_INPUT, -1))
                assertEquals(0, prefs.getInt(KEY_FONT_APP_BASE, -1))
                val currentInput = input.fetchSemanticsNode()
                assertEquals(inputBefore.id, currentInput.id)
                assertEquals(inputBefore.boundsInRoot, currentInput.boundsInRoot)
            }
            compose.runOnUiThread { prefs.edit().putInt(KEY_FONT_MESSAGE, 2).apply() }
            compose.waitUntil(10_000) { layout().layoutInput.style.fontSize.value > baseline.layoutInput.style.fontSize.value }
            val larger = layout()
            assertTrue(larger.layoutInput.style.lineHeight.value > baseline.layoutInput.style.lineHeight.value)
            assertSameHostAndContent()
            compose.runOnUiThread { prefs.edit().putInt(KEY_FONT_MESSAGE, 0).apply() }
            compose.waitUntil(10_000) { layout().layoutInput.style.fontSize == baseline.layoutInput.style.fontSize }
            val reset = layout()
            assertEquals(baseline.layoutInput.style.lineHeight, reset.layoutInput.style.lineHeight)
            assertEquals(baseline.size, reset.size)
            assertSameHostAndContent()
            assertNotPersisted()
            // Concrete real TextLayoutResult measurements, exported with instrumentation evidence.
            File(activity.getExternalFilesDir(null), "appearance-live-consumers.txt").writeText(
                "session=$sessionId\nmessage=${message.id}\n" +
                    listOf("before" to baseline, "large" to larger, "reset" to reset).joinToString("\n") { (name, result) ->
                        "$name font=${result.layoutInput.style.fontSize} line=${result.layoutInput.style.lineHeight} size=${result.size}"
                    } + "\ninput=${inputBefore.boundsInRoot}\nnoPersistedSessionOrMessages=true\n",
            )
        } finally {
            compose.runOnUiThread { mounted.value = false }
            compose.waitForIdle()
            compose.runOnUiThread { ChatViewModelStore.release(sessionId) }
            val editor = prefs.edit()
            previous.forEach { (key, value) ->
                if (value == null) editor.remove(key) else editor.putInt(key, value as Int)
            }
            assertTrue(editor.commit())
            previous.forEach { (key, value) -> assertEquals(value, prefs.all[key]) }
            assertNotPersisted()
        }
    }
}
