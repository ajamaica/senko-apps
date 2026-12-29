package com.usesenko.app.ui.editor.panel

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material.icons.outlined.Summarize
import com.usesenko.app.decks.office.SlidesSharedCases
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.theme.SenkoMotion
import org.junit.Assert.assertEquals
import org.junit.Test

class EditorChatPanelModelTest {
    private val c = EditorChatDetent.COLLAPSED
    private val hf = EditorChatDetent.HALF
    private val f = EditorChatDetent.FULL

    @Test fun idsMatchSharedJson() {
        val ids = SlidesSharedCases.read("shared/editor/chat-panel-ids.json").getJSONArray("ids")
        val fixture = (0 until ids.length()).map { ids.getString(it) }
        assertEquals(24, fixture.size)
        assertEquals(fixture, EditorChatPanelId.entries.map { it.suffix })
        assertEquals("slides.ask.panel", EditorChatPanelId.PANEL.tag("slides.ask"))
        assertEquals("slides.ask.chip.remove", EditorChatPanelId.CHIP_REMOVE.tag("slides.ask"))
        assertEquals("slides.ask.settings", EditorChatPanelId.SETTINGS.tag("slides.ask"))
    }

    /** An empty-state suggestion's id is `<prefix>.suggestion.<id>`, not a shared-list case (chat-panel-ids.json stays 24). */
    @Test fun suggestionIdsAreAHelper() {
        assertEquals("browser.ask.suggestion.summarize", EditorChatPanelId.suggestion("browser.ask", "summarize"))
        assertEquals(false, EditorChatPanelId.entries.any { it.suffix.startsWith("suggestion") })
    }

    /**
     * Spec 2026-11-25 §4.5 (iOS testSuggestionTapSendsPrompt, testSuggestionsHideWhileDrafting,
     * testNonSendingSuggestionPrefills): the rows show while the chat is empty and the composer has no draft; a tap sends
     * the prompt, except Find, which fills the composer to finish; a draft or a running reply ignores the tap.
     */
    @Test fun suggestionsShowAndTap() {
        val summarize = EditorPanelSuggestion("summarize", "Summarize this page", Icons.Outlined.Summarize, "Summarize this page")
        val find = EditorPanelSuggestion("find", "Find on this page", Icons.Outlined.FindInPage, "Find on this page: ", sends = false)
        val s = EditorChatSuggestions
        assertEquals(true, s.shows(hasMessages = false, suggestions = listOf(summarize), draft = ""))
        assertEquals(true, s.shows(hasMessages = false, suggestions = listOf(summarize), draft = "  \n"))
        assertEquals("hidden while drafting", false, s.shows(hasMessages = false, suggestions = listOf(summarize), draft = "half typed"))
        assertEquals("gone once the chat has messages", false, s.shows(hasMessages = true, suggestions = listOf(summarize), draft = ""))
        assertEquals(false, s.shows(hasMessages = false, suggestions = emptyList(), draft = ""))

        assertEquals(EditorChatSuggestions.Tap.SEND, s.tap(summarize, draft = "", busy = false))
        assertEquals(EditorChatSuggestions.Tap.PREFILL, s.tap(find, draft = "", busy = false))
        assertEquals("a draft is never overwritten", EditorChatSuggestions.Tap.NONE, s.tap(summarize, draft = "mine", busy = false))
        assertEquals(EditorChatSuggestions.Tap.NONE, s.tap(summarize, draft = "", busy = true))
    }

    @Test fun detentHeights() {
        fun h(d: EditorChatDetent) = EditorChatSheetMetrics.height(d, 800f, 50f, 120f)
        assertEquals(120f, h(c), 0f)
        assertEquals(400f, h(hf), 0f)
        assertEquals(750f, h(f), 0f)
    }

    @Test fun halfFloor() {
        fun h(d: EditorChatDetent, floor: Float) = EditorChatSheetMetrics.height(d, 678f, 5f, 190f, floor)
        assertEquals(339f, h(hf, 0f), 0f)
        assertEquals(339f, h(hf, 300f), 0f)
        assertEquals(460f, h(hf, 460f), 0f)
        assertEquals(673f, h(hf, 900f), 0f)
        assertEquals(190f, h(c, 460f), 0f)
        assertEquals(673f, h(f, 460f), 0f)
        assertEquals(hf, EditorChatSheetMetrics.snap(450f, 0f, 678f, 5f, 190f, 460f))
        assertEquals(f, EditorChatSheetMetrics.snap(600f, 0f, 678f, 5f, 190f, 460f))
        assertEquals(460f, EditorChatSheetMetrics.visibleHeight(hf, 678f, 5f, 190f, 0f, 460f), 0f)
        assertEquals(373f, EditorChatSheetMetrics.visibleHeight(hf, 678f, 5f, 190f, 300f, 460f), 0f)
    }

