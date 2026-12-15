package com.usesenko.app.ui.chat

import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.ContextPolicy
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.ChatViewModel.InLoopContextAction
import com.usesenko.app.ui.chat.core.InLoopCompactionRules
import kotlin.coroutines.resume
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine

// The two places a full context is handled: between the agent loop's
// iterations (inLoopContextCheck) and at a send that the pre-send check
// parked (the compact-before-send dialog and auto-compact).

/**
 * Runs a mid-run compaction and waits for it; true when it wrote a marker.
 * Cancelling the waiting coroutine cancels the compaction.
 */
private suspend fun ChatViewModel.compactAndWait(): Boolean = suspendCancellableCoroutine { waiting ->
    waiting.invokeOnCancellation { compactJob?.cancel() }
    compactAll(allowDuringProcessing = true) { folded -> if (waiting.isActive) waiting.resume(folded) }
}

/**
 * The guard before each agent iteration: whether the context needs a
 * compaction, the compaction itself when it does, and what the loop does
 * next. [force] is the provider having rejected the last request as too
 * large; [rejectedAgain] a rejection after this run's forced compaction;
 * [compactionCannotRelieve] an earlier compaction this run could not help.
 * Runs on the loop's dispatcher, its notice included.
 */
internal suspend fun ChatViewModel.inLoopContextCheck(
    compactionsSoFar: Int,
    force: Boolean = false,
    rejectedAgain: Boolean = false,
    compactionCannotRelieve: Boolean = false,
): InLoopContextAction {
    val window = effectiveContextWindowTokens()
    val policy = window?.takeIf { it > 0 }?.let(ContextPolicy::forContextWindow)
    val tokens = if (force) 0 else measuredContextTokens()
    val check = when {
        force -> ContextPolicy.CheckResult.NEEDS_COMPACT
        policy == null || tokens <= 0 -> ContextPolicy.CheckResult.OK
        else -> policy.check(tokens)
    }
    val before = InLoopCompactionRules.before(
        check, force, rejectedAgain, compactionsSoFar, maxInLoopCompactions, compactionCannotRelieve,
    ) { compactionCanRelieve() }

    when (before) {
        InLoopCompactionRules.Before.PROCEED -> return InLoopContextAction.PROCEED
        InLoopCompactionRules.Before.STOP -> {
            AppLogger.warning(TAG, "[AutoCompact] rejected again after the rescue compaction; stopping")
            return InLoopContextAction.STOP
        }
        InLoopCompactionRules.Before.CANNOT_RELIEVE -> {
            AppLogger.info(TAG, "[AutoCompact] $tokens of $window: compaction could not bring it under the line; sending as is")
            return InLoopContextAction.CANNOT_RELIEVE
        }
        InLoopCompactionRules.Before.OVER_BUDGET -> {
            AppLogger.info(TAG, "[AutoCompact] $compactionsSoFar compactions since the last tool round; sending as is")
            return InLoopContextAction.PROCEED
        }
        InLoopCompactionRules.Before.COMPACT -> Unit
    }

    val notice = if (force) {
        context.getString(R.string.chat_compact_auto_continue)
    } else {
        context.getString(R.string.chat_context_filling_up, tokens, window ?: 0)
    }
    appendSystemInfo(notice, iconKind = "compact")
    AppLogger.info(TAG, "[AutoCompact] compacting mid-run (force=$force, tokens=$tokens, window=$window)")
    val folded = compactAndWait()
    _lastTurnContextTokens.value = 0

    val stillOver = folded && !force && policy != null &&
        policy.check(measuredContextTokens()) == ContextPolicy.CheckResult.NEEDS_COMPACT
    return when (InLoopCompactionRules.after(folded, force, stillOver)) {
        InLoopCompactionRules.After.RERUN -> InLoopContextAction.COMPACTED
        InLoopCompactionRules.After.RERUN_AT_FLOOR -> {
            AppLogger.info(TAG, "[AutoCompact] still over the line after compacting; no more compactions this run")
            InLoopContextAction.COMPACTED_AT_FLOOR
        }
        InLoopCompactionRules.After.STOP -> InLoopContextAction.STOP
        InLoopCompactionRules.After.CANNOT_RELIEVE -> InLoopContextAction.CANNOT_RELIEVE
    }
}

/**
 * Compacts, then sends the parked turn whether or not the compaction worked
 * (the dialog's compact button and auto-compact). [alsoEnableAutoCompact]
 * turns auto-compact on first.
 */
fun ChatViewModel.compactAndSendPending(alsoEnableAutoCompact: Boolean = false) {
    if (alsoEnableAutoCompact) setAutoCompactEnabled(true)
    _showCompactBeforeSendPrompt.value = false
    val pending = pendingSendTurn ?: return
    pendingSendTurn = null
    viewModelScope.launch {
        if (!compactAndWait()) AppLogger.warning(TAG, "[Compact] pre-send compaction wrote no marker; sending anyway")
        val turn = pending.resolve()
        sendMessage(turn.text, skipContextCheck = true, turn = turn)
    }
}

/** Sends the parked turn as it is. */
fun ChatViewModel.sendPendingWithoutCompacting() {
    _showCompactBeforeSendPrompt.value = false
    val pending = pendingSendTurn ?: return
    pendingSendTurn = null
    val turn = pending.resolve()
    sendMessage(turn.text, skipContextCheck = true, turn = turn)
}

/**
 * Drops the parked turn and puts its text back in the composer, unless the turn came from somewhere else (it has a
 * source note, or it is a task handed over from the main chat): then the composer stays as the person has it.
 */
fun ChatViewModel.cancelCompactBeforeSend() {
    _showCompactBeforeSendPrompt.value = false
    val pending = pendingSendTurn
    val turn = pending?.resolve()
    if (turn != null && turn.sourceNote == null && !pending.handOff) restoreTurnComposer(turn.composer.copy(draft = turn.text))
    pendingSendTurn = null
}
