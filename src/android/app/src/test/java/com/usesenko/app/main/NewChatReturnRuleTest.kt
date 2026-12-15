package com.usesenko.app.main

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NewChatReturnRuleTest {
    private fun afterColdStart() = NewChatReturnRule().apply {
        onStarted()
        onResumed()
    }

    @Test fun `a cold start does not count`() {
        val rule = NewChatReturnRule()
        rule.onStarted()
        assertFalse(rule.onResumed())
    }

    @Test fun `a return from recents counts once`() {
        val rule = afterColdStart()
        rule.onStopped(lockInFront = false)
        rule.onStarted()
        assertTrue(rule.onResumed())
        assertFalse(rule.onResumed())
    }

    @Test fun `a resume without a stop does not count`() {
        val rule = afterColdStart()
        assertFalse(rule.onResumed())
    }

    @Test fun `a result between start and resume keeps the chat`() {
        val rule = afterColdStart()
        rule.onStopped(lockInFront = false)
        rule.onStarted()
        rule.hold()
        assertFalse(rule.onResumed())
    }

    @Test fun `a link delivered before the start still owns the return`() {
        val rule = afterColdStart()
        rule.onStopped(lockInFront = false)
        rule.hold()
        rule.onStarted()
        assertFalse(rule.onResumed())
    }

    @Test fun `a hold covers only its own return`() {
        val rule = afterColdStart()
        rule.onStopped(lockInFront = false)
        rule.onStarted()
        rule.hold()
        rule.onResumed()
        rule.onStopped(lockInFront = false)
        rule.onStarted()
        assertTrue(rule.onResumed())
    }

    @Test fun `unlocking is not a return`() {
        val rule = afterColdStart()
        rule.onStopped(lockInFront = true)
        rule.onStarted()
        assertFalse(rule.onResumed())
    }

    @Test fun `the return after an unlock counts again`() {
        val rule = afterColdStart()
        rule.onStopped(lockInFront = true)
        rule.onStarted()
        rule.onResumed()
        rule.onStopped(lockInFront = false)
        rule.onStarted()
        assertTrue(rule.onResumed())
    }
}
