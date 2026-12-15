package com.usesenko.app.ui.settings

import com.usesenko.app.config.ConfigRisk
import com.usesenko.app.config.audit.ConfigAuditActor
import com.usesenko.app.config.audit.ConfigAuditEntry
import com.usesenko.app.config.audit.ConfigAuditStatus
import com.usesenko.app.config.confirm.PendingConfigChangeItem
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** The two configuration questions keep what the user chose over a recreation. Made-up changes only. */
@OptIn(ExperimentalCoroutinesApi::class)
class ConfigDialogsStateTest {
    private fun item(id: String, approved: Boolean = true) = PendingConfigChangeItem(
        id = id, displayName = id, path = "made.up.$id", oldDisplay = "1", newDisplay = "2", verb = "set",
        risk = ConfigRisk.entries.first(), isApproved = approved,
    )

    @Test fun fix16_theSwitchesAreKeptAsTheApprovedIdsAndTurnBackIntoRows() {
        val items = listOf(item("a"), item("b", approved = false), item("c"))
        val start = ConfirmSwitches.initial(items)
        assertEquals(arrayListOf("a", "c"), start)
        // What is saved over a recreation is a plain list of ids; the rows come back from it.
        val switched = ConfirmSwitches.set(ConfirmSwitches.set(start, "a", false), "b", true)
        assertEquals(listOf(false, true, true), ConfirmSwitches.rows(items, switched).map { it.isApproved })
        // An id that is no longer there is ignored; switching on twice keeps one.
        assertEquals(switched, ConfirmSwitches.set(switched, "b", true))
        assertEquals(listOf(false, true, true), ConfirmSwitches.rows(items, ConfirmSwitches.set(switched, "gone", true)).map { it.isApproved })
    }

    @Test fun fix18_theRevertQuestionIsHeldByThePagesStateAndOnlyItsConfirmationReverts() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        try {
            val calls = mutableListOf<String>()
            val done = CompletableDeferred<AuditRevertOutcome>()
            val state = AuditRevertState { id -> calls += id; done.await() }
            val entry = ConfigAuditEntry("e1", 1L, ConfigAuditActor.AGENT, null, "app", "made.up", "1", "2", null,
                ConfigAuditStatus.APPLIED, null, null)
            state.askRevert(entry)
            assertSame(entry, state.revertCandidate)
            state.dismissRevert()
            assertNull(state.revertCandidate)
            runCurrent()
            assertEquals(emptyList<String>(), calls)
            state.askRevert(entry)
            state.confirmRevert()
            assertNull(state.revertCandidate)
            runCurrent()
            assertEquals(listOf("e1"), calls)
            // While it runs, the entry cannot be asked about again.
            state.askRevert(entry)
            assertNull(state.revertCandidate)
            done.complete(AuditRevertOutcome(true))
            runCurrent()
        } finally {
            Dispatchers.resetMain()
        }
    }
}
