package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.engine.actions.TitleRequest

/** The chat top bar's leading slot. */
internal sealed interface TopBarNavigation {
    data object Back : TopBarNavigation
    /** Two-pane: the session-list toggle, labelled by what it will do. */
    data class Sidebar(val collapsed: Boolean) : TopBarNavigation
    data object Empty : TopBarNavigation

    companion object {
        /** In two panes the back arrow has nowhere to go; the sidebar toggle takes its slot when there is one. */
        fun of(twoPane: Boolean, onToggleSidebar: Boolean, collapsed: Boolean): TopBarNavigation = when {
            !twoPane -> Back
            onToggleSidebar -> Sidebar(collapsed)
            else -> Empty
        }
    }
}

/** A row of the chat's "…" options sheet. */
internal enum class ChatMenuItem {
    SPOKEN_REPLIES, MOVE_DRAFT, CHANGE_MODEL, NEW_CHAT,
    OPEN_TERMINAL, OPEN_BROWSER, BROWSE_FILES,
    SKILLS, MCPS, MEMORY, TOKEN_USAGE,
    ENHANCED_CACHE, FAST_MODE, AUTO_COMPACT, REPORT_REPLY, DEBUG_CRASH,
    CLEAR_CHAT,
}

/** The sheet's layout: items, dividers, a heading and the two collapsible sections. */
internal sealed interface ChatMenuEntry {
    data class Item(val item: ChatMenuItem) : ChatMenuEntry
    data object Divider : ChatMenuEntry
    data object OnThisPhoneHeading : ChatMenuEntry
    data class Section(val kind: Kind, val entries: List<ChatMenuEntry>) : ChatMenuEntry {
        enum class Kind { CHAT_DETAILS, ADVANCED }
    }
}

/** What the options sheet depends on. */
internal data class ChatMenuState(
    val sharedDraft: Boolean,
    val hasDraftContent: Boolean,
    val streaming: Boolean,
    val hasSkills: Boolean,
    val hasMcps: Boolean,
    val hasMemory: Boolean,
    val memoryEnabled: Boolean,
    val showEnhancedCache: Boolean,
    val enhancedCacheOn: Boolean,
    val showFastMode: Boolean,
    val fastModeOn: Boolean,
    val autoCompactOn: Boolean,
    val debugBuild: Boolean,
    /** The chat has a finished Senko reply that can be reported (Play AI-Generated Content policy). */
    val hasReply: Boolean = false,
)

/** What a menu row does when tapped (its switch included). */
internal sealed interface MenuEffect {
    data object CloseMenu : MenuEffect
    data class Open(val target: Target) : MenuEffect
    data class SetEnhancedCache(val on: Boolean) : MenuEffect
    data class SetFastMode(val on: Boolean) : MenuEffect
    data class SetAutoCompact(val on: Boolean) : MenuEffect
    data object Crash : MenuEffect

    enum class Target {
        MOVE_SHEET, MODEL_PICKER, NEW_CHAT, NEW_CHAT_STOP_DIALOG, TERMINAL, BROWSER, FILES,
        SKILLS_SHEET, MCPS_SHEET, MEMORY_SHEET, TOKEN_USAGE_SHEET, ENHANCED_CACHE_DIALOG, CLEAR_CHAT_DIALOG,
        REPORT_REPLY_SHEET,
    }
}

internal object ChatMenu {

    fun entries(s: ChatMenuState): List<ChatMenuEntry> = buildList {
        add(item(ChatMenuItem.SPOKEN_REPLIES))
        if (s.sharedDraft && s.hasDraftContent) add(item(ChatMenuItem.MOVE_DRAFT))
        add(item(ChatMenuItem.CHANGE_MODEL))
        add(item(ChatMenuItem.NEW_CHAT))
        add(ChatMenuEntry.Divider)
        add(ChatMenuEntry.OnThisPhoneHeading)
        add(item(ChatMenuItem.OPEN_TERMINAL))
        add(item(ChatMenuItem.OPEN_BROWSER))
        add(item(ChatMenuItem.BROWSE_FILES))
        add(ChatMenuEntry.Divider)
        add(ChatMenuEntry.Section(ChatMenuEntry.Section.Kind.CHAT_DETAILS, chatDetails(s)))
        add(ChatMenuEntry.Divider)
        add(ChatMenuEntry.Section(ChatMenuEntry.Section.Kind.ADVANCED, advanced(s)))
        add(item(ChatMenuItem.CLEAR_CHAT))
        add(ChatMenuEntry.Divider)
    }

