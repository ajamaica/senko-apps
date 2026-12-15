package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.ContextPolicy.CheckResult
import com.usesenko.app.ui.chat.core.InLoopCompactionRules.After
import com.usesenko.app.ui.chat.core.InLoopCompactionRules.Before
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * The in-loop guard's decisions. A compaction that cannot bring the request
 * under the threshold used to be attempted anyway, fold one new message, hit
 * "already compacted" and stop the turn as exhausted within seconds.
 */
class InLoopCompactionRulesTest {

    private fun before(
        check: CheckResult = CheckResult.NEEDS_COMPACT,
        force: Boolean = false,
        rejectedAgain: Boolean = false,
        compactions: Int = 0,
        cannotRelieve: Boolean = false,
        canRelieve: () -> Boolean = { true },
    ) = InLoopCompactionRules.before(
        check, force, rejectedAgain, compactions, maxCompactions = 3,
        compactionCannotRelieve = cannotRelieve, canRelieve = canRelieve,
    )

    @Test
    fun `under the threshold the call goes out`() {
        assertEquals(Before.PROCEED, before(check = CheckResult.OK))
        assertEquals(Before.PROCEED, before(check = CheckResult.OK, cannotRelieve = true))
    }

    @Test
    fun `near capacity compacts when folding could relieve it`() {
        assertEquals(Before.COMPACT, before(canRelieve = { true }))
    }

    @Test
    fun `near capacity sends as is when folding could not relieve it`() {
        assertEquals(Before.CANNOT_RELIEVE, before(canRelieve = { false }))
    }

    @Test
    fun `a compaction that could not relieve is not repeated for the estimate`() {
        assertEquals(Before.PROCEED, before(cannotRelieve = true, canRelieve = { fail("not consulted"); true }))
    }

    @Test
    fun `a provider rejection after a skipped compaction still gets one rescue`() {
        // The compact threshold sits below the provider's limit: folding older
        // history can make the rejected request fit even when the kept turns
        // alone stay above our threshold.
        assertEquals(Before.COMPACT, before(force = true, cannotRelieve = true, canRelieve = { fail("not consulted"); false }))
    }

    @Test
    fun `a second provider rejection ends the turn`() {
        assertEquals(Before.STOP, before(force = true, rejectedAgain = true))
        assertEquals(Before.STOP, before(force = true, rejectedAgain = true, cannotRelieve = true))
    }

    @Test
    fun `a provider rejection compacts whatever is there without consulting the projection`() {
        assertEquals(Before.COMPACT, before(force = true, canRelieve = { fail("not consulted"); false }))
    }

    @Test
    fun `a spent attempt budget sends as is instead of stopping the turn`() {
        assertEquals(Before.OVER_BUDGET, before(compactions = 3, canRelieve = { fail("not consulted"); true }))
        assertEquals(Before.PROCEED, before(compactions = 3, cannotRelieve = true))
    }

    @Test
    fun `the attempt budget never blocks the rescue`() {
        assertEquals(Before.COMPACT, before(force = true, compactions = 3))
        assertEquals(Before.STOP, before(force = true, rejectedAgain = true, compactions = 3))
    }

    @Test
    fun `after folding the iteration reruns`() {
        assertEquals(After.RERUN, InLoopCompactionRules.after(folded = true, force = false, stillOverThreshold = false))
        assertEquals(After.RERUN, InLoopCompactionRules.after(folded = true, force = true, stillOverThreshold = true))
    }

    @Test
    fun `a compaction that left the request near capacity is not followed by another`() {
        assertEquals(After.RERUN_AT_FLOOR, InLoopCompactionRules.after(folded = true, force = false, stillOverThreshold = true))
    }

    /** A heavy run compacts once per round: the round's stored history resets the budget and the flags it makes stale. */
    @Test
    fun `a tool round resets the budget, the cannot-relieve flag and the rescue, not a repeated rejection`() {
        val state = InLoopCompactionRules.RunState()
        state.compactions = 3
        state.cannotRelieve = true
        state.recoveredRejection = true
        state.rejectedAgain = true
        state.toolRoundStored()
        assertEquals(0, state.compactions)
        assertFalse(state.cannotRelieve)
        assertFalse(state.recoveredRejection)
        assertTrue(state.rejectedAgain)
    }

    /**
     * The reading from before a compaction was taken for the compacted
     * prompt's size and cut the next reply to the max_tokens floor.
     */
    @Test
    fun `a compaction counts against the budget and forgets the provider's reading`() {
        val state = InLoopCompactionRules.RunState()
        state.reportedContextTokens = 181_000
        state.compacted()
        assertEquals(1, state.compactions)
        assertEquals(0, state.reportedContextTokens)
    }

    @Test
    fun `nothing folded sends as is, or stops when the provider had rejected the request`() {
        assertEquals(After.CANNOT_RELIEVE, InLoopCompactionRules.after(folded = false, force = false, stillOverThreshold = true))
        assertEquals(After.STOP, InLoopCompactionRules.after(folded = false, force = true, stillOverThreshold = true))
    }
}
