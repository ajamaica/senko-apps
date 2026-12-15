package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.service.ToolOutcome
import com.usesenko.app.ui.chat.ChatViewModel.Companion.IN_FLIGHT_TOOL_STATUSES
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.send.RetryRepair
import com.usesenko.app.ui.chat.engine.send.StopCleanup
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

// Stop, Resume and Retry: ending a run at once with the conversation left
// valid, continuing a stopped run, and running a failed turn again.

// ── Stop ────────────────────────────────────────────────────────────────

/**
 * Stops the current run. Everything the user sees changes before this
 * returns; the rows it stores are written by separate IO jobs. The run's job
 * itself ends when it next reacts to cancellation.
 */
fun ChatViewModel.cancelStream() {
    streamJob?.cancel()
    _isStreaming.value = false
    flushAllStreamingDeltas()
    activeRunJournal?.let { journal ->
        try {
            journal.finish("cancelled", _messages.value.lastOrNull { it.role == "assistant" }?.content.orEmpty())
        } catch (e: Throwable) {
            Log.w(TAG, "finishing the run record failed: ${e.message}")
        }
    }
    val sid = activeSessionId
    publishOverlayReplyExcerpt(sid)
    if (!trackingSuppressed) SessionActivityTracker.clearToolRunning(ToolOutcome.Cancelled)
    // A draft saved during this run is tracked under both ids.
    val draftId = if (isDraft && realSessionId.isNotEmpty() && sid != sessionId) sessionId else null
    markRunInactive(also = draftId)
    ExecutionCoordinator.stopCurrentCommand(sid)
    if (draftId != null) ExecutionCoordinator.stopCurrentCommand(draftId)
    cleanUpStoppedReply()
}

/** Leaves the interrupted reply in a state the next request can build on. */
private fun ChatViewModel.cleanUpStoppedReply() {
    val list = _messages.value
    val at = list.indexOfLast { it.role == "assistant" }
    if (at < 0) return
    var reply = list[at]
    if (reply.isAwaitingModelResponse) {
        reply = reply.copy(isAwaitingModelResponse = false)
        replaceMessageAt(at, reply)
    }
    val endsWithAssistant = agentHistory.lastOrNull()?.role == LLMMessage.Role.ASSISTANT
    when (val outcome = StopCleanup.decide(reply, endsWithAssistant)) {
        is StopCleanup.Outcome.CancelToolCalls -> {
            replaceMessageAt(at, reply.copy(toolBlocks = outcome.blocks))
            val results = outcome.cancelledCalls.map { call ->
                AgentContentPart.ToolResult(call.id, call.toolName, ChatViewModel.CANCELLED_MARKER, isError = true)
            }
            storeOffMain { persistToolResultMessage(results) }
            offerResumeAfterStop()
        }
        StopCleanup.Outcome.RemoveEmptyReply -> _messages.value = _messages.value.filterIndexed { i, _ -> i != at }
        is StopCleanup.Outcome.CommitPartial -> {
            val parts = listOf(AgentContentPart.Text(outcome.text), AgentContentPart.Text(StopCleanup.STOP_NOTE))
            agentHistory += LLMMessage(role = LLMMessage.Role.ASSISTANT, content = outcome.text, contentParts = parts)
            storeOffMain { chatRepository.appendMessage(activeSessionId, "assistant", buildAssistantPartsJson(parts)) }
            offerResumeAfterStop()
        }
        StopCleanup.Outcome.OfferResume -> offerResumeAfterStop()
        StopCleanup.Outcome.LeaveAsIs -> Unit
    }
}

private fun ChatViewModel.offerResumeAfterStop() {
    markLiveInterruption()
    _canResume.value = true
}

private fun ChatViewModel.replaceMessageAt(index: Int, message: ChatMessage) {
    _messages.value = _messages.value.toMutableList().also { it[index] = message }
}

/** Runs a store write on its own IO job. A failure is not caught: it reaches the scope's handler (known bug 22). */
private fun ChatViewModel.storeOffMain(write: suspend () -> Unit) {
    viewModelScope.launch(Dispatchers.IO) { write() }
}

// ── Resume ──────────────────────────────────────────────────────────────

/** Continues a stopped run on the current provider. */
fun ChatViewModel.resume() {
    if (_isStreaming.value || !_canResume.value) return
    val provider = currentProvider ?: run {
        _error.value = context.getString(R.string.chat_error_no_provider)
        return
    }
    _canResume.value = false
    _error.value = null
    clearStoredLastAssistantError()
    _forceScrollToBottom.tryEmit(Unit)
    if (agentHistory.lastOrNull()?.role == LLMMessage.Role.ASSISTANT) {
        val note = StopCleanup.CONTINUE_NOTE
        agentHistory += LLMMessage(role = LLMMessage.Role.USER, content = note, contentParts = listOf(AgentContentPart.Text(note)))
        storeOffMain {
            chatRepository.appendMessage(activeSessionId, "user", "[{\"type\":\"text\",\"value\":" + escapeJson(note) + "}]")
        }
    }
    viewModelScope.launch {
        val prompt = systemPromptFor(provider)
        _isStreaming.value = true
        startRunJob(this, provider, prompt, { activeSessionId }, resumeRun = true, runLoop = true, reportStreamError = false)
    }
}

// ── Retry ───────────────────────────────────────────────────────────────

/**
 * Runs the last failed turn again. The failed bubble stays, without its
 * error and its unfinished tool calls; finished tools are not run again.
 */
fun ChatViewModel.retryLast() {
    if (_isStreaming.value) return
    flushAllStreamingDeltas()
    val list = _messages.value
    val at = list.indexOfLast { it.role == "assistant" }
    if (at < 0) return
    _forceScrollToBottom.tryEmit(Unit)
    val failed = list[at]
    replaceMessageAt(
        at,
        failed.copy(
            error = null,
            isStreaming = false,
            isAwaitingModelResponse = false,
            toolBlocks = RetryRepair.finishedBlocks(failed.toolBlocks, IN_FLIGHT_TOOL_STATUSES),
        ),
    )
    clearStoredLastAssistantError()
    val droppedReply = RetryRepair.repairHistory(agentHistory)

    val provider = turnProvider() ?: return
    _error.value = null
    _isStreaming.value = true
    viewModelScope.launch {
        var runStarted = false
        try {
            val sid = activeSessionId
            if (droppedReply) {
                chatRepository.loadMessages(sid).lastOrNull { it.role == "assistant" }?.let { row ->
                    chatRepository.deleteMessagesAfter(sid, row.sortOrder)
                }
            }
            val ready = refreshedOAuthProvider(provider)
            startRunJob(this, ready, systemPromptFor(ready), { activeSessionId }, resumeRun = true, runLoop = true, reportStreamError = true)
            runStarted = true
        } finally {
            if (!runStarted) _isStreaming.value = false
        }
    }
}
