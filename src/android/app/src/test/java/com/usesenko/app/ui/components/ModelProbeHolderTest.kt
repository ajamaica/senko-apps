package com.usesenko.app.ui.components

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

/** A quick test survives a recreation of its sheet: the paid request is sent once, and its result is kept. */
@OptIn(ExperimentalCoroutinesApi::class)
class ModelProbeHolderTest {
    @Test fun aSheetRecreatedForTheSameModelGetsTheSameRunAndSendsNothingAgain() {
        Dispatchers.setMain(Dispatchers.Unconfined)
        try {
            val holder = ModelProbeHolder()
            var sent = 0
            val first = holder.session("made-up-entry", listOf(QuickTestKind.TEXT)) { sent++; QuickTestState.TextReply("made-up reply") }
            holder.ensureStarted("made-up-entry")
            // The sheet left for a recreation, then came back: same run, nothing sent again.
            holder.left("made-up-entry", changingConfigurations = true)
            val again = holder.session("made-up-entry", listOf(QuickTestKind.TEXT)) { sent++; QuickTestState.TextReply("other") }
            holder.ensureStarted("made-up-entry")
            assertSame(first, again)
            assertEquals(1, sent)
            assertEquals(QuickTestState.TextReply("made-up reply"), again.state.value.rows.single().result)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun closingStopsTheRunAndTheNextOpeningSendsAgain() {
        Dispatchers.setMain(Dispatchers.Unconfined)
        try {
            val holder = ModelProbeHolder()
            var sent = 0
            val running = holder.session("m", listOf(QuickTestKind.TEXT)) { sent++; awaitCancellation() }
            holder.ensureStarted("m")
            holder.close("m")
            assertEquals(QuickTestState.Failure("Cancelled"), running.state.value.rows.single().result)
            holder.session("m", listOf(QuickTestKind.TEXT)) { sent++; QuickTestState.TextReply("x") }
            holder.ensureStarted("m")
            assertEquals(2, sent)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun aSheetThatLeavesForAnyOtherReasonStopsItsRun() {
        val main = kotlinx.coroutines.test.StandardTestDispatcher()
        Dispatchers.setMain(main)
        try {
            val holder = ModelProbeHolder()
            val running = holder.session("entry-a", listOf(QuickTestKind.IMAGE_GEN)) { awaitCancellation() }
            holder.ensureStarted("entry-a")
            main.scheduler.runCurrent()
            holder.left("entry-a", changingConfigurations = false)
            main.scheduler.advanceUntilIdle()
            assertEquals(QuickTestState.Failure("Cancelled"), running.state.value.rows.single().result)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun aSheetDisposedAndComposedAgainAtOnceKeepsItsRunEvenWhenNotFlaggedAsAConfigurationChange() {
        // What a recreation can look like to the sheet: disposed (the activity not, or not yet, marked as changing
        // configurations) and composed again for the same entry right after. The run must survive, sent once.
        val main = kotlinx.coroutines.test.StandardTestDispatcher()
        Dispatchers.setMain(main)
        try {
            val holder = ModelProbeHolder()
            var sent = 0
            val first = holder.session("entry-a", listOf(QuickTestKind.TEXT)) { sent++; QuickTestState.TextReply("made-up") }
            holder.ensureStarted("entry-a")
            main.scheduler.runCurrent()
            holder.left("entry-a", changingConfigurations = false)
            val again = holder.session("entry-a", listOf(QuickTestKind.TEXT)) { sent++; QuickTestState.TextReply("other") }
            holder.ensureStarted("entry-a")
            main.scheduler.advanceUntilIdle()
            assertSame(first, again)
            assertEquals(1, sent)
            assertEquals(QuickTestState.TextReply("made-up"), again.state.value.rows.single().result)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun runsAreKeptByEntrySoTheSameModelOnAnotherProviderIsTestedAfresh() {
        Dispatchers.setMain(Dispatchers.Unconfined)
        try {
            val holder = ModelProbeHolder()
            var sent = 0
            holder.session("provider-a/gpt", listOf(QuickTestKind.TEXT)) { sent++; QuickTestState.TextReply("a") }
            holder.ensureStarted("provider-a/gpt")
            val b = holder.session("provider-b/gpt", listOf(QuickTestKind.TEXT)) { sent++; QuickTestState.TextReply("b") }
            holder.ensureStarted("provider-b/gpt")
            assertEquals(2, sent)
            assertEquals(QuickTestState.TextReply("b"), b.state.value.rows.single().result)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun eachCallerKeepsWhichQuickTestItHasOpenUntilItLeaves() {
        val main = kotlinx.coroutines.test.StandardTestDispatcher()
        Dispatchers.setMain(main)
        try { eachCaller(main) } finally { Dispatchers.resetMain() }
    }

    private fun eachCaller(main: kotlinx.coroutines.test.TestDispatcher) {
        val holder = ModelProbeHolder()
        val entry = com.usesenko.app.data.model.ModelEntry("p", com.usesenko.app.data.model.LLMModel("m", "Made-up", "Vendor"), uuid = "p/m")
        holder.openQuickTest("detail", entry)
        assertEquals(entry, holder.openQuickTest("detail"))
        assertEquals(null, holder.openQuickTest("picker"))
        holder.quickTestLeft("detail", changingConfigurations = true)
        assertEquals(entry, holder.openQuickTest("detail"))
        // Left and shown again at once (a recreation, flagged or not): still open.
        holder.quickTestLeft("detail", changingConfigurations = false)
        holder.quickTestShown("detail")
        main.scheduler.advanceUntilIdle()
        assertEquals(entry, holder.openQuickTest("detail"))
        // Closed by the user: gone at once.
        holder.closeQuickTest("detail")
        assertEquals(null, holder.openQuickTest("detail"))
    }

    @Test fun aCallerThatLeavesForGoodClosesItsQuickTest() {
        val main = kotlinx.coroutines.test.StandardTestDispatcher()
        Dispatchers.setMain(main)
        try {
            val holder = ModelProbeHolder()
            val entry = com.usesenko.app.data.model.ModelEntry("p", com.usesenko.app.data.model.LLMModel("m", "Made-up", "Vendor"), uuid = "p/m")
            holder.openQuickTest("detail", entry)
            holder.quickTestLeft("detail", changingConfigurations = false)
            main.scheduler.advanceUntilIdle()
            assertEquals(null, holder.openQuickTest("detail"))
        } finally { Dispatchers.resetMain() }
    }
}
