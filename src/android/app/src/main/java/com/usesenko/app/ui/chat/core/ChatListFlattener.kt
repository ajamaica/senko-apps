package com.usesenko.app.ui.chat.core

import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.coalesceMarkdownFragments
import com.usesenko.app.ui.chat.splitMarkdownIntoBlockTexts

/**
 * Flattens chat messages into the rows of the chat LazyColumn.
 *
 * One message becomes many rows (header, one row per markdown fragment,
 * thinking, tool pills, typing indicator, error), so a growing reply only
 * re-renders its trailing row. Row keys are the list's identity and must stay
 * stable across streaming ticks; see [FlatChatItem] for the key formats.
 *
 * Rows only ever look BACKWARDS (at earlier messages), except for the
 * live-tail test, which looks forward for a later assistant row. A suffix built
 * with `fromIndex > 0` is therefore identical to the same span of a full build.
 */
internal object ChatListFlattener {

    /** Rows between progress breadcrumbs on a full build. */
    private const val PROGRESS_EVERY = 100

    /**
     * @param sessionId when set, a PerfLongCtx breadcrumb is logged every
     *   [PROGRESS_EVERY] messages; null keeps the per-token path log-free.
     * @param fromIndex first message to emit rows for.
     * @param seedKeys keys already used by an earlier prefix build, so
     *   collision suffixes continue exactly as in a single full build.
     */
    fun build(
        messages: List<ChatMessage>,
        sessionId: String? = null,
        fromIndex: Int = 0,
        seedKeys: Set<String> = emptySet(),
    ): List<FlatChatItem> {
        val rows = RowSink(seedKeys)
        for (index in fromIndex until messages.size) {
            if (sessionId != null && index > 0 && index % PROGRESS_EVERY == 0) {
                com.usesenko.app.diagnostics.PerfLongCtx.step(
                    sessionId,
                    "buildFlatChatItems.progress",
                    "msgIdx=$index of=${messages.size} rowsSoFar=${rows.size}",
                )
            }
            val message = messages[index]
            if (message.role == "user") {
                rows += FlatChatItem.UserBubble(message, precededByUser = messages.getOrNull(index - 1)?.role == "user")
            } else {
                emitReply(messages, index, rows)
            }
        }
        return rows.items
    }

    private fun emitReply(messages: List<ChatMessage>, index: Int, rows: RowSink) {
        val message = messages[index]
        if (message.role != "system" && !continuesPreviousReply(messages, index)) {
            rows += FlatChatItem.AssistantHeader(message.id)
        }
        val shape = ReplyShape(message.toolBlocks)
        val markdown = copyMarkdown(message)
        val liveTail = isLiveTail(messages, index)
        message.toolBlocks.forEachIndexed { position, block ->
            when (block.kind) {
                "text" -> emitText(message, block, position == shape.lastTextIndex, liveTail, markdown, rows)
                "thinking" -> rows += FlatChatItem.AssistantThinking(
                    messageId = message.id,
                    block = block,
                    isLast = block.id == shape.lastThinkingId,
                    messageIsStreaming = message.isStreaming,
                    messageThinkingLevel = message.thinkingLevel,
                    isLastBlockOverall = block.id == shape.lastBlockId,
                )
                "info" -> rows += FlatChatItem.AssistantInfo(message.id, block)
                else -> rows += FlatChatItem.AssistantToolUse(
                    messageId = message.id,
                    block = block,
                    allToolBlocks = shape.toolPills,
                    isLastCancelled = block.id == shape.lastCancelledToolId,
                )
            }
        }
        if (TypingIndicatorRule.shows(message)) rows += FlatChatItem.AssistantTyping(message.id)
        if (shape.lastTextIndex < 0 && message.content.isNotEmpty()) {
            // Rows saved before text blocks existed keep everything in content.
            rows += FlatChatItem.AssistantLegacyContent(message.id, message.content, message.isStreaming)
        }
        message.error?.let { rows += FlatChatItem.AssistantError(message.id, it) }
    }

    /** One row per markdown fragment of a non-empty text block. */
    private fun emitText(
        message: ChatMessage,
        block: AssistantBlock,
        isLastText: Boolean,
        liveTail: Boolean,
        markdown: String,
        rows: RowSink,
    ) {
        if (block.content.isEmpty()) return
        val split = splitMarkdownIntoBlockTexts(block.content)
        // Only the live tail keeps fine-grained fragments: its keys must stay
        // put across the streaming→idle flip or the viewport loses its anchor.
        // Everything older coalesces to far fewer rows.
        val fragments = (if (isLastText && liveTail) split else coalesceMarkdownFragments(split))
            .ifEmpty { listOf(block.content) }
        val streamingText = message.isStreaming && isLastText
        fragments.forEachIndexed { n, raw ->
            val isTail = isLastText && n == fragments.lastIndex
            rows += FlatChatItem.AssistantMarkdownBlock(
                messageId = message.id,
                parentBlockId = block.id,
                rawText = raw,
                blockIndex = n,
                // An empty split falls back to the whole block; that single row
                // only counts as the tail while the message streams.
                isLastBlockOfMessage = if (split.isEmpty()) isLastText && message.isStreaming else isTail,
                messageIsStreaming = streamingText,
                messageMarkdown = markdown,
            )
        }
    }