    private fun item(i: ChatMenuItem) = ChatMenuEntry.Item(i)

    private fun chatDetails(s: ChatMenuState): List<ChatMenuEntry> = buildList {
        if (s.hasSkills) add(item(ChatMenuItem.SKILLS))
        if (s.hasMcps) add(item(ChatMenuItem.MCPS))
        // Memory off for this chat hides its records, like the memory tools and prompt injection.
        if (s.hasMemory && s.memoryEnabled) add(item(ChatMenuItem.MEMORY))
        add(ChatMenuEntry.Divider)
        add(item(ChatMenuItem.TOKEN_USAGE))
    }

    private fun advanced(s: ChatMenuState): List<ChatMenuEntry> = buildList {
        if (s.showEnhancedCache) add(item(ChatMenuItem.ENHANCED_CACHE))
        if (s.showFastMode) add(item(ChatMenuItem.FAST_MODE))
        add(item(ChatMenuItem.AUTO_COMPACT))
        // Kept out of the way on purpose: reachable, never in the reading path.
        if (s.hasReply) add(item(ChatMenuItem.REPORT_REPLY))
        if (s.debugBuild) {
            add(ChatMenuEntry.Divider)
            add(item(ChatMenuItem.DEBUG_CRASH))
        }
    }

    /** The switch state a toggle row shows, or null for plain rows. */
    fun checked(item: ChatMenuItem, s: ChatMenuState): Boolean? = when (item) {
        ChatMenuItem.ENHANCED_CACHE -> s.enhancedCacheOn
        ChatMenuItem.FAST_MODE -> s.fastModeOn
        ChatMenuItem.AUTO_COMPACT -> s.autoCompactOn
        else -> null
    }

    /**
     * A tap on [item]. Rows that go somewhere close the sheet first; switches stay in it. The first
     * Enhanced Cache enable needs the one-time billing confirmation ([cacheConfirmed]).
     */
    fun tap(item: ChatMenuItem, s: ChatMenuState, cacheConfirmed: Boolean): List<MenuEffect> {
        fun go(t: MenuEffect.Target) = listOf(MenuEffect.CloseMenu, MenuEffect.Open(t))
        return when (item) {
            ChatMenuItem.SPOKEN_REPLIES -> emptyList()
            ChatMenuItem.MOVE_DRAFT -> go(MenuEffect.Target.MOVE_SHEET)
            ChatMenuItem.CHANGE_MODEL -> go(MenuEffect.Target.MODEL_PICKER)
            ChatMenuItem.NEW_CHAT -> go(if (s.streaming) MenuEffect.Target.NEW_CHAT_STOP_DIALOG else MenuEffect.Target.NEW_CHAT)
            ChatMenuItem.OPEN_TERMINAL -> go(MenuEffect.Target.TERMINAL)
            ChatMenuItem.OPEN_BROWSER -> go(MenuEffect.Target.BROWSER)
            ChatMenuItem.BROWSE_FILES -> go(MenuEffect.Target.FILES)
            ChatMenuItem.SKILLS -> go(MenuEffect.Target.SKILLS_SHEET)
            ChatMenuItem.MCPS -> go(MenuEffect.Target.MCPS_SHEET)
            ChatMenuItem.MEMORY -> go(MenuEffect.Target.MEMORY_SHEET)
            ChatMenuItem.TOKEN_USAGE -> go(MenuEffect.Target.TOKEN_USAGE_SHEET)
            ChatMenuItem.ENHANCED_CACHE -> when {
                s.enhancedCacheOn -> listOf(MenuEffect.SetEnhancedCache(false))
                cacheConfirmed -> listOf(MenuEffect.SetEnhancedCache(true))
                else -> go(MenuEffect.Target.ENHANCED_CACHE_DIALOG)
            }
            ChatMenuItem.FAST_MODE -> listOf(MenuEffect.SetFastMode(!s.fastModeOn))
            ChatMenuItem.AUTO_COMPACT -> listOf(MenuEffect.SetAutoCompact(!s.autoCompactOn))
            ChatMenuItem.REPORT_REPLY -> go(MenuEffect.Target.REPORT_REPLY_SHEET)
            ChatMenuItem.DEBUG_CRASH -> listOf(MenuEffect.CloseMenu, MenuEffect.Crash)
            ChatMenuItem.CLEAR_CHAT -> go(MenuEffect.Target.CLEAR_CHAT_DIALOG)
        }
    }

