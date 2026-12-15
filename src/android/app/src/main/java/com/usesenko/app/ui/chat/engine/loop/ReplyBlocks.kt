package com.usesenko.app.ui.chat.engine.loop

import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ToolBlockStatus
import org.json.JSONObject

/**
 * Edits to a reply's block list as stream chunks arrive. Every function works
 * on the run's own list in place; blocks are found by id, the first one with
 * that id. Ids: `thinking_<i>` and `text_<i>_<n>`, where `i` is the iteration
 * and `n` the list's size when the block was made.
 */
/**
 * The iteration's open text block: its id and its whole text so far, kept in
 * a builder so a long reply is not copied for every delta. [pending] is set
 * while the block's own content lags behind.
 */
internal class OpenText {
    var id: String? = null
    val text = StringBuilder()
    var pending = false

    fun reset() {
        id = null
        text.setLength(0)
        pending = false
    }
}

internal object ReplyBlocks {

    const val THINKING_TITLE = "Thinking"

    fun indexOf(blocks: List<AssistantBlock>, id: String): Int = blocks.indexOfFirst { it.id == id }

    /** Creates or refreshes the iteration's thinking block with the whole [thinking] text. */
    fun showThinking(blocks: MutableList<AssistantBlock>, iteration: Int, thinking: String) {
        val id = "thinking_$iteration"
        val at = indexOf(blocks, id)
        if (at < 0) {
            blocks += AssistantBlock(id = id, kind = "thinking", content = thinking, toolTitle = THINKING_TITLE)
        } else {
            blocks[at] = blocks[at].copy(content = thinking)
        }
    }

    /** The iteration's thinking is over once its text or a tool starts. */
    fun finishThinking(blocks: MutableList<AssistantBlock>, iteration: Int) {
        val at = indexOf(blocks, "thinking_$iteration")
        if (at >= 0 && blocks[at].toolStatus == null) blocks[at] = blocks[at].copy(toolStatus = ToolBlockStatus.SUCCESS)
    }

    /**
     * Adds [delta] to the iteration's open text block, or opens one. Ordered
     * text keeps writing into the open block only while it is the last one, so
     * text after a tool block opens a new block. Monolithic text has one block
     * per response, placed before the response's first tool block when the
     * text arrives after it. Deltas into the open block grow [open]'s builder;
     * the block's own text catches up at [flushOpenText].
     */
    fun appendText(
        blocks: MutableList<AssistantBlock>,
        iteration: Int,
        iterationStart: Int,
        open: OpenText,
        delta: String,
        monolithic: Boolean,
    ) {
        val openAt = open.id?.let { indexOf(blocks, it) } ?: -1
        if (openAt >= 0 && (monolithic || openAt == blocks.lastIndex)) {
            open.text.append(delta)
            open.pending = true
            return
        }
        flushOpenText(blocks, open)
        val block = AssistantBlock(id = "text_${iteration}_${blocks.size}", kind = "text", content = delta)
        val firstTool = if (monolithic) firstToolUseFrom(blocks, iterationStart) else -1
        if (firstTool >= 0) blocks.add(firstTool, block) else blocks += block
        open.id = block.id
        open.text.setLength(0)
        open.text.append(delta)
        open.pending = false
    }

    /** Writes the open block's accumulated text into the block, when it has grown since. */
    fun flushOpenText(blocks: MutableList<AssistantBlock>, open: OpenText) {
        if (!open.pending) return
        open.pending = false
        val at = open.id?.let { indexOf(blocks, it) } ?: return
        if (at >= 0) blocks[at] = blocks[at].copy(content = open.text.toString())
    }

    private fun firstToolUseFrom(blocks: List<AssistantBlock>, start: Int): Int {
        for (i in start.coerceAtLeast(0) until blocks.size) if (blocks[i].kind == "tool_use") return i
        return -1
    }

    /** A tool call started streaming: its block, unless one with [id] is already there. True when added. */
    fun startTool(blocks: MutableList<AssistantBlock>, id: String, name: String, title: String, nowMs: Long): Boolean {
        if (indexOf(blocks, id) >= 0) return false
        blocks += AssistantBlock(
            id = id,
            kind = "tool_use",
            toolName = name,
            toolStatus = ToolBlockStatus.STREAMING,
            toolTitle = title,
            startTimeMs = nowMs,
        )
        return true
    }

    /**
     * The call's arguments so far. The title is the partial `tool_title` when
     * one can be read, else the block's own title when the model gave it one,
     * else the tool's friendly name. False when no block has [id].
     */
    fun showInput(
        blocks: MutableList<AssistantBlock>,
        id: String,
        accumulated: String,
        partialTitle: String?,
        friendlyTitle: (String) -> String,
    ): Boolean {
        val at = indexOf(blocks, id)
        if (at < 0) return false
        val block = blocks[at]
        val title = partialTitle?.takeIf { it.isNotEmpty() }
            ?: block.toolTitle.takeIf { it != block.toolName }
            ?: friendlyTitle(block.toolName)
        blocks[at] = block.copy(toolArgs = accumulated, content = "", toolTitle = title)
        return true
    }

    /** The call is complete and waits to run. False when no block has [id]. */
    fun completeTool(
        blocks: MutableList<AssistantBlock>,
        id: String,
        name: String,
        args: JSONObject,
        thoughtSignature: String?,
        friendlyTitle: (String) -> String,
    ): Boolean {
        val at = indexOf(blocks, id)
        if (at < 0) return false
        val block = blocks[at]
        val title = args.optString("tool_title").takeIf { it.isNotEmpty() } ?: friendlyTitle(name)
        blocks[at] = block.copy(
            toolStatus = ToolBlockStatus.PENDING,
            toolTitle = title,
            toolArgs = args.toString(),
            content = "",
            thoughtSignature = thoughtSignature ?: block.thoughtSignature,
        )
        return true
    }

    /** Drops every block from [start] on (a failed attempt's blocks before a retry). */
    fun truncate(blocks: MutableList<AssistantBlock>, start: Int) {
        while (blocks.size > start.coerceAtLeast(0)) blocks.removeAt(blocks.lastIndex)
    }

    /** The run's `tool_use` blocks by id, a later block of an id winning (the turn row's metadata). */
    fun toolUseMeta(blocks: List<AssistantBlock>): Map<String, AssistantBlock> =
        blocks.filter { it.kind == "tool_use" }.associateBy { it.id }
}
