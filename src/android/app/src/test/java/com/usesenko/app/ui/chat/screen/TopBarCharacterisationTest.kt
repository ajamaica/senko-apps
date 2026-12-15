package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.screen.ChatScreenCharacterisationAdapter as A
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The chat top bar and the screen's dialogs, recorded on the pre-rewrite ChatScreenTopBar /
 * ChatScreen: the title's subtitle, the navigation slot, the "…" menu's items in order for every
 * gate, what each item does, and every dialog button.
 */
class TopBarCharacterisationTest {

    @Test fun `the subtitle is the model, or the choose-model prompt`() {
        assertEquals("Claude Opus", A.subtitle("Claude Opus"))
        assertEquals("@chat_topbar_choose_model", A.subtitle(""))
        assertEquals("@chat_topbar_choose_model", A.subtitle("  "))
    }

    @Test fun `the navigation slot is back, the sidebar toggle or empty`() {
        assertEquals("back", A.navigation(twoPane = false, hasToggle = true, collapsed = true))
        assertEquals("back", A.navigation(false, false, false))
        assertEquals("sidebar:chat_show_sidebar", A.navigation(true, true, true))
        assertEquals("sidebar:chat_hide_sidebar", A.navigation(true, true, false))
        assertEquals("none", A.navigation(true, false, false))
    }

    private val base = listOf(
        "spokenReplies", "changeModel", "newChat", "divider", "heading:chat_menu_on_this_phone", "openTerminal", "openBrowser",
        "browseChatFiles", "divider", "section:chat_menu_chat_details{", "skills", "mcps", "memory", "divider", "tokenUsage", "}",
        "divider", "section:settings_advanced{", "autoCompact:false", "}", "clearChat", "divider",
    )

    @Test fun `the default menu`() {
        assertEquals(base, A.menu(MenuInputs()))
    }

    @Test fun `move draft needs a shared draft with content`() {
        assertEquals(base, A.menu(MenuInputs(sharedDraft = true)))
        assertEquals(base, A.menu(MenuInputs(sharedDraft = true, inputText = "  ")))
        assertEquals(base, A.menu(MenuInputs(sharedDraft = false, inputText = "x", attachments = 1)))
        val withMove = listOf("spokenReplies", "moveDraft") + base.drop(1)
        assertEquals(withMove, A.menu(MenuInputs(sharedDraft = true, inputText = "x")))
        assertEquals(withMove, A.menu(MenuInputs(sharedDraft = true, attachments = 2)))
    }

    @Test fun `chat details drop the rows without a repository and memory when it is off`() {
        val m = A.menu(MenuInputs(hasSkills = false, hasMcps = false, hasMemory = true, memoryEnabled = false))
        assertEquals(listOf("section:chat_menu_chat_details{", "divider", "tokenUsage", "}"), m.subList(9, 13))
        assertEquals(base.filter { it != "memory" }, A.menu(MenuInputs(hasMemory = false)))
        assertEquals(base.filter { it != "skills" }, A.menu(MenuInputs(hasSkills = false)))
    }

    @Test fun `advanced shows the cache and fast-mode switches when available and the debug crash`() {
        val m = A.menu(MenuInputs(showEnhancedCache = true, enhancedCacheOn = true, showFastMode = true, fastModeOn = false, autoCompactOn = true, debug = true))
        assertEquals(
            listOf("section:settings_advanced{", "enhancedCache:true", "fastMode:false", "autoCompact:true", "divider", "debugCrash", "}", "clearChat", "divider"),
            m.subList(17, m.size),
        )
    }

    private fun tap(id: String, m: MenuInputs = MenuInputs(), confirmed: Boolean = false): List<String> {
        val rec = Recorder()
        A.menuTap(id, m, confirmed, rec)
        return rec.calls
    }

    @Test fun `navigating items close the menu first`() {
        assertEquals(listOf("showChatMenu=false", "showMoveSheet=true"), tap("moveDraft"))
        assertEquals(listOf("showChatMenu=false", "showModelPicker=true"), tap("changeModel"))
        assertEquals(listOf("showChatMenu=false", "onNewChat"), tap("newChat"))
        assertEquals(listOf("showChatMenu=false", "showNewChatStopDialog=true"), tap("newChat", MenuInputs(streaming = true)))
        assertEquals(listOf("showChatMenu=false", "onOpenTerminal"), tap("openTerminal"))
        assertEquals(listOf("showChatMenu=false", "toggleBrowserSheet"), tap("openBrowser"))
        assertEquals(listOf("showChatMenu=false", "onBrowseChatFiles"), tap("browseChatFiles"))
        assertEquals(listOf("showChatMenu=false", "showSkillsSheet=true"), tap("skills"))
        assertEquals(listOf("showChatMenu=false", "showMcpsSheet=true"), tap("mcps"))
        assertEquals(listOf("showChatMenu=false", "toggleMemorySheet"), tap("memory"))
        assertEquals(listOf("showChatMenu=false", "showTokenUsageSheet=true"), tap("tokenUsage"))
        assertEquals(listOf("showChatMenu=false", "showClearChatDialog=true"), tap("clearChat"))
        assertEquals(listOf("showChatMenu=false", "throw"), tap("debugCrash"))
    }