    /** A toggle row's switch set to [checked]; Enhanced Cache's switch behaves as its row. */
    fun switched(item: ChatMenuItem, checked: Boolean, s: ChatMenuState, cacheConfirmed: Boolean): List<MenuEffect> = when (item) {
        ChatMenuItem.FAST_MODE -> listOf(MenuEffect.SetFastMode(checked))
        ChatMenuItem.AUTO_COMPACT -> listOf(MenuEffect.SetAutoCompact(checked))
        else -> tap(item, s, cacheConfirmed)
    }

    /** The bar's subtitle: the model, or null for the "choose a model" prompt. */
    fun subtitle(modelName: String): String? = modelName.ifBlank { null }

    /** The bar's title: the chat's own, or "Senko" until it has one. */
    fun title(sessionTitle: String): String = sessionTitle.trim().takeUnless { it.isEmpty() || it == TitleRequest.UNTITLED } ?: "Senko"
}

/** The screen's confirmation dialogs and what their buttons do. */
internal enum class ChatDialog { COMPACT_BEFORE_SEND, CLEAR_CHAT, DELETE_FROM_HERE, NEW_CHAT_STOP, ENHANCED_CACHE }

internal enum class DialogButton { CONFIRM, DISMISS, NEUTRAL, OUTSIDE }

internal sealed interface DialogEffect {
    data object Close : DialogEffect
    data object CancelCompactBeforeSend : DialogEffect
    data class CompactAndSend(val enableAutoCompact: Boolean) : DialogEffect
    data object SendWithoutCompacting : DialogEffect
    data object ClearChat : DialogEffect
    data object ClearInput : DialogEffect
    data object DeleteFromMessage : DialogEffect
    data object CancelStream : DialogEffect
    data object NewChat : DialogEffect
    data object EnableEnhancedCache : DialogEffect
}

internal object ChatDialogs {

    /**
     * The compact prompt has no Close: each of its outcomes clears the VM's prompt flag itself, and
     * dismissing it puts the held text back (never drops it).
     */
    fun press(dialog: ChatDialog, button: DialogButton): List<DialogEffect> = when (dialog) {
        ChatDialog.COMPACT_BEFORE_SEND -> when (button) {
            DialogButton.CONFIRM -> listOf(DialogEffect.CompactAndSend(enableAutoCompact = false))
            DialogButton.DISMISS -> listOf(DialogEffect.SendWithoutCompacting)
            DialogButton.NEUTRAL -> listOf(DialogEffect.CompactAndSend(enableAutoCompact = true))
            DialogButton.OUTSIDE -> listOf(DialogEffect.CancelCompactBeforeSend)
        }
        ChatDialog.CLEAR_CHAT -> confirmOr(button, DialogEffect.ClearChat, DialogEffect.ClearInput, DialogEffect.Close)
        ChatDialog.DELETE_FROM_HERE -> confirmOr(button, DialogEffect.DeleteFromMessage, DialogEffect.Close)
        ChatDialog.NEW_CHAT_STOP -> confirmOr(button, DialogEffect.Close, DialogEffect.CancelStream, DialogEffect.NewChat)
        ChatDialog.ENHANCED_CACHE -> confirmOr(button, DialogEffect.EnableEnhancedCache, DialogEffect.Close)
    }

    private fun confirmOr(button: DialogButton, vararg onConfirm: DialogEffect): List<DialogEffect> =
        if (button == DialogButton.CONFIRM) onConfirm.toList() else listOf(DialogEffect.Close)

    /** "Delete From Here" removes the tapped message and everything after it. */
    fun deleteFromHereCount(messages: List<ChatMessage>, targetId: String): Int {
        val at = messages.indexOfFirst { it.id == targetId }
        return if (at < 0) 0 else messages.size - at
    }
}
