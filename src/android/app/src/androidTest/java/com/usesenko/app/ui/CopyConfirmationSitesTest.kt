package com.usesenko.app.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.publish.PublishFromPreview
import com.usesenko.app.publish.PublishPreviewStatus
import com.usesenko.app.publish.PublishReply
import com.usesenko.app.publish.PublishUi
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.settings.EnvironmentVariablesScreen
import com.usesenko.app.ui.settings.kit.LocalSettingsNotes
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.webhooks.UrlSection
import com.usesenko.app.ui.webhooks.WebhookTasksViewModel
import com.usesenko.app.webhooks.WebhookBackend
import com.usesenko.app.webhooks.WebhookTask
import com.usesenko.app.webhooks.WebhookTaskStore
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/** Copy buttons that stay on screen say "Copied" in place, and nothing else pops up. */
class CopyConfirmationSitesTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val scratch by lazy { File(context.cacheDir, "copy-sites-${UUID.randomUUID()}").apply { mkdirs() } }

    @After fun cleanUp() {
        scratch.deleteRecursively()
    }

    private fun clip(): ClipData = compose.runOnUiThread {
        compose.activity.getSystemService(ClipboardManager::class.java).primaryClip!!
    }

    private fun clearClip() = compose.runOnUiThread {
        compose.activity.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("", ""))
    }

    private fun sensitive(clip: ClipData) = clip.description.extras?.getBoolean("android.content.extra.IS_SENSITIVE") == true

    /** Taps [button] twice, the second half way through: one confirmation, gone when the first one's time is up. */
    private fun assertConfirmsOnce(button: () -> SemanticsNodeInteraction, copied: String, showing: () -> Unit, resting: () -> Unit) {
        clearClip()
        compose.mainClock.autoAdvance = false
        button().performSemanticsAction(SemanticsActions.OnClick)
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        showing()
        assertEquals(copied, clip().getItemAt(0).text.toString())
        compose.onAllNodes(androidx.compose.ui.test.hasTestTag("senko-passing-note")).assertCountEquals(0)
        compose.mainClock.advanceTimeBy(SenkoMotion.TOAST_SHORT / 2L)
        button().performSemanticsAction(SemanticsActions.OnClick)
        compose.mainClock.advanceTimeBy(SenkoMotion.TOAST_SHORT / 2L)
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 64L)
        resting()
    }

    @Test fun webhookAddressCopyConfirmsInPlace() {
        val url = "https://example.test/hooks/made-up"
        val hook = JSONObject().put("id", "0f8fad5b-d9cb-469f-a165-70867728950e").put("name", "Deploys").put("enabled", true)
            .put("created_at", "2026-01-01T00:00:00Z").put("last_event_at", JSONObject.NULL).put("event_count", 0).put("url", url)
        val store = WebhookTaskStore(context.getSharedPreferences("copy_sites_${UUID.randomUUID()}", Context.MODE_PRIVATE))
        val task = WebhookTask(name = "Deploys", prompt = "triage", webhookId = hook.getString("id"), url = url)
        store.upsert(task)
        val model = WebhookTasksViewModel(
            WebhookBackend { _, _, _ ->
                PublishReply(200, JSONObject().put("subscriber", true).put("webhooks", JSONArray().put(hook)).toString())
            },
            store,
        ) { "one" }
        runBlocking { model.refresh() }
        val notes = SenkoPassingNoteState()
        compose.setContent {
            SenkoTheme {
                CompositionLocalProvider(LocalSettingsNotes provides notes) {
                    androidx.compose.foundation.layout.Column {
                        UrlSection(model, store.all().single(), busy = false, onPlans = {})
                        SenkoPassingNoteHost(notes)
                    }
                }
            }
        }
        val label = context.getString(R.string.webhook_copy_url)
        val word = context.getString(R.string.image_copied_toast)
        assertConfirmsOnce(
            button = { compose.onNode(androidx.compose.ui.test.hasClickAction() and (androidx.compose.ui.test.hasText(label) or androidx.compose.ui.test.hasText(word))) },
            copied = url,
            showing = { compose.onNodeWithText(word).assertTextEquals(word) },
            resting = { compose.onNodeWithText(label).assertTextEquals(label) },
        )
        assertTrue("the address is marked sensitive", sensitive(clip()))
    }

    @Test fun publishedLinkCopyConfirmsInPlaceAndANewResultStartsWithoutIt() {
        val url = "https://made-up.example.test/app"
        val model = PublishFromPreview(null, PublishUi.environment(context, null))
        model.park(PublishFromPreview.State.Done(url))
        val notes = SenkoPassingNoteState()
        compose.setContent {
            SenkoTheme {
                androidx.compose.foundation.layout.Column {
                    PublishPreviewStatus(model, notes)
                    SenkoPassingNoteHost(notes)
                }
            }
        }
        val label = context.getString(R.string.publish_copy_link)
        val word = context.getString(R.string.voice_copied)
        val button = { compose.onNodeWithTag("publish.status.copy") }
        assertConfirmsOnce(
            button = button,
            copied = url,
            showing = { button().assertTextEquals(word) },
            resting = { button().assertTextEquals(label) },
        )
        button().performSemanticsAction(SemanticsActions.OnClick)
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        button().assertTextEquals(word)
        compose.runOnUiThread { model.park(PublishFromPreview.State.Done("$url-2", updated = true)) }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        button().assertTextEquals(label)
    }

    @Test fun variableRowCopyConfirmsInPlace() {
        val name = "MADE_UP_" + UUID.randomUUID().toString().take(8).uppercase()
        val repository = EnvVarRepository(PrivateFiles(context, File(scratch, "files").apply { mkdirs() }))
        assertTrue(repository.add(name, "made-up-value-000"))
        try {
            compose.setContent { SenkoTheme { EnvironmentVariablesScreen(repository, onBack = {}) } }
            val word = context.getString(R.string.image_copied_toast)
            val button = { compose.onNodeWithContentDescription(context.getString(R.string.common_copy)) }
            assertConfirmsOnce(
                button = button,
                copied = "$name=made-up-value-000",
                showing = { button().assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, word)) },
                resting = { button().assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription)) },
            )
            assertTrue("the variable is marked sensitive", sensitive(clip()))
        } finally {
            repository.entries.value.forEach { repository.delete(it.id) }
        }
    }

    private class PrivateFiles(base: Context, private val directory: File) : ContextWrapper(base) {
        override fun getFilesDir(): File = directory
        override fun getDatabasePath(name: String): File = File(directory, name)
    }
}