    /** Phase 4 R6 (iOS EditorChatPanelShortWindowTests): a window under 480 dp of room is short; half is shortHalf there. */
    @Test fun shortWindowRule() {
        val m = EditorChatSheetMetrics
        assertEquals(true, m.isShort(400f, 0f))
        assertEquals(true, m.isShort(390f, 0f))
        assertEquals(false, m.isShort(678f, 0f))
        assertEquals(false, m.isShort(568f, 20f))
        assertEquals("in px, the threshold scales with the density", true, m.isShort(1170f, 0f, density = 2.625f))
        assertEquals(false, m.isShort(1300f, 0f, density = 2.625f))
        assertEquals(251f, m.shortHalf(400f, 185f, 22f), 0f)
        assertEquals(185f + 79f / 3, m.shortHalf(264f, 185f, 22f), 0.01f)
        assertEquals("at least one line", 215f, m.shortHalf(264f, 185f, 30f), 0f)
        assertEquals("under two lines left: half is full", 264f, m.shortHalf(264f, 229f, 22f), 0f)
        assertEquals("never above full", 180f, m.shortHalf(180f, 185f, 22f), 0f)
        assertEquals("px: three lines' room scales too", 2f * 251f, m.shortHalf(800f, 370f, 44f, density = 2f), 0f)
        // A short window's half is the floor itself, below the 50% a tall window gets; collapsed and full are unchanged.
        assertEquals(251f, m.height(hf, 390f, 0f, 120f, 251f), 0f)
        assertEquals(390f, m.height(f, 390f, 0f, 120f, 251f), 0f)
        assertEquals(120f, m.height(c, 390f, 0f, 120f, 251f), 0f)
        assertEquals("no floor measured yet: 50%", 195f, m.height(hf, 390f, 0f, 120f, 0f), 0f)
        assertEquals(hf, m.snap(240f, 0f, 390f, 0f, 120f, 251f))
        assertEquals(f, m.snap(340f, 0f, 390f, 0f, 120f, 251f))
        assertEquals(2f * 251f, m.visibleHeight(hf, 780f, 0f, 240f, 0f, 502f, density = 2f), 0f)
    }

    /** Taller windows keep their sheets: the baseline detent heights of a portrait phone in px (411 × 891 dp at 2.625). */
    @Test fun tallWindowsKeepTheirSheets() {
        val density = 2.625f
        val container = 891f * density
        val top = 24f * density
        val floor = 380f * density
        assertEquals(false, EditorChatSheetMetrics.isShort(container, top, density))
        assertEquals(container * 0.5f, EditorChatSheetMetrics.height(hf, container, top, 300f, floor, density), 0f)
        assertEquals("a larger floor still raises half", 600f * density,
            EditorChatSheetMetrics.height(hf, container, top, 300f, 600f * density, density), 0.01f)
        assertEquals(container - top, EditorChatSheetMetrics.height(f, container, top, 300f, floor, density), 0f)
        assertEquals(300f, EditorChatSheetMetrics.height(c, container, top, 300f, floor, density), 0f)
    }

    /** Under a finger the sheet resists shorter than collapsed and taller than its room, and stays inside its container. */
    @Test fun draggedHeightResistsPastItsEnds() {
        fun d(lifted: Float, room: Float = 750f, most: Float = 800f) = EditorChatSheetMetrics.draggedHeight(lifted, 120f, room, most)
        assertEquals(400f, d(400f), 0f)
        assertEquals(120f - 50f * SenkoMotion.DRAG_RESISTANCE, d(70f), 0.001f)
        assertEquals(750f + 50f * SenkoMotion.DRAG_RESISTANCE, d(800f), 0.001f)
        assertEquals("never above its container", 800f, d(2000f), 0f)
        assertEquals("no give where the room is all there is", 750f, d(800f, most = 750f), 0f)
        assertEquals("never below nothing", 0f, d(-2000f), 0f)
        assertEquals("a room shorter than collapsed gives an empty range, not a reversed one",
            90f + 10f * SenkoMotion.DRAG_RESISTANCE, d(100f, room = 90f), 0.001f)
    }

