package com.usesenko.app.ui.chat

import com.usesenko.app.R
import com.usesenko.app.agent.Level
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.ToolJsonRepair
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.service.ToolStatus
import com.usesenko.app.tools.ToolExecutionResult
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.core.ToolCallPreflight
import com.usesenko.app.ui.chat.engine.loop.CompletedCall
import com.usesenko.app.ui.chat.engine.loop.ReplyBlocks
import com.usesenko.app.ui.chat.engine.tools.ToolBlockOutcome
import com.usesenko.app.ui.chat.engine.tools.ToolCallLog
import com.usesenko.app.ui.chat.engine.tools.ToolCallNotes
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

// One tool call of a round, in order: the status line, the argument repair,
// the RUNNING flip, the loop detector, the preflight, the run record around
// the call itself, then the block and the result the model gets.

/** Checks, runs and records [call]; returns the result the model gets. */
internal suspend fun ChatViewModel.runToolCall(run: AgentRunState, call: CompletedCall): AgentContentPart.ToolResult {
    val id = call.id
    val name = call.name
    val args = call.args
    if (!trackingSuppressed) {
        SessionActivityTracker.updateToolStatus(ToolStatus.running(context, name), name, true, ToolCallNotes.statusTitle(args))
    }

    val changes = ToolJsonRepair.repair(name, args, run.inputRings[id]?.lastOrNull(), agentTools(run.editor))
    if (changes.isNotEmpty()) {
        AppLogger.warning(TAG, "[Tools] " + ToolCallLog.repaired(name, id, changes, args, run.inputRings[id]?.lastOrNull()))
    }
    val cutShort = ToolCallNotes.truncationTag(changes)
    if (cutShort != null && name in ToolCallNotes.FILE_WRITERS) {
        val text = ToolCallNotes.refusedCutShortWrite(cutShort, args)
        val shown = refuseBlock(run, id, context.getString(R.string.chat_tool_blocked_truncated_args))
        if (shown) publishBubbleText(run, run.accumulatedText)
        recordRefusal(name, args.toString(), text, id)
        run.inputRings.remove(id)
        return AgentContentPart.ToolResult(id, name, text, isError = true)
    }

    val at = ReplyBlocks.indexOf(run.blocks, id)
    if (at >= 0 && run.blocks[at].toolStatus == ToolBlockStatus.PENDING) {
        run.blocks[at] = run.blocks[at].copy(toolStatus = ToolBlockStatus.RUNNING)
        publishBubbleText(run, run.accumulatedText)
    }

    val argsJson = args.toString()
    val params = parseToolParams(argsJson)
    val loop = toolLoopDetector.check(name, params)
    if (loop.level == Level.CRITICAL) {
        val text = loop.message ?: ToolCallNotes.LOOP_BLOCKED_DEFAULT
        refuseBlock(run, id, text)
        recordRefusal(name, argsJson, text, id)
        return AgentContentPart.ToolResult(id, name, text, isError = true)
    }

    val preflight = ToolCallPreflight.validate(name, args, agentTools(run.editor))
    if (preflight != null) {
        for (line in ToolCallLog.refused(name, id, preflight, args, run.inputRings[id]?.toList().orEmpty())) {
            AppLogger.warning(TAG, "[Tools] $line")
        }
        run.inputRings.remove(id)
        val text = ToolCallNotes.preflightRefusal(preflight)
        val shown = refuseBlock(run, id, context.getString(R.string.chat_tool_blocked_invalid_call))
        recordRefusal(name, argsJson, text, id)
        if (shown) publishBubbleText(run, run.accumulatedText)
        return AgentContentPart.ToolResult(id, name, text, isError = true)
    }

    val result = executeRecorded(run, call, argsJson)

    val record = toolLoopDetector.record(
        name, params,
        if (result.success) result.output else null,
        if (result.success) null else result.output,
        id,
    )
    var modelText = result.output
    if (record.level == Level.WARNING && record.message != null) modelText += "\n\n" + record.message

    val status = ToolBlockOutcome.status(result, ranFromCutShortArgs = cutShort != null)
    val blockAt = ReplyBlocks.indexOf(run.blocks, id)
    if (blockAt >= 0) {
        run.blocks[blockAt] = ToolBlockOutcome.finished(run.blocks[blockAt], name, result, status, System.currentTimeMillis())
        if (!trackingSuppressed) SessionActivityTracker.clearToolRunning(ToolBlockOutcome.trackerOutcome(status))
    }

    if (cutShort != null) modelText += ToolCallNotes.repairedRunNote(cutShort)
    return ToolBlockOutcome.resultPart(id, name, modelText, result)
}

/**
 * The call between its run-record receipts. A resumed run's shell command
 * with a recorded output is not run again; the record is read from the chat
 * at this point (spec known bug 16).
 */
private suspend fun ChatViewModel.executeRecorded(run: AgentRunState, call: CompletedCall, argsJson: String): ToolExecutionResult {
    currentCoroutineContext().ensureActive()
    val journal = checkNotNull(activeRunJournal) { "No run record is open for tool ${call.name}" }
    journal.checkpoint(run.accumulatedText)
    val receipt = journal.beginTool(call.id, call.name, argsJson)
    val result = if (receipt != null) {
        AppLogger.info(TAG, "[Tools] ${call.name} (${call.id}) answered from the run record")
        ToolExecutionResult(receipt.output.orEmpty(), receipt.succeeded == true)
    } else {
        executeTool(call.name, argsJson, call.id, run.blocks, run.bubbleId, run.accumulatedText)
    }
    currentCoroutineContext().ensureActive()
    if (receipt == null) journal.completeTool(call.id, result.output, result.success)
    SessionActivityTracker.updateRunProgress(activeSessionId, journal.record.id, journal.completedSteps)
    return result
}

/** Marks a refused call's block failed with [content]; false when the call has no block. */
private fun refuseBlock(run: AgentRunState, id: String, content: String): Boolean {
    val at = ReplyBlocks.indexOf(run.blocks, id)
    if (at < 0) return false
    run.blocks[at] = ToolBlockOutcome.refused(run.blocks[at], content, System.currentTimeMillis())
    return true
}

private fun ChatViewModel.recordRefusal(name: String, argsJson: String, text: String, id: String) {
    toolLoopDetector.record(name, parseToolParams(argsJson), null, text, id)
}
