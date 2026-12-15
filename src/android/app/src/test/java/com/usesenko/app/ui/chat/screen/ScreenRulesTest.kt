package com.usesenko.app.ui.chat.screen

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ComposerSendState
import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.ToolBlockStatus
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Unit tests of the chat screen's pure types beyond what the characterisation suite pins. */
class ScreenRulesTest {

    // ── composer ────────────────────────────────────────────────────────

    @Test fun `the send state enum and its tags`() {
        assertEquals(ComposerSendState.ENQUEUE, ComposerSendRules.buttonState("x", 0, true))
        assertEquals("chat.composer.stop", ComposerSendRules.testTag(ComposerSendState.STOP))
        for (s in listOf(ComposerSendState.SEND, ComposerSendState.SEND_DISABLED, ComposerSendState.ENQUEUE)) {
            assertEquals("chat.composer.send", ComposerSendRules.testTag(s))
        }
    }

    @Test fun `synced field values drop the IME composition and clamp the caret`() {
        val v = ComposerEdit.synced("", "hello", 2)!!
        assertEquals(TextRange(2), v.selection)
        assertNull(v.composition)
        assertNull(ComposerEdit.synced("hello", "hello", 0))
        assertEquals(TextRange(0), ComposerEdit.withoutMarker("[Pasted#1]", "[Pasted#1]")!!.selection)
    }

    @Test fun `an edit with nothing changed still refreshes mentions but publishes nothing`() {
        val calls = mutableListOf<String>()
        ComposerEdit.apply(TextFieldValue("ab", TextRange(2)), TextFieldValue("ab", TextRange(1)), "ab", 10_000, 0, true, false, object : ComposerEditEffects {
            override fun captureReplacement(old: TextFieldValue, new: TextFieldValue) { calls += "capture" }
            override fun returnSend() { calls += "send" }
            override fun stashAsFile(pasted: String) = error("no paste")
            override fun stashAsPlaceholder(pasted: String) = error("no paste")
            override fun showField(value: TextFieldValue) { calls += "show:${value.selection.end}" }
            override fun publishText(text: String) { calls += "publish" }
            override fun refreshMentions(text: String, caret: Int) { calls += "mentions:$caret" }
        })
        assertEquals(listOf("capture", "show:1", "mentions:1"), calls)
    }

    @Test fun `key routes`() {
        fun r(k: ComposerKey, down: Boolean = true, shift: Boolean = false, slash: Boolean = false, rows: Boolean = true, mention: Boolean = false, send: Boolean = true) =
            ComposerKeys.route(k, down, shift, slash, rows, mention, send)
        assertEquals(KeyRoute.CompleteSlash, r(ComposerKey.TAB, slash = true))
        assertEquals(KeyRoute.Unhandled, r(ComposerKey.TAB, slash = true, rows = false))
        assertEquals(KeyRoute.CommitMention(KeyRoute.Consume), r(ComposerKey.TAB, mention = true))
        assertEquals(KeyRoute.CommitMention(KeyRoute.ReturnSend), r(ComposerKey.ENTER, mention = true))
        assertEquals(KeyRoute.CommitMention(KeyRoute.Unhandled), r(ComposerKey.ENTER, mention = true, shift = true))
        assertEquals(KeyRoute.Unhandled, r(ComposerKey.OTHER, mention = true))
        assertEquals(KeyRoute.Unhandled, r(ComposerKey.ESCAPE))
        assertEquals(KeyRoute.Unhandled, r(ComposerKey.ENTER, down = false))
    }

    @Test fun `the swipe tracker reports whether it claimed the gesture`() {
        val t = SwipeToSendTracker(slopPx = 10f, triggerPx = 100f)
        assertFalse(t.onDelta(0f, -5f, true) {})
        assertTrue(t.onDelta(0f, -6f, true) {})
        assertTrue(t.onDelta(50f, 0f, true) {})
        assertEquals(0.11f, t.progress, 0.0001f)
        assertEquals(SwipeEnd.NONE, t.finish(hasText = true, inputFocused = false))
        assertEquals(0f, t.progress)
    }

