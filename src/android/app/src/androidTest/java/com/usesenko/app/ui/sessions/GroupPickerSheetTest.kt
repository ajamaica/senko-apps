package com.usesenko.app.ui.sessions

import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.TextRange
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.FolderEntity
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class GroupPickerSheetTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private var folders by mutableStateOf(emptyList<FolderEntity>())
    private var counts by mutableStateOf(emptyMap<String, Int>())
    private var count by mutableIntStateOf(1)
    private var filed by mutableStateOf(false)
    private var busy by mutableStateOf(false)
    private var failed by mutableStateOf(false)
    private var allowSuggest by mutableStateOf(false)
    private var applyFailed by mutableStateOf(false)
    private var suggestion by mutableStateOf<SessionListViewModel.GroupSuggestion?>(null)
    private val choices = mutableListOf<GroupChoice>()
    private var requests = 0
    private var dismissals = 0
    private fun folder(id: String, name: String, description: String? = null) =
        FolderEntity(id, name, description = description, createdAt = 1, updatedAt = 1)
    private fun text(id: Int, vararg args: Any) = ui.activity.getString(id, *args)
    private fun node(id: String) = ui.onNodeWithTag("group-picker-$id")
    private fun reveal(id: String): SemanticsNodeInteraction {
        node("list").performScrollToNode(hasTestTag("group-picker-$id"))
        return node(id)
    }
    private fun show() = ui.setContent { SenkoTheme {
        GroupPickerSheet(folders, counts, count, filed, { choices += it }, { dismissals++ },
            busy, failed, suggestion, if (allowSuggest) ({ requests++ }) else null, applyFailed)
    } }

    @Test fun titlesAndRemovalFollowSelectionContext() {
        show()
        node("title").assertTextEquals(text(R.string.group_picker_title_move))
        node("remove").assertDoesNotExist()
        ui.runOnIdle { count = 3 }
        node("title").assertTextEquals(text(R.string.group_picker_title_move_n, 3))
        ui.runOnIdle { filed = true }
        node("title").assertTextEquals(text(R.string.group_picker_title_change_n, 3))
        reveal("remove").assertHasClickAction()
        ui.runOnIdle { count = 1 }
        reveal("title").assertTextEquals(text(R.string.group_picker_title_change))
        reveal("remove").performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.RemoveFromGroup), choices) }
    }

    @Test fun blankNameCannotCreateAndManualPayloadIsTrimmed() {
        show()
        reveal("create").assertIsNotEnabled()
        reveal("name").performTextReplacement("   ")
        reveal("create").assertIsNotEnabled()
        reveal("name").performTextReplacement("  Travel  ")
        reveal("description").performTextReplacement("  \t ")
        reveal("create").assertIsEnabled().performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.Create("Travel", null)), choices); assertEquals(0, dismissals) }
    }

    @Test fun pastedDescriptionUsesStorageLimitAndTrimsAtSubmission() {
        show()
        reveal("name").performTextInput("Plans")
        reveal("description").performTextReplacement("x".repeat(140))
        node("description").assertTextContains("x".repeat(FolderEntity.DESC_MAX_CHARS))
        reveal("create").performClick()
        ui.runOnIdle { assertEquals(GroupChoice.Create("Plans", "x".repeat(100)), choices.single()) }
        reveal("description").performTextReplacement("  Detail  ")
        reveal("create").performClick()
        ui.runOnIdle { assertEquals(GroupChoice.Create("Plans", "Detail"), choices.last()) }
    }

    @Test fun duplicateNameUsesFirstMatchingFolderWithoutCreatingTwin() {
        folders = listOf(folder("first", " Work "), folder("second", "work"))
        show()
        reveal("name").performTextReplacement(" wOrK ")
        reveal("create").assertIsNotEnabled()
        reveal("duplicate").assertTextContains(text(R.string.group_duplicate_hint)).performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.Existing("first")), choices) }
    }

    @Test fun destinationSubtitlesAndIdsPreserveUserData() {
        folders = listOf(folder("remove", "Group %@", "A custom detail"), folder("counted", "Counted", " "), folder("empty", "Empty"))
        counts = mapOf("remove" to 99, "counted" to 7)
        filed = true
        show()
        val removal = reveal("remove").fetchSemanticsNode().positionInRoot.y
        val first = node("folder:remove").assertIsDisplayed()
        first.assertTextContains("Group %@").assertTextContains("A custom detail")
        // The removal choice is earlier than the first folder even when IDs match a structural key.
        assertTrue(first.fetchSemanticsNode().positionInRoot.y > removal)
        first.performClick()
        reveal("folder:counted").assertTextContains(text(R.string.group_n_chats, 7))
        reveal("folder:empty").assertTextContains(text(R.string.group_empty)).performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.Existing("remove"), GroupChoice.Existing("empty")), choices) }
    }

    @Test fun longListKeepsLastDestinationAndEditorReachable() {
        folders = (1..100).map { folder("id-$it", "Folder $it") }
        show()
        reveal("folder:id-100").assertIsDisplayed().performClick()
        reveal("name").assertIsDisplayed().performTextInput("New destination")
        reveal("create").performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.Existing("id-100"), GroupChoice.Create("New destination", null)), choices) }
    }

    @Test fun createSuggestionNeedsConfirmationAndDoesNotOverwriteTypingOnRecomposition() {
        suggestion = SessionListViewModel.GroupSuggestion.Create("Suggested", "d".repeat(150))
        show()
        node("name").assertTextContains("Suggested")
        node("description").assertTextContains("d".repeat(100))
        ui.runOnIdle { assertTrue(choices.isEmpty()) }
        reveal("name").performTextReplacement("Edited")
        ui.runOnIdle { busy = true; count = 4 }
        node("name").assertTextContains("Edited")
        ui.runOnIdle { suggestion = SessionListViewModel.GroupSuggestion.Create("Second", null) }
        node("name").assertTextContains("Second")
        node("description").assertTextContains("d".repeat(100))
        reveal("create").performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.Create("Second", "d".repeat(100))), choices) }
    }

    @Test fun mergeProposalLeavesDraftAloneAndWaitsForExplicitChoice() {
        show()
        reveal("name").performTextInput("Manual")
        ui.runOnIdle { suggestion = SessionListViewModel.GroupSuggestion.Merge("exact-id", "Existing") }
        node("name").assertTextContains("Manual")
        ui.runOnIdle { assertTrue(choices.isEmpty()) }
        reveal("merge").assertTextContains(text(R.string.group_suggest_merge, "Existing")).performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.Existing("exact-id")), choices) }
    }

    @Test fun suggestIsOptionalAndBusyRetryStateDoesNotBlockManualCreation() {
        show()
        node("suggest").assertDoesNotExist()
        ui.runOnIdle { allowSuggest = true }
        reveal("suggest").performClick()
        ui.runOnIdle { assertEquals(1, requests); busy = true }
        node("suggest").assertIsNotEnabled()
        ui.onNode(hasProgressBarRangeInfo(ProgressBarRangeInfo.Indeterminate)).assertExists()
        reveal("name").performTextInput("Manual while busy")
        reveal("create").assertIsEnabled()
        ui.runOnIdle { busy = false; failed = true }
        reveal("suggest").assertTextContains(text(R.string.group_suggest_failed)).performClick()
        ui.runOnIdle { assertEquals(2, requests) }
        reveal("create").performClick()
        ui.runOnIdle { assertEquals(listOf(GroupChoice.Create("Manual while busy", null)), choices) }
    }

    @Test fun nativeTextFieldKeepsCursorAcrossParentRecomposition() {
        show()
        reveal("name").performTextInput("abcdef")
        node("name").performTextInputSelection(TextRange(3))
        ui.runOnIdle { failed = true; count = 2 }
        node("name").assert(SemanticsMatcher.expectValue(SemanticsProperties.TextSelectionRange, TextRange(3)))
        node("name").performTextInput("Z")
        reveal("create").performClick()
        ui.runOnIdle { assertEquals(GroupChoice.Create("abcZdef", null), choices.single()) }
    }

    @Test fun systemBackDismissesWithoutEmittingAChoice() {
        show()
        node("title").assertIsDisplayed()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        ui.waitForIdle()
        ui.waitUntil { dismissals == 1 }
        ui.runOnIdle { assertTrue(choices.isEmpty()) }
    }

    @Test fun aFailedMoveIsShownOutsideTheListWhereverItIsScrolled() {
        folders = (1..40).map { folder("f$it", "Made-up folder $it") }
        show()
        reveal("folder:f40")
        ui.runOnIdle { applyFailed = true }
        val message = ui.onNode(hasText(text(R.string.group_apply_failed)))
        message.assertIsDisplayed()
        // Outside the scrolling list, so it is on screen however far the list was scrolled.
        assertTrue(message.fetchSemanticsNode().let { node ->
            generateSequence(node.parent) { it.parent }.none { it.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.TestTag) == "group-picker-list" }
        })
        ui.runOnIdle { applyFailed = false }
        ui.onNode(hasText(text(R.string.group_apply_failed))).assertDoesNotExist()
    }
}