    @Test fun `switches stay in the menu, the first cache enable asks first`() {
        assertEquals(listOf("setEnhancedCacheEnabled(false)"), tap("enhancedCache", MenuInputs(enhancedCacheOn = true)))
        assertEquals(listOf("setEnhancedCacheEnabled(true)"), tap("enhancedCache", MenuInputs(), confirmed = true))
        assertEquals(listOf("showChatMenu=false", "showEnhancedCacheDialog=true"), tap("enhancedCache"))
        assertEquals(listOf("showChatMenu=false", "showEnhancedCacheDialog=true"), tap("enhancedCache.switch"))
        assertEquals(listOf("setEnhancedCacheEnabled(false)"), tap("enhancedCache.switch", MenuInputs(enhancedCacheOn = true), confirmed = true))
        assertEquals(listOf("setFastModeEnabled(true)"), tap("fastMode"))
        assertEquals(listOf("setFastModeEnabled(false)"), tap("fastMode", MenuInputs(fastModeOn = true)))
        assertEquals(listOf("setFastModeEnabled(false)"), tap("fastMode.switch(false)"))
        assertEquals(listOf("setAutoCompactEnabled(true)"), tap("autoCompact"))
        assertEquals(listOf("setAutoCompactEnabled(false)"), tap("autoCompact", MenuInputs(autoCompactOn = true)))
        assertEquals(listOf("setAutoCompactEnabled(true)"), tap("autoCompact.switch(true)"))
    }

    @Test fun `the overflow and plus buttons dismiss the slash menu and swap the other menu`() {
        val kebab = Recorder()
        A.kebabTapped(slashOpen = true, rec = kebab)
        assertEquals(listOf("setInputText(dismissSlashMenu)", "showAttachMenu=false", "showChatMenu=true"), kebab.calls)
        val plain = Recorder()
        A.kebabTapped(slashOpen = false, rec = plain)
        assertEquals(listOf("showAttachMenu=false", "showChatMenu=true"), plain.calls)
        val plus = Recorder()
        A.plusTapped(slashOpen = true, rec = plus)
        assertEquals(listOf("setInputText(dismissSlashMenu)", "showChatMenu=false", "hideKeyboard", "clearFocus", "showAttachMenu=true"), plus.calls)
    }

    private fun dialog(d: String, b: String): List<String> = Recorder().also { A.dialogAction(d, b, it) }.calls

    @Test fun `every dialog button`() {
        assertEquals(listOf("cancelCompactBeforeSend"), dialog("compact", "dismissRequest"))
        assertEquals(listOf("compactAndSendPending(false)"), dialog("compact", "confirm"))
        assertEquals(listOf("sendPendingWithoutCompacting"), dialog("compact", "dismiss"))
        assertEquals(listOf("compactAndSendPending(true)"), dialog("compact", "neutral"))
        assertEquals(listOf("showClearChatDialog=false"), dialog("clear", "dismissRequest"))
        assertEquals(listOf("clearChat", "setInputText()", "showClearChatDialog=false"), dialog("clear", "confirm"))
        assertEquals(listOf("deleteTarget=null"), dialog("deleteFromHere", "dismissRequest"))
        assertEquals(listOf("deleteFromMessage", "deleteTarget=null"), dialog("deleteFromHere", "confirm"))
        assertEquals(listOf("showNewChatStopDialog=false"), dialog("newChat", "dismissRequest"))
        assertEquals(listOf("showNewChatStopDialog=false", "cancelStream", "onNewChat"), dialog("newChat", "confirm"))
        assertEquals(listOf("showEnhancedCacheDialog=false"), dialog("enhancedCache", "dismissRequest"))
        assertEquals(listOf("confirmAndEnableEnhancedCache", "showEnhancedCacheDialog=false"), dialog("enhancedCache", "confirm"))
    }

    @Test fun `delete from here counts the tapped message and everything after it`() {
        val msgs = listOf(Fx.user("u1"), Fx.assistant("a1"), Fx.user("u2"), Fx.assistant("a2"))
        assertEquals(4, A.deleteFromHereCount(msgs, "u1"))
        assertEquals(2, A.deleteFromHereCount(msgs, "u2"))
        assertEquals(1, A.deleteFromHereCount(msgs, "a2"))
        assertEquals(0, A.deleteFromHereCount(msgs, "gone"))
    }
}
