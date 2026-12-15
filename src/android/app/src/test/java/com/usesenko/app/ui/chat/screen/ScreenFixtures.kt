package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.ToolBlockStatus

/**
 * Fixtures and neutral result shapes for the chat-screen characterisation tests.
 *
 * Both trees compile this file unchanged: the pre-rewrite tree (where
 * [ChatScreenCharacterisationAdapter] wraps verbatim copies of the inline
 * decisions ChatScreen and its composer made) and the rewritten tree (where the
 * adapter calls the new pure types). Only stdlib types and chat model types that
 * both trees share appear here.
 */
internal object Fx {
    fun user(id: String, text: String = "hi $id", queued: Boolean = false, compacted: Boolean = false) =
        ChatMessage(id = id, role = "user", content = text, isQueued = queued, isCompactedHistory = compacted)

    fun assistant(
        id: String,
        text: String = "reply $id",
        blocks: List<AssistantBlock> = emptyList(),
        error: String? = null,
        awaiting: Boolean = false,
        streaming: Boolean = false,
        compacted: Boolean = false,
    ) = ChatMessage(
        id = id, role = "assistant", content = text, toolBlocks = blocks, error = error,
        isAwaitingModelResponse = awaiting, isStreaming = streaming, isCompactedHistory = compacted,
    )

    fun system(id: String, text: String = "note") = ChatMessage(id = id, role = "system", content = text)

    fun tool(
        id: String,
        name: String = "shell_execute",
        status: ToolBlockStatus? = ToolBlockStatus.SUCCESS,
        content: String = "",
        kind: String = "tool_use",
        args: String = "",
        image: String? = null,
        title: String = "",
    ) = AssistantBlock(
        id = id, kind = kind, content = content, toolStatus = status, toolName = name, toolArgs = args,
        imageFilePath = image, toolTitle = title,
    )

    fun text(id: String, content: String) = AssistantBlock(id = id, kind = "text", content = content)

    fun delta(content: String, blocks: List<AssistantBlock> = emptyList(), awaiting: Boolean = false) =
        StreamingDelta(content = content, toolBlocks = blocks, isAwaitingModelResponse = awaiting)
}

/** One row of LazyListLayoutInfo.visibleItemsInfo, reduced to what the screen reads. */
internal data class Row(val index: Int, val key: Any?, val offset: Int, val size: Int)

/** Pixel rectangle (left, top, right, bottom). */
internal data class Box4(val left: Int, val top: Int, val right: Int, val bottom: Int)

/** A drawn scrollbar thumb, or none. */
internal data class Thumb(val top: Float, val height: Float, val left: Float, val width: Float)

/**
 * Records the effects a screen action performs, in order. The strings name the
 * ViewModel call (or local effect) and its argument; see each test for the
 * vocabulary. A fake [slashResult] decides whether the input is a slash command.
 */
internal class Recorder(var slashResult: Boolean = false, var nowMs: Long = 1_000_000L) {
    val calls = mutableListOf<String>()
    fun add(s: String) { calls += s }
}

/** One step of a vertical drag on the composer (pixels). */
internal data class Drag(val dx: Float, val dy: Float)

/** Outcome of a swipe-to-send gesture. */
internal data class SwipeOutcome(
    val progressTrace: List<Float>,
    val haptics: Int,
    val end: String,
    val finalProgress: Float,
)

/** One tick the read-replies feeder sees: live text (null after drain), streaming flag, tool block count. */
internal data class FeedTick(val live: String?, val streaming: Boolean, val tools: List<AssistantBlock> = emptyList())

/** A thinking-picker capsule as drawn: level, highlighted, clamped (orange + arrow). */
internal data class Capsule(val level: String, val highlighted: Boolean, val clamped: Boolean)

/** A slash-menu row as drawn and wired. */
internal data class SlashRowLook(
    val dividerAbove: Boolean,
    val title: String,
    val titleColor: String,
    val subtitleColor: String,
    val iconColor: String,
    val click: String,
    val trailing: String,
)

/** The top bar's menu state inputs. */
internal data class MenuInputs(
    val sharedDraft: Boolean = false,
    val inputText: String = "",
    val attachments: Int = 0,
    val streaming: Boolean = false,
    val hasSkills: Boolean = true,
    val hasMcps: Boolean = true,
    val hasMemory: Boolean = true,
    val memoryEnabled: Boolean = true,
    val showEnhancedCache: Boolean = false,
    val enhancedCacheOn: Boolean = false,
    val showFastMode: Boolean = false,
    val fastModeOn: Boolean = false,
    val autoCompactOn: Boolean = false,
    val debug: Boolean = false,
)