    /**
     * A reply directly after another reply (ignoring system dividers) is a
     * resumed turn and shares the earlier header.
     */
    fun continuesPreviousReply(messages: List<ChatMessage>, index: Int): Boolean {
        for (i in index - 1 downTo 0) {
            val role = messages[i].role
            if (role != "system") return role == "assistant"
        }
        return false
    }

    /** True while no later assistant row exists below [index]. */
    fun isLiveTail(messages: List<ChatMessage>, index: Int): Boolean {
        // Plain index scan: a subList view here once threw
        // ConcurrentModificationException when the list changed underneath.
        for (i in index + 1 until messages.size) {
            if (messages[i].role == "assistant") return false
        }
        return true
    }

    /** Markdown the Copy action puts on the clipboard for [message]. */
    fun copyMarkdown(message: ChatMessage): String {
        val joined = message.toolBlocks
            .filter { it.kind == "text" && it.content.isNotEmpty() }
            .joinToString("\n\n") { it.content }
        return joined.ifEmpty { message.content }
    }

    /**
     * The canonical messages with each live [StreamingDelta] laid over its
     * message. Untouched messages keep their instances; with no deltas the
     * input list itself is returned.
     */
    fun overlay(messages: List<ChatMessage>, streaming: Map<String, StreamingDelta>): List<ChatMessage> {
        if (streaming.isEmpty()) return messages
        return messages.map { message ->
            val delta = streaming[message.id] ?: return@map message
            message.copy(
                content = delta.content,
                toolBlocks = delta.toolBlocks,
                isAwaitingModelResponse = delta.isAwaitingModelResponse,
                isStreaming = true,
            )
        }
    }
}

/** Positions inside a reply's block list the row builder needs. */
private class ReplyShape(blocks: List<AssistantBlock>) {
    val toolPills: List<AssistantBlock> = blocks.filter { it.kind == "tool_use" }
    val lastThinkingId: String? = blocks.lastOrNull { it.kind == "thinking" }?.id
    val lastBlockId: String? = blocks.lastOrNull()?.id
    val lastTextIndex: Int = blocks.indexOfLast { it.kind == "text" }

    /** Only one Retry per message: retry re-runs the whole turn. */
    val lastCancelledToolId: String? =
        blocks.lastOrNull { it.kind == "tool_use" && it.toolStatus == ToolBlockStatus.CANCELLED }?.id
}

/**
 * When the "thinking…" dots show under a reply (iOS: active message and
 * (nothing visible yet, or awaiting the next model response)).
 */
internal object TypingIndicatorRule {

    fun shows(message: ChatMessage): Boolean =
        message.isStreaming && (message.isAwaitingModelResponse || !hasVisibleContent(message))

    /**
     * "Visible" means it will actually draw. Info rows do not count; empty
     * text does not count; thinking counts only when the message's thinking
     * snapshot is on (a null snapshot falls back to the live level in the
     * renderer, which this rule cannot see, so it counts as visible).
     */
    fun hasVisibleContent(message: ChatMessage): Boolean =
        message.content.isNotEmpty() || message.toolBlocks.any { block ->
            when (block.kind) {
                "info" -> false
                "thinking" -> message.thinkingLevel?.isEnabled ?: true
                "text" -> block.content.isNotEmpty()
                else -> true
            }
        }
}

/**
 * Collects rows while guaranteeing unique keys. Duplicate keys crash the
 * LazyColumn, so a collision is renamed with the first free `#n` suffix
 * (n ≥ 2) on its message id. Upstream de-duplication should make this a no-op.
 */
private class RowSink(seed: Set<String>) {
    private val used = HashSet(seed)
    val items = ArrayList<FlatChatItem>()
    val size: Int get() = items.size

    operator fun plusAssign(row: FlatChatItem) {
        if (used.add(row.key)) {
            items += row
            return
        }
        var n = 2
        while (!used.add("${row.key}#$n")) n++
        items += row.withMessageIdSuffix("#$n")
    }
}

/** [this] with `suffix` appended to the message id its key is built from. */
private fun FlatChatItem.withMessageIdSuffix(suffix: String): FlatChatItem = when (this) {
    is FlatChatItem.UserBubble -> FlatChatItem.UserBubble(message.copy(id = message.id + suffix), precededByUser)
    is FlatChatItem.AssistantHeader -> copy(messageId = messageId + suffix)
    is FlatChatItem.AssistantText -> FlatChatItem.AssistantText(messageId + suffix, block, isStreaming, messageMarkdown)
    is FlatChatItem.AssistantMarkdownBlock -> FlatChatItem.AssistantMarkdownBlock(
        messageId + suffix, parentBlockId, rawText, blockIndex, isLastBlockOfMessage, messageIsStreaming, messageMarkdown,
    )
    is FlatChatItem.AssistantThinking -> copy(messageId = messageId + suffix)
    is FlatChatItem.AssistantToolUse -> copy(messageId = messageId + suffix)
    is FlatChatItem.AssistantInfo -> copy(messageId = messageId + suffix)
    is FlatChatItem.AssistantTyping -> copy(messageId = messageId + suffix)
    is FlatChatItem.AssistantError -> copy(messageId = messageId + suffix)
    is FlatChatItem.AssistantLegacyContent -> FlatChatItem.AssistantLegacyContent(messageId + suffix, content, isStreaming, messageMarkdown)
}
