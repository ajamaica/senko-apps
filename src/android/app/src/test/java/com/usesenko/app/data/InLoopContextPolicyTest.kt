package com.usesenko.app.data

import com.usesenko.app.data.ContextPolicy.CheckResult
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.ui.chat.OutputTokenBudget
import com.usesenko.app.ui.chat.core.CompactionBudget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Where offloading and compaction kick in for each context window, and the budgets beside them. */
class InLoopContextPolicyTest {
    private fun policy(window: Int) = ContextPolicy.forContextWindow(window)

    /** At one token under the compact line, a request still has the tier's output room. */
    private fun assertReplyHasRoom(window: Int) {
        val p = policy(window)
        val maxTokens = OutputTokenBudget.maxTokens(64_000, window) { p.compactThreshold - 1 }
        assertTrue("window $window: $maxTokens < ${ContextPolicy.outputRoom(window)}", maxTokens >= ContextPolicy.outputRoom(window))
    }

    @Test fun requestOverheadCountsPromptAndTools() {
        assertEquals(512, ContextPolicy.requestOverheadTokens(null, emptyList()))
        assertEquals(10_512, ContextPolicy.requestOverheadTokens("x".repeat(35_000), emptyList()))
        val tool = AgentToolDefinition(
            name = "file_read",
            description = "d".repeat(300),
            parameters = mapOf("path" to AgentToolParam("string", "p".repeat(96))),
        )
        assertEquals(721, ContextPolicy.requestOverheadTokens("", listOf(tool)))
    }

    @Test fun aFullWindowNeedsCompactingAndALightOneDoesNot() {
        assertEquals(CheckResult.OK, policy(65_536).check(1_000))
        assertEquals(CheckResult.NEEDS_COMPACT, policy(65_536).check(57_000))
        assertEquals(CheckResult.OK, policy(200_000).check(1_000))
    }

    @Test fun largeWindowsKeepReserveOrderAndReplyRoom() {
        for (window in listOf(64_000, 65_536, 100_000, 127_999, 128_000, 200_000, 400_000, 1_000_000, 2_000_000)) {
            val p = policy(window)
            assertReplyHasRoom(window)
            val reserve = if (window < 128_000) 10_000 else 20_000
            assertTrue("window $window", p.compactThreshold <= window - reserve)
            assertTrue("window $window", p.offloadTarget < p.offloadThreshold && p.offloadThreshold < p.compactThreshold)
        }
    }

    @Test fun thresholdTable() {
        val table = mapOf(
            0 to Triple(0, 0, 0),
            8_192 to Triple(4_437, 3_413, 5_461),
            16_000 to Triple(8_666, 6_666, 10_666),
            31_999 to Triple(20_803, 16_804, 24_802),
            32_000 to Triple(19_803, 14_803, 24_803),
            48_000 to Triple(34_025, 29_025, 39_025),
            63_999 to Triple(48_247, 43_247, 53_247),
            64_000 to Triple(43_248, 33_248, 53_248),
            127_999 to Triple(100_136, 90_136, 110_136),
            128_000 to Triple(86_496, 66_496, 106_496),
            200_000 to Triple(150_496, 130_496, 170_496),
            1_000_000 to Triple(861_607, 841_607, 881_607),
        )
        for ((window, expected) in table) {
            val p = policy(window)
            assertEquals("window $window", expected, Triple(p.offloadThreshold, p.offloadTarget, p.compactThreshold))
        }
    }

    @Test fun everyWindowCompactsAtItsLineAndNotBefore() {
        val windows = listOf(2_048, 4_096, 8_192, 16_384, 31_999, 32_000, 32_768, 48_000, 63_999, 64_000, 100_000, 128_000, 200_000, 1_000_000)
        for (window in windows) {
            val p = policy(window)
            assertEquals("window $window", CheckResult.NEEDS_COMPACT, p.check(window - 1))
            assertEquals("window $window", CheckResult.OK, p.check(p.compactThreshold - 1))
            assertEquals("window $window", CheckResult.NEEDS_COMPACT, p.check(p.compactThreshold))
            assertEquals("window $window", CheckResult.NEEDS_COMPACT, p.check(p.compactThreshold + 1))
            assertTrue("window $window", 0 < p.offloadTarget && p.offloadTarget < p.offloadThreshold && p.offloadThreshold < p.compactThreshold)
            assertTrue("window $window", p.compactThreshold < window)
            assertReplyHasRoom(window)
        }
    }

    @Test fun smallWindowsLeaveRoomForAWholeOverloadedRequest() {
        for (window in listOf(16_000, 40_000)) {
            assertTrue(policy(window).compactThreshold > 0)
            assertEquals("window $window", CheckResult.NEEDS_COMPACT, policy(window).check(window - 1_000))
        }
    }

    @Test fun leadAndSummaryBudgetsFitSmallWindows() {
        assertEquals(1_024, ContextPolicy.leadTokenBudget(8_192))
        assertEquals(1_000, ContextPolicy.leadTokenBudget(4_096))
        assertEquals(4_000, ContextPolicy.leadTokenBudget(32_000))
        assertEquals(1_024, CompactionBudget.summaryMaxOutputTokens(8_192, 3_500, 2_048))
        assertEquals(512, CompactionBudget.summaryMaxOutputTokens(4_096, 3_500, 2_048))
        assertEquals(4_096, CompactionBudget.summaryMaxOutputTokens(32_768, 10_000, null))
        for (window in listOf(8_192, 16_384, 32_768)) {
            val used = ContextPolicy.leadTokenBudget(window) + CompactionBudget.summaryMaxOutputTokens(window, 0, null)
            assertTrue("window $window", used <= policy(window).compactThreshold / 2)
        }
    }
}
