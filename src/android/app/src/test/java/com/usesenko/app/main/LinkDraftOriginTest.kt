package com.usesenko.app.main

import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.suggestions.SuggestionRoute
import com.usesenko.app.ui.chat.ChatViewModelStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A draft written by a link (senko://action/prompt) is marked as coming from outside; the app's own drafts are not. */
class LinkDraftOriginTest {
    private fun opened(follow: ((String, LinkStack) -> Unit) -> Unit): ChatViewModelStore.PendingTransfer {
        var route = ""
        follow { r, _ -> route = r }
        val target = Regex("__new__[0-9a-f-]+").find(route)?.value
        return requireNotNull(ChatViewModelStore.consumePendingTransfer(requireNotNull(target)))
    }

    @Test fun aLinksPromptIsFromOutside() {
        val transfer = opened { open -> MainDeepLinks.follow(DeepLinkAction.NewPromptChat("summarise my inbox"), open, showAlarms = {}) }
        assertEquals("summarise my inbox", transfer.inputText)
        assertTrue(transfer.fromOutside)
    }

    @Test fun theAppsOwnSuggestionIsNot() {
        val transfer = opened { open -> MainDeepLinks.followSuggestion(SuggestionRoute.DraftNewChat("plan my day"), open) }
        assertNotNull(transfer)
        assertFalse(transfer.fromOutside)
    }
}
