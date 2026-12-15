package com.usesenko.app.ui.settings

import android.content.Context
import android.os.Looper
import android.content.ContextWrapper
import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.agent.SoulFile
import com.usesenko.app.agent.SoulIcon
import com.usesenko.app.agent.SoulMDParser
import com.usesenko.app.agent.SoulMetadata
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.data.repository.SkillDownloadTooLarge
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlin.math.abs
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Drives the holes described in
 * docs/cleanroom/android/settings-skills-soul-holes.md on a device, with the
 * app's real repositories and stores and made-up data. Nothing here reaches a
 * network.
 */
@RunWith(AndroidJUnit4::class)
class SettingsSkillsSoulHolesUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val activity get() = compose.activity
    private fun string(id: Int, vararg args: Any) = activity.getString(id, *args)
    private fun text(value: String) = compose.onNodeWithText(value)
    private fun count(value: String) = compose.onAllNodesWithText(value).fetchSemanticsNodes().size
    private fun countContaining(value: String) =
        compose.onAllNodes(hasText(value, substring = true)).fetchSemanticsNodes().size

    /** A sheet's window can outlive its dismissal by a frame or two; wait for it, then fail if it stays. */
    private fun awaitGone(value: String) {
        compose.waitUntil(5_000) { count(value) == 0 }
        compose.waitForIdle()
    }

    private fun assertDp(expected: Dp, actual: Dp, what: String) {
        assertTrue("$what: expected $expected, was $actual", abs(expected.value - actual.value) <= 0.75f)
    }

    private fun SemanticsNodeInteraction.top(): Dp = getUnclippedBoundsInRoot().top

    // Skills fixtures: the app's own repository; every skill made here is removed again.

    private val skills by lazy { SkillRepository(activity.applicationContext) }
    private val owned = mutableListOf<String>()
    private val sortPrefs get() = activity.getSharedPreferences("skills_prefs", Context.MODE_PRIVATE)

    private fun skillText(name: String, body: String = "No commands.") =
        "---\nname: $name\ndescription: inert fixture\n---\n$body"

    private fun newSkill(name: String, body: String = "No commands."): SkillRepository.Skill {
        val skill = checkNotNull(skills.importFromContent(skillText(name, body)))
        owned += skill.id
        return skill
    }

    private fun unique(prefix: String) = "$prefix-${UUID.randomUUID().toString().take(8)}"

    @Before fun resetSort() { sortPrefs.edit().clear().commit() }

    @After fun cleanUp() {
        owned.forEach(skills::delete)
        sortPrefs.edit().clear().commit()
        if (::identityDirectory.isInitialized) identityDirectory.deleteRecursively()
    }

    // Hole 1: the sort menu of the skills list

    /** Two skills whose name order is the reverse of their age order. */
    private fun twoSkills(): Pair<String, String> {
        val tag = UUID.randomUUID().toString().take(8)
        val olderLaterName = newSkill("zz-hole1-$tag").name
        Thread.sleep(30)
        val newerEarlierName = newSkill("aa-hole1-$tag").name
        return newerEarlierName to olderLaterName
    }

    private fun openSortMenu() {
        compose.onNodeWithContentDescription(string(R.string.filebrowser_sort_by)).performClick()
        compose.waitForIdle()
    }

    private fun isChosen(label: String) =
        text(label).fetchSemanticsNode().config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Selected) == true

    @Test fun hole1_theMenuOffersTwoKeysAndTwoDirectionsAndEachChoiceReordersStoresAndCloses() {
        val (a, z) = twoSkills()
        compose.setContent { SenkoTheme { SkillsManagementScreen(skills, {}) } }
        compose.waitForIdle()
        assertTrue("name ascending by default", text(a).top() < text(z).top())

        openSortMenu()
        assertTrue(isChosen(string(R.string.filebrowser_sort_name)))
        assertFalse(isChosen(string(R.string.filebrowser_sort_modified)))
        // Both directions are offered by name; the one in use is the chosen one (fixed after the rewrite).
        assertTrue(isChosen(string(R.string.filebrowser_sort_ascending)))
        assertFalse(isChosen(string(R.string.filebrowser_sort_descending)))
        text(string(R.string.filebrowser_sort_modified)).performClick()
        compose.waitForIdle()
        assertEquals("the menu closes", 0, count(string(R.string.filebrowser_sort_modified)))
        assertTrue("oldest first", text(z).top() < text(a).top())
        assertTrue(sortPrefs.getBoolean("sort_by_modified", false))
        assertFalse("the direction is not written by a key choice", sortPrefs.contains("sort_ascending"))

        openSortMenu()
        text(string(R.string.filebrowser_sort_descending)).performClick()
        compose.waitForIdle()
        assertEquals("the menu closes", 0, count(string(R.string.filebrowser_sort_descending)))
        assertTrue("newest first", text(a).top() < text(z).top())
        assertFalse(sortPrefs.getBoolean("sort_ascending", true))

        openSortMenu()
        assertTrue(isChosen(string(R.string.filebrowser_sort_descending)))
        assertFalse(isChosen(string(R.string.filebrowser_sort_ascending)))
        text(string(R.string.filebrowser_sort_name)).performClick()
        compose.waitForIdle()
        assertTrue("name descending", text(z).top() < text(a).top())
        assertFalse(sortPrefs.getBoolean("sort_by_modified", true))
        assertFalse(sortPrefs.getBoolean("sort_ascending", true))

        openSortMenu()
        text(string(R.string.filebrowser_sort_descending)).performClick()
        compose.waitForIdle()
        assertTrue("choosing the direction in use keeps it", text(z).top() < text(a).top())
        assertFalse(sortPrefs.getBoolean("sort_ascending", true))
    }

    @Test fun fix19_theSearchAndAnOpenSortMenuOutliveRecreation() {
        val (a, z) = twoSkills()
        val restoration = androidx.compose.ui.test.junit4.StateRestorationTester(compose)
        restoration.setContent { SenkoTheme { SkillsManagementScreen(skills, {}) } }
        compose.onNode(androidx.compose.ui.test.hasSetTextAction()).performTextInput(a.take(6))
        compose.waitForIdle()
        assertEquals(0, count(z))
        openSortMenu()
        restoration.emulateSavedInstanceStateRestore()
        compose.waitForIdle()
        text(string(R.string.filebrowser_sort_modified)).assertExists()
        assertEquals(0, count(z))
        text(a).assertExists()
    }

    @Test fun hole1_choosingTheKeyThatIsAlreadySetStillStoresItAndCloses() {
        twoSkills()
        compose.setContent { SenkoTheme { SkillsManagementScreen(skills, {}) } }
        assertFalse(sortPrefs.contains("sort_by_modified"))
        openSortMenu()
        text(string(R.string.filebrowser_sort_name)).performClick()
        compose.waitForIdle()
        assertEquals(0, count(string(R.string.filebrowser_sort_modified)))
        assertTrue(sortPrefs.contains("sort_by_modified"))
        assertFalse(sortPrefs.getBoolean("sort_by_modified", true))
    }

    @Test fun hole1_theStoredOrderIsWhatTheListOpensWith() {
        val (a, z) = twoSkills()
        sortPrefs.edit().putBoolean("sort_by_modified", true).putBoolean("sort_ascending", true).commit()
        compose.setContent { SenkoTheme { SkillsManagementScreen(skills, {}) } }
        compose.waitForIdle()
        assertTrue("oldest first", text(z).top() < text(a).top())
    }

    // Hole 2: the import sheet

    private val notTheSearchField get() =
        hasSetTextAction() and hasText(string(R.string.skills_search_placeholder)).not()

    private fun SemanticsMatcher.not() = SemanticsMatcher("not ($description)") { !matches(it) }

    private fun openImportSheet() {
        compose.setContent { SenkoTheme { SkillsManagementScreen(skills, {}) } }
        compose.onNodeWithContentDescription(string(R.string.skill_add)).performClick()
        compose.waitForIdle()
        text(string(R.string.skill_import_modal_title)).performClick()
        compose.waitForIdle()
        text(string(R.string.skill_import_tab_file)).assertExists()
    }

    private val importButton get() = string(R.string.skill_import_submit)
    private val cancelButton get() = string(R.string.common_cancel)

    @Test fun hole2_theSheetOpensOnTheFileTabWithOnlyTheChooserButton() {
        openImportSheet()
        text(string(R.string.skill_import_tab_url)).assertExists()
        text(string(R.string.skill_import_tab_paste)).assertExists()
        text(string(R.string.skill_import_file_instruction)).assertExists()
        text(string(R.string.skill_import_file_button)).assertIsEnabled()
        assertEquals(0, count(importButton))
        assertEquals(0, count(cancelButton))
        assertEquals(0, compose.onAllNodes(notTheSearchField).fetchSemanticsNodes().size)
    }

    @Test fun hole2_pasteImportsAValidSkillAsAFileImportAndClosesTheSheet() {
        openImportSheet()
        val name = unique("hole2-paste")
        text(string(R.string.skill_import_tab_paste)).performClick()
        text(string(R.string.skill_import_paste_instruction)).assertExists()
        text(importButton).assertIsNotEnabled()
        text(cancelButton).assertIsEnabled()
        compose.onNode(notTheSearchField).performTextInput("   ")
        text(importButton).assertIsNotEnabled()
        compose.onNode(notTheSearchField).performTextReplacement(skillText(name))
        text(importButton).assertIsEnabled().performClick()
        // The import runs off the main thread: wait for its result.
        compose.waitUntil(5_000) { skills.skills.value.any { it.name == name } }
        val made = skills.skills.value.filter { it.name == name }
        owned += made.map { it.id }
        assertEquals(1, made.size)
        assertEquals(SkillRepository.ImportSource.FILE, made.single().importSource)
        awaitGone(string(R.string.skill_import_tab_paste))
        text(name).assertExists()
    }

    @Test fun hole2_aPasteThatIsNotASkillShowsTheFormatErrorUntilTheTextOrTheTabChanges() {
        openImportSheet()
        val before = skills.skills.value.map { it.id }.toSet()
        val error = string(R.string.skill_import_error_format)
        text(string(R.string.skill_import_tab_paste)).performClick()
        compose.onNode(notTheSearchField).performTextInput("made-up text without a header")
        text(importButton).performClick()
        compose.waitUntil(5_000) { count(error) == 1 }
        text(string(R.string.skill_import_tab_paste)).assertExists()
        assertEquals(before, skills.skills.value.map { it.id }.toSet())

        compose.onNode(notTheSearchField).performTextInput("x")
        assertEquals("typing clears the error", 0, count(error))

        text(importButton).performClick()
        compose.waitUntil(5_000) { count(error) == 1 }
        text(string(R.string.skill_import_tab_url)).performClick()
        assertEquals("changing tab clears the error", 0, count(error))
        text(string(R.string.skill_import_tab_paste)).performClick()
        assertEquals(0, count(error))
        compose.onNode(notTheSearchField and hasText("made-up text", substring = true)).assertExists()
    }

    @Test fun hole2_theUrlTabNeedsTextBeforeImportIsEnabled() {
        openImportSheet()
        text(string(R.string.skill_import_tab_url)).performClick()
        text(string(R.string.skill_import_url_instruction)).assertExists()
        text(importButton).assertIsNotEnabled()
        compose.onNode(notTheSearchField).performTextInput("   ")
        text(importButton).assertIsNotEnabled()
        compose.onNode(notTheSearchField).performTextReplacement("made-up")
        text(importButton).assertIsEnabled()
        text(string(R.string.skill_import_tab_file)).performClick()
        assertEquals(0, count(importButton))
    }

    @Test fun hole2_cancelClosesTheSheetAndImportsNothing() {
        openImportSheet()
        val name = unique("hole2-cancel")
        val before = skills.skills.value.map { it.id }.toSet()
        text(string(R.string.skill_import_tab_paste)).performClick()
        compose.onNode(notTheSearchField).performTextInput(skillText(name))
        text(cancelButton).performClick()
        compose.waitForIdle()
        awaitGone(string(R.string.skill_import_tab_paste))
        assertEquals(before, skills.skills.value.map { it.id }.toSet())
    }

    // Fixed after the rewrite: one import at a time, off the main thread, limited in size, errors cleared at once

    private val inProgress get() = string(R.string.skill_import_in_progress)
    private val invalidError get() = string(R.string.skill_import_error_invalid)
    private val tooLargeError get() = string(R.string.skill_import_error_too_large_text, 1)
    private fun tab(id: Int) { text(string(id)).performClick(); compose.waitForIdle() }

    /** The import sheet alone, with stand-ins for what it asks of the repository. */
    private fun openSheet(actions: SkillImportActions, onDismiss: () -> Unit = {}) {
        compose.setContent { SenkoTheme { SkillImportSheet(skills, onDismiss, actions) } }
        compose.waitForIdle()
        text(string(R.string.skill_import_tab_file)).assertExists()
    }

    @Test fun import_whileOneImportRunsEveryWayToStartAnotherIsOff() {
        val running = CompletableDeferred<SkillRepository.Skill?>()
        val urlCalls = AtomicInteger()
        val textCalls = AtomicInteger()
        openSheet(SkillImportActions(fromUrl = { _, _ -> urlCalls.incrementAndGet(); running.await() }, fromText = { textCalls.incrementAndGet(); null }))
        tab(R.string.skill_import_tab_paste)
        compose.onNode(notTheSearchField).performTextInput(skillText(unique("import-second")))
        text(importButton).assertIsEnabled()
        tab(R.string.skill_import_tab_url)
        compose.onNode(notTheSearchField).performTextInput("made-up")
        text(importButton).performClick()
        compose.waitUntil(5_000) { urlCalls.get() == 1 }

        // The URL import is held open. Its own button says so and is off.
        text(inProgress).assertIsNotEnabled()
        text(inProgress).performClick()
        // The Paste tab's button is off too, and a tap on it starts nothing.
        tab(R.string.skill_import_tab_paste)
        text(inProgress).assertIsNotEnabled()
        text(inProgress).performClick()
        text(cancelButton).assertIsEnabled()
        // So is the file chooser.
        tab(R.string.skill_import_tab_file)
        text(string(R.string.skill_import_file_button)).assertIsNotEnabled()
        compose.waitForIdle()
        assertEquals("one URL import, no second one", 1, urlCalls.get())
        assertEquals("and no paste import beside it", 0, textCalls.get())

        // When it ends, everything is on again.
        running.complete(null)
        compose.waitUntil(5_000) { count(invalidError) == 1 }
        text(string(R.string.skill_import_file_button)).assertIsEnabled()
        tab(R.string.skill_import_tab_paste)
        text(importButton).assertIsEnabled()
    }

    @Test fun import_aNewAttemptClearsThePreviousErrorAtOnce() {
        val second = CompletableDeferred<SkillRepository.Skill?>()
        val calls = AtomicInteger()
        openSheet(SkillImportActions(fromUrl = { _, _ -> if (calls.incrementAndGet() == 1) null else second.await() }, fromText = { null }))
        tab(R.string.skill_import_tab_url)
        compose.onNode(notTheSearchField).performTextInput("made-up")
        text(importButton).performClick()
        compose.waitUntil(5_000) { count(invalidError) == 1 }

        text(importButton).performClick()
        compose.waitUntil(5_000) { calls.get() == 2 }
        compose.waitForIdle()
        assertEquals("the earlier error is gone while the new attempt runs", 0, count(invalidError))
        text(inProgress).assertIsNotEnabled()
        second.complete(null)
        compose.waitUntil(5_000) { count(invalidError) == 1 }
    }

    @Test fun import_aPasteRunsOffTheMainThreadAndItsButtonSaysSoWhileItRuns() {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val onMain = AtomicBoolean(true)
        var dismissed = 0
        val made = SkillRepository.Skill(name = "made-up")
        openSheet(
            SkillImportActions(fromUrl = { _, _ -> null }, fromText = {
                onMain.set(Looper.myLooper() == Looper.getMainLooper())
                entered.countDown()
                release.await(10, TimeUnit.SECONDS)
                made
            }),
            onDismiss = { dismissed++ },
        )
        tab(R.string.skill_import_tab_paste)
        compose.onNode(notTheSearchField).performTextInput(skillText(unique("import-paste")))
        text(importButton).performClick()
        assertTrue(entered.await(5, TimeUnit.SECONDS))
        assertFalse("the pasted skill is imported off the main thread", onMain.get())
        // The main thread is free: the sheet shows that the import runs, and its button is off.
        compose.waitUntil(5_000) { count(inProgress) == 1 }
        text(inProgress).assertIsNotEnabled()
        assertEquals(0, dismissed)
        release.countDown()
        compose.waitUntil(5_000) { dismissed == 1 }
    }

    @Test fun import_pastedTextOverTheLimitIsRefusedAsItIsTypedAndNeverImported() {
        val textCalls = AtomicInteger()
        openSheet(SkillImportActions(fromUrl = { _, _ -> null }, fromText = { textCalls.incrementAndGet(); null }, maxBytes = 64))
        tab(R.string.skill_import_tab_paste)
        // 22 characters of three bytes each: 66 bytes, two over the limit.
        compose.onNode(notTheSearchField).performTextInput("雪".repeat(22))
        // Fixed after the rewrite: the message shows as the text arrives, and Import is off, without a tap.
        compose.waitUntil(5_000) { count(tooLargeError) == 1 }
        text(importButton).assertIsNotEnabled()
        assertEquals(0, textCalls.get())
        // One character fewer fits, and is then judged as a skill like any other text.
        compose.onNode(notTheSearchField).performTextReplacement("雪".repeat(21))
        compose.waitUntil(5_000) { count(tooLargeError) == 0 }
        text(importButton).assertIsEnabled().performClick()
        compose.waitUntil(5_000) { count(string(R.string.skill_import_error_format)) == 1 }
        assertEquals(1, textCalls.get())
    }

    @Test fun import_aPasteThatWouldReplaceTheUsersSkillAsksAndOnlyItsConfirmationImports() {
        val textCalls = AtomicInteger()
        openSheet(SkillImportActions(fromUrl = { _, _ -> null }, fromText = { textCalls.incrementAndGet(); SkillRepository.Skill(name = "made-up") },
            replaces = { "Made-up notes" }))
        tab(R.string.skill_import_tab_paste)
        compose.onNode(notTheSearchField).performTextInput(skillText(unique("import-replace")))
        text(importButton).performClick()
        val title = string(R.string.skill_import_replace_title, "Made-up notes")
        compose.waitUntil(5_000) { count(title) == 1 }
        // The sheet is a dialog window too: the question's Cancel is the one in the window that shows the title.
        compose.onNode(androidx.compose.ui.test.hasText(cancelButton) and
            androidx.compose.ui.test.hasAnyAncestor(androidx.compose.ui.test.hasAnyDescendant(androidx.compose.ui.test.hasText(title))))
            .performClick()
        compose.waitUntil(5_000) { count(title) == 0 }
        assertEquals("declining imports nothing", 0, textCalls.get())
        text(importButton).performClick()
        compose.waitUntil(5_000) { count(title) == 1 }
        text(string(R.string.skill_import_replace)).performClick()
        compose.waitUntil(5_000) { textCalls.get() == 1 }
    }

    @Test fun import_aDownloadOverTheLimitIsRefusedWithTheSameMessage() {
        openSheet(SkillImportActions(fromUrl = { _, _ -> throw SkillDownloadTooLarge(1024 * 1024) }, fromText = { null }))
        tab(R.string.skill_import_tab_url)
        compose.onNode(notTheSearchField).performTextInput("made-up")
        text(importButton).performClick()
        compose.waitUntil(5_000) { count(tooLargeError) == 1 }
        text(importButton).assertIsEnabled()
    }

    @Test fun import_aSkillNamedLikeABuiltInOneIsRefusedWithItsOwnMessageAndTheBuiltInOneStays() {
        val builtIn = skills.skills.value.first { it.importSource == SkillRepository.ImportSource.BUNDLED }
        val reserved = string(R.string.skill_import_error_reserved)
        openSheet(SkillImportActions.of(skills))
        tab(R.string.skill_import_tab_paste)
        compose.onNode(notTheSearchField).performTextInput(skillText(builtIn.name, "made-up replacement body"))
        text(importButton).performClick()
        compose.waitUntil(5_000) { count(reserved) == 1 }
        assertEquals(0, count(string(R.string.skill_import_error_format)))
        assertEquals("the built-in skill is as it was", builtIn, skills.skills.value.first { it.id == builtIn.id })
    }

    // Hole 3: the state and effects of the skill page

    @Test fun hole3_deleteAsksFirstAndCancelKeepsTheSkill() {
        val skill = newSkill(unique("hole3-keep"))
        var backs = 0
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, { backs++ }) } }
        text(string(R.string.skill_detail_delete)).performScrollTo().performClick()
        text(string(R.string.skill_delete_confirm_title, skill.name)).assertExists()
        text(string(R.string.skill_delete_confirm_text)).assertExists()
        text(string(R.string.common_cancel)).performClick()
        compose.waitForIdle()
        assertEquals(0, count(string(R.string.skill_delete_confirm_text)))
        assertNotNull(skills.skills.value.firstOrNull { it.id == skill.id })
        assertEquals(0, backs)
    }

    @Test fun hole3_confirmedDeleteRemovesTheSkillAndLeavesExactlyOnce() {
        val skill = newSkill(unique("hole3-delete"))
        var backs = 0
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, { backs++ }) } }
        text(string(R.string.skill_detail_delete)).performScrollTo().performClick()
        text(string(R.string.common_delete)).performClick()
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
        assertNull(skills.skills.value.firstOrNull { it.id == skill.id })
        assertEquals("the delete leaves once and the missing skill does not leave again", 1, backs)
        assertEquals(0, count(string(R.string.skill_delete_confirm_text)))
    }

    @Test fun hole3_aSkillRemovedElsewhereLeavesOnce() {
        val skill = newSkill(unique("hole3-gone"))
        var backs = 0
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, { backs++ }) } }
        text(string(R.string.skill_detail_delete)).performScrollTo().assertExists()
        compose.runOnIdle { skills.delete(skill.id) }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
        assertEquals(1, backs)
        assertEquals(0, count(string(R.string.skill_detail_delete)))
    }

    @Test fun hole3_aFinishedStatusClearsItselfThreeSecondsLater() {
        val skill = newSkill(unique("hole3-status"))
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, {}) } }
        val done = string(R.string.done)
        text(string(R.string.skill_detail_rescan)).performScrollTo()
        compose.mainClock.autoAdvance = false
        text(string(R.string.skill_detail_rescan)).performClick()
        var frames = 0
        while (count(done) == 0 && frames++ < 60) compose.mainClock.advanceTimeByFrame()
        assertEquals("the rescan reports Done", 1, count(done))
        compose.mainClock.advanceTimeBy(2_500)
        assertEquals("still shown before three seconds", 1, count(done))
        compose.mainClock.advanceTimeBy(1_000)
        assertEquals("cleared after three seconds", 0, count(done))
        compose.mainClock.autoAdvance = true
    }

    // Hole 4: the name row of the skill page

    private val nameRow get() = hasText(string(R.string.skill_detail_label_name)) and hasClickAction()

    @Test fun hole4_theNameRowShowsTheNameAndOpensTheRenameDialogUnderItsOwnLabel() {
        val skill = newSkill(unique("hole4-name"))
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, {}) } }
        val row = compose.onNode(nameRow)
        row.assert(hasText(skill.name))
        val label = row.fetchSemanticsNode().config.getOrNull(SemanticsActions.OnClick)?.label
        assertEquals(string(R.string.skill_detail_edit_name_cd), label)
        val descriptions = row.fetchSemanticsNode().config.getOrNull(SemanticsProperties.ContentDescription)
        assertTrue("the pencil is decorative", descriptions.isNullOrEmpty())
        row.performClick()
        text(string(R.string.skill_detail_edit_name_title)).assertExists()
        text(string(R.string.skill_file_save)).assertIsNotEnabled()
    }

    @Test fun hole4_aSavedNameShowsInTheRowAtOnce() {
        val skill = newSkill(unique("hole4-old"))
        val renamed = unique("hole4-new")
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, {}) } }
        compose.onNode(nameRow).performClick()
        compose.onNode(hasSetTextAction()).performTextReplacement("  $renamed  ")
        text(string(R.string.skill_file_save)).assertIsEnabled().performClick()
        compose.waitForIdle()
        assertEquals(renamed, skills.skills.value.single { it.id == skill.id }.name)
        compose.onNode(nameRow).assert(hasText(renamed))
        assertEquals(0, count(string(R.string.skill_detail_edit_name_title)))
    }

    // Hole 5: the description preview of the skill page

    private val descriptionHeader get() = string(R.string.skill_detail_section_description).uppercase(activity.resources.configuration.locales[0])

    @Test fun hole5_thePreviewIsTheFirstFiveNonBlankLinesThenAnEllipsis() {
        val body = "line one\n\nline two\nline three\n\n\nline four\nline five\nline six\nline seven\n"
        val skill = newSkill(unique("hole5-long"), body)
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, {}) } }
        text(descriptionHeader).assertExists()
        assertTrue(countContaining("line one") > 0)
        assertTrue(countContaining("line five") > 0)
        assertEquals(0, countContaining("line six"))
        assertEquals(0, countContaining("line seven"))
        assertTrue("an ellipsis marks the cut", countContaining("…") > 0)
    }

    @Test fun hole5_fiveLinesOrFewerShowWholeWithoutAnEllipsis() {
        val body = "only one\n\nonly two\n"
        val skill = newSkill(unique("hole5-short"), body)
        compose.setContent { SenkoTheme { SkillDetailScreen(skill.id, skills, {}) } }
        text(descriptionHeader).assertExists()
        assertTrue(countContaining("only one") > 0)
        assertTrue(countContaining("only two") > 0)
        // "Update from File…" on the same page ends in an ellipsis; no other text may hold one.
        assertEquals(1, countContaining("…"))
    }

    @Test fun hole5_aSkillWithoutInstructionsHasNoDescriptionGroup() {
        val made = checkNotNull(skills.add(name = unique("hole5-empty"), description = "inert fixture", body = "  \n\n"))
        owned += made.id
        compose.setContent { SenkoTheme { SkillDetailScreen(made.id, skills, {}) } }
        text(string(R.string.skill_detail_label_name)).assertExists()
        assertEquals(0, count(descriptionHeader))
    }

    // Identity fixtures: a private files directory, so the app's own identity is never touched.

    private lateinit var identityDirectory: File
    private lateinit var identityContext: ContextWrapper
    private var identityBacks = 0

    private fun openIdentity(initial: SoulFile?) {
        identityDirectory = File(activity.cacheDir, "identity-holes-${UUID.randomUUID()}").apply { mkdirs() }
        identityContext = object : ContextWrapper(activity) { override fun getFilesDir() = identityDirectory }
        if (initial != null) SoulStore.save(identityContext, initial)
        compose.setContent {
            CompositionLocalProvider(LocalContext provides identityContext) {
                SenkoTheme { SoulSettingsScreen(onBack = { identityBacks++ }) }
            }
        }
    }

    private fun awaitText(value: String) {
        compose.waitUntil(10_000) { compose.onAllNodesWithText(value).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
    }

    private val fixtureIdentity = SoulFile(
        SoulMetadata.DEFAULT.copy(name = "Hole Fixture", style = "Quiet", lang = "en", icon = "🐱"),
        "Fixture instructions\n",
    )

    // Hole 6: loading the identity

    @Test fun hole6_aStoredIdentityIsShownAndIsNotAnEdit() {
        openIdentity(fixtureIdentity)
        awaitText("Hole Fixture")
        text(string(R.string.soul_save)).assertIsNotEnabled()
        text(string(R.string.soul_restore_default)).performScrollTo().assertIsEnabled()
        assertEquals(fixtureIdentity, SoulStore.load(identityContext))
    }

    @Test fun hole6_withNoFileTheDefaultIsWrittenFirstThenShown() {
        openIdentity(null)
        val expected = SoulMDParser.parse(SoulStore.DEFAULT_CONTENT)
        compose.waitUntil(10_000) { SoulStore.fileLocation(identityContext).exists() }
        compose.waitUntil(10_000) {
            compose.onAllNodes(hasSetTextAction() and hasText(expected.metadata.name)).fetchSemanticsNodes().isNotEmpty()
        }
        compose.waitForIdle()
        assertEquals(expected, SoulStore.load(identityContext))
        text(string(R.string.soul_save)).assertIsNotEnabled()
        text(string(R.string.soul_restore_default)).performScrollTo().assertIsEnabled()
    }

    // Hole 7: the identity icon as other screens draw it

    private fun SemanticsNodeInteraction.fontSize() = run {
        val results = mutableListOf<TextLayoutResult>()
        fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action!!(results)
        results.single().layoutInput.style.fontSize
    }

    @Test fun hole7_anEmojiIconIsTextAtTheGivenSizeAndAnEmptyOneIsTheSenkoMark() {
        val icon = mutableStateOf("🦊")
        compose.setContent { SenkoTheme { SoulIconGlyph(icon = icon.value, sizeDp = 40.dp, emojiSp = 27.sp) } }
        assertEquals(27.sp, text("🦊").fontSize())
        compose.runOnIdle { icon.value = "" }
        compose.onNodeWithTag(SOUL_DEFAULT_MARK_TAG, useUnmergedTree = true).assertExists()
        assertEquals(0, count("🦊"))
    }

    @Test fun hole7_anImageIconIsDrawnAtTheGivenSizeWithoutTextOrDescription() {
        val bitmap = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888).apply { eraseColor(0xFF336699.toInt()) }
        val encoded = SoulIcon.encode(bitmap) as SoulIcon.EncodeResult.Success
        compose.setContent {
            SenkoTheme { Box(Modifier.testTag("glyph")) { SoulIconGlyph(icon = encoded.dataUri, sizeDp = 40.dp, emojiSp = 27.sp) } }
        }
        val bounds = compose.onNodeWithTag("glyph").getUnclippedBoundsInRoot()
        assertDp(40.dp, bounds.right - bounds.left, "image width")
        assertDp(40.dp, bounds.bottom - bounds.top, "image height")
        compose.onAllNodesWithTag(SOUL_DEFAULT_MARK_TAG, useUnmergedTree = true).assertCountEquals(0)
        compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.ContentDescription), useUnmergedTree = true)
            .assertCountEquals(0)
        compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.Text), useUnmergedTree = true)
            .assertCountEquals(0)
    }

    // Hole 8: the emoji sheet of the identity editor

    private fun openEmojiSheet() {
        compose.onNodeWithContentDescription(string(R.string.soul_change_icon_cd)).performClick()
        text(string(R.string.soul_icon_choose_emoji)).performClick()
        compose.waitForIdle()
        text(string(R.string.soul_icon_emoji_title)).assertExists()
    }

    private fun suggestion(emoji: String) = compose.onNode(hasText(emoji) and isSelectable())
    private val emojiField get() = compose.onNode(hasSetTextAction() and hasText(string(R.string.soul_icon_emoji_field)))
    private val setButton get() = text(string(R.string.soul_icon_set))

    @Test fun hole8_theSheetOffersSixteenRadioSuggestionsWithTheCurrentOneSelected() {
        openIdentity(fixtureIdentity)
        awaitText("Hole Fixture")
        openEmojiSheet()
        SoulIcon.SUGGESTED_EMOJI.forEach { emoji ->
            val node = suggestion(emoji)
            val bounds = node.getUnclippedBoundsInRoot()
            assertDp(48.dp, bounds.right - bounds.left, "$emoji width")
            assertDp(48.dp, bounds.bottom - bounds.top, "$emoji height")
            assertEquals(Role.RadioButton, node.fetchSemanticsNode().config.getOrNull(SemanticsProperties.Role))
            if (emoji == "🐱") node.assertIsSelected() else node.assertIsNotSelected()
        }
        emojiField.assert(hasText("🐱"))
        setButton.assertIsEnabled()
        text(string(R.string.soul_cancel)).assertIsEnabled()
    }

    @Test fun hole8_aTappedSuggestionOrATypedEmojiBecomesTheChoiceAndOtherTextEmptiesIt() {
        openIdentity(fixtureIdentity)
        awaitText("Hole Fixture")
        openEmojiSheet()
        suggestion("🦊").performClick()
        suggestion("🦊").assertIsSelected()
        suggestion("🐱").assertIsNotSelected()
        emojiField.assert(hasText("🦊"))

        emojiField.performTextReplacement("abc")
        setButton.assertIsNotEnabled()
        suggestion("🦊").assertIsNotSelected()
        compose.onNodeWithTag(SOUL_DEFAULT_MARK_TAG, useUnmergedTree = true).assertExists()

        emojiField.performTextReplacement("🐧")
        suggestion("🐧").assertIsSelected()
        setButton.assertIsEnabled().performClick()
        compose.waitForIdle()
        awaitGone(string(R.string.soul_icon_emoji_title))
        assertTrue("the header shows the new icon", count("🐧") >= 1)
        text(string(R.string.soul_save)).assertIsEnabled()
        assertEquals("nothing is written before Save", fixtureIdentity, SoulStore.load(identityContext))
    }

    @Test fun hole8_cancelKeepsTheIcon() {
        openIdentity(fixtureIdentity)
        awaitText("Hole Fixture")
        openEmojiSheet()
        suggestion("🚀").performClick()
        text(string(R.string.soul_cancel)).performClick()
        compose.waitForIdle()
        awaitGone(string(R.string.soul_icon_emoji_title))
        assertEquals(0, count("🚀"))
        text(string(R.string.soul_save)).assertIsNotEnabled()
    }

    @Test fun hole8_withAnImageIconTheSheetStartsEmptyAndSetIsOff() {
        val bitmap = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888).apply { eraseColor(0xFF336699.toInt()) }
        val encoded = SoulIcon.encode(bitmap) as SoulIcon.EncodeResult.Success
        openIdentity(fixtureIdentity.copy(metadata = fixtureIdentity.metadata.copy(icon = encoded.dataUri)))
        awaitText("Hole Fixture")
        openEmojiSheet()
        SoulIcon.SUGGESTED_EMOJI.forEach { suggestion(it).assertIsNotSelected() }
        setButton.assertIsNotEnabled()
        emojiField.assertExists()
    }

    // Provider fixtures for holes 9 and 10: an in-memory configuration.

    private fun providers(check: (ProviderRepository, androidx.compose.runtime.MutableState<Boolean>) -> Unit) {
        val name = "skills-soul-holes-" + UUID.randomUUID()
        val database = Room.inMemoryDatabaseBuilder(activity, ProviderDatabase::class.java).build()
        val repo = ProviderRepository(activity, activity.getSharedPreferences(name, 0), database.providerConfigDao(), false)
        val visible = mutableStateOf(true)
        try { check(repo, visible) }
        finally {
            compose.runOnIdle { visible.value = false }
            database.close(); activity.deleteSharedPreferences(name)
        }
    }

    private fun instance(label: String) = ProviderInstance(
        id = UUID.randomUUID().toString(), label = label,
        providerType = ProviderType.openAIResponses, credentialType = ProviderCredential.apiKey,
    )

    private fun entry(owner: ProviderInstance, name: String, input: List<String>? = null, output: List<String>? = null) =
        ModelEntry(
            providerInstanceId = owner.id,
            baseModel = LLMModel(
                id = name.lowercase().replace(' ', '-'), displayName = name, provider = "fixture",
                inputModalities = input, outputModalities = output,
            ),
        )

    // Hole 9: the list of the Add Models picker

    private fun addCount(n: Int) = string(R.string.add_models_to_group_add_count, n)

    @Test fun hole9_thePickerListsTheModelsUnderASearchFieldAndCountsTheSelection() = providers { repo, visible ->
        val owner = instance("Hole Nine Provider")
        val first = entry(owner, "Hole Nine Alpha")
        val second = entry(owner, "Hole Nine Beta")
        repo.addInstance(owner); repo.addEntry(first); repo.addEntry(second)
        var backs = 0
        compose.setContent { SenkoTheme { if (visible.value) AddAgentLoopModelsScreen(repo, { backs++ }) } }
        compose.onNode(hasSetTextAction() and hasText(string(R.string.add_models_to_group_search_models))).assertExists()
        text("Hole Nine Provider").assertExists()
        text(addCount(0)).assertIsNotEnabled()
        // Sections open collapsed: one model shows until the provider row is tapped.
        text("Hole Nine Alpha").assertExists()
        assertEquals(0, count("Hole Nine Beta"))
        text("Hole Nine Provider").performClick()
        text("Hole Nine Beta").performClick()
        text(addCount(1)).assertIsEnabled()
        text("Hole Nine Beta").performClick()
        text(addCount(0)).assertIsNotEnabled()
        text("Hole Nine Beta").performClick()
        text("Hole Nine Alpha").performClick()
        text(addCount(2)).performClick()
        compose.runOnIdle {
            // The repository gives stored entries their own ids; read them back by name.
            val stored = listOf("Hole Nine Alpha", "Hole Nine Beta").map { name ->
                repo.config.value.modelEntries.single { it.model.displayName == name }.id
            }
            assertEquals("added in the order the list shows", stored, repo.config.value.agentLoopModelEntryIds.toList())
            assertEquals(1, backs)
        }
    }

    @Test fun hole9_searchNarrowsTheListAndHasItsOwnEmptyText() = providers { repo, visible ->
        val owner = instance("Hole Nine Provider")
        repo.addInstance(owner); repo.addEntry(entry(owner, "Hole Nine Alpha")); repo.addEntry(entry(owner, "Hole Nine Beta"))
        compose.setContent { SenkoTheme { if (visible.value) AddAgentLoopModelsScreen(repo, {}) } }
        val search = hasSetTextAction()
        compose.onNode(search).performTextInput("Beta")
        text("Hole Nine Beta").assertExists()
        assertEquals(0, count("Hole Nine Alpha"))
        compose.onNode(search).performTextReplacement("no such model")
        text(string(R.string.add_models_to_group_no_match)).assertExists()
        assertEquals(0, count(string(R.string.agent_loop_section_no_available_models)))
        compose.onNodeWithContentDescription(string(R.string.add_models_to_group_clear)).performClick()
        text("Hole Nine Alpha").assertExists()
    }

    @Test fun hole9_withNothingLeftToAddThePickerSaysSo() = providers { repo, visible ->
        val owner = instance("Hole Nine Provider")
        val only = entry(owner, "Hole Nine Alpha")
        repo.addInstance(owner); repo.addEntry(only)
        repo.addAgentLoopEntry(repo.config.value.modelEntries.single { it.model.displayName == "Hole Nine Alpha" }.id)
        assertEquals(1, repo.config.value.agentLoopModelEntryIds.size)
        compose.setContent { SenkoTheme { if (visible.value) AddAgentLoopModelsScreen(repo, {}) } }
        text(string(R.string.agent_loop_section_no_available_models)).assertExists()
        assertEquals(0, count("Hole Nine Alpha"))
        text(addCount(0)).assertIsNotEnabled()
        compose.onNode(hasSetTextAction()).assertExists()
    }

    // Hole 10: which models the voice service page lists

    private fun header(id: Int) = string(id).uppercase(activity.resources.configuration.locales[0])

    @Test fun hole10_modelsAreSplitByAudioInputAndAudioOutputAndOthersAreLeftOut() = providers { repo, visible ->
        val owner = instance("Hole Ten Provider")
        val other = instance("Other Provider")
        repo.addInstance(owner); repo.addInstance(other)
        repo.addEntry(entry(owner, "Hole Ten Listener", input = listOf("audio"), output = listOf("text")))
        repo.addEntry(entry(owner, "Hole Ten Speaker", input = listOf("text"), output = listOf("audio")))
        repo.addEntry(entry(owner, "Hole Ten Writer", input = listOf("text"), output = listOf("text")))
        repo.addEntry(entry(other, "Other Listener", input = listOf("audio"), output = listOf("text")))
        var backs = 0
        compose.setContent { SenkoTheme { if (visible.value) ShadowVoiceDetailScreen(owner.id, repo, { backs++ }) } }
        val input = text(header(R.string.voice_service_speech_to_text))
        val output = text(header(R.string.voice_service_text_to_speech))
        val listener = text("Hole Ten Listener")
        val speaker = text("Hole Ten Speaker")
        assertTrue(input.top() < listener.top())
        assertTrue(listener.top() < output.top())
        assertTrue(output.top() < speaker.top())
        assertEquals(0, count("Hole Ten Writer"))
        assertEquals(0, count("Other Listener"))
        assertEquals(0, backs)
    }

    @Test fun hole10_aProviderWithoutVoiceModelsShowsNeitherList() = providers { repo, visible ->
        val owner = instance("Hole Ten Provider")
        repo.addInstance(owner)
        repo.addEntry(entry(owner, "Hole Ten Writer", input = listOf("text"), output = listOf("text")))
        compose.setContent { SenkoTheme { if (visible.value) ShadowVoiceDetailScreen(owner.id, repo, {}) } }
        text(string(R.string.voice_service_show_in_voice_services)).assertExists()
        assertEquals(0, count(header(R.string.voice_service_speech_to_text)))
        assertEquals(0, count(header(R.string.voice_service_text_to_speech)))
    }

    @Test fun hole10_anUnknownProviderLeavesOnceAndDrawsNothing() = providers { repo, visible ->
        var backs = 0
        compose.setContent { SenkoTheme { if (visible.value) ShadowVoiceDetailScreen("no-such-provider", repo, { backs++ }) } }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
        assertEquals(1, backs)
        assertEquals(0, count(string(R.string.voice_service_show_in_voice_services)))
    }

    @Test fun hole10_aProviderRemovedWhileOpenLeavesOnce() = providers { repo, visible ->
        val owner = instance("Hole Ten Provider")
        repo.addInstance(owner)
        var backs = 0
        compose.setContent { SenkoTheme { if (visible.value) ShadowVoiceDetailScreen(owner.id, repo, { backs++ }) } }
        text(string(R.string.voice_service_show_in_voice_services)).assertExists()
        compose.runOnIdle { repo.removeInstance(owner.id) }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
        assertEquals(1, backs)
        assertEquals(0, count(string(R.string.voice_service_show_in_voice_services)))
    }
}
