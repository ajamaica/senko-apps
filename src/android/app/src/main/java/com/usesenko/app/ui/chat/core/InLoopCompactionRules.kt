package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.ContextPolicy

/**
 * What the in-loop context guard does, as pure decisions over what it has
 * measured; `ChatViewModel.inLoopContextCheck` does the measuring and the
 * compacting. Mirrors iOS `AgentTurnRunner.guardContext`.
 *
 * The rule that matters: a compaction that could not bring the request under
 * the compact threshold — the kept recent turns, prompt and tool schemas
 * alone reach it — is neither attempted nor repeated for the estimate's sake.
 * The request goes out as it is and the model judges whether it fits.
 * Compacting anyway used to fold one new message, then find nothing left to
 * fold and stop the turn as exhausted within seconds.
 *
 * A rejection by the provider ([force]) is different: the compact threshold
 * sits below the provider's limit, so folding older history can still make
 * the rejected request fit. It gets one compaction of whatever is there; a
 * second rejection ([rejectedAgain]), or a compaction that finds nothing to
 * fold, stops the turn.
 *
 * The attempt budget ([maxCompactions]) bounds the compactions made for the
 * estimate's sake since the last tool round (the loop resets the count, like
 * [compactionCannotRelieve], when a round adds history). Past it the request
 * goes out as it is, like one that no compaction could relieve; it never
 * blocks the rescue, and it never stops the turn. Stopping used to leave the
 * run waiting for the user's next message, whose send then compacted and
 * carried on.
 */
internal object InLoopCompactionRules {

    /**
     * What one agent run remembers between iterations. A tool round that
     * stored new history ([toolRoundStored]) makes most of it stale: the next
     * rejection gets its own rescue, the estimate may compact again (the
     * projection judges afresh) and the budget starts over — a heavy run
     * compacts once per round for many rounds. [rejectedAgain] stays: it ends
     * the turn, so no round follows it.
     */
    class RunState {
        /** Compactions made for the estimate's sake since the last tool round. */
        var compactions = 0

        /** A compaction since the last tool round could not relieve the context (or found nothing to fold). */
        var cannotRelieve = false

        /** The provider's rejection got its rescue compaction; the next one, with nothing new, ends the turn. */
        var recoveredRejection = false

        /** Rejected again right after the rescue. */
        var rejectedAgain = false

        /**
         * The provider's input-token count for the last request, 0 before the
         * first reply and after a compaction. `dynamicMaxTokens` and the
         * offloader read it as the prompt's size.
         */
        var reportedContextTokens = 0

        /** The context estimate of the request in flight, to set beside the provider's count of it. */
        var requestEstimate = 0

        /**
         * A compaction wrote a marker. It counts against the budget, and the
         * provider's reading no longer describes the request: kept, it was
         * taken for the compacted prompt's size and cut the next reply — the
         * one that carries the work on — to the `max_tokens` floor on a large
         * window. The next reply reports the new size.
         */
        fun compacted() {
            compactions++
            reportedContextTokens = 0
        }

        fun toolRoundStored() {
            compactions = 0
            cannotRelieve = false
            recoveredRejection = false
        }
    }

    /** The decision before any compaction this iteration. */
    enum class Before {
        /** Make the next call. */
        PROCEED,

        /** Compact, then decide with [after]. */
        COMPACT,

        /** Stop the turn, resumable. */
        STOP,

        /** Compaction could not relieve the context: send as is, and remember that. */
        CANNOT_RELIEVE,

        /** The attempt budget is spent: send as is; the model judges whether it fits. */
        OVER_BUDGET,
    }

    /** The decision once a compaction attempt has settled. */
    enum class After {
        /** Rerun the iteration on the compacted history. */
        RERUN,

        /** Compacted, but the request is still near capacity: rerun, and do not compact again. */
        RERUN_AT_FLOOR,

        /** Stop the turn, resumable. */
        STOP,

        /** Nothing was folded: send as is, and remember that. */
        CANNOT_RELIEVE,
    }

    /**
     * @param check the policy's reading; NEEDS_COMPACT when [force] is set.
     * @param force the provider rejected the last request as too large.
     * @param rejectedAgain the provider rejected a request after this run's forced compaction.
     * @param compactionCannotRelieve an earlier compaction this run could not relieve the context.
     * @param canRelieve whether folding now could bring the request under the threshold; consulted only when needed.
     */
    fun before(
        check: ContextPolicy.CheckResult,
        force: Boolean,
        rejectedAgain: Boolean,
        compactionsSoFar: Int,
        maxCompactions: Int,
        compactionCannotRelieve: Boolean,
        canRelieve: () -> Boolean,
    ): Before = when (check) {
        ContextPolicy.CheckResult.OK -> Before.PROCEED
        ContextPolicy.CheckResult.NEEDS_COMPACT -> when {
            force && rejectedAgain -> Before.STOP
            force -> Before.COMPACT
            compactionCannotRelieve -> Before.PROCEED
            compactionsSoFar >= maxCompactions -> Before.OVER_BUDGET
            !canRelieve() -> Before.CANNOT_RELIEVE
            else -> Before.COMPACT
        }
    }

    /**
     * @param folded whether the compaction wrote a marker.
     * @param stillOverThreshold whether the fresh estimate still asks for a compaction.
     */
    fun after(folded: Boolean, force: Boolean, stillOverThreshold: Boolean): After = when {
        !folded -> if (force) After.STOP else After.CANNOT_RELIEVE
        !force && stillOverThreshold -> After.RERUN_AT_FLOOR
        else -> After.RERUN
    }
}
