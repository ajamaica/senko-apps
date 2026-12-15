package com.usesenko.app.ui.components

import android.content.Context
import androidx.activity.ComponentActivity
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.ui.chat.ChatScreenUi
import com.usesenko.app.ui.chat.rememberChatScreenUi
import com.usesenko.app.ui.preview.ArtifactPreviews
import com.usesenko.app.ui.preview.WebViewHolder
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class InAppBrowserHostTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val pinned = "about:blank#fixture"
    private val prefs get() = compose.activity.getSharedPreferences("pinned_artifacts", Context.MODE_PRIVATE)
    private var savedItems: String? = null
    private val close get() = compose.onNodeWithContentDescription(compose.activity.getString(R.string.webpreview_close))

    @Before fun pinFixture() {
        savedItems = prefs.getString("items", null)
        val items = JSONArray().put(JSONObject().put("url", pinned).put("title", "Fixture"))
        prefs.edit().putString("items", items.toString()).commit()
        DeepLinkCoordinator.consumeArtifact()
    }

    @After fun restore() {
        prefs.edit().putString("items", savedItems).commit()
        DeepLinkCoordinator.consumeArtifact()
    }

    private fun showHost() = compose.setContent {
        SenkoTheme { InAppBrowserHost(compose.activity) { Text("Host content") } }
    }

    private fun awaitConsumed() = compose.waitUntil(5000) { DeepLinkCoordinator.pendingArtifact.value == null }

    @Test fun knownIdOpensTheSheetAndClearsThePendingValue() {
        showHost()
        compose.onNodeWithText("Host content").assertExists()
        DeepLinkCoordinator.openArtifact(ArtifactPreviews.id(pinned))
        awaitConsumed()
        compose.waitForIdle()
        close.assertExists()
    }

    @Test fun unknownIdClearsWithoutClosingAnOpenSheet() {
        showHost()
        DeepLinkCoordinator.openArtifact(ArtifactPreviews.id(pinned))
        awaitConsumed()
        compose.waitForIdle()
        DeepLinkCoordinator.openArtifact("unknown")
        awaitConsumed()
        compose.waitForIdle()
        close.assertExists()
        DeepLinkCoordinator.openArtifact(null)
        awaitConsumed()
        compose.waitForIdle()
        close.assertExists()
    }

    @Test fun tappingTheSameArtifactAgainFiresAgain() {
        showHost()
        val id = ArtifactPreviews.id(pinned)
        DeepLinkCoordinator.openArtifact(id)
        awaitConsumed()
        compose.waitForIdle()
        close.performClickAndSettle()
        DeepLinkCoordinator.openArtifact(id)
        awaitConsumed()
        compose.waitForIdle()
        close.assertExists()
    }

    private fun SemanticsNodeInteraction.performClickAndSettle() {
        performClick()
        compose.waitForIdle()
    }

    @Test fun leavingCompositionDestroysThePreview() {
        val holder = createHolder()
        var shown by mutableStateOf(true)
        compose.setContent { SenkoTheme { if (shown) OwnedPreviewSheet(holder) {} } }
        compose.waitForIdle()
        assertFalse(holder.isClosed())
        shown = false
        compose.waitForIdle()
        assertTrue(holder.isClosed())
    }

    @Test fun changingTheUrlDestroysTheOldPreview() {
        val first = createHolder()
        val second = createHolder()
        var holder by mutableStateOf(first)
        compose.setContent { SenkoTheme { OwnedPreviewSheet(holder) {} } }
        compose.waitForIdle()
        holder = second
        compose.waitForIdle()
        assertTrue(first.isClosed())
        assertFalse(second.isClosed())
        compose.runOnUiThread { second.destroy() }
    }

    @Test fun dismissDestroysBeforeCallingBack() {
        val holder = createHolder()
        var closedAtDismiss: Boolean? = null
        compose.setContent { SenkoTheme { OwnedPreviewSheet(holder) { closedAtDismiss = holder.isClosed() } } }
        compose.waitForIdle()
        assertNull(closedAtDismiss)
        close.performClickAndSettle()
        assertEquals(true, closedAtDismiss)
    }

    @Test fun leavingTheChatDestroysItsHtmlPreviewButSwitchingHostsKeepsIt() {
        val holder = createHolder()
        var mounted by mutableStateOf(true)
        lateinit var ui: ChatScreenUi
        compose.setContent { if (mounted) ui = rememberChatScreenUi("host-test") }
        compose.runOnIdle {
            ui.htmlPreview = ChatScreenUi.HtmlPreview(holder, "Page", fullscreen = false)
            ui.htmlPreview = ChatScreenUi.HtmlPreview(holder, "Page", fullscreen = true)
        }
        compose.waitForIdle()
        assertFalse(holder.isClosed())
        compose.runOnIdle { mounted = false }
        compose.waitForIdle()
        assertTrue(holder.isClosed())
    }

    private fun createHolder(): WebViewHolder {
        lateinit var holder: WebViewHolder
        compose.runOnUiThread { holder = WebViewHolder(compose.activity, "about:blank") }
        return holder
    }

    private fun WebViewHolder.isClosed(): Boolean =
        WebViewHolder::class.java.getDeclaredField("closed").run { isAccessible = true; getBoolean(this@isClosed) }
}
