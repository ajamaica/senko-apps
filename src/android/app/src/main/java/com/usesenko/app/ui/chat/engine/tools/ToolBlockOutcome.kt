package com.usesenko.app.ui.chat.engine.tools

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.service.ToolOutcome
import com.usesenko.app.tools.ToolExecutionResult
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ToolBlockStatus

/** What a finished tool call does to its block and what the model gets back. */
internal object ToolBlockOutcome {

    /** Lines of a shell command's output its block keeps. */
    const val SHELL_BLOCK_LINES = 80

    /** The block's status: a run from cut-short arguments shows failed even when it worked. */
    fun status(result: ToolExecutionResult, ranFromCutShortArgs: Boolean): ToolBlockStatus = when {
        result.success -> if (ranFromCutShortArgs) ToolBlockStatus.FAILED else ToolBlockStatus.SUCCESS
        result.timedOut -> ToolBlockStatus.TIMEOUT
        else -> ToolBlockStatus.FAILED
    }

    /** The status line's outcome glyph for a block [status]. */
    fun trackerOutcome(status: ToolBlockStatus): ToolOutcome = when (status) {
        ToolBlockStatus.SUCCESS -> ToolOutcome.Success
        ToolBlockStatus.TIMEOUT -> ToolOutcome.Timeout
        ToolBlockStatus.FAILED -> ToolOutcome.Error
        else -> ToolOutcome.Unknown
    }

    /**
     * [block] once its call returned [result]: the output (a shell's last
     * lines), unless what the block already shows is longer; the result's
     * title when it has one; the time since the block appeared.
     */
    fun finished(
        block: AssistantBlock,
        toolName: String,
        result: ToolExecutionResult,
        status: ToolBlockStatus,
        nowMs: Long,
    ): AssistantBlock {
        val output = if (toolName == "shell_execute") lastLines(result.output, SHELL_BLOCK_LINES) else result.output
        return block.copy(
            content = if (block.content.length > output.length) block.content else output,
            toolStatus = status,
            toolTitle = result.toolTitle.ifEmpty { block.toolTitle },
            durationMs = nowMs - block.startTimeMs,
            browserURL = result.pageURL ?: block.browserURL,
            imageFilePath = result.imageFilePath ?: block.imageFilePath,
        )
    }

    /** A refused call's block: failed, with [content] as its text. */
    fun refused(block: AssistantBlock, content: String, nowMs: Long): AssistantBlock =
        block.copy(toolStatus = ToolBlockStatus.FAILED, content = content, durationMs = nowMs - block.startTimeMs)

    /** The result part the model gets for call [id]. */
    fun resultPart(id: String, name: String, content: String, result: ToolExecutionResult): AgentContentPart.ToolResult =
        AgentContentPart.ToolResult(
            id = id,
            name = name,
            content = content,
            isError = !result.success,
            imageData = result.imageData,
            imageMimeType = result.imageMimeType,
            imageLinuxPath = result.imageLinuxPath,
        )

    private val LINE_BREAK = Regex("\r\n|\r|\n")

    /** The last [count] lines of [text], split at any line break and joined with line feeds. */
    fun lastLines(text: String, count: Int): String = text.split(LINE_BREAK).takeLast(count).joinToString("\n")
}