    @Test fun `send flows never send a slash command`() {
        val calls = mutableListOf<String>()
        val fx = object : ComposerSendEffects {
            override fun runAsSlashCommand(text: String) = text.startsWith("/")
            override fun stampSendTime() { calls += "stamp" }
            override fun endSlashSession() { calls += "end" }
            override fun clearInput() { calls += "clear" }
            override fun releaseComposer() { calls += "release" }
            override fun sendMessage(text: String) { calls += "send:$text" }
            override fun noteInputMode() { calls += "note" }
            override fun followNewTurn(source: String) { calls += "follow:$source" }
        }
        ComposerSend.sendOrEnqueue("/x", fx)
        assertTrue(ComposerSend.returnSend("/x", 0, fx))
        assertEquals(listOf("clear", "release", "clear", "release"), calls)
        calls.clear()
        assertTrue(ComposerSend.returnSend("hi", 0, fx))
        assertEquals(listOf("stamp", "clear", "release", "send:hi", "note", "follow:SEND-PATH(keyboard-imeAction)"), calls)
    }

    // ── voice ───────────────────────────────────────────────────────────

    @Test fun `the mic toggle and the feeder`() {
        assertEquals(VoiceRules.Toggle.ToKeyboard(stopCapture = false), VoiceRules.toggle(true, RecognitionState.IDLE))
        assertEquals(VoiceRules.Toggle.ToKeyboard(stopCapture = true), VoiceRules.toggle(true, RecognitionState.FINISHING))
        assertEquals(VoiceRules.Toggle.ToVoice, VoiceRules.toggle(false, RecognitionState.RECORDING))
        val said = mutableListOf<String>()
        val feeder = ReadRepliesFeeder(object : ReplySpeaker {
            override fun stop() { said += "stop" }
            override fun flush() { said += "flush" }
            override fun announce(block: AssistantBlock) { said += "tool:${block.id}" }
            override fun append(text: String) { said += text }
        })
        assertFalse(feeder.begin(alreadySeen = false, streaming = false, live = false))
        assertTrue(said.isEmpty())
        assertTrue(feeder.begin(alreadySeen = false, streaming = true, live = false))
        feeder.onTick("ab", true, emptyList()) { null }
        feeder.onTick("a", true, emptyList()) { null }
        assertEquals(2, feeder.spokenLength)
        assertEquals(listOf("stop", "ab"), said)
    }

    @Test fun `a timed-out mic dialog neither polls nor opens settings`() = runBlocking {
        val steps = mutableListOf<String>()
        val ok = MicPermissionFlow.ensure(object : MicPermissionSteps {
            override fun granted() = false
            override suspend fun requestSystem(): Boolean? { steps += "ask"; return null }
            override suspend fun pollGranted(): Boolean { steps += "poll"; return true }
            override suspend fun settingsGate(): Boolean { steps += "gate"; return true }
        })
        assertFalse(ok)
        assertEquals(listOf("ask"), steps)
    }

    // ── menu and dialogs ────────────────────────────────────────────────

    private val menuState = ChatMenuState(
        sharedDraft = false, hasDraftContent = false, streaming = false, hasSkills = false, hasMcps = false, hasMemory = false,
        memoryEnabled = false, showEnhancedCache = false, enhancedCacheOn = false, showFastMode = true, fastModeOn = true,
        autoCompactOn = false, debugBuild = false,
    )

    @Test fun `menu sections hold their own entries and toggles know their switch`() {
        val sections = ChatMenu.entries(menuState).filterIsInstance<ChatMenuEntry.Section>()
        assertEquals(listOf(ChatMenuEntry.Section.Kind.CHAT_DETAILS, ChatMenuEntry.Section.Kind.ADVANCED), sections.map { it.kind })
        assertEquals(listOf(ChatMenuEntry.Divider, ChatMenuEntry.Item(ChatMenuItem.TOKEN_USAGE)), sections[0].entries)
        assertEquals(true, ChatMenu.checked(ChatMenuItem.FAST_MODE, menuState))
        assertEquals(false, ChatMenu.checked(ChatMenuItem.AUTO_COMPACT, menuState))
        assertNull(ChatMenu.checked(ChatMenuItem.CLEAR_CHAT, menuState))
        assertEquals(emptyList<MenuEffect>(), ChatMenu.tap(ChatMenuItem.SPOKEN_REPLIES, menuState, false))
        assertNull(ChatMenu.subtitle(" "))
        assertEquals("Trip to Oaxaca", ChatMenu.title(" Trip to Oaxaca "))
        assertEquals("Senko", ChatMenu.title("New Chat"))
        assertEquals("Senko", ChatMenu.title(" "))
    }

