package com.usesenko.app.ui.chat

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.core.ChatListFlattener

/**
 * One row of the chat LazyColumn. Built by [ChatListFlattener]; rendered by
 * ChatScreen.
 *
 * [key] is the row's LazyColumn identity. Formats (other code parses them —
 * the up button reads the message id between the first and second colon):
 * `user:<msg>`, `header:<msg>`, `text:<msg>:<block>`, `mdblock:<msg>:<block>:<n>`,
 * `thinking:<msg>:<block>`, `tool:<msg>:<block>`, `info:<msg>:<block>`,
 * `typing:<msg>`, `error:<msg>`, `legacy:<msg>`. [contentType] is the prefix
 * word and lets the LazyColumn reuse compositions per row kind.
 *
 * Rows that carry long text use hand-written equality: the LazyColumn compares
 * rows on every streaming tick, and a char-by-char compare of whole replies
 * once cost seconds of main thread. They compare ids, flags, block identity
 * and text LENGTHS instead.
 */
internal sealed class FlatChatItem {
    abstract val key: String
    abstract val contentType: String

    /**
     * A user bubble. [precededByUser] asks for extra top spacing, because two
     * user bubbles in a row (queued sends) have no header between them.
     */
    class UserBubble(val message: ChatMessage, val precededByUser: Boolean = false) : FlatChatItem() {
        override val key: String = RowKey.user(message.id)
        override val contentType: String = "user"

        override fun equals(other: Any?): Boolean =
            this === other || (other is UserBubble && other.message == message && other.precededByUser == precededByUser)

        override fun hashCode(): Int = 31 * message.hashCode() + precededByUser.hashCode()
    }

    /** The "Senko" attribution above a reply. */
    data class AssistantHeader(val messageId: String) : FlatChatItem() {
        override val key: String = RowKey.header(messageId)
        override val contentType: String = "header"
    }

    /**
     * A whole text block in one row. No longer produced by the flattener
     * (text is split into [AssistantMarkdownBlock] rows) but still rendered.
     *
     * @property messageMarkdown the reply's full markdown, for Copy Markdown.
     */
    class AssistantText(
        val messageId: String,
        val block: AssistantBlock,
        val isStreaming: Boolean,
        val messageMarkdown: String,
    ) : FlatChatItem() {
        override val key: String = RowKey.text(messageId, block.id)
        override val contentType: String = "text"

        override fun equals(other: Any?): Boolean =
            this === other || (
                other is AssistantText &&
                    other.messageId == messageId &&
                    other.block === block &&
                    other.isStreaming == isStreaming &&
                    other.messageMarkdown.length == messageMarkdown.length
                )

        override fun hashCode(): Int =
            messageId.hashCode().mix(System.identityHashCode(block)).mix(isStreaming.hashCode()).mix(messageMarkdown.length)
    }

    /**
     * One markdown fragment (paragraph, list, code fence…) of a text block.
     * Each fragment is its own row so finished fragments stay anchored while
     * only the trailing one grows.
     *
     * @property blockIndex the fragment's position inside its text block.
     * @property isLastBlockOfMessage true for the final fragment of the final
     *   text block.
     * @property messageIsStreaming true while the reply streams and this
     *   fragment belongs to its last text block.
     */
    class AssistantMarkdownBlock(
        val messageId: String,
        val parentBlockId: String,
        val rawText: String,
        val blockIndex: Int,
        val isLastBlockOfMessage: Boolean,
        val messageIsStreaming: Boolean,
        val messageMarkdown: String,
    ) : FlatChatItem() {
        override val key: String = RowKey.markdown(messageId, parentBlockId, blockIndex)
        override val contentType: String = "mdblock"

        /** This fragment is the growing tail of a live reply. */
        val isStreaming: Boolean = messageIsStreaming && isLastBlockOfMessage

        override fun equals(other: Any?): Boolean =
            this === other || (
                other is AssistantMarkdownBlock &&
                    other.messageId == messageId &&
                    other.parentBlockId == parentBlockId &&
                    other.blockIndex == blockIndex &&
                    other.isLastBlockOfMessage == isLastBlockOfMessage &&
                    other.messageIsStreaming == messageIsStreaming &&
                    other.rawText.length == rawText.length &&
                    other.messageMarkdown.length == messageMarkdown.length
                )

        override fun hashCode(): Int =
            messageId.hashCode().mix(parentBlockId.hashCode()).mix(blockIndex).mix(isLastBlockOfMessage.hashCode())
                .mix(messageIsStreaming.hashCode()).mix(rawText.length).mix(messageMarkdown.length)
    }

