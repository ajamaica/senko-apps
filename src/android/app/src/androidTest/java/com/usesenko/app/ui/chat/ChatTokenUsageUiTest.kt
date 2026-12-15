package com.usesenko.app.ui.chat

import androidx.activity.ComponentActivity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.util.UUID
import java.util.Locale

class ChatTokenUsageUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private var session = "token-ui-${UUID.randomUUID()}"
    private var storedSession = false
    private val app get() = compose.activity.application as SenkoApp
    @After fun cleanup() {
        compose.runOnUiThread { ChatViewModelStore.release(session) }
        if (storedSession) runBlocking(Dispatchers.IO) { requireNotNull(app.chatRepositoryOrNull).deleteSession(session) }
    }

    private fun model(withUsage: Boolean = false): ChatViewModel {
        compose.waitUntil(30_000) { app.chatRepositoryOrNull != null && app.providerRepositoryOrNull != null }
        if (withUsage) runBlocking(Dispatchers.IO) {
            val repo = requireNotNull(app.chatRepositoryOrNull)
            session = repo.createSession("fixture", "Token usage test").id
            storedSession = true
            repo.appendMessage(session, "assistant", """[{"type":"text","value":"Inert token fixture"}]""",
                tokenUsage = """{"inputTokens":1200,"outputTokens":37,"cacheReadTokens":300,"cacheCreationTokens":90,"latestContextTokens":2048}""")
        }
        lateinit var model: ChatViewModel
        compose.runOnUiThread {
            model = ViewModelProvider(ChatViewModelStore.ownerFor(session),
                ChatViewModel.factory(session, requireNotNull(app.chatRepositoryOrNull), requireNotNull(app.providerRepositoryOrNull), app, memoryRepository = null, skillRepository = null))[ChatViewModel::class.java]
        }
        compose.waitUntil(20_000) { model.sessionLoaded.value }
        compose.runOnUiThread { model.currentModel = LLMModel(id = "fixture", displayName = "Fixture", provider = "Fixture", supportsReasoning = false) }
        return model
    }

    private fun counter(label: Int, value: String) {
        val text = app.getString(label)
        compose.onNodeWithText(text).performScrollTo().assertIsDisplayed()
        val labelBounds = compose.onNodeWithText(text).fetchSemanticsNode().boundsInRoot
        assertTrue("$text has $value on the same row", compose.onAllNodesWithText(value).fetchSemanticsNodes().any {
            kotlin.math.abs(it.boundsInRoot.center.y - labelBounds.center.y) < labelBounds.height
        })
    }

    @Test fun realViewModelEmptySessionShowsAllCountersAndCloses() {
        val model = model()
        var closes = 0
        compose.setContent { SenkoTheme { TokenUsageSheet(model) { closes++ } } }
        counter(R.string.token_usage_context_used, "0")
        counter(R.string.token_usage_thinking_supported, app.getString(R.string.common_no))
        counter(R.string.token_usage_input_with_cache, "0")
        counter(R.string.token_usage_output, "0")
        counter(R.string.token_usage_cache_read, "0")
        counter(R.string.token_usage_cache_write, "0")
        counter(R.string.token_usage_total_loops, "0")
        compose.onNodeWithContentDescription(app.getString(R.string.standard_sheet_close)).performClick()
        compose.runOnIdle { assertEquals(1, closes) }
    }

    @Test fun realStoredUsageIncludesBothCacheKindsAndLastContext() {
        checkStoredUsage()
    }

    @Test fun realStoredUsageUsesTheDevicesDecimalSeparator() {
        val previous = Locale.getDefault()
        try {
            Locale.setDefault(Locale.GERMANY)
            checkStoredUsage()
        } finally { Locale.setDefault(previous) }
    }

    private fun checkStoredUsage() {
        val model = model(withUsage = true)
        compose.setContent { SenkoTheme { TokenUsageSheet(model) {} } }
        val context = String.format(Locale.getDefault(), "%.1fK", 2.048)
        val input = String.format(Locale.getDefault(), "%.1fK", 1.590)
        compose.waitUntil(10_000) { compose.onAllNodesWithText(context).fetchSemanticsNodes().isNotEmpty() }
        counter(R.string.token_usage_context_used, context)
        counter(R.string.token_usage_input_with_cache, input)
        counter(R.string.token_usage_output, "37")
        counter(R.string.token_usage_cache_read, "300")
        counter(R.string.token_usage_cache_write, "90")
        counter(R.string.token_usage_total_loops, "1")
    }
}