    @Test fun `every dialog but the compact prompt closes on any non-confirm button`() {
        for (d in ChatDialog.values().filter { it != ChatDialog.COMPACT_BEFORE_SEND }) {
            for (b in listOf(DialogButton.DISMISS, DialogButton.NEUTRAL, DialogButton.OUTSIDE)) {
                assertEquals("$d/$b", listOf(DialogEffect.Close), ChatDialogs.press(d, b))
            }
        }
        assertFalse(ChatDialogs.press(ChatDialog.COMPACT_BEFORE_SEND, DialogButton.OUTSIDE).contains(DialogEffect.Close))
    }

    @Test fun `navigation slot`() {
        assertEquals(TopBarNavigation.Sidebar(collapsed = true), TopBarNavigation.of(twoPane = true, onToggleSidebar = true, collapsed = true))
    }

    // ── list and scroll ─────────────────────────────────────────────────

    @Test fun `compacted ids follow the last copy of a message id`() {
        val msgs = listOf(Fx.user("u", compacted = true), Fx.user("u", compacted = false), Fx.assistant("a", compacted = true))
        assertEquals(setOf("a"), ChatRows.compactedIds(msgs))
    }

    @Test fun `gallery images carry their message`() {
        val images = MarkdownGallery.images(listOf(Fx.assistant("a", text = "![x](p.png)")))
        assertEquals(listOf(GalleryImage("a", "p.png", "x")), images)
        assertEquals(0, MarkdownGallery.startIndex(images, "b", "q.png"))
    }

    @Test fun `the up button's fully visible set ignores blank and non-string keys`() {
        val rows = listOf(ListRow(0, "user:", 0, 10), ListRow(1, 7, 0, 10), ListRow(2, "user:u", 0, 10), ListRow(3, "tool:a:t", 0, 10))
        assertEquals(setOf("u"), UpButton.fullyVisibleUserIds(rows, 0, 100))
    }

    @Test fun `the seek returns the index the list reports`() = runBlocking {
        var at = 0
        val found = UpButton.seek(30, null, { at = it }, { if (at >= 10) 14 else null }, { at + 9 })
        assertEquals(14, found)
    }

    @Test fun `scroll constants match the screen's history`() {
        assertEquals(2_000L, ChatScrollRules.SEND_GRACE_MS)
        assertEquals(1_500L, ChatScrollRules.STREAM_END_GRACE_MS)
        assertEquals(120L, ChatScrollRules.FOLLOW_SAMPLE_MS)
        assertEquals(80L, FlattenPlan.SAMPLE_MS)
        assertEquals(50, DraftIntake.PICK_LIMIT)
        assertEquals(62f, ScrollButtons.endDp(1000f), 0f)
        assertEquals(112f, ScrollButtons.endDp(1000f, contentCapDp = 800f), 0f)
    }

    @Test fun `the floating tool bar keeps the blocks themselves`() {
        val t = Fx.tool("t1")
        assertEquals(listOf(t), FloatingTools.blocks(listOf(Fx.assistant("a", blocks = listOf(t))), emptyMap()))
    }

    @Test fun `follow keys ignore rows without a reply`() {
        assertNull(ChatScrollRules.followKey(emptyList(), emptyMap()))
        assertEquals(ChatScrollRules.LeftBottom.Unchanged, ChatScrollRules.onLeftBottom(true, true, true, 0, 0))
    }

    @Test fun `trailing pin ignores a header after a tool row`() {
        assertNull(ChatScrollRules.trailingPin(FlatChatItem.AssistantHeader("a"), null, false, false, 10_000, 0, 9_999, true))
    }

    // ── widgets ─────────────────────────────────────────────────────────

    @Test fun `picker geometry`() {
        assertNull(PickerGeometry.thumb(5, emptyList(), 100f))
        assertEquals(0 to 0, PickerGeometry.place(0, 0, 0, 0, 10, 10, 0))
    }

