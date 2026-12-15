package com.usesenko.app.ui.sandbox

import android.content.Context
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/**
 * The questions the environment page asks before it resets or restores, and that an open
 * question is still there after the activity was recreated
 * (docs/cleanroom/android/sandbox-screens-holes.md, Fixed after the rewrite).
 */
class RootfsQuestionsUiTest {
    @get:Rule val compose = createComposeRule()
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private fun text(id: Int) = context.getString(id)

    private val events = mutableListOf<String>()
    private val installedWithBackup =
        RootfsManagementUiState(
            isInstalled = true, rootfsSize = 1024, hasBackup = true, backupChecked = true,
            // 14 Nov 2023, 22:13 UTC.
            backupSavedAt = 1_700_000_000_000,
        )

    /** The backup's date as the question shows it: the device's own medium date and short time. */
    private val savedAt = java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM, java.text.DateFormat.SHORT)
        .format(java.util.Date(1_700_000_000_000))

    private val shown = androidx.compose.runtime.mutableStateOf(RootfsManagementUiState())

    private fun show(state: RootfsManagementUiState, restoration: StateRestorationTester? = null) {
        shown.value = state
        val page = @androidx.compose.runtime.Composable {
            SenkoTheme {
                RootfsManagementContent(
                    state = shown.value,
                    onBack = { events += "back" },
                    onMirrorCategoryClick = {},
                    onInstall = { events += "install" },
                    onReset = { keep -> events += "reset keep=$keep" },
                    onRestore = { events += "restore" },
                )
            }
        }
        if (restoration != null) restoration.setContent(page) else compose.setContent(page)
    }

    private fun tapRow(label: Int) = compose.onNodeWithText(text(label)).performScrollTo().performClick()

    @Test fun restoreAsksFirstAndOnlyAConfirmedAnswerRestores() {
        show(installedWithBackup)
        tapRow(R.string.rootfs_restore_label)
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertIsDisplayed()
        // The question says which backup: "your saved backup" and its date, not "the last reset".
        compose.onNodeWithText(context.getString(R.string.rootfs_restore_confirm_message, savedAt)).assertIsDisplayed()
        assertEquals(true, savedAt.contains("2023"))
        compose.runOnIdle { assertEquals(emptyList<String>(), events) }

        compose.onNodeWithText(text(R.string.common_cancel)).performClick()
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertDoesNotExist()
        compose.runOnIdle { assertEquals(emptyList<String>(), events) }

        tapRow(R.string.rootfs_restore_label)
        compose.onNodeWithText(text(R.string.backup_tab_restore)).performClick()
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertDoesNotExist()
        compose.runOnIdle { assertEquals(listOf("restore"), events) }
    }

    @Test fun installStartsAtOnceWithoutAQuestion() {
        show(RootfsManagementUiState(isInstalled = false))
        tapRow(R.string.rootfs_install_label)
        compose.runOnIdle { assertEquals(listOf("install"), events) }
        compose.onNodeWithText(text(R.string.common_cancel)).assertDoesNotExist()
    }

    @Test fun anOpenQuestionIsStillOpenAfterTheActivityIsRecreated() {
        val restoration = StateRestorationTester(compose)
        show(installedWithBackup, restoration)
        data class Question(val row: Int, val title: Int, val confirm: Int, val outcome: String)
        val questions = listOf(
            Question(R.string.rootfs_reset_label, R.string.rootfs_reset_confirm_title, R.string.rootfs_reset_confirm_button, "reset keep=false"),
            Question(
                R.string.rootfs_reset_backup_label, R.string.rootfs_reset_backup_confirm_title,
                R.string.rootfs_reset_backup_confirm_button, "reset keep=true",
            ),
            Question(R.string.rootfs_restore_label, R.string.rootfs_restore_confirm_title, R.string.backup_tab_restore, "restore"),
        )
        for (question in questions) {
            events.clear()
            tapRow(question.row)
            compose.onNodeWithText(text(question.title)).assertIsDisplayed()

            restoration.emulateSavedInstanceStateRestore()

            // The same question is open again, nothing was started by the recreation…
            compose.onNodeWithText(text(question.title)).assertIsDisplayed()
            compose.runOnIdle { assertEquals(text(question.title), emptyList<String>(), events) }
            // …and its answer still does what it says.
            compose.onNodeWithText(text(question.confirm)).performClick()
            compose.onNodeWithText(text(question.title)).assertDoesNotExist()
            compose.runOnIdle { assertEquals(listOf(question.outcome), events) }
        }
    }

    @Test fun aClosedPageHasNoQuestionAfterRecreation() {
        val restoration = StateRestorationTester(compose)
        show(installedWithBackup, restoration)
        tapRow(R.string.rootfs_restore_label)
        compose.onNodeWithText(text(R.string.common_cancel)).performClick()
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertDoesNotExist()
        compose.runOnIdle { assertEquals(emptyList<String>(), events) }
    }

    @Test fun aSavedRestoreQuestionWithNoBackupBehindItIsDropped() {
        val restoration = StateRestorationTester(compose)
        show(installedWithBackup, restoration)
        tapRow(R.string.rootfs_restore_label)
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertIsDisplayed()

        // The process died and came back: the question is in the saved state, the page is new
        // and has looked on disk, and there is no backup.
        shown.value = installedWithBackup.copy(hasBackup = false)
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertDoesNotExist()
        // It was dropped, not hidden: a backup that turns up later does not bring it back.
        shown.value = installedWithBackup
        compose.waitForIdle()
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertDoesNotExist()
        compose.runOnIdle { assertEquals(emptyList<String>(), events) }
    }

    @Test fun aSavedRestoreQuestionWaitsForThePageToLookAndThenShowsWhenTheBackupIsThere() {
        val restoration = StateRestorationTester(compose)
        show(installedWithBackup, restoration)
        tapRow(R.string.rootfs_restore_label)

        // Back after process death, before the new page has looked on disk: nothing is known yet,
        // so nothing is asked and nothing is thrown away.
        shown.value = RootfsManagementUiState(isInstalled = true)
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertDoesNotExist()
        // The page has looked and the backup is there: the question is back and still works.
        shown.value = installedWithBackup
        compose.onNodeWithText(text(R.string.rootfs_restore_confirm_title)).assertIsDisplayed()
        compose.onNodeWithText(text(R.string.backup_tab_restore)).performClick()
        compose.runOnIdle { assertEquals(listOf("restore"), events) }
    }
}
