package com.usesenko.app.office.sheets

import kotlinx.coroutines.launch
import kotlinx.coroutines.async
import kotlinx.coroutines.CompletableDeferred
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.agent.SheetsAgent
import com.usesenko.app.office.sheets.agent.SheetsAgentCommand
import com.usesenko.app.office.sheets.agent.SheetsAgentEnvironment
import com.usesenko.app.office.sheets.agent.SheetsAgentFailure
import com.usesenko.app.office.sheets.core.SheetWarning
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.json.JSONArray
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

/**
 * R4's live editor coordination in the Sheets model, against [FakeSheetsSession]: the agent's edit goes through the
 * editor's lane (prepare at its revision, the bytes written, commit), the screen refreshes and shows "Senko edited
 * this sheet" with Undo; a draft is committed first; U-3 refuses until Keep Editing; a stale revision is refused; a
 * failed write cancels and leaves the file and the workbook as they were.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsAgentModelTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val store = DocumentStore(File(root, "Documents"))
    private var failWrite = false

    @After fun tearDown() {
        Dispatchers.resetMain()
        // R4f review M9: the registry is process-wide; nothing one test holds may reach the next.
        SheetsSaves.reset()
        root.deleteRecursively()
    }

    private fun TestScope.opened(fake: FakeSheetsSession, name: String = "Budget.xlsx"): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create(name.substringBeforeLast('.'), "original".toByteArray(), name.substringAfterLast('.'))
        return SheetsModel(
            file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" },
            agentWrite = { f, bytes -> if (failWrite) throw java.io.IOException("disk full") else store.overwrite(f, bytes) },
        )
    }

    private fun TestScope.settle() {
        repeat(3) {
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
    }

    private fun batch(cell: String = "B2", input: String = "=1+2") =
        JSONArray().put(org.json.JSONObject().put("id", "cell.set").put("params", org.json.JSONObject().put("cell", cell).put("input", input))).toString()

    @Test fun anAgentEditGoesThroughTheLaneAndShowsTheNote() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        val before = fake.revision
        val outcome = model.agentEdit(batch(), before)
        settle()
        assertEquals(listOf("prepare@$before", "commit@$before"), fake.edits)
        assertEquals(before + 1, outcome.revision)
        assertEquals("the prepared bytes are the file", "xlsx:{B2==1+2}", model.file.readText())
        assertTrue(model.canUndo)
        assertNotNull(model.senkoEdit)
        val note = model.senkoEdit!!
        assertEquals(listOf("'Sheet1': B2"), note.lines)
        // Nothing left to autosave: the file already holds the edit.
        val saves = fake.formats.size
        settle()
        assertEquals(saves, fake.formats.size)
        // Undo is a normal undo, which then autosaves.
        model.undoSenkoEdit()
        settle()
        assertNull(model.senkoEdit)
        assertTrue(fake.cells.isEmpty())
        assertEquals(saves + 1, fake.formats.size)
    }

    @Test fun aDraftIsCommittedFirstSoAnOldRevisionIsStale() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        val before = fake.revision
        model.beginEdit()
        model.draft = TextFieldValue("typed")
        val refused = try {
            model.agentEdit(batch(), before)
            null
        } catch (e: SheetsAgentFailure) {
            e
        }
        settle()
        assertEquals("stale", refused?.code)
        assertEquals("the user's typing is kept", "typed", fake.cells["A1"])
        assertFalse(model.editing)
        assertTrue("nothing prepared", fake.edits.isEmpty())
        // Without a revision, it goes on after the draft.
        model.beginEdit()
        model.draft = TextFieldValue("again")
        model.agentEdit(batch(), null)
        settle()
        assertEquals("again", fake.cells["A1"])
        assertEquals("=1+2", fake.cells["B2"])
    }

    /**
     * R4f, agent.md "Order of checks": U-3, then --revision, then check_edit, then the engine. A stale revision wins over
     * a refused batch, check_edit isn't sent, and neither refusal commits the user's draft.
     */
    @Test fun theRevisionIsCheckedBeforeCheckEditAndNeitherCommitsTheDraft() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        val revision = fake.revision
        model.beginEdit()
        model.draft = TextFieldValue("typed")
        // R4f review M3: the blocked batch iOS uses (SheetsCommandTests): a copy, which touches the user's clipboard.
        val blockedBatch = BLOCKED_BATCH
        fake.blockedCommands = fake.blockedCommands + "edit.copy"
        fun checks() = fake.agentRequests.count { it.getString("op") == "check_edit" }

        val stale = runCatching { model.agentEdit(blockedBatch, revision + 5) }.exceptionOrNull() as SheetsAgentFailure
        assertEquals("--revision comes before check_edit", "stale", stale.code)
        assertEquals(SheetsAgent.staleMessage(revision + 5, revision), stale.message)
        assertEquals("check_edit isn't sent after a stale revision", 0, checks())
        assertTrue("the draft isn't committed", model.editing)

        val blocked = runCatching { model.agentEdit(blockedBatch, revision) }.exceptionOrNull() as SheetsAgentFailure
        assertEquals("a current revision goes on to check_edit", "blocked", blocked.code)
        assertEquals(1, checks())
        assertTrue("a refused batch doesn't commit the draft either", model.editing)
        settle()
        assertNull(fake.cells["A1"])
        assertTrue("nothing prepared", fake.edits.isEmpty())
        assertNull(model.senkoEdit)
    }

    /**
     * R4f, agent.md "The file's claim": a Sheets screen that opens a file while a headless edit of it runs waits for the
     * edit (its spinner showing), then opens the edited bytes.
     */
    @Test fun aScreenOpeningDuringAHeadlessEditWaitsForIt() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Budget", "original".toByteArray(), "xlsx")
        // The headless edit stops inside SS_SAVE_AS, its claim held and the file not yet written.
        val headless = FakeSheetsSession().apply { saveHold = CompletableDeferred() }
        val env = SheetsAgentEnvironment(
            documentsDir = file.parentFile!!,
            openEditor = { null },
            openSession = { _, _ -> headless },
            createSession = { FakeSheetsSession() },
        )
        val edit = async { SheetsAgentCommand.run(listOf("edit", "Budget", "--commands", batch()), env) }
        runCurrent()
        assertTrue("the edit holds the file", SheetsSaves.isHeld(file))

        var openedWith: String? = null
        val model = SheetsModel(
            file, store, backgroundScope, backgroundScope,
            open = { _, bytes -> openedWith = bytes.decodeToString(); FakeSheetsSession() }, localeJson = { "{}" },
        )
        val load = async { model.load() }
        runCurrent()
        assertNull("the open waits for the headless edit", openedWith)
        assertEquals(SheetsModel.Phase.Loading, model.phase)

        headless.saveHold!!.complete(Unit)
        val output = edit.await()
        assertNull(output.message, output.code)
        load.await()
        settle()
        assertEquals("the screen opened the edited bytes", "{B2==1+2}", openedWith)
        assertFalse(SheetsSaves.isHeld(file))
        assertEquals(SheetsModel.Phase.Ready, model.phase)
    }

    /**
     * R4f review M2, agent.md "Order of checks": U-3 comes before `--revision`. On a file whose save drops content, a
     * stale revision is refused as `permission` (U-3's message), not `stale`, and nothing reaches the engine; after Keep
     * Editing the same edit is `stale`.
     */
    @Test fun u3IsCheckedBeforeAStaleRevision() = runTest {
        val fake = FakeSheetsSession().apply {
            openWarnings = listOf(SheetWarning("charts", "charts", SheetWarning.Effect.DROPPED, summary = "Charts"))
        }
        val model = opened(fake, "Report.xlsx")
        model.load()
        settle()
        val revision = fake.revision
        val u3 = runCatching { model.agentEdit(batch(), revision + 5) }.exceptionOrNull() as SheetsAgentFailure
        assertEquals("U-3 comes before --revision", "permission", u3.code)
        assertEquals(SheetsAgent.U3_MESSAGE, u3.message)
        assertTrue("check_edit isn't sent", fake.agentRequests.none { it.getString("op") == "check_edit" })
        model.beginEdit()
        model.keepEditing()
        model.cancelEdit()
        val stale = runCatching { model.agentEdit(batch(), revision + 5) }.exceptionOrNull() as SheetsAgentFailure
        assertEquals("then --revision", "stale", stale.code)
        assertTrue("nothing prepared", fake.edits.isEmpty())
    }

    private fun headlessEnv(file: File, session: suspend (String, ByteArray) -> SheetsSession) = SheetsAgentEnvironment(
        documentsDir = file.parentFile!!,
        openEditor = { null },
        openSession = session,
        createSession = { FakeSheetsSession() },
    )

    /** Opens [file] in a screen as the app does and reports what it read; the model is Ready after. */
    private suspend fun TestScope.openScreen(file: File): String? {
        var openedWith: String? = null
        val model = SheetsModel(
            file, store, backgroundScope, backgroundScope,
            open = { _, bytes -> openedWith = bytes.decodeToString(); FakeSheetsSession() }, localeJson = { "{}" },
        )
        model.load()
        settle()
        assertEquals(SheetsModel.Phase.Ready, model.phase)
        return openedWith
    }

    /**
     * R4f review M4: a headless edit's claim is released however the edit ends. After a failed save, a U-3 refusal and a
     * cancelled edit, the file is free again and a screen opens it at once.
     */
    @Test fun theHeadlessClaimIsReleasedAfterAFailureAndACancellation() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Budget", "original".toByteArray(), "xlsx")

        // A save that fails.
        val failing = SheetsAgentCommand.run(listOf("edit", "Budget", "--commands", batch()), headlessEnv(file) { _, _ -> FakeSheetsSession().apply { failSave = true } })
        assertNotNull("the edit failed", failing.code)
        assertFalse("released after a failure", SheetsSaves.isHeld(file))
        assertEquals("the file is as it was", "original", openScreen(file))

        // U-3 refuses a file whose save would drop content.
        val dropping = FakeSheetsSession().apply { openWarnings = listOf(SheetWarning("charts", "charts", SheetWarning.Effect.DROPPED, summary = "Charts")) }
        val refused = SheetsAgentCommand.run(listOf("edit", "Budget", "--commands", batch()), headlessEnv(file) { _, _ -> dropping })
        assertEquals("permission", refused.code)
        assertFalse("released after U-3's refusal", SheetsSaves.isHeld(file))

        // A cancelled edit, stopped inside SS_SAVE_AS.
        val held = FakeSheetsSession().apply { saveHold = CompletableDeferred() }
        val edit = async { SheetsAgentCommand.run(listOf("edit", "Budget", "--commands", batch()), headlessEnv(file) { _, _ -> held }) }
        runCurrent()
        assertTrue(SheetsSaves.isHeld(file))
        edit.cancel()
        runCurrent()
        // The write itself runs to its end once started (SheetsAgentEdits is NonCancellable there); let it finish.
        held.saveHold!!.complete(Unit)
        runCurrent()
        assertTrue(edit.isCompleted)
        assertFalse("released after a cancellation", SheetsSaves.isHeld(file))
        assertNotNull(openScreen(file))
    }

    /**
     * R4f review M6 (ruling): a headless edit right after a screen closes waits for that screen's last save, then edits
     * the saved bytes; it is never refused for it. iOS is changing to match.
     */
    @Test fun aHeadlessEditRightAfterAScreenClosesWaitsForItsLastSave() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        model.beginEdit("typed")
        fake.saveHold = CompletableDeferred()
        model.close()
        runCurrent()
        assertTrue("the last save holds the file", SheetsSaves.isHeld(model.file))

        var openedWith: String? = null
        val edit = async {
            SheetsAgentCommand.run(listOf("edit", "Budget", "--commands", batch()), headlessEnv(model.file) { _, bytes ->
                openedWith = bytes.decodeToString()
                FakeSheetsSession()
            })
        }
        runCurrent()
        assertNull("the edit waits for the save", openedWith)
        fake.saveHold!!.complete(Unit)
        // The save writes on Dispatchers.IO, in real time: wait for it without letting the test's clock run past the
        // edit's 30 s wait.
        repeat(200) {
            runCurrent()
            if (edit.isCompleted) return@repeat
            Thread.sleep(10)
        }
        val output = edit.await()
        assertNull(output.message, output.code)
        assertEquals("it edited what the screen saved", "{A1=typed}", openedWith)
        assertFalse(SheetsSaves.isHeld(model.file))
    }

    /**
     * R5 ruling (as iOS): the wait for a closing screen's last save lasts at most 30 s; then the headless edit is refused as
     * closed, opens nothing, and releases its claim. The save still lands afterwards.
     */
    @Test fun aHeadlessEditWaitsAtMostThirtySecondsForTheLastSave() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        model.beginEdit("typed")
        fake.saveHold = CompletableDeferred()
        model.close()
        runCurrent()
        var opened = 0
        val edit = async {
            SheetsAgentCommand.run(listOf("edit", "Budget", "--commands", batch()), headlessEnv(model.file) { _, _ -> opened++; FakeSheetsSession() })
        }
        advanceTimeBy(SheetsSaves.CLAIM_WAIT_MS - 1_000)
        runCurrent()
        assertFalse("still waiting at 29 s", edit.isCompleted)
        advanceTimeBy(2_000)
        runCurrent()
        val output = edit.await()
        assertEquals("engine", output.code)
        assertEquals(SheetsAgent.CLOSED_MESSAGE, output.message)
        assertEquals("nothing was opened", 0, opened)
        fake.saveHold!!.complete(Unit)
        // The save writes on Dispatchers.IO: give it a moment.
        repeat(100) {
            runCurrent()
            if (!SheetsSaves.isHeld(model.file)) return@repeat
            Thread.sleep(20)
        }
        assertFalse("the save and the claim are both done", SheetsSaves.isHeld(model.file))
        assertEquals("the screen's save landed", "{A1=typed}", model.file.readText())
    }

    /** R4f review M8: a screen that goes while its open waits for a claim is cancelled, not a failed open. */
    @Test fun aCancelledOpenIsNotAFailedOpen() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Budget", "original".toByteArray(), "xlsx")
        val held = FakeSheetsSession().apply { saveHold = CompletableDeferred() }
        val edit = async { SheetsAgentCommand.run(listOf("edit", "Budget", "--commands", batch()), headlessEnv(file) { _, _ -> held }) }
        runCurrent()
        var opens = 0
        val model = SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> opens++; FakeSheetsSession() }, localeJson = { "{}" })
        val load = launch { model.load() }
        runCurrent()
        load.cancel()
        runCurrent()
        assertTrue(load.isCancelled)
        assertEquals("still opening, not failed", SheetsModel.Phase.Loading, model.phase)
        assertEquals(0, opens)
        held.saveHold!!.complete(Unit)
        edit.await()
        assertFalse(SheetsSaves.isHeld(file))
    }

    @Test fun u3RefusesUntilKeepEditing() = runTest {
        val fake = FakeSheetsSession().apply {
            openWarnings = listOf(SheetWarning("charts", "charts", SheetWarning.Effect.DROPPED, summary = "Charts"))
        }
        val model = opened(fake, "Report.xlsx")
        model.load()
        settle()
        try {
            model.agentEdit(batch(), null)
            fail("U-3 must refuse")
        } catch (e: SheetsAgentFailure) {
            assertEquals("permission", e.code)
            assertEquals(SheetsAgent.U3_MESSAGE, e.message)
        }
        assertFalse("the agent never prompts", model.prompting)
        assertTrue(fake.edits.isEmpty())
        // The user chose Keep Editing for something else: the agent may edit now.
        model.beginEdit()
        model.keepEditing()
        model.cancelEdit()
        model.agentEdit(batch(), null)
        settle()
        assertEquals("=1+2", fake.cells["B2"])
    }

    @Test fun aFailedWriteCancelsAndKeepsEverything() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        failWrite = true
        val before = fake.revision
        try {
            model.agentEdit(batch(), null)
            fail("the write fails")
        } catch (e: SheetsAgentFailure) {
            assertEquals("engine", e.code)
            assertEquals("Couldn't write 'Budget.xlsx'. Nothing was changed.", e.message)
        }
        settle()
        assertEquals(listOf("prepare@$before", "cancel"), fake.edits)
        assertFalse(fake.isPending)
        assertEquals(before, fake.revision)
        assertTrue(fake.cells.isEmpty())
        assertEquals("original", model.file.readText())
        assertNull(model.senkoEdit)
        // The editor still works.
        failWrite = false
        model.agentEdit(batch(), before)
        settle()
        assertEquals("=1+2", fake.cells["B2"])
    }

    /** agent.md: a commit refused after the write puts the kept bytes back and cancels; the file and the editor are as they were. */
    @Test fun aRefusedCommitRestoresTheFile() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        val before = fake.revision
        fake.refuseCommit = true
        try {
            model.agentEdit(batch(), null)
            fail("the commit is refused")
        } catch (e: SheetsAgentFailure) {
            assertEquals("engine", e.code)
            assertEquals("Couldn't keep the edit to 'Budget.xlsx'. Nothing was changed.", e.message)
        }
        settle()
        assertEquals("original", model.file.readText())
        assertEquals(listOf("prepare@$before", "cancel"), fake.edits)
        assertFalse(fake.isPending)
        assertTrue(fake.cells.isEmpty())
        assertNull(model.senkoEdit)
    }

    @Test fun aCsvIsWrittenAsCsv() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake, "Data.csv")
        model.load()
        settle()
        model.agentEdit(batch(), null)
        settle()
        assertEquals("csv", fake.formats.first())
        assertEquals("{B2==1+2}", model.file.readText())
    }

    /** A macro workbook keeps its format: the pending edit is saved as `.xlsm` (SS_SAVE_AS), never the prepared `.xlsx`. */
    @Test fun anXlsmIsWrittenAsXlsm() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake, "Macros.xlsm")
        model.load()
        settle()
        model.agentEdit(batch(), null)
        settle()
        assertEquals("xlsm", fake.formats.first())
        assertEquals("{B2==1+2}", model.file.readText())
        assertEquals(listOf("prepare", "commit"), fake.edits.map { it.substringBefore('@') })
    }

    @Test fun readsGoThroughTheLane() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        val reply = model.agentSession { SheetsAgent.ask(it, SheetsAgent.outline()) }
        assertEquals("book.xlsx", reply?.getString("name"))
    }

    @Test fun aClosedOrReadOnlyEditorRefuses() = runTest {
        val fake = FakeSheetsSession()
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create("Shared", byteArrayOf(1), "xlsx")
        val readOnly = SheetsModel(file, store, backgroundScope, backgroundScope, openElsewhere = true, open = { _, _ -> fake }, localeJson = { "{}" })
        readOnly.load()
        settle()
        val refused = runCatching { readOnly.agentEdit(batch(), null) }.exceptionOrNull() as SheetsAgentFailure
        assertEquals("engine", refused.code)
        assertEquals("as iOS: a screen without a workbook to share", SheetsAgent.CLOSED_MESSAGE, refused.message)
        val model = opened(FakeSheetsSession())
        model.load()
        settle()
        model.close()
        assertEquals("engine", runCatching { model.agentEdit(batch(), null) }.exceptionOrNull().let { (it as SheetsAgentFailure).code })
    }

    /** I1: an autosave in flight and the agent's live write never interleave: the agent's bytes are what stays on disk. */
    @Test fun anAutosaveInFlightNeverOverwritesTheAgentsWrite() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        model.beginEdit()
        model.draft = TextFieldValue("typed")
        model.commit(SheetsModel.Move.NONE)
        runCurrent()
        // The autosave starts and holds the lane inside SS_SAVE_AS.
        fake.saveHold = CompletableDeferred()
        advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
        runCurrent()
        val edit = async { model.agentEdit(batch(), null) }
        runCurrent()
        assertTrue("the agent waits for the save in the lane", fake.edits.isEmpty())
        fake.saveHold!!.complete(Unit)
        fake.saveHold = null
        settle()
        edit.await()
        settle()
        assertEquals("the agent's write is what stays", "xlsx:{A1=typed, B2==1+2}", model.file.readText())
        assertTrue("nothing left unsaved", model.flush())
        assertEquals("xlsx:{A1=typed, B2==1+2}", model.file.readText())
    }

    /** I2: the note's Undo is Senko's only while nothing changed since; the user's own edit ends the note. */
    @Test fun theUsersEditEndsTheNote() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        model.agentEdit(batch(), null)
        settle()
        assertTrue(model.canUndoSenkoEdit)
        model.beginEdit()
        model.draft = TextFieldValue("mine")
        model.commit(SheetsModel.Move.NONE)
        settle()
        assertNull("the user's edit ends the note", model.senkoEdit)
        assertFalse(model.canUndoSenkoEdit)
        model.undoSenkoEdit()
        settle()
        assertEquals("nothing was undone", "mine", fake.cells["A1"])
        assertEquals("=1+2", fake.cells["B2"])
    }

    /** I4: the caller cancelled while the edit was in the lane: it still refreshes and shows the note. */
    @Test fun aCancelledCallerStillGetsTheRefreshAndTheNote() = runTest {
        val fake = FakeSheetsSession()
        val model = opened(fake)
        model.load()
        settle()
        fake.prepareHold = CompletableDeferred()
        val caller = launch { model.agentEdit(batch(), null) }
        runCurrent()
        caller.cancel()
        fake.prepareHold!!.complete(Unit)
        fake.prepareHold = null
        caller.join()
        settle()
        assertEquals("xlsx:{B2==1+2}", model.file.readText())
        assertNotNull("the note shows", model.senkoEdit)
        assertTrue(model.canUndoSenkoEdit)
    }

    @Test fun theMenuAndTheRibbonOfferAskSenko() = runTest {
        val model = opened(FakeSheetsSession())
        model.load()
        settle()
        assertTrue(model.menuItems.any { it.action == SheetAction.ASK && it.enabled })
        model.perform(SheetAction.ASK)
        assertTrue(model.askRequested)
        model.askRequested = false
        // The ribbon's button and the top bar's go through the same request.
        model.requestAsk()
        assertTrue(model.askRequested)
    }

    private companion object {
        /** The blocked batch both platforms' check-order tests use (iOS SheetsCommandTests): a copy, refused as `blocked`. */
        const val BLOCKED_BATCH = """[{"id":"edit.copy","params":{"range":"A1"}}]"""
    }
}
