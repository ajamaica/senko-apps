package com.usesenko.app.ui.editor.panel

import androidx.activity.ComponentActivity
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.click
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatConversationHost
import com.usesenko.app.ui.chat.ChatScreenUi
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.LocalRichBlockActionHandler
import com.usesenko.app.ui.chat.blocks.RichBlockAction
import com.usesenko.app.ui.chat.blocks.RichBlockActionRequest
import com.usesenko.app.ui.chat.blocks.RichBlockActionResult
import com.usesenko.app.ui.chat.rememberChatScreenUi
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.isEmbedded
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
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

/**
 * The Ask Senko panel on a real chat ViewModel whose replies are scripted ([ChatViewModel.providerOverride]); iOS twin:
 * EditorChatPanelTests. A send from the panel shows the reply and saves the chip's "About:" line once; opening and
 * closing without a send leaves no session row and the active chat unchanged (Review Focus 3); closing mid-run ends the
 * editor's message STOPPED exactly once (Review Focus 2); the sheet collapses when Senko starts editing; the Updated row
 * follows the undo state; a tablet-sized window gets the side panel.
 */
@RunWith(AndroidJUnit4::class)
class EditorChatPanelTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val ref = DocumentRef("slides", "panel-test-${UUID.randomUUID()}", "Q3")
    private lateinit var chats: ChatRepository
    private lateinit var providers: ProviderRepository
    private var session: EditorChatSession? = null
    private var savedActive: String? = null

    @Before fun setUp() {
        val app = compose.activity.application as SenkoApp
        compose.waitUntil(30_000) { app.chatRepositoryOrNull != null && app.providerRepositoryOrNull != null }
        chats = requireNotNull(app.chatRepositoryOrNull)
        providers = requireNotNull(app.providerRepositoryOrNull)
        savedActive = ChatViewModelStore.activeSessionId
        ChatViewModelStore.setActiveSession("other")
    }

    @After fun tearDown() {
        compose.runOnUiThread { session?.close() }
        runBlocking {
            while (true) {
                val row = chats.newestSessionForDocument(ref.kind, ref.id) ?: break
                chats.deleteSession(row.id)
                compose.runOnUiThread { ChatViewModelStore.release(row.id) }
            }
        }
        ChatViewModelStore.setActiveSession(savedActive)
    }

    private fun tag(id: EditorChatPanelId) = id.tag(PREFIX)

    /** The panel hosted at [width] × [height] (the window size it plans for), below a [bar] that tall, opened on a session for [host]. */
    private fun host(
        host: ChatEditorHost = PanelHost(ref),
        state: EditorPanelState = EditorPanelState(),
        width: Int = 411,
        height: Int = 891,
        onClose: () -> Unit = {},
        initialDetent: EditorChatDetent = EditorChatDetent.HALF,
        under: (@Composable () -> Unit)? = null,
        layoutDirection: () -> androidx.compose.ui.unit.LayoutDirection = { androidx.compose.ui.unit.LayoutDirection.Ltr },
        reduceMotion: Boolean = false,
        bar: Int = 0,
    ): EditorChatSession {
        val s = EditorChatSession(ref, host)
        session = s
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                androidx.compose.runtime.CompositionLocalProvider(
                    androidx.compose.ui.platform.LocalLayoutDirection provides layoutDirection(), LocalReduceMotion provides reduceMotion,
                ) {
                    Box(Modifier.size(width.dp, height.dp).testTag(SHEET_HOST)) {
                        under?.invoke()
                        Box(Modifier.padding(top = bar.dp)) {
                            EditorChatPanel(
                                session = s, state = state, idPrefix = PREFIX, chatRepository = chats, providerRepository = providers,
                                onClose = onClose, verticalHinge = null, windowSize = DpSize(width.dp, height.dp),
                                initialDetent = initialDetent,
                            )
                        }
                    }
                }
            }
        }
        compose.waitUntil(20_000) { s.isOpen.value }
        compose.waitForIdle()
        return s
    }

    private fun exists(tag: String): Boolean =
        compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()

    private fun waitFor(tag: String, timeoutMs: Long = 10_000) = compose.waitUntil(timeoutMs) { exists(tag) }

    private fun vm(s: EditorChatSession): ChatViewModel = requireNotNull(s.vm.value)

    @Test fun sendFromPanelShowsReply() {
        val state = EditorPanelState(chip = EditorPanelChip("Slide 3"))
        val s = host(state = state)
        val vm = vm(s)
        val provider = ScriptedProvider(listOf(listOf(LLMStreamChunk.Text("Hello from Senko"), LLMStreamChunk.Finished("end_turn"))))
        compose.runOnUiThread { vm.providerOverride = { provider } }
        waitFor(tag(EditorChatPanelId.FIELD))
        compose.onNodeWithTag(tag(EditorChatPanelId.FIELD), useUnmergedTree = true).performTextInput("Make it bold")
        compose.waitUntil(5_000) { vm.inputText.value == "Make it bold" }
        compose.onNodeWithTag(tag(EditorChatPanelId.SEND), useUnmergedTree = true).performClick()

        compose.waitUntil(30_000) {
            vm.uiMessages.value.any { it.role == "assistant" && it.content.contains("Hello from Senko") } && !vm.isStreaming.value
        }
        val user = vm.uiMessages.value.last { it.role == "user" }
        assertEquals("the chip's line is saved once", "Make it bold\n\nAbout: Slide 3", user.content)
        assertTrue("the reply shows in the panel's transcript", exists(tag(EditorChatPanelId.TRANSCRIPT)))
        assertEquals(1, provider.requests.get())
        // The first send created the document's row; the chat screen's active chat is untouched.
        assertTrue(runBlocking { chats.newestSessionForDocument(ref.kind, ref.id) } != null)
        assertEquals("other", ChatViewModelStore.activeSessionId)
    }

    /**
     * A passing note from the panel's conversation shows in the panel's own note host: a reply too long to draw is
     * collapsed, its Export opens the share sheet, and closing the sheet shows "exported".
     */
    @Test fun noteFromPanelConversationIsShown() {
        val s = host()
        val vm = vm(s)
        val long = "Senko line. ".repeat(3_000)
        val provider = ScriptedProvider(listOf(listOf(LLMStreamChunk.Text(long), LLMStreamChunk.Finished("end_turn"))))
        compose.runOnUiThread { vm.providerOverride = { provider } }
        waitFor(tag(EditorChatPanelId.FIELD))
        compose.onNodeWithTag(tag(EditorChatPanelId.FIELD), useUnmergedTree = true).performTextInput("Write a lot")
        compose.waitUntil(5_000) { vm.inputText.value == "Write a lot" }
        compose.onNodeWithTag(tag(EditorChatPanelId.SEND), useUnmergedTree = true).performClick()
        compose.waitUntil(30_000) { vm.uiMessages.value.any { it.role == "assistant" && it.content.length > 30_000 } && !vm.isStreaming.value }
        val export = compose.activity.getString(R.string.chat_message_large_export)
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(export)).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasText(export)).performClick()
        // The share sheet is another activity: Back closes it and returns to the panel, which then shows the note.
        val note = compose.activity.getString(R.string.chat_message_large_export_ok)
        val automation = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().uiAutomation
        var shown = false
        repeat(10) {
            if (shown) return@repeat
            Thread.sleep(1_000)
            shown = runCatching { compose.onAllNodes(hasText(note)).fetchSemanticsNodes().isNotEmpty() }.getOrDefault(false)
            if (!shown) automation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
        }
        assertTrue("the exported note shows once the share sheet closes", shown)
        compose.onNode(hasText(note)).assertIsDisplayed()
    }

    @Test fun openAndCloseWithoutSendingCreatesNoSession() {
        var closed = 0
        val s = host(onClose = { closed++ })
        assertTrue(vm(s).isEmbedded)
        waitFor(tag(EditorChatPanelId.CLOSE))
        compose.onNodeWithTag(tag(EditorChatPanelId.CLOSE), useUnmergedTree = true).performClick()
        compose.waitUntil(5_000) { closed == 1 }
        assertFalse(s.isOpen.value)
        assertNull("no row has the document's ref", runBlocking { chats.newestSessionForDocument(ref.kind, ref.id) })
        assertEquals("the active chat is unchanged", "other", ChatViewModelStore.activeSessionId)
    }

    @Test fun closeMidRunStopsOnce() {
        val host = PanelHost(ref)
        val s = host(host = host)
        val vm = vm(s)
        val provider = ScriptedProvider(listOf(
            listOf(
                LLMStreamChunk.ToolUseStart("t1", "senko_test"),
                LLMStreamChunk.ToolCallComplete("t1", "senko_test", JSONObject().put("x", 1)),
                LLMStreamChunk.Finished("tool_use"),
            ),
            // The step after the host tool never ends on its own.
            null,
        ))
        compose.runOnUiThread {
            vm.providerOverride = { provider }
            vm.setInputText("change slide 2")
        }
        waitFor(tag(EditorChatPanelId.SEND))
        compose.onNodeWithTag(tag(EditorChatPanelId.SEND), useUnmergedTree = true).performClick()
        compose.waitUntil(30_000) { provider.requests.get() >= 2 && host.begins == 1 && vm.isStreaming.value }

        compose.onNodeWithTag(tag(EditorChatPanelId.CLOSE), useUnmergedTree = true).performClick()
        compose.waitUntil(20_000) { host.ends.isNotEmpty() && !vm.isStreaming.value }
        compose.waitForIdle()
        assertEquals(1, host.begins)
        assertEquals(listOf(EditorMessageOutcome.STOPPED), host.ends.toList())
        assertFalse("the chat stays usable", vm.isStreaming.value)
        assertNull(vm.editorHost)
        assertEquals("other", ChatViewModelStore.activeSessionId)
    }

    @Test fun autoCollapseOnSenkoEditing() {
        val state = EditorPanelState()
        host(state = state)
        waitFor(tag(EditorChatPanelId.EXPAND))
        assertTrue("it opens at half: expand shows, collapse doesn't", !exists(tag(EditorChatPanelId.COLLAPSE)))
        assertTrue(exists(tag(EditorChatPanelId.TRANSCRIPT)))
        compose.runOnUiThread { state.senkoEditing.value = true }
        compose.waitUntil(5_000) { !exists(tag(EditorChatPanelId.TRANSCRIPT)) }
        compose.waitForIdle()
        assertFalse("collapsed hides the transcript", exists(tag(EditorChatPanelId.TRANSCRIPT)))
        assertTrue("the composer stays", exists(tag(EditorChatPanelId.COMPOSER)))
        assertTrue("expand shows at collapsed (R2)", exists(tag(EditorChatPanelId.EXPAND)))
        assertFalse(exists(tag(EditorChatPanelId.COLLAPSE)))
        // Expand twice reaches full, where collapse replaces expand.
        compose.onNodeWithTag(tag(EditorChatPanelId.EXPAND), useUnmergedTree = true).performClick()
        waitFor(tag(EditorChatPanelId.TRANSCRIPT))
        compose.onNodeWithTag(tag(EditorChatPanelId.EXPAND), useUnmergedTree = true).performClick()
        waitFor(tag(EditorChatPanelId.COLLAPSE))
        assertFalse(exists(tag(EditorChatPanelId.EXPAND)))
    }

    /**
     * Collapsed in an Arabic (RTL) layout, an English reply keeps its first letters: the one-line reply row draws exactly
     * what an English layout draws in the same slot ("I added…", ellipsized at the text's end). Before Task 10's fix
     * round 1 the RTL row lost the reply's leading "I". (TextLayoutResult can't show it: an ellipsized line reports its
     * whole width in both directions, so the test compares the drawn pixels.)
     */
    @Test fun collapsedReplyLineKeepsItsStartInRtl() {
        val reply = "I added a fade in at the start of the first clip, then evened out the music under the whole sequence."
        var direction by mutableStateOf(androidx.compose.ui.unit.LayoutDirection.Rtl)
        val s = host(initialDetent = EditorChatDetent.COLLAPSED, layoutDirection = { direction })
        val vm = vm(s)
        val provider = ScriptedProvider(listOf(listOf(LLMStreamChunk.Text(reply), LLMStreamChunk.Finished("end_turn"))))
        compose.runOnUiThread { vm.providerOverride = { provider } }
        waitFor(tag(EditorChatPanelId.FIELD))
        compose.onNodeWithTag(tag(EditorChatPanelId.FIELD), useUnmergedTree = true).performTextInput("Fade it in")
        compose.waitUntil(5_000) { vm.inputText.value == "Fade it in" }
        compose.onNodeWithTag(tag(EditorChatPanelId.SEND), useUnmergedTree = true).performClick()
        compose.waitUntil(30_000) { vm.uiMessages.value.any { it.role == "assistant" && it.content == reply } && !vm.isStreaming.value }
        val rtl = replyLineImage(reply)
        // The same panel in an English layout.
        compose.runOnUiThread { direction = androidx.compose.ui.unit.LayoutDirection.Ltr }
        compose.waitForIdle()
        val ltr = replyLineImage(reply)
        assertEquals("the same slot both ways", ltr.width to ltr.height, rtl.width to rtl.height)
        var differ = 0
        for (y in 0 until ltr.height) for (x in 0 until ltr.width) if (ltr.getPixel(x, y) != rtl.getPixel(x, y)) differ++
        assertEquals("the RTL row draws the reply as the LTR row does (pixels that differ)", 0, differ)
    }

    /** The collapsed row's reply text, as drawn (its own node, so only the text slot). */
    private fun replyLineImage(reply: String): android.graphics.Bitmap {
        val matcher = androidx.compose.ui.test.hasText(reply) and androidx.compose.ui.test.hasAnyAncestor(hasTestTag(tag(EditorChatPanelId.HEADER)))
        compose.waitUntil(20_000) { compose.onAllNodes(matcher, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
        return compose.onNode(matcher, useUnmergedTree = true).captureToImage().asAndroidBitmap()
    }

    @Test fun startsCollapsedWithComposer() {
        // A sheet that starts collapsed sizes itself from the composer's height: it must measure, not read 0.
        host(initialDetent = EditorChatDetent.COLLAPSED)
        waitFor(tag(EditorChatPanelId.FIELD))
        compose.waitForIdle()
        assertFalse(exists(tag(EditorChatPanelId.TRANSCRIPT)))
        compose.onNodeWithTag(tag(EditorChatPanelId.FIELD), useUnmergedTree = true).assertIsDisplayed()
        val composer = compose.onNodeWithTag(tag(EditorChatPanelId.COMPOSER), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val panel = compose.onNodeWithTag(tag(EditorChatPanelId.PANEL), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertTrue("the composer sits inside the collapsed sheet: $composer in $panel", composer.height > 0f && composer.bottom <= panel.bottom + 1f)
    }

    @Test fun undoRowStates() {
        var undos = 0
        val state = EditorPanelState(onUndo = { undos++ })
        host(state = state)
        waitFor(tag(EditorChatPanelId.COMPOSER))
        assertFalse(exists(tag(EditorChatPanelId.UPDATED)))

        compose.runOnUiThread { state.undo.value = EditorPanelUndo.Available }
        waitFor(tag(EditorChatPanelId.UNDO))
        assertTrue(exists(tag(EditorChatPanelId.UPDATED)))
        compose.onNodeWithTag(tag(EditorChatPanelId.UNDO), useUnmergedTree = true).performClick()
        compose.waitUntil(5_000) { undos == 1 }

        val reason = "You edited the slide after Senko"
        compose.runOnUiThread { state.undo.value = EditorPanelUndo.Unavailable(reason) }
        waitFor(tag(EditorChatPanelId.UNDO_OFF))
        assertFalse(exists(tag(EditorChatPanelId.UNDO)))
        val off = compose.onNodeWithTag(tag(EditorChatPanelId.UNDO_OFF), useUnmergedTree = true)
        off.assertIsNotEnabled()
        // TalkBack reads "Undo" (the button's text) and then the reason.
        val merged = compose.onNodeWithTag(tag(EditorChatPanelId.UNDO_OFF)).fetchSemanticsNode().config
        assertEquals(reason, merged.getOrNull(SemanticsProperties.StateDescription))
        assertTrue("the label stays Undo", merged.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text == "Undo" })
        assertNull("no description replaces the Undo text", merged.getOrNull(SemanticsProperties.ContentDescription))

        compose.runOnUiThread { state.undo.value = EditorPanelUndo.None }
        compose.waitUntil(5_000) { !exists(tag(EditorChatPanelId.UPDATED)) }
    }

    @Test fun chipShowsAndRemoves() {
        var removed = 0
        val state = EditorPanelState(chip = EditorPanelChip("Slide 3"), onRemoveChip = { removed++ })
        host(state = state)
        waitFor(tag(EditorChatPanelId.CHIP))
        compose.onNodeWithTag(tag(EditorChatPanelId.CHIP_REMOVE), useUnmergedTree = true).performClick()
        compose.waitUntil(5_000) { removed == 1 }
    }

    @Test fun expandHidesWhenHalfReachesFull() {
        // Windows this short: full leaves the transcript less than two lines, so half is full (R6, shortHalf): no size
        // button at half, nor a Collapse; with less than one line left the transcript is left out, never a cut row. The
        // heights follow the short window's one-row composer (R10; measured: 70 dp).
        val height = androidx.compose.runtime.mutableIntStateOf(175)
        val s = EditorChatSession(ref, PanelHost(ref))
        session = s
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                Box(Modifier.size(411.dp, height.intValue.dp)) {
                    EditorChatPanel(session = s, state = EditorPanelState(), idPrefix = PREFIX, chatRepository = chats, providerRepository = providers,
                        onClose = {}, verticalHinge = null, windowSize = DpSize(411.dp, height.intValue.dp))
                }
            }
        }
        compose.waitUntil(20_000) { s.isOpen.value }
        waitFor(tag(EditorChatPanelId.HEADER))
        compose.waitForIdle()
        val density = compose.activity.resources.displayMetrics.density
        fun box(id: EditorChatPanelId) = compose.onNodeWithTag(tag(id), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertEquals("half is full", 175f, box(EditorChatPanelId.PANEL).height / density, 1f)
        assertFalse("expand would do nothing", exists(tag(EditorChatPanelId.EXPAND)))
        assertFalse("nor would collapse", exists(tag(EditorChatPanelId.COLLAPSE)))
        assertTrue(exists(tag(EditorChatPanelId.CLOSE)))
        assertTrue("a line or more: the transcript shows", box(EditorChatPanelId.TRANSCRIPT).height / density >= 21.5f)
        compose.runOnUiThread { height.intValue = 160 }
        compose.waitForIdle()
        assertTrue(exists(tag(EditorChatPanelId.HEADER)))
        assertFalse("less than a line left: no cut transcript row", exists(tag(EditorChatPanelId.TRANSCRIPT)))
    }

    /**
     * Phase 4 R6 (iOS EditorChatPanelShortWindowTests): a landscape phone's window (under 480 dp of room) gets the one-row
     * header, and Updated with Undo move into it; the header and the transcript never overlap; half leaves the transcript a
     * few lines below full, so Expand gives it more.
     */
    @Test fun aShortWindowKeepsTheHeaderToOneRow() {
        val state = EditorPanelState(contextLine = "Background")
        host(state = state, width = 800, height = 360)
        waitFor(tag(EditorChatPanelId.TRANSCRIPT))
        compose.waitForIdle()
        fun box(id: EditorChatPanelId) = compose.onNodeWithTag(tag(id), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val density = compose.activity.resources.displayMetrics.density
        val header = box(EditorChatPanelId.HEADER)
        val transcript = box(EditorChatPanelId.TRANSCRIPT)
        assertTrue("one row: ${header.height / density} dp", header.height / density <= 56f)
        assertTrue("the header and the transcript don't overlap: $header $transcript", header.bottom <= transcript.top + 1f)
        assertTrue("the context line sits in the header row", box(EditorChatPanelId.CONTEXT).let { it.top >= header.top - 1f && it.bottom <= header.bottom + 1f })
        val half = box(EditorChatPanelId.PANEL).height / density
        assertTrue("half is below full: $half dp", half < 360f - 24f)
        assertTrue("so Expand is offered", exists(tag(EditorChatPanelId.EXPAND)))
        // After Senko's change the header row is Updated by Senko and Undo.
        compose.runOnUiThread { state.undo.value = EditorPanelUndo.Available }
        waitFor(tag(EditorChatPanelId.UNDO))
        compose.waitForIdle()
        val row = box(EditorChatPanelId.HEADER)
        assertTrue("Updated is in the header row", box(EditorChatPanelId.UPDATED).let { it.top >= row.top - 1f && it.bottom <= row.bottom + 1f })
        assertTrue("Undo is in the header row, a 48 dp target", box(EditorChatPanelId.UNDO).let { it.top >= row.top - 1f && it.bottom <= row.bottom + 1f && it.height / density >= 47.5f })
        assertTrue(row.bottom <= box(EditorChatPanelId.TRANSCRIPT).top + 1f)
        compose.onNodeWithTag(tag(EditorChatPanelId.EXPAND), useUnmergedTree = true).performClick()
        compose.waitForIdle()
        assertTrue("full gives the transcript more", box(EditorChatPanelId.PANEL).height / density > half + 20f)
        // R10: the composer is one row, "+", the field, mic and Send side by side, each a 48 dp target.
        val field = box(EditorChatPanelId.FIELD); val send = box(EditorChatPanelId.SEND); val attach = box(EditorChatPanelId.ATTACH)
        assertTrue("Send beside the field: $send $field", send.left >= field.right - 1f && send.top < field.bottom && send.bottom > field.top)
        assertTrue("+ before the field: $attach $field", attach.right <= field.left + 1f && attach.top < field.bottom && attach.bottom > field.top)
        listOf(send, attach).forEach { assertTrue("a 48 dp target: $it", it.height / density >= 47.5f && it.width / density >= 47.5f) }
        assertTrue("one row: ${box(EditorChatPanelId.COMPOSER).height / density} dp", box(EditorChatPanelId.COMPOSER).height / density <= 80f)
    }

    /** A portrait phone is not short: half stays 50% of the window and the header keeps its two lines (baseline). */
    @Test fun aTallWindowKeepsItsSheet() {
        host(state = EditorPanelState(contextLine = "Background", undo = EditorPanelUndo.Available), width = 411, height = 891)
        waitFor(tag(EditorChatPanelId.UNDO))
        compose.waitForIdle()
        val density = compose.activity.resources.displayMetrics.density
        fun box(id: EditorChatPanelId) = compose.onNodeWithTag(tag(id), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        // The 891 dp box, or the window when that is shorter: half is 50% of it.
        val container = minOf(891f * density, compose.onRoot().fetchSemanticsNode().size.height.toFloat())
        assertEquals("half is 50%", container / 2, box(EditorChatPanelId.PANEL).height, 2f * density)
        assertTrue("Updated stays under the transcript", box(EditorChatPanelId.UPDATED).top >= box(EditorChatPanelId.TRANSCRIPT).bottom - 1f)
        assertTrue("the context line is under the title", box(EditorChatPanelId.CONTEXT).top > box(EditorChatPanelId.HEADER).top + 8f)
        assertTrue("the composer keeps its button row under the field", box(EditorChatPanelId.SEND).top >= box(EditorChatPanelId.FIELD).bottom - 1f)
    }

    // The sheet under a finger. Heights are in dp.

    private val density get() = compose.density.density
    private fun sheet() = compose.onNodeWithTag(tag(EditorChatPanelId.PANEL), useUnmergedTree = true).fetchSemanticsNode()
    private fun sheetHeight(): Float = sheet().size.height / density
    /** The sheet's top from the top of the host. */
    private fun sheetTop(): Float = (sheet().positionInRoot.y - compose.onNodeWithTag(SHEET_HOST).fetchSemanticsNode().positionInRoot.y) / density
    private fun composerHeight(): Float =
        compose.onNodeWithTag(tag(EditorChatPanelId.COMPOSER), useUnmergedTree = true).fetchSemanticsNode().size.height / density

    /** The sheet at rest at [detent] in a window of 411 × 700 dp, with the clock stopped. */
    private fun restingSheet(detent: EditorChatDetent, reduceMotion: Boolean = false, bar: Int = 0): Float {
        host(height = 700, initialDetent = detent, reduceMotion = reduceMotion, bar = bar)
        waitFor(tag(EditorChatPanelId.COMPOSER))
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        return sheetHeight()
    }

    /** Touches the window, which stays put while the sheet moves under the finger. */
    private fun touch(block: androidx.compose.ui.test.TouchInjectionScope.() -> Unit) =
        compose.onNodeWithTag(SHEET_HOST).performTouchInput(block)

    /** A finger on the sheet's grabber. */
    private fun grab() {
        val y = sheet().positionInRoot.y - compose.onNodeWithTag(SHEET_HOST).fetchSemanticsNode().positionInRoot.y + 10 * density
        touch { down(Offset(centerX, y)) }
    }

    /**
     * Pulls the sheet [dp] taller (shorter when negative) in [moves] that are not quite the same, as a finger's never are:
     * Compose passes over a move that leaves the finger at the same place on a sheet that has just moved as far.
     */
    private fun pull(dp: Float, moves: Int, millis: Long) = touch {
        repeat(moves) {
            val uneven = if (moves == 1) 1f else if (it % 2 == 0) 1.1f else 0.9f
            moveBy(Offset(0f, -dp * uneven * density / moves), delayMillis = millis)
        }
    }

    private fun letGo(afterMillis: Long = 0) = touch { if (afterMillis > 0) advanceEventTime(afterMillis); up() }

    private fun settling(): List<Float> = List(SETTLE_FRAMES) {
        compose.mainClock.advanceTimeByFrame()
        sheetHeight()
    }

    /** 6,000 dp a second either way from half: the sheet comes to rest at the next detent without going past it. */
    @Test fun sheetHardFlickNeverPassesItsStop() {
        val half = restingSheet(EditorChatDetent.HALF)
        grab(); pull(96f, moves = 4, millis = 4); letGo()
        val growing = settling()
        val full = growing.last()
        assertTrue("it went to full: $full", exists(tag(EditorChatPanelId.COLLAPSE)))
        assertTrue("passed full: ${growing.max()} of $full", growing.max() <= full + 2f)
        assertTrue("it is on its way after a frame: ${growing.first()}", growing.first() < full - 20f)

        grab(); pull(-96f, moves = 4, millis = 4); letGo()
        assertEquals("one detent a flick", half, settling().last(), 1f)
        grab(); pull(-96f, moves = 4, millis = 4); letGo()
        val shrinking = settling()
        val collapsed = shrinking.last()
        assertFalse("it went to collapsed: $collapsed", exists(tag(EditorChatPanelId.TRANSCRIPT)))
        assertTrue("passed collapsed: ${shrinking.min()} of $collapsed", shrinking.min() >= collapsed - 2f)
    }

    /** A quick pull that stops before it lifts is not a flick: the sheet stays at the nearest detent. */
    @Test fun sheetPulledFastThenHeldStaysAtTheNearestDetent() {
        val half = restingSheet(EditorChatDetent.HALF)
        grab(); pull(60f, moves = 4, millis = 2); letGo(afterMillis = 200)
        assertEquals(half, settling().last(), 1f)
    }

    /** Two moves are enough for a flick. */
    @Test fun sheetGoesUpOnAVeryShortFlick() {
        restingSheet(EditorChatDetent.HALF)
        grab(); pull(40f, moves = 2, millis = 8); letGo()
        settling()
        assertTrue("it went to full", exists(tag(EditorChatPanelId.COLLAPSE)))
    }

    /** The sheet flicked from half to full, and its host made [to] dp tall on the way: its height on each frame after that. */
    private fun resizedAsItSettles(to: Int): Pair<Float, List<Float>> {
        val height = mutableStateOf(700)
        val s = EditorChatSession(ref, PanelHost(ref))
        session = s
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                Box(Modifier.size(411.dp, height.value.dp).testTag(SHEET_HOST)) {
                    EditorChatPanel(session = s, state = EditorPanelState(), idPrefix = PREFIX, chatRepository = chats,
                        providerRepository = providers, onClose = {}, verticalHinge = null, windowSize = DpSize(411.dp, 700.dp))
                }
            }
        }
        compose.waitUntil(20_000) { s.isOpen.value }
        waitFor(tag(EditorChatPanelId.COMPOSER))
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        grab(); pull(96f, moves = 4, millis = 4); letGo()
        repeat(3) { compose.mainClock.advanceTimeByFrame() }
        val before = sheetHeight()
        compose.mainClock.advanceTimeByFrame()
        val step = sheetHeight() - before
        assertTrue("on its way: $before + $step", step > 5f)
        compose.runOnUiThread { height.value = to }
        return step to listOf(sheetHeight()) + settling()
    }

    /** More room as it settles (a keyboard going down): it carries on at its speed, and stops at the new full height. */
    @Test fun sheetCarriesOnWhenItsRoomGrowsAsItSettles() {
        val (step, heights) = resizedAsItSettles(to = 740)
        heights.zipWithNext { a, b -> b - a }.take(3).forEachIndexed { i, moved ->
            assertTrue("frame $i moved $moved after $step: ${heights.take(6)}", moved > step / 2)
        }
        assertTrue("passed ${heights.last()}: ${heights.max()}", heights.max() <= heights.last() + 1f)
    }

    /** Less room as it settles: it still moves on every frame, and never passes the new full height. */
    @Test fun sheetCarriesOnWhenItsRoomShrinksAsItSettles() {
        val (step, heights) = resizedAsItSettles(to = 660)
        heights.zipWithNext { a, b -> b - a }.take(3).forEachIndexed { i, moved ->
            assertTrue("frame $i moved $moved after $step: ${heights.take(6)}", moved > step / 4)
        }
        assertTrue("passed ${heights.last()}: ${heights.max()}", heights.max() <= heights.last() + 1f)
    }

    /** Caught on its way to a detent, the sheet goes on from the height it is drawn at. */
    @Test fun sheetCaughtMidSettleGoesOnFromWhereItIsDrawn() {
        val half = restingSheet(EditorChatDetent.HALF)
        grab(); pull(140f, moves = 20, millis = 16); letGo(afterMillis = 200)
        repeat(4) { compose.mainClock.advanceTimeByFrame() }
        grab()
        val caught = sheetHeight()
        assertTrue("still settling at $caught", caught > half + 2f)
        pull(-20f, moves = 1, millis = 0)
        compose.mainClock.advanceTimeByFrame()
        val followed = sheetHeight()
        assertTrue("jumped from $caught to $followed", followed <= caught + 1f && followed >= caught - 21f)
        repeat(5) { compose.mainClock.advanceTimeByFrame() }
        assertEquals("the settle has stopped", followed, sheetHeight(), 1f)
        pull(-15f, moves = 1, millis = 16)
        compose.mainClock.advanceTimeByFrame()
        assertEquals("it follows the finger", followed - 15f, sheetHeight(), 1f)
        letGo(afterMillis = 200)
        settling()
    }

    /** Pulled shorter than collapsed, the sheet sinks: its composer keeps its size and goes down with it. */
    @Test fun sheetPulledShorterThanCollapsedSinksWithItsContent() {
        val collapsed = restingSheet(EditorChatDetent.COLLAPSED)
        val composer = composerHeight()
        val bottom = sheet().positionInRoot.y + sheet().size.height
        grab(); pull(-80f, moves = 10, millis = 16)
        compose.mainClock.advanceTimeByFrame()
        val sunk = collapsed - sheetHeight()
        assertTrue("sunk by $sunk", sunk > 15f && sunk <= 80 * SenkoMotion.DRAG_RESISTANCE + 1f)
        assertEquals("its foot stays at the edge", bottom, sheet().positionInRoot.y + sheet().size.height, 1f)
        assertEquals("the composer is not squeezed", composer, composerHeight(), 1f)
        letGo(afterMillis = 200)
        assertEquals(collapsed, settling().last(), 1f)
    }

    /** Let go while it sinks, the sheet comes back from there: the flick does not carry it further down. */
    @Test fun sheetFlickedPastCollapsedGoesNoFurther() {
        val collapsed = restingSheet(EditorChatDetent.COLLAPSED)
        grab(); pull(-120f, moves = 10, millis = 4)
        compose.mainClock.advanceTimeByFrame()
        val released = sheetHeight()
        assertTrue("sunk to $released from $collapsed", released < collapsed - 20f)
        letGo()
        val back = settling()
        assertTrue("went on to ${back.min()} from $released", back.min() >= released - 1f)
        assertEquals(collapsed, back.last(), 1f)
    }

    /** Pulled taller than its room, the sheet grows in part into the top inset, and never above its container. */
    @Test fun sheetPulledTallerThanFullResists() {
        val full = restingSheet(EditorChatDetent.FULL)
        val above = sheet().positionInWindow.y / density
        grab(); pull(60f, moves = 10, millis = 16)
        compose.mainClock.advanceTimeByFrame()
        assertTrue("the container has a top inset to grow into", above >= 60 * SenkoMotion.DRAG_RESISTANCE)
        val grown = sheetHeight() - full
        assertTrue("grew by $grown", grown > 10f && grown <= 60 * SenkoMotion.DRAG_RESISTANCE + 1f)
        assertTrue("above its container: ${sheetTop()}", sheetTop() >= -1f)
        letGo(afterMillis = 200)
        assertEquals(full, settling().last(), 1f)
    }

    /** Below a bar the sheet's room ends at the bar: neither a long pull past full nor a hard flick to full covers it. */
    @Test fun sheetNeverCoversTheBarAboveIt() {
        val full = restingSheet(EditorChatDetent.FULL, bar = BAR)
        assertEquals("full reaches the bar", BAR.toFloat(), sheetTop(), 1f)
        grab()
        repeat(6) {
            pull(15f, moves = 3, millis = 16)
            compose.mainClock.advanceTimeByFrame()
            assertTrue("pulled over the bar: ${sheetTop()}", sheetTop() >= BAR - 0.5f)
        }
        letGo()
        repeat(SETTLE_FRAMES) {
            compose.mainClock.advanceTimeByFrame()
            assertTrue("let go over the bar: ${sheetTop()}", sheetTop() >= BAR - 0.5f)
        }
        assertEquals(full, sheetHeight(), 1f)
        grab(); pull(-120f, moves = 4, millis = 4); letGo()
        settling()
        assertTrue("it went to half: ${sheetHeight()} of $full", sheetHeight() < full - 50f)
        grab(); pull(96f, moves = 4, millis = 4); letGo()
        repeat(SETTLE_FRAMES) {
            compose.mainClock.advanceTimeByFrame()
            assertTrue("flicked over the bar: ${sheetTop()}", sheetTop() >= BAR - 0.5f)
        }
        assertEquals(full, sheetHeight(), 1f)
    }

    @Test fun sheetComesToRestWhenItsDragIsCancelled() {
        val half = restingSheet(EditorChatDetent.HALF)
        grab(); pull(80f, moves = 10, millis = 16)
        compose.mainClock.advanceTimeByFrame()
        assertTrue("pulled to ${sheetHeight()} from $half", sheetHeight() > half + 50f)
        touch { cancel() }
        assertEquals(half, settling().last(), 1f)
    }

    /** An unfold takes the sheet away under a finger: it is back at rest when the window folds again. */
    @Test fun sheetTakenAwayUnderAFingerComesBackAtRest() {
        val size = mutableStateOf(DpSize(411.dp, 700.dp))
        val s = EditorChatSession(ref, PanelHost(ref))
        session = s
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                Box(Modifier.size(411.dp, 700.dp).testTag(SHEET_HOST)) {
                    EditorChatPanel(session = s, state = EditorPanelState(), idPrefix = PREFIX, chatRepository = chats,
                        providerRepository = providers, onClose = {}, verticalHinge = null, windowSize = size.value)
                }
            }
        }
        compose.waitUntil(20_000) { s.isOpen.value }
        waitFor(tag(EditorChatPanelId.COMPOSER))
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        val half = sheetHeight()
        grab(); pull(80f, moves = 10, millis = 16)
        compose.runOnUiThread { size.value = DpSize(840.dp, 700.dp) }
        settling()
        touch { up() }
        compose.runOnUiThread { size.value = DpSize(411.dp, 700.dp) }
        assertEquals(half, settling().last(), 1f)
        // And it still takes a drag.
        grab(); pull(-300f, moves = 10, millis = 16); letGo(afterMillis = 200)
        settling()
        assertFalse(exists(tag(EditorChatPanelId.TRANSCRIPT)))
    }

    @Test fun underReduceMotionAReleasedSheetLandsAtOnce() {
        val half = restingSheet(EditorChatDetent.HALF, reduceMotion = true)
        grab(); pull(80f, moves = 10, millis = 16)
        compose.mainClock.advanceTimeByFrame()
        assertTrue("pulled to ${sheetHeight()} from $half", sheetHeight() > half + 50f)
        letGo(afterMillis = 200)
        // One frame moves the detent, the next draws the height.
        repeat(2) { compose.mainClock.advanceTimeByFrame() }
        assertEquals(half, sheetHeight(), 1f)
    }

    @Test fun panelHidesActionsItCannotRun() {
        val s = host()
        val vm = vm(s)
        val provider = ScriptedProvider(listOf(listOf(LLMStreamChunk.Text("Done"), LLMStreamChunk.Finished("end_turn"))))
        compose.runOnUiThread {
            vm.providerOverride = { provider }
            vm.setInputText("Make it bold")
        }
        waitFor(tag(EditorChatPanelId.SEND))
        compose.onNodeWithTag(tag(EditorChatPanelId.SEND), useUnmergedTree = true).performClick()
        compose.waitUntil(30_000) { !vm.isStreaming.value && vm.uiMessages.value.any { it.role == "assistant" } }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("Make it bold", substring = true)).fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodes(hasText("Make it bold", substring = true))[0].performTouchInput { longClick() }
        val app = compose.activity
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(app.getString(R.string.chat_longpress_copy))).fetchSemanticsNodes().isNotEmpty() }
        assertTrue(
            "Delete From Here needs the chat screen's confirmation: hidden in the panel",
            compose.onAllNodes(hasText(app.getString(R.string.chat_longpress_delete_from_here))).fetchSemanticsNodes().isEmpty(),
        )
    }

    @Test fun sidePanelOnTabletWidth() {
        host(width = 840, height = 1200)
        waitFor(tag(EditorChatPanelId.PANEL))
        assertFalse("no grabber beside the document", exists(tag(EditorChatPanelId.GRABBER)))
        assertFalse(exists(tag(EditorChatPanelId.EXPAND)))
        assertTrue(exists(tag(EditorChatPanelId.TRANSCRIPT)))
        assertTrue(exists(tag(EditorChatPanelId.COMPOSER)))
    }

    /** A tap on the panel's empty parts stays in the panel; one beside it still reaches the document. */
    private fun assertPanelTakesItsTaps(width: Int, height: Int) {
        val hits = AtomicInteger()
        host(
            state = EditorPanelState(undo = EditorPanelUndo.Available), width = width, height = height,
            under = { Box(Modifier.fillMaxSize().clickable { hits.incrementAndGet() }.testTag(DOCUMENT)) },
        )
        waitFor(tag(EditorChatPanelId.UPDATED))
        compose.waitForIdle()
        // "Updated by Senko" is plain text: nothing of the panel's own takes the tap.
        compose.onNodeWithTag(tag(EditorChatPanelId.UPDATED), useUnmergedTree = true).performTouchInput { click(center) }
        compose.waitForIdle()
        assertEquals("a tap on the panel reached the document", 0, hits.get())
        // The window's top-left corner is the document's (above the sheet, beside the side panel).
        compose.onNodeWithTag(DOCUMENT).performTouchInput { click(Offset(4f, 4f)) }
        compose.waitUntil(5_000) { hits.get() == 1 }
    }

    @Test fun sheetTakesTapsOnItsEmptyParts() = assertPanelTakesItsTaps(411, 891)

    @Test fun sidePanelTakesTapsOnItsEmptyParts() = assertPanelTakesItsTaps(840, 1200)

    /**
     * The chat screen and the panel on one chat (a tablet split, or the chat under the editor on the back stack): a
     * card's link in the chat opens in the chat while the panel is open, and still does after the panel closes; the chat
     * keeps the ViewModel's list state.
     */
    @Test fun chatAndPanelOnOneChatKeepTheirOwnLinks() {
        val s = EditorChatSession(ref, PanelHost(ref))
        session = s
        val panelShown = mutableStateOf(true)
        var chatUi: ChatScreenUi? = null
        var chatAction: (suspend (RichBlockActionRequest) -> RichBlockActionResult)? = null
        var chatList: LazyListState? = null
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                Box(Modifier.size(411.dp, 891.dp)) {
                    val chat by s.vm.collectAsState()
                    chat?.let { vm ->
                        val ui = rememberChatScreenUi(vm.sessionId)
                        chatUi = ui
                        ChatConversationHost(vm.sessionId, vm, ui) {
                            chatAction = LocalRichBlockActionHandler.current
                            chatList = scroll.listState
                        }
                    }
                    if (panelShown.value) {
                        EditorChatPanel(
                            session = s, state = EditorPanelState(), idPrefix = PREFIX, chatRepository = chats,
                            providerRepository = providers, onClose = {}, verticalHinge = null, windowSize = DpSize(411.dp, 891.dp),
                        )
                    }
                }
            }
        }
        compose.waitUntil(20_000) { s.isOpen.value }
        val vm = vm(s)
        // A reply the chat owns, for the card's request.
        val provider = ScriptedProvider(listOf(listOf(LLMStreamChunk.Text("Here"), LLMStreamChunk.Finished("end_turn"))))
        compose.runOnUiThread {
            vm.providerOverride = { provider }
            vm.setInputText("hi")
        }
        waitFor(tag(EditorChatPanelId.SEND))
        compose.onNodeWithTag(tag(EditorChatPanelId.SEND), useUnmergedTree = true).performClick()
        compose.waitUntil(30_000) { !vm.isStreaming.value && vm.uiMessages.value.any { it.role == "assistant" } }
        val reply = vm.uiMessages.value.last { it.role == "assistant" }.id
        compose.waitForIdle()
        assertTrue("the chat keeps the ViewModel's list state", chatList === vm.listState)

        fun openFromChat(url: String): RichBlockActionResult = runBlocking {
            withContext(Dispatchers.Main) {
                requireNotNull(chatAction)(RichBlockActionRequest(reply, "links", RichBlockAction.OpenUrl(url)))
            }
        }
        assertEquals(RichBlockActionResult.Opened, openFromChat("https://example.com/one"))
        assertEquals("the chat's card opens in the chat, not the panel", "https://example.com/one", chatUi?.previewUrl)

        compose.runOnUiThread {
            chatUi?.previewUrl = null
            panelShown.value = false
        }
        compose.waitUntil(5_000) { !exists(tag(EditorChatPanelId.PANEL)) }
        compose.waitForIdle()
        assertEquals("the panel closing leaves the chat's links working", RichBlockActionResult.Opened, openFromChat("https://example.com/two"))
        assertEquals("https://example.com/two", chatUi?.previewUrl)
        compose.runOnUiThread { chatUi?.previewUrl = null }
    }

    /** A link preview open in the chat doesn't show in the panel on the same chat, and the panel's doesn't show in the chat. */
    @Test fun panelKeepsItsOwnLinkPreview() {
        val sessionId = "preview-${UUID.randomUUID()}"
        val panelShown = mutableStateOf(false)
        var chatUi: ChatScreenUi? = null
        var panelUi: ChatScreenUi? = null
        // The chat's screen built again (it keeps its open preview across a rebuild).
        val rebuiltShown = mutableStateOf(false)
        var rebuilt: ChatScreenUi? = null
        compose.setContent {
            chatUi = rememberChatScreenUi(sessionId)
            if (panelShown.value) panelUi = rememberChatScreenUi(sessionId, previewKey = EditorChatPanelKeys.preview(sessionId))
            if (rebuiltShown.value) rebuilt = rememberChatScreenUi(sessionId)
        }
        compose.runOnUiThread { chatUi?.previewUrl = "https://example.com/chat" }
        compose.waitForIdle()
        compose.runOnUiThread { panelShown.value = true }
        compose.waitForIdle()
        assertNull("the chat's preview doesn't open in the panel", panelUi?.previewUrl)
        compose.runOnUiThread { panelUi?.previewUrl = "https://example.com/panel" }
        compose.waitForIdle()
        compose.runOnUiThread { panelShown.value = false }
        compose.waitForIdle()
        compose.runOnUiThread { rebuiltShown.value = true }
        compose.waitForIdle()
        assertEquals("the panel closing leaves the chat's kept preview", "https://example.com/chat", rebuilt?.previewUrl)
        compose.runOnUiThread {
            chatUi?.previewUrl = null
            rebuiltShown.value = false
        }
        compose.waitForIdle()
    }

    /** A scripted editor: one tool, `senko_test`, that records its calls. */
    private class PanelHost(override val documentRef: DocumentRef) : ChatEditorHost {
        override val tools = listOf(AgentToolDefinition("senko_test", "Test editor tool.", mapOf("x" to AgentToolParam("integer", "x"))))
        override val promptSection = "TEST EDITOR"
        @Volatile var begins = 0
        val ends = CopyOnWriteArrayList<EditorMessageOutcome>()
        override suspend fun contextNote() = "slide 2 of 5"
        override suspend fun handle(name: String, argumentsJson: String) = EditorHostToolResult("did $name", true)
        override fun beginMessage() { begins++ }
        override fun endMessage(outcome: EditorMessageOutcome) { ends += outcome }
    }

    /** Replies from a script, one entry per request; a null entry (or none left) never ends until cancelled. */
    private class ScriptedProvider(private val turns: List<List<LLMStreamChunk>?>) : LLMProvider {
        override val name = "Panel test"
        override var model = LLMModel("panel-test", "Panel test", "Test", contextWindow = 200_000, maxOutputTokens = 4096)
        val requests = AtomicInteger()

        override suspend fun sendMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ) = LLMResponse("ok", "end_turn", null)

        override fun streamMessageClamped(
            messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
            imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
        ): Flow<LLMStreamChunk> = flow {
            val script = turns.getOrNull(requests.getAndIncrement())
            if (script == null) awaitCancellation()
            script.forEach { emit(it) }
        }
    }

    private companion object {
        const val PREFIX = "slides.ask"
        const val DOCUMENT = "test.document"
        const val SHEET_HOST = "test.host"
        /** Taller than the status bar, so the container below it has no top inset of its own. */
        const val BAR = 100
        val SETTLE_FRAMES = (SenkoMotion.SETTLE_RESPONSE * 4_000 / 16).toInt()
    }
}