    @Test fun snap() {
        fun s(o: Float, v: Float) = EditorChatSheetMetrics.snap(o, v, 800f, 50f, 120f)
        assertEquals(hf, s(380f, 0f))
        assertEquals(hf, s(380f, 200f))
        assertEquals(f, s(380f, -1500f))
        assertEquals(c, s(380f, 1500f))
        assertEquals(c, s(150f, 0f))
        assertEquals(f, s(700f, 0f))
        assertEquals(f, s(740f, -1500f))
        assertEquals(c, s(130f, 1500f))
        // A tie goes to the lower detent: 260 is midway between collapsed (120) and half (400).
        assertEquals(c, s(260f, 0f))
    }

    @Test fun keyboardKeepsComposerVisible() {
        fun visible(d: EditorChatDetent, kb: Float) = EditorChatSheetMetrics.visibleHeight(d, 800f, 50f, 120f, kb)
        assertEquals(120f, visible(c, 0f), 0f)
        assertEquals(120f, visible(c, 300f), 0f)
        for (d in EditorChatDetent.entries) {
            var kb = 0f
            while (kb <= 700f) {
                val v = visible(d, kb)
                org.junit.Assert.assertTrue("$d kb $kb: top above topInset", 800f - kb - v >= 50f)
                org.junit.Assert.assertTrue(v <= EditorChatSheetMetrics.height(d, 800f, 50f, 120f))
                if (kb <= 630f) org.junit.Assert.assertTrue("$d kb $kb: collapsed part cut", v >= 120f)
                kb += 50f
            }
        }
        assertEquals(450f, visible(f, 300f), 0f)
        assertEquals(400f, visible(hf, 300f), 0f)
        assertEquals(0f, visible(c, 900f), 0f)
    }

    @Test fun placement() {
        fun place(w: Float, h: Float) = EditorChatPanelPlacement.resolve(w, h, null)
        assertEquals(EditorChatPanelPlacement.Sheet, place(411f, 891f))
        assertEquals(EditorChatPanelPlacement.Sheet, place(840f, 400f))
        assertEquals(EditorChatPanelPlacement.Side(360f), place(840f, 1200f))
        assertEquals(EditorChatPanelPlacement.Side(360f), place(1024f, 1366f))
        assertEquals(EditorChatPanelPlacement.Side(1366f * 0.3f), place(1366f, 1024f))
        assertEquals(EditorChatPanelPlacement.Side(420f), place(1600f, 1200f))
        assertEquals(EditorChatPanelPlacement.Side(360f), place(700f, 800f))
        // A vertical hinge wins: the end side in LTR, the other in RTL.
        assertEquals(EditorChatPanelPlacement.BeyondHinge(1100, 2200), EditorChatPanelPlacement.resolve(840f, 1200f, 1050..1099, 2200))
        assertEquals(EditorChatPanelPlacement.BeyondHinge(0, 1050), EditorChatPanelPlacement.resolve(840f, 1200f, 1050..1099, 2200, rtl = true))
    }

    @Test fun replyLineTakesTheFirstTextBlock() {
        // A turn's text parts around a tool call: content runs them together ("line 3.Done.").
        val reply = ChatMessage(
            "a1", "assistant", "Working on it.Done.",
            toolBlocks = listOf(
                AssistantBlock("t1", "text", "\n  \nWorking on it."),
                AssistantBlock("u1", "tool_use", toolName = "slides_edit"),
                AssistantBlock("t2", "text", "Done."),
            ),
        )
        assertEquals("Working on it.", EditorChatReplyLine.line(listOf(ChatMessage("u", "user", "hi"), reply)))
        // The first visible text block: an empty one before it is skipped.
        val second = reply.copy(toolBlocks = listOf(AssistantBlock("t0", "text", "  "), AssistantBlock("t2", "text", "Done.\nMore")))
        assertEquals("Done.", EditorChatReplyLine.line(listOf(second)))
        // No blocks: the content.
        assertEquals("Plain", EditorChatReplyLine.line(listOf(ChatMessage("a2", "assistant", "\nPlain\nreply"))))
        // The internal bridge row is never the reply; nothing at all gives null (the panel shows its title).
        val bridge = ChatMessage("b", "assistant", "(Interrupted mid-task to handle your new message. Will return to the prior task after.)")
        assertEquals("Plain", EditorChatReplyLine.line(listOf(ChatMessage("a2", "assistant", "Plain"), bridge)))
        assertEquals(null, EditorChatReplyLine.line(listOf(ChatMessage("u", "user", "hi"))))
        assertEquals(null, EditorChatReplyLine.line(listOf(ChatMessage("a3", "assistant", "", toolBlocks = listOf(AssistantBlock("u", "tool_use"))))))
    }

