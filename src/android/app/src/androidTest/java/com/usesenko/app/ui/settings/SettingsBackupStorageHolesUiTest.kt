package com.usesenko.app.ui.settings

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.view.KeyEvent
import android.text.InputType
import android.view.inputmethod.EditorInfo
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.backup.BackupHistory
import com.usesenko.app.backup.BackupImporter
import com.usesenko.app.backup.BackupManifest
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.UsageRecord
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.ui.settings.backup.BackupHistoryDetailScreen
import com.usesenko.app.ui.settings.backup.BackupAndRestoreScreen
import com.usesenko.app.ui.settings.backup.BackupViewModel
import com.usesenko.app.ui.settings.backup.BackupValueRow
import com.usesenko.app.ui.settings.backup.formatTimeOnly
import com.usesenko.app.ui.settings.backup.formatTimestamp
import com.usesenko.app.ui.settings.backup.humanBytes
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.lang.reflect.Proxy
import java.util.UUID
import kotlin.math.abs
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Drives the holes described in
 * docs/cleanroom/android/settings-backup-storage-holes.md on a device, with
 * made-up records, files in a private folder that is removed again, and a
 * stand-in for the chat database. Nothing here reaches a network, a backup
 * destination or the installed app's own data.
 */
@RunWith(AndroidJUnit4::class)
class SettingsBackupStorageHolesUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val activity get() = compose.activity
    private fun string(id: Int, vararg args: Any) = activity.getString(id, *args)
    private fun text(value: String) = compose.onNodeWithText(value)
    private fun count(value: String) = compose.onAllNodesWithText(value).fetchSemanticsNodes().size
    private fun header(id: Int) = compose.onNode(hasText(string(id), ignoreCase = true))
    private fun headers(id: Int) = compose.onAllNodes(hasText(string(id), ignoreCase = true)).fetchSemanticsNodes().size
    private fun inDialog(value: String) = compose.onNode(hasText(value) and hasAnyAncestor(isDialog()))
    private fun dialogs() = compose.onAllNodes(isDialog()).fetchSemanticsNodes().size
    private fun unique(prefix: String) = "$prefix-${UUID.randomUUID().toString().take(8)}"

    private fun SemanticsNodeInteraction.bounds(): DpRect = getUnclippedBoundsInRoot()
    private fun SemanticsNodeInteraction.top() = bounds().top.value
    private fun near(expected: Dp, actual: Dp) = abs(expected.value - actual.value) <= 1f

    /** System Back, sent as a key so that it goes to the window in front (a dialog). */
    private fun pressBack() {
        compose.waitForIdle()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitForIdle()
    }

    private fun everyNode(merged: Boolean = false): List<SemanticsNode> {
        val found = mutableListOf<SemanticsNode>()
        fun walk(node: SemanticsNode) { found += node; node.children.forEach(::walk) }
        compose.onAllNodes(isRoot(), useUnmergedTree = !merged).fetchSemanticsNodes().forEach(::walk)
        return found
    }

    private fun shownTexts(): List<String> = everyNode().flatMap { node ->
        node.config.getOrNull(SemanticsProperties.Text)?.map { it.text }.orEmpty()
    }

    private val scratch by lazy { File(activity.cacheDir, unique("holes6")).apply { mkdirs() } }
    private val preferenceFiles = mutableListOf<String>()

    @After fun cleanUp() {
        scratch.deleteRecursively()
        preferenceFiles.forEach { activity.deleteSharedPreferences(it) }
    }

    // A made-up run. 14 November 2023, a little after ten at night in UTC.
    private val started = 1_700_000_000_000L

    private fun run(
        status: BackupHistory.Status = BackupHistory.Status.SUCCEEDED,
        finishedAt: Long? = started + 233_000,
        destinations: List<BackupHistory.DestinationOutcome> = emptyList(),
        log: List<BackupHistory.LogEntry> = emptyList(),
        totalBytes: Long = 0,
    ) = BackupHistory.Record(
        id = "made-up-record", backupId = "made-up-backup", startedAt = started, finishedAt = finishedAt,
        status = status, categories = listOf("chats", "memory"), totalBytes = totalBytes,
        destinations = destinations, log = log,
    )

    private class Calls { var back = 0; var remove = 0; var skipped = 0 }

    private fun showRun(record: BackupHistory.Record): Calls {
        val calls = Calls()
        compose.setContent {
            SenkoTheme {
                BackupHistoryDetailScreen(record, onBack = { calls.back++ }, onRemove = { calls.remove++ },
                    onOpenSkipped = { calls.skipped++ })
            }
        }
        return calls
    }

    // Hole 1: the page of one backup run and its "remove record" question

    @Test fun hole1_thePageIsTitledByItsStartAndHasSummaryDestinationsAndLogInThisOrder() {
        val calls = showRun(run(
            destinations = listOf(BackupHistory.DestinationOutcome("Made-up place", true)),
            log = listOf(BackupHistory.LogEntry(started + 1_000, "made-up step")),
        ))
        // Once as the page title and once in the Started row.
        assertEquals(2, count(formatTimestamp(started)))
        compose.onNodeWithContentDescription(string(R.string.backup_history_remove)).assertExists()
        val summary = header(R.string.backup_history_summary).top()
        val destinations = header(R.string.backup_history_destinations).top()
        val log = header(R.string.backup_history_log).top()
        assertTrue(summary < destinations && destinations < log)
        assertTrue(text("Made-up place").top() in destinations..log)
        assertTrue(text("made-up step").top() > log)
        assertEquals(0, dialogs())
        assertEquals(0, calls.back + calls.remove + calls.skipped)
    }

    @Test fun hole1_aRunWithoutDestinationsHasNoDestinationsGroup() {
        showRun(run())
        header(R.string.backup_history_summary).assertExists()
        assertEquals(0, headers(R.string.backup_history_destinations))
        header(R.string.backup_history_log).assertExists()
    }

    @Test fun hole1_theBinAsksAndOnlyRemoveActs() {
        val calls = showRun(run())
        val bin = compose.onNodeWithContentDescription(string(R.string.backup_history_remove))
        bin.performClick()
        inDialog(string(R.string.backup_history_remove_title)).assertExists()
        inDialog(string(R.string.backup_history_remove_note)).assertExists()
        inDialog(string(R.string.backup_history_remove)).assertExists()
        inDialog(string(R.string.backup_dest_cancel)).performClick()
        compose.waitForIdle()
        assertEquals(0, dialogs())
        assertEquals(0, calls.remove)

        bin.performClick()
        assertEquals(1, dialogs())
        pressBack()
        assertEquals(0, dialogs())
        assertEquals(0, calls.remove)
        assertEquals(0, calls.back)

        bin.performClick()
        inDialog(string(R.string.backup_history_remove)).performClick()
        compose.waitForIdle()
        assertEquals(1, calls.remove)
        assertEquals(0, dialogs())
        // The question is gone, so a second tap has nothing to land on.
        inDialog(string(R.string.backup_history_remove)).assertDoesNotExist()
        // The page does not leave by itself; its caller does.
        assertEquals(0, calls.back)
        // The record it was given is still shown.
        assertEquals(2, count(formatTimestamp(started)))
    }

    @Test fun hole1_recreationClosesTheQuestionWithoutRemoving() {
        val calls = Calls()
        val record = run()
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            SenkoTheme { BackupHistoryDetailScreen(record, onBack = { calls.back++ }, onRemove = { calls.remove++ }) }
        }
        compose.onNodeWithContentDescription(string(R.string.backup_history_remove)).performClick()
        assertEquals(1, dialogs())
        restoration.emulateSavedInstanceStateRestore()
        compose.waitForIdle()
        assertEquals(0, dialogs())
        assertEquals(0, calls.remove + calls.back)
        assertEquals(2, count(formatTimestamp(started)))
    }

    // Hole 2: the Started and Duration rows of the summary

    @Test fun hole2_startedIsAlwaysThereAndDurationOnlyForAFinishedRun() {
        var record by mutableStateOf(run(status = BackupHistory.Status.RUNNING, finishedAt = null))
        compose.setContent { SenkoTheme { BackupHistoryDetailScreen(record, onBack = {}, onRemove = {}) } }
        text(string(R.string.backup_history_started)).assertExists()
        assertEquals(0, count(string(R.string.backup_history_duration)))

        record = run(totalBytes = 2_500_000)
        compose.waitForIdle()
        val status = text(string(R.string.backup_history_status)).top()
        val startedRow = text(string(R.string.backup_history_started)).top()
        val duration = text(string(R.string.backup_history_duration)).top()
        val size = text(string(R.string.backup_history_size)).top()
        assertTrue(status < startedRow && startedRow < duration && duration < size)
        text("3m 53s").assertExists()
        assertTrue(abs(text("3m 53s").top() - duration) < 12f)
        text(humanBytes(2_500_000)).assertExists()
    }

    @Test fun hole2_aRunThatEndedBeforeItStartedShowsZeroSeconds() {
        showRun(run(finishedAt = started - 5_000))
        text(string(R.string.backup_history_duration)).assertExists()
        text("0s").assertExists()
    }

    // Hole 3: the label-and-value row

    private val rowWidth = 360.dp

    private fun showRow(content: @androidx.compose.runtime.Composable () -> Unit) {
        compose.setContent { SenkoTheme { Box(Modifier.width(rowWidth).testTag("row")) { content() } } }
    }

    @Test fun hole3_theLabelSitsAtTheStartAndTheValueAtTheEnd() {
        showRow { BackupValueRow(label = "Made-up label", value = "made-up value") }
        val row = compose.onNodeWithTag("row").bounds()
        val label = text("Made-up label").bounds()
        val value = text("made-up value").bounds()
        assertTrue(near(rowWidth, row.right - row.left))
        assertTrue(near(SettingsMetrics.RowMinHeight, row.bottom - row.top))
        assertTrue(near(SettingsMetrics.RowHorizontalPadding, label.left - row.left))
        assertTrue(near(SettingsMetrics.RowHorizontalPadding, row.right - value.right))
        // Both are centred on the row's height.
        assertTrue(abs((label.top + label.bottom).value - (row.top + row.bottom).value) <= 2f)
        assertTrue(abs((value.top + value.bottom).value - (row.top + row.bottom).value) <= 2f)
        // Without a click handler nothing in the row can be tapped.
        assertTrue(everyNode(merged = true).none { it.config.contains(SemanticsActions.OnClick) })
    }

    @Test fun hole3_aTapCallsOnClickAndAChevronTakesTheEnd() {
        var taps = 0
        var tappable by mutableStateOf(false)
        showRow {
            BackupValueRow(label = "Made-up label", value = "made-up value", onClick = if (tappable) ({ taps++ }) else null)
        }
        // A row that can be tapped speaks as one node; the value's own place is in the unmerged tree.
        fun valueEnd() = compose.onNodeWithText("made-up value", useUnmergedTree = true).bounds().right
        val plain = compose.onNodeWithTag("row").bounds().right - valueEnd()
        tappable = true
        compose.waitForIdle()
        val withChevron = compose.onNodeWithTag("row").bounds().right - valueEnd()
        // A 4 dp gap and a 20 dp arrow now sit between the value and the row's end padding.
        assertTrue("moved by ${withChevron - plain}", near(24.dp, withChevron - plain))
        compose.onNodeWithText("Made-up label", useUnmergedTree = true).performClick()
        compose.onNodeWithText("made-up value", useUnmergedTree = true).performClick()
        compose.runOnIdle { assertEquals(2, taps) }
        // The arrow is decoration: it has no description.
        assertTrue(everyNode().none { it.config.contains(SemanticsProperties.ContentDescription) })
    }

    @Test fun hole3_contentTakesThePlaceOfTheValue() {
        showRow {
            BackupValueRow(label = "Made-up label", value = "made-up value", content = { Text("made-up content") })
        }
        text("made-up content").assertExists()
        assertEquals(0, count("made-up value"))
        val row = compose.onNodeWithTag("row").bounds()
        assertTrue(near(SettingsMetrics.RowHorizontalPadding, row.right - text("made-up content").bounds().right))
    }

    @Test fun hole3_aRowWithNeitherValueNorContentShowsOnlyItsLabel() {
        showRow { BackupValueRow(label = "Made-up label") }
        assertEquals(listOf("Made-up label"), shownTexts())
        assertTrue(near(SettingsMetrics.RowMinHeight, compose.onNodeWithTag("row").bounds().let { it.bottom - it.top }))
    }

    @Test fun hole3_aLongValueWrapsAndTheRowGrows() {
        val long = (1..12).joinToString(" ") { "made-up-word-$it" }
        var value by mutableStateOf("short")
        showRow { BackupValueRow(label = "Label", value = value) }
        val oneLine = text("short").bounds().let { it.bottom - it.top }
        value = long
        compose.waitForIdle()
        val wrapped = text(long).bounds()
        val row = compose.onNodeWithTag("row").bounds()
        assertTrue(wrapped.bottom - wrapped.top > oneLine * 2)
        assertTrue(row.bottom - row.top > SettingsMetrics.RowMinHeight)
        // The label keeps its place and its one line; the value stays inside the row's end padding.
        assertTrue(near(SettingsMetrics.RowHorizontalPadding, text("Label").bounds().left - row.left))
        assertTrue(wrapped.right <= row.right - SettingsMetrics.RowHorizontalPadding + 1.dp)
        assertTrue(wrapped.left >= text("Label").bounds().right + 11.dp)
    }

    // Hole 4: the status of a run

    private val spinner = SemanticsMatcher("an indeterminate progress indicator") {
        it.config.getOrNull(SemanticsProperties.ProgressBarRangeInfo) == ProgressBarRangeInfo.Indeterminate
    }

    @Test fun hole4_theStatusRowNamesEachOutcomeAndOnlyARunningOneSpins() {
        var status by mutableStateOf(BackupHistory.Status.RUNNING)
        compose.setContent {
            SenkoTheme { BackupHistoryDetailScreen(run(status = status, finishedAt = null), onBack = {}, onRemove = {}) }
        }
        val words = mapOf(
            BackupHistory.Status.RUNNING to R.string.backup_history_running,
            BackupHistory.Status.SUCCEEDED to R.string.backup_status_succeeded,
            BackupHistory.Status.COMPLETED_WITH_ISSUES to R.string.backup_status_issues,
            BackupHistory.Status.FAILED to R.string.backup_status_failed,
        )
        assertEquals(BackupHistory.Status.entries.toSet(), words.keys)
        for (shown in BackupHistory.Status.entries) {
            status = shown
            compose.waitForIdle()
            val label = text(string(R.string.backup_history_status)).bounds()
            for ((other, word) in words) assertEquals("$shown $other", if (other == shown) 1 else 0, count(string(word)))
            val word = text(string(words.getValue(shown))).bounds()
            // The word is in the Status row, at its end.
            assertTrue(abs((word.top + word.bottom).value - (label.top + label.bottom).value) <= 2f)
            assertTrue(word.left > label.right)
            assertEquals(shown.name, if (shown == BackupHistory.Status.RUNNING) 1 else 0,
                compose.onAllNodes(spinner).fetchSemanticsNodes().size)
        }
    }

    // Hole 5: what a destination row says

    @Test fun hole5_aDestinationShowsItsNameWhereItWentAndWhy() {
        val longPath = "content://made-up/" + "folder/".repeat(30) + "file.senkobak"
        showRun(run(destinations = listOf(
            BackupHistory.DestinationOutcome("Made-up place", true, kind = "document", path = "content://made-up/doc"),
            BackupHistory.DestinationOutcome("Made-up server", false, detail = "made-up reason"),
            BackupHistory.DestinationOutcome("Made-up share", true, detail = "made-up note", kind = "smb", path = "backups"),
            BackupHistory.DestinationOutcome("Made-up deep", true, kind = "document", path = longPath),
        )))
        val first = text("Made-up place").performScrollTo().bounds()
        val where = text("DOCUMENT · content://made-up/doc").bounds()
        assertTrue(where.top >= first.bottom)
        assertTrue(near(first.left, where.left))
        // A row with neither kind nor path has no second line; its reason comes straight under the name.
        val second = text("Made-up server").performScrollTo().bounds()
        val why = text("made-up reason").bounds()
        assertTrue(why.top >= second.bottom && why.top - second.bottom < 6.dp)
        // Name, place, then note.
        val third = text("Made-up share").performScrollTo().bounds()
        val place = text("SMB · /backups").bounds()
        val note = text("made-up note").bounds()
        assertTrue(third.bottom <= place.top && place.bottom <= note.top)
        // The place stays on one line however long it is.
        text("Made-up deep").performScrollTo()
        val deep = text("DOCUMENT · $longPath").bounds()
        assertTrue(near(where.bottom - where.top, deep.bottom - deep.top))
        // The names start where a row with an icon starts its label.
        assertTrue(first.left >= SettingsMetrics.LabelInsetWithIcon)
    }

    // Hole 6: one line of a run's log

    @Test fun hole6_theLogIsNewestFirstEachLineWithItsTime() {
        val times = listOf(started + 1_000, started + 62_000, started + 3_723_000)
        showRun(run(log = listOf(
            BackupHistory.LogEntry(times[0], "made-up first step"),
            BackupHistory.LogEntry(times[1], "made-up problem", isProblem = true),
            BackupHistory.LogEntry(times[2], "made-up last step"),
        )))
        assertEquals(0, count(string(R.string.backup_history_no_log)))
        val last = text("made-up last step").performScrollTo().bounds()
        val problem = text("made-up problem").bounds()
        val first = text("made-up first step").bounds()
        assertTrue(last.top < problem.top && problem.top < first.top)
        val clock = text(formatTimeOnly(times[2])).bounds()
        // The time starts the line; the message follows 10 dp after it and starts at the same height.
        assertTrue(clock.right <= last.left)
        assertTrue(near(10.dp, last.left - clock.right))
        assertTrue(near(clock.top, last.top))
        text(formatTimeOnly(times[0])).assertExists()
        text(formatTimeOnly(times[1])).assertExists()
    }

    @Test fun hole6_aLongMessageWrapsBesideItsTime() {
        val long = (1..40).joinToString(" ") { "made-up-$it" }
        showRun(run(log = listOf(
            BackupHistory.LogEntry(started, "short"),
            BackupHistory.LogEntry(started + 1_000, long),
        )))
        val short = text("short").performScrollTo().bounds()
        val wrapped = text(long).performScrollTo().bounds()
        val clock = text(formatTimeOnly(started + 1_000)).bounds()
        assertTrue(wrapped.bottom - wrapped.top > (short.bottom - short.top) * 2)
        // The time keeps its one line at the top of the row; the message keeps its 10 dp distance.
        assertTrue(near(clock.top, wrapped.top))
        assertTrue(near(10.dp, wrapped.left - clock.right))
        assertTrue(clock.bottom - clock.top < (short.bottom - short.top) * 2)
    }

    @Test fun hole6_anEmptyLogSaysSoAndThreeHundredLinesAreAllReachable() {
        var record by mutableStateOf(run())
        compose.setContent { SenkoTheme { BackupHistoryDetailScreen(record, onBack = {}, onRemove = {}) } }
        text(string(R.string.backup_history_no_log)).assertExists()
        record = run(log = (0 until 300).map { BackupHistory.LogEntry(started + it * 1_000L, "made-up line $it") })
        compose.waitForIdle()
        assertEquals(0, count(string(R.string.backup_history_no_log)))
        val newest = text("made-up line 299").performScrollTo().top()
        val oldest = text("made-up line 0").performScrollTo().top()
        text("made-up line 150").assertExists()
        assertTrue(oldest != newest)
    }

    // Hole 9: the caveat under a usage row

    /** A chat database that answers one query and refuses every other one. */
    private fun database(query: String, answer: Any?): ChatDao =
        Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { self, method, arguments ->
            when (method.name) {
                query -> answer
                "equals" -> self === arguments?.get(0)
                "hashCode" -> System.identityHashCode(self)
                "toString" -> "made-up chat database"
                else -> error("unexpected ${method.name}")
            }
        } as ChatDao

    private fun usage(vararg rows: UsageRecord): ChatDao = database("allUsageRecords", rows.toList())

    private fun row(modelId: String?, name: String?, snapshot: Boolean, input: Int) = UsageRecord(
        modelId = modelId, modelDisplayName = name, providerType = null, hasSnapshot = snapshot,
        tokenUsage = """{"inputTokens":$input,"outputTokens":0}""", createdAt = started, sessionId = "made-up-session",
    )

    @Test fun hole9_onlyTheTwoStatesAUserCanActOnGetACaveat() {
        val known = LLMModel.allModels.first()
        val dao = usage(
            row(known.id, "Measured made-up", snapshot = true, input = 1_000),
            row(known.id, "Estimated made-up", snapshot = false, input = 2_000),
            row("made-up-removed-model", "Removed made-up", snapshot = true, input = 3_000),
            row(null, null, snapshot = false, input = 4_000),
        )
        compose.setContent { SenkoTheme { UsageStatsScreen(dao, providerConfig = null, onBack = {}) } }
        compose.waitUntil(5_000) { count(string(R.string.usage_recorded_tokens)) == 1 }
        fun summary(tokens: String) = string(R.string.usage_tokens_summary, tokens)
        val removed = string(R.string.usage_attr_removed)
        val unknown = string(R.string.usage_attr_unknown_session)
        // The caveat is a second line of the row's subtitle.
        text(summary("3k") + "\n" + removed).performScrollTo().assertExists()
        text(summary("4k") + "\n" + unknown).performScrollTo().assertExists()
        text(summary("1k")).performScrollTo().assertExists()
        text(summary("2k")).performScrollTo().assertExists()
        text("Measured made-up").assertExists()
        text("Estimated made-up").assertExists()
        text("Removed made-up").assertExists()
        text(string(R.string.usage_unknown_model)).assertExists()
        val texts = shownTexts()
        assertEquals(1, texts.count { removed in it })
        assertEquals(1, texts.count { unknown in it })
    }

    @Test fun contract_usageWithoutRowsShowsItsEmptyState() {
        compose.setContent { SenkoTheme { UsageStatsScreen(usage(), providerConfig = null, onBack = {}) } }
        compose.waitUntil(5_000) { count(string(R.string.usage_no_usage)) == 1 }
        text(string(R.string.usage_no_usage_footer)).assertExists()
        assertEquals(0, count(string(R.string.usage_recorded_tokens)))
    }

    // Hole 10: the bar of the licence page

    @Test fun hole10_theBarNamesThePageAndGoesBackOncePerTap() {
        var backs = 0
        compose.setContent { SenkoTheme { LicensesScreen(onBack = { backs++ }) } }
        val title = text(string(R.string.licenses_title)).bounds()
        val back = compose.onNodeWithContentDescription(string(R.string.common_back))
        val search = compose.onNodeWithTag("licenses.search").bounds()
        // Back, then the title, on one line above the search field.
        assertTrue(back.bounds().right <= title.left)
        assertTrue(title.bottom <= search.top)
        assertTrue(back.bounds().bottom <= search.top)
        compose.runOnIdle { assertEquals(0, backs) }
        back.performClick()
        compose.runOnIdle { assertEquals(1, backs) }
        back.performClick()
        compose.runOnIdle { assertEquals(2, backs) }
        // The bar holds nothing else that can be tapped or that speaks.
        val described = everyNode().mapNotNull { it.config.getOrNull(SemanticsProperties.ContentDescription) }.flatten()
        assertEquals(listOf(string(R.string.common_back)), described)
    }

    @Test fun contract_theNoticesAreShownAsPlainTextThatOpensNothing() {
        compose.setContent { SenkoTheme { LicensesScreen(onBack = {}) } }
        compose.waitUntil(10_000) { compose.onAllNodes(hasTestTag("licenses.list")).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
        val firstLine = activity.assets.open("licenses/senko-core-licenses.txt").bufferedReader().use { it.readLine() }
        text(firstLine).assertExists()
        val inList = compose.onAllNodes(hasAnyAncestor(hasTestTag("licenses.list")), useUnmergedTree = true)
            .fetchSemanticsNodes()
        assertTrue(inList.size > 3)
        for (node in inList) {
            assertFalse(node.config.contains(SemanticsActions.OnClick))
            for (shown in node.config.getOrNull(SemanticsProperties.Text).orEmpty()) {
                assertTrue(shown.getLinkAnnotations(0, shown.length).isEmpty())
                assertTrue(shown.getStringAnnotations(0, shown.length).isEmpty())
            }
        }
        // The only things to tap are Back and the search field.
        val tappable = everyNode(merged = true).filter { it.config.contains(SemanticsActions.OnClick) }
        assertEquals(2, tappable.size)
    }

    // Hole 11: the top of the About page

    @Test fun hole11_iconNameVersionAndTaglineThenTheLicencesRow() {
        var licences = 0
        var backs = 0
        compose.setContent { SenkoTheme { AboutScreen(onBack = { backs++ }, onLicenses = { licences++ }) } }
        val name = compose.onNode(hasText(string(R.string.app_name)) and SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
        val version = text(string(R.string.about_version_format, BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE.toString()))
        val tagline = text(string(R.string.identity_intro_subtitle_idea))
        val row = text(string(R.string.about_licenses))
        val page = compose.onNode(isRoot()).bounds()
        // The 80 dp icon and its 6 dp of extra room come first, 24 dp under the bar's page start; then 6 dp steps.
        assertTrue(name.top() > text(string(R.string.about_title)).bounds().bottom.value + 80f)
        assertTrue(near(6.dp, version.bounds().top - name.bounds().bottom))
        assertTrue(near(6.dp, tagline.bounds().top - version.bounds().bottom))
        assertTrue(row.top() > tagline.bounds().bottom.value)
        // Each line is centred on the page.
        for (line in listOf(name, version, tagline)) {
            val box = line.bounds()
            assertTrue(abs((box.left + box.right).value - (page.left + page.right).value) <= 2f)
        }
        row.performClick()
        compose.runOnIdle {
            assertEquals(1, licences)
            assertEquals(0, backs)
        }
    }

    /** Review of what the page may show: no link, no source row, nothing but these six texts. */
    @Test fun contract_aboutShowsTheseSixTextsTwoThingsToTapAndNoLink() {
        compose.setContent { SenkoTheme { AboutScreen(onBack = {}, onLicenses = {}) } }
        val expected = listOf(
            string(R.string.about_title),
            string(R.string.app_name),
            string(R.string.about_version_format, BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE.toString()),
            string(R.string.identity_intro_subtitle_idea),
            string(R.string.about_licenses),
            string(R.string.about_licenses_subtitle),
        )
        assertEquals(expected.sorted(), shownTexts().sorted())
        for (shown in shownTexts()) {
            assertFalse(shown, shown.contains("http", ignoreCase = true) || shown.contains("www.", ignoreCase = true))
        }
        // The resources still hold a "links" heading and a repository label from an older page; neither is shown.
        assertEquals(0, count(string(R.string.about_links)))
        assertEquals(0, count(string(R.string.about_github_repository)))
        assertEquals(0, count(string(R.string.about_senko_tagline)))
        val tappable = everyNode(merged = true).filter { it.config.contains(SemanticsActions.OnClick) }
        assertEquals(2, tappable.size)
        for (node in everyNode()) for (shown in node.config.getOrNull(SemanticsProperties.Text).orEmpty()) {
            assertTrue(shown.getLinkAnnotations(0, shown.length).isEmpty())
        }
    }

    // Kept code the reviews ask about: what a removal and a clearing do

    private fun privateFiles(): Context {
        val root = File(scratch, unique("files")).apply { mkdirs() }
        return object : ContextWrapper(activity) {
            override fun getFilesDir(): File = root
            override fun getApplicationContext(): Context = this
        }
    }

    private fun history(context: Context): BackupHistory =
        BackupHistory::class.java.getDeclaredConstructor(Context::class.java).apply { isAccessible = true }.newInstance(context)

    @Test fun contract_removingARecordTakesOnlyThatOneAndIsWrittenAtOnce() {
        val context = privateFiles()
        val now = System.currentTimeMillis()
        val store = history(context)
        val older = BackupHistory.Record(id = "older", backupId = "a", startedAt = now - 60_000, status = BackupHistory.Status.SUCCEEDED)
        val newer = BackupHistory.Record(id = "newer", backupId = "b", startedAt = now - 1_000, status = BackupHistory.Status.FAILED)
        store.upsert(older)
        store.upsert(newer)
        assertEquals(listOf("newer", "older"), store.records().map { it.id })
        store.remove("newer")
        assertEquals(listOf("older"), store.records().map { it.id })
        // A second removal of the same record, as a second tap would ask for, changes nothing.
        store.remove("newer")
        assertEquals(listOf(older), store.records())
        // The file was replaced before remove returned: a fresh reader sees the same list.
        assertEquals(listOf(older), history(context).records())
        assertFalse(File(context.filesDir, "backup-history/records.json.tmp").exists())
    }

    @Test fun contract_oldRunsAreDroppedAndAnUnfinishedOneIsMarkedInterruptedWhenTheListIsRead() {
        val context = privateFiles()
        val now = System.currentTimeMillis()
        val store = history(context)
        store.upsert(BackupHistory.Record(id = "ancient", backupId = "a", startedAt = now - BackupHistory.RETENTION_MS - 60_000,
            status = BackupHistory.Status.SUCCEEDED))
        store.upsert(BackupHistory.Record(id = "running", backupId = "", startedAt = now - 5_000, status = BackupHistory.Status.RUNNING))
        val read = history(context).records()
        assertEquals(listOf("running"), read.map { it.id })
        assertEquals(BackupHistory.Status.FAILED, read.single().status)
        assertEquals(BackupHistory.INTERRUPTED_MARKER, read.single().errorMessage)
        assertTrue(read.single().finishedAt != null)
    }

    private fun put(root: File, path: String, bytes: Int): File =
        File(root, path).apply { parentFile!!.mkdirs(); writeBytes(ByteArray(bytes) { 7 }) }

    @Test fun contract_clearingAChatAsksFirstAndRemovesOnlyThatChatsFilesAndMedia() {
        val context = privateFiles()
        val root = context.filesDir
        val mine = listOf(
            put(root, "senko-sessions/made-up-chat/notes.txt", 2_000),
            put(root, "senko-sessions/made-up-chat/deep/more.txt", 500),
            put(root, "media/2026-01-01/made-up-chat/picture.bin", 1_500),
        )
        val others = listOf(
            put(root, "senko-sessions/other-chat/notes.txt", 100),
            put(root, "media/2026-01-01/other-chat/picture.bin", 100),
            put(root, "senko-runtime/tool.bin", 100),
            put(root, "alpine-rootfs/etc/made-up", 100),
            put(root, "runtime-backups/made-up.tar", 100),
        )
        val dao = database("getSession", null)
        var backs = 0
        compose.setContent {
            CompositionLocalProvider(LocalContext provides context) {
                SenkoTheme { SessionStorageDetailScreen("made-up-chat", dao, onBack = { backs++ }) }
            }
        }
        val clear = string(R.string.storage_clear_session_button)
        compose.waitUntil(5_000) { count(string(R.string.storage_browse_files)) == 1 }
        text(string(R.string.storage_media_row)).assertExists()
        compose.onNode(hasText(clear) and !hasAnyAncestor(isDialog())).performScrollTo().assertIsEnabled().performClick()
        inDialog(string(R.string.storage_clear_confirm_title)).assertExists()
        inDialog(string(R.string.storage_clear_confirm_text)).assertExists()
        inDialog(string(R.string.common_cancel)).performClick()
        compose.waitForIdle()
        assertEquals(0, dialogs())
        assertTrue(mine.all { it.isFile })

        compose.onNode(hasText(clear)).performClick()
        assertEquals(1, dialogs())
        pressBack()
        assertEquals(0, dialogs())
        assertTrue(mine.all { it.isFile })
        assertEquals(0, backs)

        compose.onNode(hasText(clear)).performClick()
        inDialog(string(R.string.storage_clear_confirm_button)).performClick()
        compose.waitUntil(5_000) { count(string(R.string.storage_no_senko_files)) == 1 }
        compose.waitForIdle()
        assertEquals(0, dialogs())
        text(string(R.string.storage_no_media_files)).assertExists()
        assertTrue(mine.none { it.exists() })
        assertFalse(File(root, "senko-sessions/made-up-chat").exists())
        assertFalse(File(root, "media/2026-01-01/made-up-chat").exists())
        assertTrue(others.all { it.isFile })
        // Nothing is left to clear, so the row is off; the page stays.
        compose.onNode(hasText(clear)).assertIsNotEnabled()
        assertEquals(0, backs)
        assertNull(compose.onAllNodes(hasTestTag("storage.cleanup.incomplete")).fetchSemanticsNodes().firstOrNull())
    }

    @Test fun contract_theAppearanceReadersAnswerTheirDefaultsAndTheStoredValue() {
        val file = unique("holes6-appearance")
        preferenceFiles += file
        val context = object : ContextWrapper(activity) {
            override fun getSharedPreferences(name: String, mode: Int): SharedPreferences {
                assertEquals(PREF_APPEARANCE, name)
                return super.getSharedPreferences(file, mode)
            }
        }
        assertEquals("appearance_prefs", PREF_APPEARANCE)
        assertEquals("returnKeyBehavior", KEY_RETURN_KEY_BEHAVIOR)
        assertEquals("keepScreenAwakeDuringTasks", KEY_KEEP_SCREEN_AWAKE)
        assertFalse(returnKeySendsMessage(context))
        assertFalse(keepScreenAwakeEnabled(context))
        val stored = activity.getSharedPreferences(file, Context.MODE_PRIVATE)
        stored.edit().putInt(KEY_RETURN_KEY_BEHAVIOR, 1).putBoolean(KEY_KEEP_SCREEN_AWAKE, true).commit()
        assertTrue(returnKeySendsMessage(context))
        assertTrue(keepScreenAwakeEnabled(context))
        // Only 1 means "send"; any other stored number inserts a line break.
        stored.edit().putInt(KEY_RETURN_KEY_BEHAVIOR, 2).commit()
        assertFalse(returnKeySendsMessage(context))
    }

    // S1: the passphrase typed on the restore tab, on the real page with a made-up encrypted package loaded

    @Suppress("UNCHECKED_CAST")
    private fun <T> modelState(model: BackupViewModel, name: String): MutableStateFlow<T> =
        BackupViewModel::class.java.getDeclaredField(name).apply { isAccessible = true }.get(model) as MutableStateFlow<T>

    // P1: sharing a log file asks first, and hands over a copy from the swept share folder

    private class CapturingContext(base: Context, private val files: File) : ContextWrapper(base) {
        val started = java.util.Collections.synchronizedList(mutableListOf<android.content.Intent>())
        override fun getFilesDir() = files
        override fun startActivity(intent: android.content.Intent) { started += intent }
    }

    private val logText = (1..40).joinToString("\n") { "made-up line $it" }
    private val stagedLog get() = File(activity.cacheDir, "shared/log-export/senko-2026-01-01.log")

    /** The real log page on a made-up log file in a private folder; what it would start is captured instead. */
    private fun openLog(): Pair<CapturingContext, File> {
        val files = File(scratch, "files")
        val log = File(files, "logs/senko-2026-01-01.log").apply { parentFile!!.mkdirs(); writeText(logText) }
        val capture = CapturingContext(activity, files)
        compose.setContent {
            SenkoTheme { CompositionLocalProvider(LocalContext provides capture) { LogDetailScreen(log.name, onBack = {}) } }
        }
        compose.waitUntil(5_000) { count("made-up line 1") == 1 }
        return capture to log
    }

    private fun tapShare() {
        compose.onNode(hasContentDescription(string(R.string.common_share)) and !hasAnyAncestor(isDialog())).performClick()
        compose.waitForIdle()
    }

    @Test fun p1_sharingALogAsksFirstAndCancelAndBackShareNothing() {
        val (capture, _) = openLog()
        try {
            assertEquals(0, dialogs())
            tapShare()
            // The question says what such a file can hold, and nothing has left the app yet.
            inDialog(string(R.string.log_share_confirm_title)).assertExists()
            inDialog(string(R.string.log_share_confirm_text)).assertExists()
            inDialog(string(R.string.common_share)).assertExists()
            assertTrue(capture.started.isEmpty())
            assertFalse(stagedLog.exists())

            inDialog(string(R.string.common_cancel)).performClick()
            compose.waitForIdle()
            assertEquals(0, dialogs())

            tapShare()
            assertEquals(1, dialogs())
            pressBack()
            assertEquals(0, dialogs())

            // Give a share that should not have started the time to show itself.
            compose.mainClock.advanceTimeBy(1_000)
            Thread.sleep(300)
            assertTrue("Cancel and Back start no share", capture.started.isEmpty())
            assertFalse("and stage no copy", stagedLog.exists())
        } finally { stagedLog.delete() }
    }

    @Test fun p1_shareHandsOverACopyFromTheSweptFolderAndTheQuestionIsGone() {
        val (capture, log) = openLog()
        try {
            tapShare()
            inDialog(string(R.string.common_share)).performClick()
            compose.waitUntil(5_000) { capture.started.isNotEmpty() }
            assertEquals(0, dialogs())
            val chooser = capture.started.single()
            assertEquals(android.content.Intent.ACTION_CHOOSER, chooser.action)
            val send = chooser.getParcelableExtra(android.content.Intent.EXTRA_INTENT, android.content.Intent::class.java)!!
            val uri = send.getParcelableExtra(android.content.Intent.EXTRA_STREAM, android.net.Uri::class.java)!!
            assertEquals("${activity.packageName}.fileprovider", uri.authority)
            assertTrue("the address names the share folder, not the log folder: $uri", uri.path!!.endsWith("/log-export/senko-2026-01-01.log"))
            assertEquals(logText, activity.contentResolver.openInputStream(uri)!!.use { it.readBytes().toString(Charsets.UTF_8) })
            assertTrue(stagedLog.isFile)
            assertEquals("the log itself stays where it was", logText, log.readText())
        } finally { stagedLog.delete() }
    }

    @Test fun s1_theRestoreTabNeverSavesThePassphraseEmptiesItAndTypesItOnASecretKeyboard() {
        // The page's own view model, with a package put where a picked and read file would be.
        val model = compose.runOnUiThread<BackupViewModel> { ViewModelProvider(activity)[BackupViewModel::class.java] }
        val loaded = modelState<BackupViewModel.PendingRestore?>(model, "loaded")
        val restored = modelState<BackupImporter.Report?>(model, "restored")
        val encrypted = BackupManifest(deviceName = "Made-up device",
            encryption = BackupManifest.Encryption(scheme = "made-up", kdf = BackupManifest.Encryption.KDF(alg = "made-up", salt = "made-up")))
        loaded.value = BackupViewModel.PendingRestore(File(scratch, "package").apply { mkdirs() }, encrypted, emptySet())
        try {
            val restoration = StateRestorationTester(compose)
            restoration.setContent { SenkoTheme { BackupAndRestoreScreen(onBack = {}) } }
            fun tab(id: Int) { compose.onAllNodesWithText(string(id)).onFirst().performClick(); compose.waitForIdle() }
            fun field() = compose.onNode(hasSetTextAction())
            fun held() = field().fetchSemanticsNode().config.getOrNull(SemanticsProperties.InputText)?.text
            val passphrase = "made-up passphrase"
            tab(R.string.backup_tab_restore)
            field().performScrollTo().performTextReplacement(passphrase)
            assertEquals(passphrase, held())
            assertTrue("the passphrase is drawn nowhere", shownTexts().none { it.contains(passphrase) })

            // The system's copy of the activity state does not hold it: the page comes back on its tab, empty.
            restoration.emulateSavedInstanceStateRestore()
            compose.waitForIdle()
            assertEquals("", held())

            // Leaving the tab and coming back starts empty.
            field().performScrollTo().performTextReplacement(passphrase)
            tab(R.string.backup_tab_backup)
            tab(R.string.backup_tab_restore)
            assertEquals("", held())

            // A finished restore empties it: after the report is closed the form is back, without the passphrase.
            field().performScrollTo().performTextReplacement(passphrase)
            restored.value = BackupImporter.Report(backupId = "made-up", createdAt = null, sourcePlatform = null)
            compose.waitForIdle()
            text(string(R.string.backup_done)).performScrollTo().performClick()
            compose.waitForIdle()
            assertEquals("", held())

            // The field asks for a password keyboard that corrects and suggests nothing.
            field().performScrollTo().performClick()
            compose.waitForIdle()
            val editor = EditorInfo()
            compose.runOnUiThread { assertNotNull(activity.window.decorView.findFocus()?.onCreateInputConnection(editor)) }
            assertEquals(InputType.TYPE_TEXT_VARIATION_PASSWORD, editor.inputType and InputType.TYPE_MASK_VARIATION)
            assertEquals(0, editor.inputType and InputType.TYPE_TEXT_FLAG_AUTO_CORRECT)
        } finally {
            compose.runOnUiThread { restored.value = null; loaded.value = null }
        }
    }
}
