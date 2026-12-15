package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.screen.ChatMenu
import com.usesenko.app.ui.chat.screen.ChatMenuEntry
import com.usesenko.app.ui.chat.screen.ChatMenuItem
import com.usesenko.app.ui.chat.screen.ChatMenuState
import com.usesenko.app.ui.chat.screen.MenuEffect
import com.usesenko.app.ui.chat.text.SelectionMenus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class ContentReportTargetsTest {
    private fun reply(id: String, content: String = "", blocks: List<String> = emptyList(), streaming: Boolean = false) =
        ChatMessage(id, "assistant", content, isStreaming = streaming, toolBlocks = blocks.mapIndexed { i, t -> AssistantBlock("$id-$i", "text", t) })

    @Test fun `only a finished Senko reply with text can be reported`() {
        assertEquals("hi", ContentReportTargets.text(reply("a", "hi")))
        assertEquals("one\n\ntwo", ContentReportTargets.text(reply("b", blocks = listOf("one", "two"))))
        assertNull(ContentReportTargets.text(ChatMessage("u", "user", "mine")))
        assertNull(ContentReportTargets.text(reply("c", "still typing", streaming = true)))
        assertNull(ContentReportTargets.text(reply("d", " ")))
        assertNull(ContentReportTargets.text(null))
    }

    @Test fun `report a reply points at the newest finished one`() {
        val messages = listOf(reply("a", "old"), ChatMessage("u", "user", "q"), reply("b", "new"), reply("c", "live", streaming = true))
        assertEquals("new", ContentReportTargets.latestReply(messages))
        assertNull(ContentReportTargets.latestReply(listOf(ChatMessage("u", "user", "q"))))
    }

    private fun state(hasReply: Boolean) = ChatMenuState(
        sharedDraft = false, hasDraftContent = false, streaming = false, hasSkills = false, hasMcps = false, hasMemory = false,
        memoryEnabled = false, showEnhancedCache = false, enhancedCacheOn = false, showFastMode = false, fastModeOn = false,
        autoCompactOn = false, debugBuild = false, hasReply = hasReply,
    )

    private fun advanced(s: ChatMenuState) =
        ChatMenu.entries(s).filterIsInstance<ChatMenuEntry.Section>().single { it.kind == ChatMenuEntry.Section.Kind.ADVANCED }.entries

    @Test fun `report reply sits inside Advanced only when there is a reply`() {
        assertEquals(ChatMenuEntry.Item(ChatMenuItem.REPORT_REPLY), advanced(state(true)).last())
        assertFalse(ChatMenuEntry.Item(ChatMenuItem.REPORT_REPLY) in advanced(state(false)))
        assertFalse(ChatMenuEntry.Item(ChatMenuItem.REPORT_REPLY) in ChatMenu.entries(state(true)))
        assertEquals(
            listOf(MenuEffect.CloseMenu, MenuEffect.Open(MenuEffect.Target.REPORT_REPLY_SHEET)),
            ChatMenu.tap(ChatMenuItem.REPORT_REPLY, state(true), false),
        )
    }

    @Test fun `report is never one of the selection bar's own entries`() {
        val bar = SelectionMenus.selectionBar(canReadSelection = true, canReadFromStart = true, canAddToInput = true, hasTable = true)
        assertFalse(bar.any { it.action == SelectionMenus.Action.Report })
    }
}
