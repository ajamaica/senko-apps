package com.usesenko.app.ui.settings

import android.content.ContextWrapper
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.agent.SoulFile
import com.usesenko.app.agent.SoulMDParser
import com.usesenko.app.agent.SoulMetadata
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AssistantIdentitySettingsUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private lateinit var context: ContextWrapper
    private lateinit var directory: File
    private var backCalls = 0
    private val initial = SoulFile(SoulMetadata.DEFAULT.copy(name = "Fixture", style = "Quiet", lang = "fr-CA", icon = "🐱"), "Fixture instructions\n")

    private fun open() {
        directory = File(compose.activity.cacheDir, "identity-test-${UUID.randomUUID()}").apply { mkdirs() }
        context = object : ContextWrapper(compose.activity) { override fun getFilesDir() = directory }
        SoulStore.save(context, initial)
        compose.setContent {
            CompositionLocalProvider(LocalContext provides context) {
                SenkoTheme { SoulSettingsScreen(onBack = { backCalls++ }) }
            }
        }
        compose.waitUntil(10_000) { compose.onAllNodesWithText("Fixture").fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
    }

    private fun awaitSaved() {
        compose.waitUntil(10_000) { compose.onAllNodesWithText("Saved").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Saved").assertIsNotEnabled()
    }

    @After fun cleanup() {
        if (::directory.isInitialized) {
            directory.walk().forEach { it.setWritable(true, false) }
            directory.deleteRecursively()
        }
    }

    @Test fun resetCancelAndConfirmRemainUnsavedUntilSave() {
        open()
        compose.onNodeWithText("Reset to default").performScrollTo().performClick()
        compose.onNodeWithText("Cancel").performClick()
        assertEquals(initial, SoulStore.load(context))
        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.onNodeWithText("Reset to default").performScrollTo().performClick()
        compose.onAllNodesWithText("Reset to default").onLast().performClick()
        assertEquals(initial, SoulStore.load(context))
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        awaitSaved()
        assertEquals(SoulMDParser.parse(SoulStore.DEFAULT_CONTENT), SoulStore.load(context))
    }

    @Test fun filesystemFailureKeepsDraftAndRetryPublishesMetadata() {
        open()
        compose.onNodeWithText("Direct").performScrollTo().performClick()
        // The write goes through a temporary file of a fresh name beside SOUL.md, so the folder itself is made
        // read-only: no temporary file can be created, the save fails and the stored identity is untouched.
        val folder = SoulStore.fileLocation(context).parentFile!!
        assertTrue(folder.setWritable(false, false))
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        compose.waitUntil(10_000) {
            compose.onAllNodesWithText("Couldn't save").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithText("Couldn't save").assertIsDisplayed()
        assertEquals(initial, SoulStore.load(context))
        assertEquals(initial.metadata, SoulStore.cachedMetadata.value)
        assertTrue(folder.setWritable(true, false))
        compose.onNodeWithText("OK").performClick()
        compose.onNode(hasText("Direct and brief") and hasSetTextAction()).assertTextContains("Direct and brief")
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        val expected = initial.copy(metadata = initial.metadata.copy(style = "Direct and brief"))
        awaitSaved()
        assertEquals(expected, SoulStore.load(context))
        assertEquals(expected.metadata, SoulStore.cachedMetadata.value)
    }

    @Test fun emojiCancelSaveAndDiscardUseActualStore() {
        open()
        compose.onNodeWithText("fr-CA").performScrollTo().assertIsSelected()
        compose.onNodeWithContentDescription("Change icon").performScrollTo().performClick()
        compose.onNodeWithText("Choose Emoji").performClick()
        compose.onNodeWithText("🐳").assertIsDisplayed()
        compose.onNodeWithText("Cancel").assertIsDisplayed()
        compose.onNodeWithText("Set").assertIsDisplayed()
        compose.onNodeWithText("🐳").performScrollTo().performClick()
        compose.onNodeWithText("Cancel").performScrollTo().performClick()
        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Change icon").performClick()
        compose.onNodeWithText("Choose Emoji").performClick()
        compose.onNodeWithText("🐳").performScrollTo().performClick()
        compose.onNodeWithText("Set").performScrollTo().performClick()
        assertEquals(initial, SoulStore.load(context))
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        awaitSaved()
        assertEquals("🐳", SoulStore.load(context)?.metadata?.icon)
        assertEquals("fr-CA", SoulStore.load(context)?.metadata?.lang)
        compose.onNodeWithText("Direct").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Back").performClick()
        compose.onNodeWithText("Keep editing").performClick()
        assertEquals(0, backCalls)
        compose.onNodeWithContentDescription("Back").performClick()
        compose.onNodeWithText("Discard", substring = false).performClick()
        assertEquals(1, backCalls)
        assertEquals("Quiet", SoulStore.load(context)?.metadata?.style)
    }

    // Fixed after review: the editor lives in a view model; the saved state never carries the icon or the text.

    @Test fun theSavedStateStaysSmallWithA64KIconAndVeryLongInstructions() {
        open()
        val holder = androidx.lifecycle.ViewModelProvider(compose.activity)[SoulIdentityHolder::class.java]
        val icon = "data:image/png;base64," + "A".repeat(65_536 - 22)
        compose.runOnIdle {
            holder.editor.draft = holder.editor.draft.copy(
                metadata = holder.editor.draft.metadata.copy(icon = icon),
                body = "made-up instructions ".repeat(20_000),
            )
        }
        compose.waitForIdle()
        val saved = android.os.Bundle()
        androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().runOnMainSync {
            androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().callActivityOnSaveInstanceState(compose.activity, saved)
        }
        val parcel = android.os.Parcel.obtain()
        val bytes = try { parcel.writeBundle(saved); parcel.dataSize() } finally { parcel.recycle() }
        assertTrue("saved state is $bytes bytes", bytes < 16 * 1024)
        // The edit itself is still there for the page.
        assertEquals(icon, holder.editor.draft.metadata.icon)
    }

    @Test fun aSaveOverAnIdentityChangedMeanwhileAsksAndEachAnswerDoesWhatItSays() {
        open()
        val title = compose.activity.getString(com.usesenko.app.R.string.soul_conflict_title)
        val keepMine = compose.activity.getString(com.usesenko.app.R.string.soul_conflict_keep_mine)
        val useNewer = compose.activity.getString(com.usesenko.app.R.string.soul_conflict_use_newer)
        compose.onNodeWithText("Direct").performScrollTo().performClick()
        val meanwhile = initial.copy(body = "Made-up text the assistant wrote meanwhile\n")
        SoulStore.save(context, meanwhile)
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isNotEmpty() }
        assertEquals("nothing is written while the question is open", meanwhile, SoulStore.load(context))
        compose.onNodeWithText(useNewer).performClick()
        compose.waitForIdle()
        assertEquals(meanwhile, SoulStore.load(context))
        compose.onNodeWithText("Save").assertIsNotEnabled()

        compose.onNodeWithText("Direct").performScrollTo().performClick()
        SoulStore.save(context, initial)
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(keepMine).performClick()
        awaitSaved()
        assertEquals("Direct and brief", SoulStore.load(context)?.metadata?.style)
        assertEquals(meanwhile.body, SoulStore.load(context)?.body)
    }
}