    /**
     * A reasoning block.
     *
     * @property isLast the last thinking block of the reply.
     * @property messageThinkingLevel the level captured when the reply began;
     *   null for restored rows, which fall back to the chat's current level.
     * @property isLastBlockOverall the reply's last block of ANY kind; drives
     *   auto-collapse the moment text or a tool call follows.
     */
    data class AssistantThinking(
        val messageId: String,
        val block: AssistantBlock,
        val isLast: Boolean,
        val messageIsStreaming: Boolean,
        val messageThinkingLevel: ThinkingLevel? = null,
        val isLastBlockOverall: Boolean = false,
    ) : FlatChatItem() {
        override val key: String = RowKey.thinking(messageId, block.id)
        override val contentType: String = "thinking"
    }

    /**
     * A tool pill. [allToolBlocks] are the reply's tool calls (for grouping);
     * [isLastCancelled] marks the one cancelled call that shows Retry.
     */
    data class AssistantToolUse(
        val messageId: String,
        val block: AssistantBlock,
        val allToolBlocks: List<AssistantBlock>,
        val isLastCancelled: Boolean = false,
    ) : FlatChatItem() {
        override val key: String = RowKey.tool(messageId, block.id)
        override val contentType: String = "tool"
    }

    /** A system notice rendered as a divider line. */
    data class AssistantInfo(val messageId: String, val block: AssistantBlock) : FlatChatItem() {
        override val key: String = RowKey.info(messageId, block.id)
        override val contentType: String = "info"
    }

    /** The "thinking…" indicator under a reply that has nothing visible yet. */
    data class AssistantTyping(val messageId: String) : FlatChatItem() {
        override val key: String = RowKey.typing(messageId)
        override val contentType: String = "typing"
    }

    /** Inline error banner (with Retry) under a failed reply. */
    data class AssistantError(val messageId: String, val error: String) : FlatChatItem() {
        override val key: String = RowKey.error(messageId)
        override val contentType: String = "error"
    }

    /** Reply body from rows saved before text blocks existed. */
    class AssistantLegacyContent(
        val messageId: String,
        val content: String,
        val isStreaming: Boolean,
        val messageMarkdown: String = content,
    ) : FlatChatItem() {
        override val key: String = RowKey.legacy(messageId)
        override val contentType: String = "legacy"

        override fun equals(other: Any?): Boolean =
            this === other || (
                other is AssistantLegacyContent &&
                    other.messageId == messageId &&
                    other.isStreaming == isStreaming &&
                    other.content.length == content.length &&
                    other.messageMarkdown.length == messageMarkdown.length
                )

        override fun hashCode(): Int =
            messageId.hashCode().mix(isStreaming.hashCode()).mix(content.length).mix(messageMarkdown.length)
    }
}

/** Every LazyColumn key format, one builder per prefix. */
private object RowKey {
    fun user(messageId: String) = "user:$messageId"
    fun header(messageId: String) = "header:$messageId"
    fun text(messageId: String, blockId: String) = "text:$messageId:$blockId"
    fun markdown(messageId: String, parentBlockId: String, index: Int) = "mdblock:$messageId:$parentBlockId:$index"
    fun thinking(messageId: String, blockId: String) = "thinking:$messageId:$blockId"
    fun tool(messageId: String, blockId: String) = "tool:$messageId:$blockId"
    fun info(messageId: String, blockId: String) = "info:$messageId:$blockId"
    fun typing(messageId: String) = "typing:$messageId"
    fun error(messageId: String) = "error:$messageId"
    fun legacy(messageId: String) = "legacy:$messageId"
}

/** Allocation-free hash combining for the hand-written hashCodes above. */
private fun Int.mix(part: Int): Int = this * 31 + part

/** Live streaming deltas laid over [messages]; see [ChatListFlattener.overlay]. */
internal fun mergeStreamingOverlay(
    messages: List<ChatMessage>,
    streaming: Map<String, StreamingDelta>,
): List<ChatMessage> = ChatListFlattener.overlay(messages, streaming)

/** Rows for [messages]; see [ChatListFlattener.build] for the parameters. */
internal fun buildFlatChatItems(
    messages: List<ChatMessage>,
    sessionId: String? = null,
    fromIndex: Int = 0,
    seedKeys: Set<String> = emptySet(),
): List<FlatChatItem> = ChatListFlattener.build(messages, sessionId, fromIndex, seedKeys)