    @Test fun `tool bar glyphs and thumbnail text`() {
        assertEquals(ToolBar.Glyph.OTHER, ToolBar.glyph(null))
        assertEquals(listOf(false to "- a", true to "+ b"), ToolThumbnailText.diff("a", "b"))
        assertNull(ToolThumbnailText.fileName("/x/"))
        assertEquals("p", ToolThumbnailText.fileName("p"))
        assertEquals(1, ToolBar.pageAfterGrowth(listOf(ToolBlockStatus.RUNNING, ToolBlockStatus.RUNNING), 1))
    }

    @Test fun `thinking capsule taps`() {
        val capsules = ThinkingCapsules.of(ThinkingLevel.ULTRA, listOf(ThinkingLevel.LOW, ThinkingLevel.HIGH))
        assertEquals(ThinkingCapsule(ThinkingLevel.HIGH, highlighted = true, clamped = true), capsules.last())
        assertEquals(ThinkingLevel.OFF, ThinkingCapsules.tapped(capsules.last()))
        assertEquals(ThinkingLevel.LOW, ThinkingCapsules.tapped(capsules.first()))
    }

    @Test fun `circle looks`() {
        assertEquals(CircleTint.SEND_WASH to CircleTint.SEND, CircleLooks.toggle(true))
        assertEquals(CircleLooks.Mic.Label.KEYBOARD, CircleLooks.mic(recording = true, enabled = true, voiceActive = true).label)
    }

    @Test fun `slash row styles`() {
        val s = SlashRows.style("thinking", "Thinking", isSkill = false, previousIsSkill = null, thinkingOn = true, thinkingSupported = true, memoryOn = false)
        assertEquals(SlashTap.SetThinking(ThinkingLevel.OFF), s.tap)
        assertEquals(SlashTrailing.THINKING_PICKER, s.trailing)
        assertTrue(SlashRows.style("k", "K", isSkill = true, previousIsSkill = false, thinkingOn = false, thinkingSupported = false, memoryOn = false).dividerAbove)
    }

    @Test fun `draft intake`() {
        assertEquals("a\nb", DraftIntake.withMovedText("a", "b"))
        assertEquals(true, DraftIntake.sendsOnArrival(sendOnArrival = true, modelAvailable = true, unlocked = true))
        assertEquals(false, DraftIntake.sendsOnArrival(sendOnArrival = true, modelAvailable = false, unlocked = true))
        assertEquals(false, DraftIntake.sendsOnArrival(sendOnArrival = true, modelAvailable = true, unlocked = false))
        assertEquals(false, DraftIntake.sendsOnArrival(sendOnArrival = false, modelAvailable = true, unlocked = true))
        val seen = mutableListOf<String>()
        val out = DraftIntake.takeShare("", listOf(DraftIntake.Shared.File("f"), DraftIntake.Shared.Text("t")), { seen += "t:$it" }, { seen += "f:$it" })
        assertEquals("t", out)
        assertEquals(listOf("f:f", "t:t"), seen)
        assertEquals(listOf("b") to 0, DraftIntake.chipGallery(listOf("a", "b"), { it == "b" }, { it }, "b"))
    }

    @Test fun `chrome rules`() {
        val calls = mutableListOf<String>()
        val chrome = object : ComposerChrome {
            override fun dismissSlashMenu() { calls += "slash" }
            override fun dismissMentionMenu() { calls += "mention" }
            override fun setAttachMenu(open: Boolean) { calls += "attach=$open" }
            override fun setChatMenu(open: Boolean) { calls += "chat=$open" }
            override fun hideKeyboard() { calls += "hide" }
            override fun clearFocus() { calls += "blur" }
        }
        ComposerChromeRules.releaseAfterSend(hardwareKeyboard = true, chrome = chrome)
        ComposerChromeRules.openChatMenu(slashOpen = false, chrome = chrome)
        assertEquals(listOf("attach=false", "chat=true"), calls)
        assertFalse(ComposerChromeRules.hasHardwareKeyboard(android.content.res.Configuration.KEYBOARD_12KEY, android.content.res.Configuration.HARDKEYBOARDHIDDEN_NO))
    }

    @Test fun `screen gates`() {
        assertTrue(ChatScreenGates.isDraft("__new__"))
        assertFalse(ChatScreenGates.toolDetailGone(null, listOf("x")))
        assertFalse(ChatScreenGates.alreadyGranted(emptyList()) { true })
        assertEquals(SandboxOpen.FILE_PREVIEW, ChatLinks.sandboxOpen(false, false, false, false, false))
    }
}