    /** Short of room the header, then the one-line row, then Updated and the chip give way; the composer always stays. */
    @Test fun shortRoomKeepsTheComposer() {
        fun at(height: Float) = EditorChatShortRoom.resolve(height, grabber = 40f, header = 400f, compactRow = 120f, extras = 150f, composer = 450f)
        // 40 + 450 + 400 + 150 = 1040 fits everything.
        assertEquals(EditorChatShortRoom.FULL, at(1040f))
        // Font scale 2.0 on a phone with the keyboard up: 862 px. The header becomes the one-line row (760).
        assertEquals(EditorChatShortRoom.COMPACT, at(862f))
        assertEquals(EditorChatShortRoom.EXTRAS_ONLY, at(700f))
        assertEquals(EditorChatShortRoom.COMPOSER_ONLY, at(600f))
        assertEquals(true, EditorChatShortRoom.COMPACT.showsCompactRow && EditorChatShortRoom.EXTRAS_ONLY.showsExtras)
        assertEquals(false, EditorChatShortRoom.COMPOSER_ONLY.showsExtras || EditorChatShortRoom.FULL.showsCompactRow)
    }
    /** Code's Senko tab and pane (Phase 3 Task 3): the panel fills what it is given, with nothing to drag, size or close. */
    @Test fun fillHasNoGrabberDetentsOrClose() {
        val fill = EditorChatPanelChrome.of(EditorChatPanelPlacement.Fill)
        assertEquals(false, fill.grabber)
        assertEquals(false, fill.detents)
        assertEquals(false, fill.sizeButton)
        assertEquals(false, fill.close)
        // It has the side panel's content order: header (mark, title, context, model), transcript, Updated/Undo, chip, composer.
        assertEquals(EditorChatPanelChrome.of(EditorChatPanelPlacement.Side(360f)).copy(close = false), fill)
    }

    /** Senko starting to edit collapses only the phone sheet; a filled panel keeps its size. */
    @Test fun fillNeverAutoCollapses() {
        assertEquals(false, EditorChatPanelChrome.of(EditorChatPanelPlacement.Fill).collapsesForEdits)
        assertEquals(true, EditorChatPanelChrome.of(EditorChatPanelPlacement.Sheet).collapsesForEdits)
        assertEquals(false, EditorChatPanelChrome.of(EditorChatPanelPlacement.Side(400f)).collapsesForEdits)
        assertEquals(false, EditorChatPanelChrome.of(EditorChatPanelPlacement.BeyondHinge(0, 10)).collapsesForEdits)
    }

    /** A caller's empty state shows in place of the transcript only while the chat has nothing to show and isn't loading. */
    @Test fun emptySlotShowsOnlyWithoutMessages() {
        val none = emptyList<ChatMessage>()
        val some = listOf(ChatMessage("u", "user", "hi"))
        assertEquals(true, EditorChatEmptySlot.shows(none, streaming = false, loaded = true))
        assertEquals("a stored chat's history still loading never flashes it", false, EditorChatEmptySlot.shows(none, streaming = false, loaded = false))
        assertEquals(false, EditorChatEmptySlot.shows(none, streaming = true, loaded = true))
        assertEquals(false, EditorChatEmptySlot.shows(some, streaming = false, loaded = true))
    }

    /** No override: every window still resolves to the sheet, side or beyond-hinge panel it did, with its chrome. */
    @Test fun defaultPlacementUnchanged() {
        for (w in listOf(320f, 411f, 600f, 700f, 840f, 1024f, 1366f, 1600f)) for (h in listOf(400f, 480f, 800f, 1200f)) {
            val placed = EditorChatPanelPlacement.resolve(w, h, null)
            assertEquals(if (w >= 700f && h >= 480f) EditorChatPanelPlacement.Side(EditorChatPanelPlacement.sideWidth(w)) else EditorChatPanelPlacement.Sheet, placed)
        }
        assertEquals(EditorChatPanelPlacement.BeyondHinge(1100, 2200), EditorChatPanelPlacement.resolve(840f, 1200f, 1050..1099, 2200))
        assertEquals(EditorChatPanelChrome(grabber = true, detents = true, sizeButton = true, close = true, collapsesForEdits = true),
            EditorChatPanelChrome.of(EditorChatPanelPlacement.Sheet))
        assertEquals(EditorChatPanelChrome(grabber = false, detents = false, sizeButton = false, close = true, collapsesForEdits = false),
            EditorChatPanelChrome.of(EditorChatPanelPlacement.Side(360f)))
        assertEquals(EditorChatPanelChrome.of(EditorChatPanelPlacement.Side(360f)), EditorChatPanelChrome.of(EditorChatPanelPlacement.BeyondHinge(0, 1)))
    }
}
