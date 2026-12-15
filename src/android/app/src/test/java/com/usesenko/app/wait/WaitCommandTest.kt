package com.usesenko.app.wait

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WaitCommandTest {
    private fun ok(vararg a: String) = (WaitCommand.parse(a.toList()) as WaitCommand.Parse.Ok).request
    private fun invalid(vararg a: String) = WaitCommand.parse(a.toList()) as WaitCommand.Parse.Invalid

    @Test fun durations() {
        assertEquals(30L, WaitCommand.parseDuration("30s"))
        assertEquals(5400L, WaitCommand.parseDuration("90m"))
        assertEquals(129600L, WaitCommand.parseDuration("1d12h"))
        assertEquals(7200L, WaitCommand.parseDuration("2H"))
        assertNull(WaitCommand.parseDuration(""))
        assertNull(WaitCommand.parseDuration("10"))
        assertNull(WaitCommand.parseDuration("5x"))
        assertNull(WaitCommand.parseDuration("0m"))
        assertNull(WaitCommand.parseDuration("-5m"))
        assertNull(WaitCommand.parseDuration("99999999999999999999d"))
    }

    @Test fun inParsesAndBounds() {
        assertEquals(WaitCommand.Request.In(600, "check PR"), ok("in", "10m", "--note", "check PR"))
        assertEquals(WaitCommand.Request.In(600, "check PR"), ok("--compact", "in", "10m", "--note=check PR", "-q"))
        invalid("in", "29s", "--note", "x")
        invalid("in", "8d", "--note", "x")
        invalid("in", "10m")
        invalid("in", "--note", "x")
        invalid("in", "10m", "--note", "   ")
        invalid("in", "10m", "--note", "x".repeat(201))
    }

    @Test fun watchParsesAndBounds() {
        assertEquals(
            WaitCommand.Request.Watch(600, 21600, "gh pr view 12 --json reviewDecision | grep -q APPROVED", "PR 12 approved"),
            ok("watch", "--every", "10m", "--for", "6h", "--until", "gh pr view 12 --json reviewDecision | grep -q APPROVED", "--note", "PR 12 approved"),
        )
        invalid("watch", "--every", "4m", "--for", "1h", "--until", "true", "--note", "x")
        invalid("watch", "--every", "25h", "--for", "2d", "--until", "true", "--note", "x")
        invalid("watch", "--every", "10m", "--for", "5m", "--until", "true", "--note", "x")
        invalid("watch", "--every", "10m", "--for", "8d", "--until", "true", "--note", "x")
        invalid("watch", "--every", "10m", "--for", "1h", "--note", "x")
        invalid("watch", "--every", "10m", "--for", "1h", "--until", " ", "--note", "x")
    }

    @Test fun listAndCancel() {
        assertEquals(WaitCommand.Request.ListAll, ok("list"))
        assertEquals(WaitCommand.Request.Cancel("w_abc123"), ok("cancel", "w_abc123"))
        assertEquals(WaitCommand.Request.Cancel(null), ok("cancel", "--all"))
        invalid("cancel")
    }

    @Test fun unknownsAndHelp() {
        assertTrue(invalid().showHelp)
        assertTrue(invalid("sleep", "5m").showHelp)
        invalid("in", "10m", "--note", "x", "--bogus", "1")
        invalid("in", "10m", "--note")
    }

    @Test fun checkTokensFindsCommandsAfterSeparatorsAndPaths() {
        assertEquals(
            setOf("gh", "pr", "view", "12", "grep", "-q", "APPROVED", "android-location", "now", "curl", "x"),
            WaitCommand.checkTokens("gh pr view 12|grep -q APPROVED; /usr/local/bin/android-location now && \$(curl x)"),
        )
    }

    @Test fun checkTokensSeesThroughQuotesAndAssignments() {
        assertTrue(
            "android-location" in WaitCommand.checkTokens("sh -c 'android-location now'")
        )
        assertTrue(
            "android-location" in WaitCommand.checkTokens("X=android-location")
        )
        assertTrue(
            "android-location" in WaitCommand.checkTokens("\"android-location\" now")
        )
        assertTrue(
            "android-location" in WaitCommand.checkTokens("{ android-location; }")
        )
        assertTrue(
            "android-location" in WaitCommand.checkTokens("a\\ android-location")
        )
    }

    @Test fun idsHaveTheRightShape() {
        assertTrue(Regex("^w_[0-9a-f]{6}$").matches(WaitCommand.newId(java.util.Random(1))))
    }
}
