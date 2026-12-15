package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.core.ChatListFlattener

/** Which Senko replies can be reported, and the text a report carries. */
internal object ContentReportTargets {
    /** A finished Senko reply's markdown, or null for anything else. */
    fun text(message: ChatMessage?): String? = message
        ?.takeIf { it.role == "assistant" && !it.isStreaming }
        ?.let { ChatListFlattener.copyMarkdown(it) }
        ?.takeIf { it.isNotBlank() }

    /** "Report a reply" in Chat options points at the newest one. */
    fun latestReply(messages: List<ChatMessage>): String? = messages.asReversed().firstNotNullOfOrNull(::text)
}
