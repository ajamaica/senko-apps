package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.SenkoBanner
import androidx.compose.foundation.layout.fillMaxWidth
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import androidx.compose.runtime.CompositionLocalProvider
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.diagnostics.LaunchCycleBeacon
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Slice C2 behaviour on the real composables (recorded green on the pre-rewrite build, kept green
 * after it): which actions each message view offers for which state, in which order, and which
 * callback each one fires. Pixels are ChatMessageViewsBaselineTest's job.
 */
@RunWith(AndroidJUnit4::class)
class ChatMessageViewsBehaviourTest {

    @get:Rule
    val compose = createComposeRule()

    private val context: Context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private fun str(id: Int, vararg args: Any): String = context.getString(id, *args)
    private val events = mutableListOf<String>()

    private fun show(content: @Composable () -> Unit) = compose.setContent {
        SenkoTheme(darkTheme = false) { CompositionLocalProvider(LocalSenkoPassingNotes provides rememberSenkoPassingNoteState()) { Box(Modifier.width(400.dp)) { content() } } }
    }

    private fun clipboardText(): String? {
        var text: String? = null
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            text = cm.primaryClip?.getItemAt(0)?.text?.toString()
        }
        return text
    }

    /** Texts of the given nodes, top to bottom. */
    private fun topToBottom(vararg texts: String): List<String> =
        texts.filter { compose.onAllNodesWithText(it).fetchSemanticsNodes().isNotEmpty() }
            .sortedBy { compose.onNodeWithText(it).fetchSemanticsNode().boundsInRoot.top }

    private fun tool(
        id: String, name: String, status: ToolBlockStatus?, title: String = "", args: String = "",
        content: String = "", durationMs: Long = 0, url: String? = null,
    ) = AssistantBlock(id, "tool_use", content, status, title, name, args, durationMs, browserURL = url)

    /** A live composer button above one drawn fresh, already at rest, in [rest]. */
    private fun showSendButtons(live: () -> ComposerSendState, rest: () -> ComposerSendState) = show {
        CompositionLocalProvider(LocalReduceMotion provides false) {
            Column {
                ComposerSendButton(
                    state = live(),
                    onSend = { events += "send" },
                    onStop = { events += "stop" },
                    sendLabel = "Send", stopLabel = "Stop", enqueueLabel = "Queue",
                    modifier = Modifier.testTag("live"),
                )
                key(rest()) {
                    ComposerSendButton(
                        state = rest(), onSend = {}, onStop = {},
                        sendLabel = "Rest send", stopLabel = "Rest stop", enqueueLabel = "Rest queue",
                        modifier = Modifier.testTag("rest"),
                    )
                }
            }
        }
    }

    private fun drawn(tag: String): Bitmap = compose.onNodeWithTag(tag).captureToImage().asAndroidBitmap()

    /** The two buttons sit at different heights, so the screen's dithering may differ by a few levels. */
    private fun near(a: Int, b: Int) = listOf(24, 16, 8, 0).all { kotlin.math.abs(((a shr it) and 255) - ((b shr it) and 255)) <= 8 }

    private fun looksAtRest(): Boolean {
        val live = drawn("live")
        val rest = drawn("rest")
        return (0 until live.height).all { y -> (0 until live.width).all { x -> near(live.getPixel(x, y), rest.getPixel(x, y)) } }
    }

    // No pictures here: a tap leaves a ripple, which runs on the platform's clock, not the test's.
    @Test fun composerUsesTheCurrentActionDuringTheGlyphChange() {
        var state by mutableStateOf(ComposerSendState.SEND)
        showSendButtons({ state }, { ComposerSendState.SEND })
        compose.mainClock.autoAdvance = false
        compose.runOnIdle { state = ComposerSendState.STOP }
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithContentDescription("Send", useUnmergedTree = true).assertDoesNotExist()
        compose.onAllNodesWithContentDescription("Stop", useUnmergedTree = true).assertCountEquals(1)
        compose.onNodeWithContentDescription("Stop").performClick()

        compose.runOnIdle { state = ComposerSendState.ENQUEUE }
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithContentDescription("Stop", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("Queue").performClick()
        compose.runOnIdle { assertEquals(listOf("stop", "send"), events) }
    }

    @Test fun composerGlyphComesToRestAsTheNewState() {
        var state by mutableStateOf(ComposerSendState.SEND)
        var rest by mutableStateOf(ComposerSendState.STOP)
        showSendButtons({ state }, { rest })
        compose.mainClock.autoAdvance = false
        compose.runOnIdle { state = ComposerSendState.STOP }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertTrue("Stop is not at rest", looksAtRest())

        compose.runOnIdle { state = ComposerSendState.ENQUEUE; rest = ComposerSendState.ENQUEUE }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertTrue("Queue is not at rest", looksAtRest())
    }

    @Test fun composerGlyphIsStillChangingAfterTheFillHasSettled() {
        var state by mutableStateOf(ComposerSendState.SEND)
        showSendButtons({ state }, { ComposerSendState.STOP })
        compose.mainClock.autoAdvance = false
        compose.runOnIdle { state = ComposerSendState.STOP }
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK.toLong())
        val live = drawn("live")
        val rest = drawn("rest")
        // A point of the circle above the glyph.
        assertTrue("the fill has not settled", near(live.getPixel(live.width / 2, live.height / 8), rest.getPixel(rest.width / 2, rest.height / 8)))
        assertFalse("the glyph landed with the fill", looksAtRest())
    }

    @Test fun composerGlyphChangedTwiceEndsOnTheLastGlyph() {
        var state by mutableStateOf(ComposerSendState.SEND)
        showSendButtons({ state }, { ComposerSendState.SEND })
        compose.mainClock.autoAdvance = false
        compose.runOnIdle { state = ComposerSendState.STOP }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD / 4L)
        assertFalse("the change never started", looksAtRest())
        compose.runOnIdle { state = ComposerSendState.SEND }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertTrue("Send is not at rest", looksAtRest())
        compose.onAllNodesWithContentDescription("Send", useUnmergedTree = true).assertCountEquals(1)
        compose.onNodeWithContentDescription("Stop", useUnmergedTree = true).assertDoesNotExist()
    }

    @Test fun composerOutgoingArrowKeepsItsDisabledTint() {
        var state by mutableStateOf(ComposerSendState.SEND_DISABLED)
        showSendButtons({ state }, { ComposerSendState.SEND_DISABLED })
        compose.mainClock.autoAdvance = false
        compose.runOnIdle { state = ComposerSendState.STOP }
        compose.mainClock.advanceTimeByFrame()
        assertTrue("the leaving arrow changed colour", looksAtRest())
    }

    // ── user bubble ──

    @Test fun userBubbleMenuOffersActionsInOrderAndFiresThem() {
        show {
            UserMessageBubble(
                ChatMessage("u", "user", "Hello bubble"),
                onCopy = { events += "copy" }, onRetry = { events += "retry" }, onEdit = { events += "edit" },
                onDeleteFromHere = { events += "delete" },
            )
        }
        val copy = str(R.string.chat_longpress_copy); val retry = str(R.string.chat_longpress_retry)
        val edit = str(R.string.chat_longpress_edit); val delete = str(R.string.chat_longpress_delete_from_here)
        compose.onNodeWithText(copy).assertDoesNotExist()
        compose.onNodeWithText("Hello bubble").performTouchInput { longClick() }
        assertEquals(listOf(copy, retry, edit, delete), topToBottom(copy, retry, edit, delete))
        compose.onNodeWithText(edit).performClick()
        compose.onNodeWithText(copy).assertDoesNotExist()
        compose.onNodeWithText("Hello bubble").performTouchInput { longClick() }
        compose.onNodeWithText(delete).performClick()
        compose.onNodeWithText("Hello bubble").performTouchInput { longClick() }
        compose.onNodeWithText(copy).performClick()
        compose.onNodeWithText("Hello bubble").performTouchInput { longClick() }
        compose.onNodeWithText(retry).performClick()
        assertEquals(listOf("edit", "delete", "copy", "retry"), events)
    }

    @Test fun userBubbleMenuWithoutCallbacksOnlyCopies() {
        show { UserMessageBubble(ChatMessage("u", "user", "Streaming now"), onRetry = null) }
        compose.onNodeWithText("Streaming now").performTouchInput { longClick() }
        compose.onNodeWithText(str(R.string.chat_longpress_copy)).assertExists()
        for (id in listOf(R.string.chat_longpress_retry, R.string.chat_longpress_edit, R.string.chat_longpress_delete_from_here)) {
            compose.onNodeWithText(str(id)).assertDoesNotExist()
        }
    }

    @Test fun queuedBubbleWithdrawsOnlyWithACallback() {
        show {
            Column {
                UserMessageBubble(ChatMessage("q1", "user", "Queued one", isQueued = true), onWithdraw = { events += "withdraw" })
                UserMessageBubble(ChatMessage("q2", "user", "Queued two", isQueued = true))
                UserMessageBubble(ChatMessage("q3", "user", "Not queued"), onWithdraw = { events += "nope" })
            }
        }
        compose.onAllNodesWithContentDescription(str(R.string.chat_queued_withdraw)).assertCountEquals(1)
        compose.onNodeWithContentDescription(str(R.string.chat_queued_withdraw)).performClick()
        assertEquals(listOf("withdraw"), events)
    }

    @Test fun blankBubbleShowsNoTextButKeepsAttachments() {
        val f1 = Uri.parse("content://test/f1")
        show {
            UserMessageBubble(
                ChatMessage(
                    "u", "user", "   ",
                    imageUris = listOf(Uri.parse("file:///none/a.png"), Uri.parse("file:///none/b.png")),
                    attachmentNames = listOf("a.png", "b.png", "doc.pdf", "old.txt"),
                    attachmentUris = listOf(f1),
                ),
                onPreviewFile = { uri, name -> events += "preview:$uri:$name" },
            )
        }
        compose.onAllNodesWithContentDescription(str(R.string.chat_image_attachment)).assertCountEquals(2)
        compose.onNodeWithText("doc.pdf").performClick()
        compose.onNodeWithText("old.txt").performClick()
        assertEquals(listOf("preview:$f1:doc.pdf"), events)
    }

    // ── tool pill ──

    private fun hasState(label: String) = SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, label)
    private fun hasClickLabel(label: String) = SemanticsMatcher("click label $label") {
        it.config.getOrNull(SemanticsActions.OnClick)?.label == label
    }

    @Test fun runningPillStopsOpensAndAnnouncesState() {
        show {
            ToolCallPill(
                tool("p1", "shell_execute", ToolBlockStatus.RUNNING, "Run tests", durationMs = 5_000),
                onStop = { events += "stop" }, onOpenDetail = { events += "open:$it" },
            )
        }
        compose.onNode(hasState(str(R.string.backup_history_running))).assertExists()
        compose.onNodeWithText("5.0s").assertDoesNotExist()
        compose.onNode(hasClickLabel(str(R.string.stop_tool))).performClick()
        compose.onNodeWithText("Run tests").performClick()
        assertEquals(listOf("stop", "open:p1"), events)
    }

    @Test fun finishedPillsShowDurationAndStateWithoutStop() {
        show {
            Column {
                ToolCallPill(tool("a", "file_read", ToolBlockStatus.SUCCESS, "Fast", durationMs = 400), onStop = { events += "stop" })
                ToolCallPill(tool("b", "file_read", ToolBlockStatus.TIMEOUT, durationMs = 12_400))
                ToolCallPill(tool("c", "file_read", ToolBlockStatus.CANCELLED, "Cancelled one"))
                ToolCallPill(tool("d", "file_read", null, "Unknown"))
            }
        }
        compose.onNodeWithText("0.4s").assertExists()
        compose.onNodeWithText("12s").assertExists()
        compose.onNodeWithText("file_read").assertExists()
        compose.onNode(hasState(str(R.string.overlay_completion_completed))).assertExists()
        compose.onNode(hasState(str(R.string.overlay_completion_failed))).assertExists()
        compose.onNode(hasState(str(R.string.overlay_completion_cancelled))).assertExists()
        compose.onNode(hasClickLabel(str(R.string.stop_tool))).assertDoesNotExist()
        val unknown = compose.onNodeWithText("Unknown", useUnmergedTree = true).fetchSemanticsNode()
        var n: androidx.compose.ui.semantics.SemanticsNode? = unknown
        while (n != null) {
            assertTrue(n.config.getOrNull(SemanticsProperties.StateDescription) == null)
            n = n.parent
        }
    }

    @Test fun pillLongPressMenuFollowsItsCallbacks() {
        show {
            Column {
                ToolCallPill(tool("m", "file_read", ToolBlockStatus.SUCCESS, "With menu"),
                    onRerunFromHere = { events += "rerun" }, onCopyDetails = { events += "copy" })
                ToolCallPill(tool("n", "file_read", ToolBlockStatus.SUCCESS, "Copy only"), onCopyDetails = { events += "copy2" })
                ToolCallPill(tool("o", "file_read", ToolBlockStatus.SUCCESS, "No menu"), onOpenDetail = { events += "open:$it" })
            }
        }
        val rerun = str(R.string.tool_longpress_rerun_from_here); val copy = str(R.string.tool_longpress_copy_details)
        compose.onNodeWithText("With menu").performTouchInput { longClick() }
        assertEquals(listOf(rerun, copy), topToBottom(rerun, copy))
        compose.onNodeWithText(rerun).performClick()
        compose.onNodeWithText(rerun).assertDoesNotExist()
        compose.onNodeWithText("Copy only").performTouchInput { longClick() }
        compose.onNodeWithText(rerun).assertDoesNotExist()
        compose.onNodeWithText(copy).performClick()
        // Without a menu the long press is a plain press: releasing it opens the detail.
        compose.onNodeWithText("No menu").performTouchInput { longClick() }
        compose.onNodeWithText(copy).assertDoesNotExist()
        compose.onNodeWithText("No menu").performClick()
        assertEquals(listOf("rerun", "copy2", "open:o", "open:o"), events)
    }

    // ── thinking ──

    @Test fun thinkingBlockTogglesOnHeaderTap() {
        val body = "Reasoning about the plan " + "x".repeat(1_200)
        show { ThinkingBlock(AssistantBlock("t", "thinking", content = body), isStreaming = false) }
        val header = str(R.string.appearance_section_deep_thinking)
        compose.onNodeWithText("1K").assertExists()
        compose.onNodeWithText(body).assertDoesNotExist()
        compose.onNodeWithContentDescription(str(R.string.office_draft_expand)).assertExists()
        compose.onNodeWithText(header).performClick()
        compose.onNodeWithText(body).assertExists()
        compose.onNodeWithContentDescription(str(R.string.webpreview_collapse)).assertExists()
        compose.onNodeWithText(header).performClick()
        compose.waitForIdle()
        compose.onNodeWithText(body).assertDoesNotExist()
    }

    @Test fun streamingThinkingOpensAndShowsTheTailHint() {
        val body = (1..450).joinToString("\n") { "line $it of a long trace" }
        show { ThinkingBlock(AssistantBlock("t", "thinking", content = body), isStreaming = true) }
        compose.onNodeWithText(str(R.string.thinking_truncated_hint, 7, body.length / 1000)).assertExists()
    }

    @Test fun oversizedThinkingOpensTheFullViewer() {
        show { ThinkingBlock(AssistantBlock("t", "thinking", content = "z".repeat(100_001)), isStreaming = false) }
        compose.onNodeWithText("100K").assertExists()
        compose.onNodeWithText(str(R.string.thinking_view_full)).performClick()
        compose.onNodeWithText(str(android.R.string.ok)).performClick()
        compose.onNodeWithText(str(android.R.string.ok)).assertDoesNotExist()
    }

    // ── tool sheet ──

    private fun sheet(blocks: List<AssistantBlock>, index: Int = 0) = show {
        Box(Modifier.height(640.dp)) {
            ToolDetailSheet(
                toolBlocks = blocks, initialIndex = index, isDocked = true,
                onDismiss = { events += "dismiss" },
                onOpenTerminalWithCommand = { events += "terminal:$it" },
                onOpenBrowserForUrl = { events += "browser:$it" },
            )
        }
    }

    @Test fun shellSheetClosesThenOpensTheTerminal() {
        sheet(listOf(tool("s", "shell_execute", ToolBlockStatus.SUCCESS, "List", """{"command":"ls -la"}""", "out")))
        compose.onNodeWithText("$ ls -la").assertExists()
        compose.onNodeWithContentDescription(str(R.string.chat_tool_open_in_terminal)).performClick()
        assertEquals(listOf("dismiss", "terminal:ls -la"), events)
    }

    @Test fun shellSheetWithoutACommandDoesNothing() {
        sheet(listOf(tool("s", "shell_execute", ToolBlockStatus.SUCCESS, "List", "", "output only")))
        compose.onNodeWithText("$ Shell command").assertExists()
        compose.onNodeWithContentDescription(str(R.string.chat_tool_open_in_terminal)).performClick()
        assertEquals(emptyList<String>(), events)
    }

    @Test fun browserSheetOpensThePageWithoutClosing() {
        val prev = tool("a", "browser_use", ToolBlockStatus.SUCCESS, "Open", url = "https://example.com/a")
        val cur = tool("b", "browser_use", ToolBlockStatus.SUCCESS, "Read", """{"action":"get_text"}""", "page text")
        sheet(listOf(prev, cur), index = 1)
        compose.onNodeWithText("get_text").assertExists()
        compose.onNodeWithText("https://example.com/a").assertExists()
        compose.onNodeWithContentDescription(str(R.string.chat_tool_open_in_session_browser)).performClick()
        assertEquals(listOf("browser:https://example.com/a"), events)
    }

    @Test fun genericSheetCopiesItsOutput() {
        sheet(listOf(tool("g", "web_search", ToolBlockStatus.SUCCESS, "Search", "{}", "the output text")))
        compose.onNodeWithContentDescription(str(R.string.common_copy)).performClick()
        compose.waitForIdle()
        assertEquals("the output text", clipboardText())
        assertEquals(emptyList<String>(), events)
    }

    @Test fun sheetPagesThroughCallsAndCloses() {
        sheet(
            listOf(
                tool("a", "web_search", ToolBlockStatus.SUCCESS, "First", content = "one"),
                tool("b", "web_search", ToolBlockStatus.SUCCESS, "Second", content = "two"),
                tool("c", "web_search", ToolBlockStatus.SUCCESS, "Third", content = "three"),
            ),
            index = 1,
        )
        val prev = str(R.string.chat_tool_previous); val next = str(R.string.common_next)
        compose.onNodeWithText("2 / 3").assertExists()
        compose.onNodeWithText("Second").assertExists()
        compose.onNodeWithContentDescription(next).performClick()
        compose.onNodeWithText("3 / 3").assertExists()
        compose.onNodeWithText("three").assertExists()
        compose.onNode(buttonWith(next)).assertIsNotEnabled()
        compose.onNodeWithContentDescription(prev).performClick()
        compose.onNodeWithContentDescription(prev).performClick()
        compose.onNodeWithText("1 / 3").assertExists()
        compose.onNodeWithContentDescription(str(R.string.common_close)).performClick()
        assertEquals(listOf("dismiss"), events)
    }

    @Test fun sheetNavigationEnablement() {
        sheet(listOf(tool("a", "web_search", ToolBlockStatus.SUCCESS, "A"), tool("b", "web_search", ToolBlockStatus.SUCCESS, "B")))
        compose.onNode(buttonWith(str(R.string.chat_tool_previous))).assertIsNotEnabled()
        compose.onNode(buttonWith(str(R.string.common_next))).assertIsEnabled()
    }

    private fun buttonWith(cd: String) = SemanticsMatcher("button with $cd") { n ->
        n.config.contains(SemanticsActions.OnClick) &&
            (n.config.getOrNull(SemanticsProperties.ContentDescription)?.contains(cd) == true ||
                n.children.any { it.config.getOrNull(SemanticsProperties.ContentDescription)?.contains(cd) == true })
    }

    @Test fun singleFinishedCallHasNoNavigationButALiveOneSaysLive() {
        sheet(listOf(tool("a", "web_search", ToolBlockStatus.SUCCESS, "Only")))
        compose.onNodeWithText("1 / 1").assertDoesNotExist()
        compose.onNodeWithContentDescription(str(R.string.common_next)).assertDoesNotExist()
        compose.onNodeWithText(str(R.string.chat_tool_no_output)).assertExists()
    }

    @Test fun liveSheetSaysLive() {
        sheet(listOf(tool("a", "custom_tool", ToolBlockStatus.RUNNING, "Working")))
        compose.onNodeWithText(str(R.string.chat_tool_live)).assertExists()
        compose.onNodeWithText(str(R.string.chat_tool_running)).assertExists()
    }

    @Test fun emptySheetDismissesItself() {
        sheet(emptyList())
        compose.waitForIdle()
        assertTrue(events.isNotEmpty() && events.all { it == "dismiss" })
    }

    @Test fun emptySheetDismissesOnceAcrossRecompositions() {
        var tick by mutableStateOf(0)
        show {
            Box(Modifier.height(640.dp)) {
                Text("tick $tick")
                ToolDetailSheet(toolBlocks = emptyList(), initialIndex = tick * 0, isDocked = true, onDismiss = { events += "dismiss" })
            }
        }
        compose.waitForIdle()
        tick = 1
        compose.waitForIdle()
        assertEquals(listOf("dismiss"), events)
    }

    @Test fun pagingStartsTheNextCallAtTheTop() {
        val long = (1..200).joinToString("\n") { "output line $it" }
        val other = long.replace("output", "second")
        sheet(listOf(tool("a", "web_search", ToolBlockStatus.SUCCESS, "First", content = long), tool("b", "web_search", ToolBlockStatus.SUCCESS, "Second", content = other)))
        compose.onNodeWithText(long).performTouchInput { swipeUp() }
        compose.waitForIdle()
        compose.onNodeWithContentDescription(str(R.string.common_next)).performClick()
        compose.waitForIdle()
        assertTrue(compose.onNodeWithText(other).fetchSemanticsNode().boundsInRoot.top > 0f)
    }

    @Test fun growingOutputKeepsTheRevealedWindow() {
        val first = (1..600).joinToString("\n") { "result line $it" }
        var output by mutableStateOf(first)
        show {
            Box(Modifier.height(640.dp)) {
                ToolDetailSheet(listOf(tool("g", "web_search", ToolBlockStatus.RUNNING, "Search", "{}", output)), 0, onDismiss = {}, isDocked = true)
            }
        }
        val more = context.resources.getQuantityString(R.plurals.chat_tool_load_more_lines, 200, 200)
        compose.onNodeWithText(more).performSemanticsAction(SemanticsActions.OnClick)
        compose.onNodeWithText(str(R.string.chat_tool_load_all, 200)).assertExists()
        output = first + "\none more line"
        compose.waitForIdle()
        compose.onNodeWithText(str(R.string.chat_tool_load_all, 240)).assertDoesNotExist()
        compose.onNodeWithText(str(R.string.chat_tool_load_all, 200)).assertExists()
    }

    @Test fun longOutputRevealsInSteps() {
        val text = (1..600).joinToString("\n") { "result line $it https://example.com/$it" }
        sheet(listOf(tool("g", "web_search", ToolBlockStatus.SUCCESS, "Search", "{}", text)))
        val more = context.resources.getQuantityString(R.plurals.chat_tool_load_more_lines, 200, 200)
        compose.onNodeWithText(more).assertExists()
        compose.onNodeWithText(str(R.string.chat_tool_load_all, 400)).assertExists()
        // The links sit below the sheet's viewport, and scrolling near the bottom auto-reveals, so
        // they are pressed through their click action rather than a tap.
        compose.onNodeWithText(more).performSemanticsAction(SemanticsActions.OnClick)
        compose.onNodeWithText(str(R.string.chat_tool_load_all, 200)).assertExists()
        compose.onNodeWithText(str(R.string.chat_tool_load_all, 200)).performSemanticsAction(SemanticsActions.OnClick)
        compose.onNodeWithText(more).assertDoesNotExist()
    }

    @Test fun fileEditSheetFooter() {
        sheet(listOf(tool("e", "file_edit", ToolBlockStatus.SUCCESS, "Edit",
            """{"path":"/src/Main.kt","old_string":"a","new_string":"b"}""", "Edited (1 replacement)")))
        compose.onNodeWithText("Main.kt").assertExists()
        compose.onNodeWithText("(2 B)").assertExists()
        compose.onNodeWithText("- a").assertExists()
        compose.onNodeWithText("+ b").assertExists()
        compose.onNodeWithText(str(R.string.chat_tool_edited)).assertExists()
        compose.onNodeWithText("/src/Main.kt").assertExists()
        compose.onNodeWithText("(1 replacement)").assertExists()
    }

    @Test fun memorySheetPrefixesKeywords() {
        sheet(listOf(tool("m", "memory_get", ToolBlockStatus.SUCCESS, "Recall", """{"keywords":"travel"}""", "found it")))
        compose.onNodeWithText(str(R.string.chat_tool_memory_keywords, "travel") + "\n\nfound it").assertExists()
        compose.onNodeWithText("memory_get").assertExists()
    }

    // ── assistant rows / notices ──

    @Test fun errorBannerRetriesAndCopiesOnLongPress() {
        show {
            Column {
                FailedTurn("Boom happened", onRetry = { events += "retry" })
                FailedTurn("No retry here")
            }
        }
        compose.onAllNodesWithText(str(R.string.chat_longpress_retry)).assertCountEquals(1)
        compose.onNodeWithText(str(R.string.chat_longpress_retry)).performClick()
        compose.onNodeWithText("No retry here").performTouchInput { longClick() }
        compose.waitForIdle()
        assertEquals("No retry here", clipboardText())
        assertEquals(listOf("retry"), events)
    }

    @Test fun compactNoticeOpensItsSummaryAndReverts() {
        show {
            Column {
                FallbackInfoBlock(AssistantBlock("i", "info", content = "Compacted", toolName = "compact", toolArgs = "The summary text"),
                    onRevert = { events += "revert" })
                FallbackInfoBlock(AssistantBlock("j", "info", content = "No detail", toolName = "memory"))
            }
        }
        compose.onAllNodesWithContentDescription(str(R.string.chat_compact_show_full_summary)).assertCountEquals(1)
        compose.onNodeWithContentDescription(str(R.string.chat_compact_show_full_summary)).performClick()
        compose.onNodeWithText("The summary text").assertExists()
        compose.onNodeWithText(str(R.string.chat_compact_revert)).performClick()
        compose.onNodeWithText(str(R.string.logs_config_revert)).performClick()
        compose.waitForIdle()
        assertEquals(listOf("revert"), events)
        compose.onNodeWithText("The summary text").assertDoesNotExist()
    }

    @Test fun resumeBannerResumesAndWarnsAfterACrash() {
        try {
            setLastCycleCrashed(true)
            show { ResumeBanner(onResume = { events += "resume" }) }
            compose.onNodeWithText(str(R.string.chat_resume_crash_warning)).assertExists()
            compose.onNodeWithText(str(R.string.resume_action)).performClick()
            assertEquals(listOf("resume"), events)
        } finally {
            setLastCycleCrashed(false)
        }
    }

    @Test fun swipeHintLabels() {
        show {
            Column {
                SwipeToSendHint(0.5f, 0.8f, Offset(10f, 10f), 0f, 0f)
                SwipeToSendHint(0.5f, 0.8f, Offset(10f, 10f), 0f, 0f, isEnqueue = true)
                SwipeToSendHint(0f, 0.8f, Offset(10f, 10f), 0f, 0f, isEnqueue = true)
            }
        }
        compose.onAllNodesWithText(str(R.string.composer_swipe_release_to_send)).assertCountEquals(1)
        compose.onAllNodesWithText(str(R.string.composer_swipe_release_to_queue)).assertCountEquals(1)
    }
}

/** The chat's failed-turn row, as ChatMessageList and AssistantMessage draw it. */
@Composable
private fun FailedTurn(error: String, onRetry: (() -> Unit)? = null) {
    Box(Modifier.fillMaxWidth().copiesOnLongPress(error)) {
        SenkoBanner(error, { FailedTurnIcon() }, FAILED_TURN_TAG, wrapLines = 3) { onRetry?.let { RetryTurnAction(it) } }
    }
}
