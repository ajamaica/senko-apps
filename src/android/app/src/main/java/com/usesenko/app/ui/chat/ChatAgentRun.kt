package com.usesenko.app.ui.chat

import android.os.SystemClock
import com.usesenko.app.agent.AgentRunJournal
import com.usesenko.app.data.ContextPolicy
import com.usesenko.app.data.model.FallbackStrategy
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.ui.chat.ChatViewModel.InLoopContextAction
import com.usesenko.app.ui.chat.engine.loop.IterationState
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext

// The agent run: one reply bubble, then iterations of request, stream and
// tool round until the model stops asking for tools. Runs on its caller's
// dispatcher (the run job's IO thread) and returns only when the run is over;
// screen updates hop to Main.

/**
 * Runs one agent turn on [provider]. Throws what ends the run abnormally (a
 * provider failure left after retries and fallback, a store failure, a tool
 * that throws, a cancellation); the caller shows it.
 */
internal suspend fun ChatViewModel.runAgentLoop(
    provider: LLMProvider,
    systemPrompt: String?,
    fallbackProviders: List<ChatViewModel.FallbackCandidate> = emptyList(),
    fallbackStrategy: com.usesenko.app.data.model.FallbackStrategy = com.usesenko.app.data.model.FallbackStrategy.default,
    resumeRun: Boolean = false,
) {
    val journal = openRunJournal(resumeRun)
    val editor = EditorRunState()
    val errorAtStart = _error.value
    var thrown: Throwable? = null
    beginEditorRun(editor)
    try {
        withContext(editor) { runIterations(provider, systemPrompt, fallbackProviders, fallbackStrategy, journal, editor) }
    } catch (failure: Throwable) {
        thrown = failure
        throw failure
    } finally {
        endEditorRun(editor)
        val jobCancelled = currentCoroutineContext()[Job]?.isCancelled == true
        val error = _error.value
        finishEditorMessage(
            editor,
            editorRunOutcome(
                thrown = thrown,
                cancelled = jobCancelled,
                hitTurnLimit = editor.hitTurnLimit,
                inlineError = error != null && error !== errorAtStart,
            ),
        )
        try {
            journal.finish(runOutcome(thrown), _messages.value.lastOrNull { it.role == "assistant" }?.content.orEmpty())
        } finally {
            // Let go of the record even when it could not be finished (A9).
            if (activeRunJournal === journal) activeRunJournal = null
        }
    }
}

/** Opens this run's record and makes it the chat's current one. */
private fun ChatViewModel.openRunJournal(resumeRun: Boolean): AgentRunJournal {
    val sid = activeSessionId
    val journal = AgentRunJournal(File(context.filesDir, "senko-sessions/$sid/agent-runs"), sid, resumeRun)
    activeRunJournal = journal
    SessionActivityTracker.updateRunProgress(sid, journal.record.id, journal.completedSteps)
    return journal
}

/** The record's final state. Inline errors on the bubble do not count (spec known bug 13). */
private fun ChatViewModel.runOutcome(thrown: Throwable?): String = when {
    thrown is CancellationException -> "cancelled"
    thrown != null -> "interrupted"
    _error.value == null && !_canResume.value -> "completed"
    else -> "interrupted"
}

private suspend fun ChatViewModel.runIterations(
    provider: LLMProvider,
    systemPrompt: String?,
    fallbackProviders: List<ChatViewModel.FallbackCandidate>,
    fallbackStrategy: FallbackStrategy,
    journal: AgentRunJournal,
    editor: EditorRunState,
) {
    requestOverheadTokens = ContextPolicy.requestOverheadTokens(systemPrompt, agentTools(editor))
    val startLevel = _thinkingLevel.value
    val run = AgentRunState(
        provider = provider,
        systemPrompt = systemPrompt,
        fallbacks = fallbackProviders.toMutableList(),
        strategy = fallbackStrategy,
        journal = journal,
        editor = editor,
        startThinkingLevel = startLevel,
        bubbleId = appendReplyBubble(startLevel),
    )
    for (index in 0 until ChatViewModel.MAX_AGENT_TURNS) {
        if (runIteration(run, index) == IterationEnd.RUN_OVER) return
    }
    finishAtTurnLimit(run)
}

internal enum class IterationEnd { NEXT, RUN_OVER }

/** Adds an empty reply bubble waiting for the model, on Main; returns its id. */
private suspend fun ChatViewModel.appendReplyBubble(level: ThinkingLevel): String =
    withContext(Dispatchers.Main) {
        val bubble = newReplyBubble(level)
        _messages.update { it + bubble }
        bubble.id
    }

/** A new, empty reply bubble waiting for the model, showing thinking [level]. */
internal fun newReplyBubble(level: ThinkingLevel): ChatMessage = ChatMessage(
    id = "assistant_${System.currentTimeMillis()}",
    role = "assistant",
    content = "",
    isStreaming = true,
    isAwaitingModelResponse = true,
    thinkingLevel = level,
)

/**
 * One iteration: the history repaired, the context guarded, one request
 * streamed (with its retries and fallbacks), then the tool round or the end
 * of the run.
 */
private suspend fun ChatViewModel.runIteration(run: AgentRunState, index: Int): IterationEnd {
    sanitizeAgentHistory()
    val window = effectiveContextWindowTokens()
    if (window != null && window > 0) {
        offloadContextIfNeeded(contextWindow = window, lastContextTokens = run.guard.reportedContextTokens)
    }
    when (guardContext(run)) {
        InLoopContextAction.PROCEED, InLoopContextAction.CANNOT_RELIEVE -> Unit
        InLoopContextAction.COMPACTED, InLoopContextAction.COMPACTED_AT_FLOOR -> {
            continueInNewBubble(run)
            return IterationEnd.NEXT
        }
        InLoopContextAction.STOP -> {
            stopForFullContext(run)
            return IterationEnd.RUN_OVER
        }
    }
    run.guard.requestEstimate = estimateContextTokens()

    val iteration = IterationState(index, run.blocks.size, SystemClock.elapsedRealtime())
    if (!streamWithRecovery(run, iteration)) return IterationEnd.NEXT

    agentHistory += iteration.historyEntry()
    for (call in iteration.calls) run.inputs[call.id] = call.args.toString()
    if (iteration.calls.isEmpty()) return finishWithoutTools(run, iteration)
    runToolRound(run, iteration)
    return IterationEnd.NEXT
}

/** The context guard for this iteration; a forced check (after a rejection) is used once. */
private suspend fun ChatViewModel.guardContext(run: AgentRunState): InLoopContextAction {
    val guard = run.guard
    val force = run.forceContextCheck
    run.forceContextCheck = false
    val action = inLoopContextCheck(guard.compactions, force, guard.rejectedAgain, guard.cannotRelieve)
    when (action) {
        InLoopContextAction.CANNOT_RELIEVE -> guard.cannotRelieve = true
        InLoopContextAction.COMPACTED -> guard.compacted()
        InLoopContextAction.COMPACTED_AT_FLOOR -> {
            guard.compacted()
            guard.cannotRelieve = true
        }
        InLoopContextAction.PROCEED, InLoopContextAction.STOP -> Unit
    }
    return action
}
