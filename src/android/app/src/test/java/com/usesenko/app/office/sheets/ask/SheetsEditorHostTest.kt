package com.usesenko.app.office.sheets.ask

import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.FakeSheetsSession
import com.usesenko.app.office.sheets.SheetAction
import com.usesenko.app.office.sheets.SheetSaver
import com.usesenko.app.office.sheets.SheetsModel
import com.usesenko.app.office.sheets.SheetsSaves
import com.usesenko.app.office.sheets.agent.SheetsAgentCommand
import com.usesenko.app.office.sheets.agent.SheetsAgentEnvironment
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.io.File
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.UserDefinedFileAttributeView
import java.util.UUID
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * SheetsDocumentId and SheetsEditorHost on the real Sheets model over [FakeSheetsSession] (phase 3 Task 9, the Android
 * twin of iOS SheetsEditorHostTests): the id through renames, copies, saves and an `.xls`'s first save, on the host's
 * real extended attributes; the tool, prompt section and note; edits counted and one Undo replaying them all; the lock
 * from the first edit until `endMessage` (user edits only); the formula-bar draft; the revision-guarded Undo; stale
 * edits; closing mid-run; calls fired together running in order (R4); two spreadsheets. Scenarios ported from
 * SheetsAskModelTest and the iOS host's tests.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsEditorHostTest {
    /** The host's own extended attributes through NIO (macOS and Linux), and the inode; as the device's Os calls. */
    internal object NioAttributes : SheetsDocumentId.FileAttributes {
        private fun view(file: File) =
            Files.getFileAttributeView(file.toPath(), UserDefinedFileAttributeView::class.java, LinkOption.NOFOLLOW_LINKS)

        /** NIO adds Linux's `user.` namespace itself. */
        private fun key(name: String) = name.removePrefix("user.")

        override fun read(file: File, name: String): String? = runCatching {
            val view = view(file)
            if (key(name) !in view.list()) return null
            val buffer = ByteBuffer.allocate(view.size(key(name)))
            view.read(key(name), buffer)
            buffer.flip()
            Charsets.UTF_8.decode(buffer).toString()
        }.getOrNull()

        override fun write(file: File, name: String, value: String): Boolean =
            runCatching { view(file).write(key(name), ByteBuffer.wrap(value.toByteArray())) }.isSuccess

        override fun remove(file: File, name: String) {
            runCatching { view(file).delete(key(name)) }
        }

        override fun inode(file: File): Long? =
            runCatching { Files.getAttribute(file.toPath(), "unix:ino", LinkOption.NOFOLLOW_LINKS) as Long }.getOrNull()

        /** A copy that carries the attributes (a file manager's Duplicate, `cp -p`). */
        fun copyWithAttributes(from: File, to: File) {
            Files.copy(from.toPath(), to.toPath())
            val source = view(from)
            for (name in source.list()) {
                val buffer = ByteBuffer.allocate(source.size(name))
                source.read(name, buffer)
                buffer.flip()
                view(to).write(name, buffer)
            }
        }
    }

    /** Storage without extended attributes. */
    internal object NoAttributes : SheetsDocumentId.FileAttributes {
        override fun read(file: File, name: String): String? = null
        override fun write(file: File, name: String, value: String) = false
        override fun remove(file: File, name: String) = Unit
        override fun inode(file: File): Long? = null
    }

    private val root = OfficeFixtures.temporaryDirectory()
    private val docs = File(root, "Documents")
    private val store = DocumentStore(docs)
    private val models = mutableListOf<SheetsModel>()

    @Before fun setUp() {
        SheetsDocumentId.attributes = NioAttributes
    }

    @After fun tearDown() {
        Dispatchers.resetMain()
        SheetsSaves.reset()
        SheetsDocumentId.attributes = SheetsDocumentId.OsAttributes
        root.deleteRecursively()
    }

    // Helpers

    private fun blank(name: String = "Book", extension: String = "xlsx"): File = store.create(name, "original".toByteArray(), extension)

    private class Opened(val model: SheetsModel, val host: SheetsEditorHost, val fake: FakeSheetsSession)

    private var mainSet = false

    private suspend fun TestScope.open(
        name: String = "Book",
        extension: String = "xlsx",
        fake: FakeSheetsSession = FakeSheetsSession(),
        draftWaitMs: Long = SheetsEditorHost.DRAFT_WAIT_MS,
        editAllowed: () -> Boolean = { true },
    ): Opened {
        if (!mainSet) {
            Dispatchers.setMain(StandardTestDispatcher(testScheduler))
            mainSet = true
        }
        val file = blank(name, extension)
        val model = SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" })
        models += model
        model.load()
        settle()
        val host = SheetsEditorHost(model, backgroundScope, editAllowed = editAllowed, draftWaitMs = draftWaitMs)
        settle()
        return Opened(model, host, fake)
    }

    /** Runs what is queued, the autosave's wait included, and lets snapshot observers see the model's state. */
    private fun TestScope.settle() {
        repeat(3) {
            Snapshot.sendApplyNotifications()
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
        Snapshot.sendApplyNotifications()
        runCurrent()
    }

    private fun set(cell: String, input: String) = "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"$cell\",\"input\":\"$input\",\"sheet\":0}}]"

    private suspend fun call(host: SheetsEditorHost, args: JSONObject): EditorHostToolResult = host.handle(SheetsAsk.TOOL_NAME, args.toString())

    private suspend fun write(host: SheetsEditorHost, cell: String, input: String) =
        call(host, JSONObject().put("action", "edit").put("commands", set(cell, input)))

    private suspend fun outline(host: SheetsEditorHost) = call(host, JSONObject().put("action", "outline"))

    private suspend fun TestScope.end(host: SheetsEditorHost, outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        host.endMessage(outcome)
        host.settled()
        settle()
    }

    /** A user edit through the formula bar, as typing and Return. */
    private fun TestScope.userSets(model: SheetsModel, row: Int, col: Int, input: String) {
        model.select(row, col)
        model.beginEdit(input)
        model.commit(SheetsModel.Move.NONE)
        settle()
    }

    private fun code(result: EditorHostToolResult): String? = runCatching { JSONObject(result.text).optString("code") }.getOrNull()

    // Document id

    @Test fun theIdSurvivesARename() {
        val file = blank()
        assertNull(SheetsDocumentId.stored(file))
        val id = SheetsDocumentId.id(file)
        assertEquals("assigned on first ask", id, SheetsDocumentId.stored(file))
        assertEquals("and kept", id, SheetsDocumentId.id(file))
        val renamed = store.rename(file, "Budget 2027")
        assertEquals(id, SheetsDocumentId.id(renamed))
        assertEquals("Budget 2027.xlsx", SheetsDocumentId.fileFor(id, docs)?.name)
        assertNull("an unknown id finds nothing", SheetsDocumentId.fileFor(UUID.randomUUID().toString(), docs))
        renamed.delete()
        assertNull("a deleted file isn't found", SheetsDocumentId.fileFor(id, docs))
    }

    @Test fun aCopyMadeOutsideSenkoGetsANewId() {
        val file = blank()
        val id = SheetsDocumentId.id(file)
        val copy = File(docs, "Book copy.xlsx")
        NioAttributes.copyWithAttributes(file, copy)
        assertEquals("the copy carries the attribute", id, NioAttributes.read(copy, SheetsDocumentId.ATTRIBUTE))
        val copyId = SheetsDocumentId.id(copy)
        assertNotEquals("the copy gets its own id", id, copyId)
        assertEquals(copyId, SheetsDocumentId.stored(copy))
        assertEquals("the original keeps its id", id, SheetsDocumentId.id(file))
        assertEquals("Book.xlsx", SheetsDocumentId.fileFor(id, docs)?.name)
        assertEquals("Book copy.xlsx", SheetsDocumentId.fileFor(copyId, docs)?.name)
    }

    /** iOS review I3: a lone file whose inode changed (a restore, a safe-save that kept the attributes) is no copy. */
    @Test fun aLoneFileWhoseInodeChangedKeepsItsId() {
        val file = blank()
        val id = SheetsDocumentId.id(file)
        SheetsDocumentId.stampWrongInodeForTesting(file)
        assertEquals(id, SheetsDocumentId.stored(file))
        assertEquals("Book.xlsx", SheetsDocumentId.fileFor(id, docs)?.name)
        assertEquals(id, SheetsDocumentId.id(file))
        // Stamped again: a copy made now is told apart.
        val copy = File(docs, "Book copy.xlsx")
        NioAttributes.copyWithAttributes(file, copy)
        assertNotEquals(id, SheetsDocumentId.id(copy))
        assertEquals(id, SheetsDocumentId.id(file))
    }

    @Test fun anAtomicReplaceDropsTheAttributesAndKeepingPutsThemBack() {
        val file = blank()
        val id = SheetsDocumentId.id(file)
        store.overwrite(file, "plain".toByteArray())
        assertNull("the replace is a new file", SheetsDocumentId.stored(file))
        SheetsDocumentId.store(id, file)
        SheetsDocumentId.keeping(file) { store.overwrite(file, "kept".toByteArray()) }
        assertEquals(id, SheetsDocumentId.stored(file))
        assertEquals("stamped with the new file's inode", NioAttributes.inode(file).toString(), NioAttributes.read(file, SheetsDocumentId.INODE_ATTRIBUTE))
    }

    @Test fun theIdSurvivesSenkosSavesAndTheEditorsOwn() = runTest {
        val (model, host) = open().let { it.model to it.host }
        val id = host.documentRef.id
        host.beginMessage()
        val edit = write(host, "A1", "saved")
        assertTrue(edit.text, edit.success)
        end(host)
        assertEquals("Senko's edit writes the file atomically and keeps the id", id, SheetsDocumentId.stored(model.file))
        userSets(model, 1, 0, "user")
        assertTrue(model.flush())
        assertEquals("and so does the editor's own save", id, SheetsDocumentId.stored(model.file))
        assertEquals("Book.xlsx", SheetsDocumentId.fileFor(id, docs)?.name)
    }

    /** iOS review minor 1: an `.xls`'s first save makes an `.xlsx` beside it; the id moves to the file now edited. */
    @Test fun theIdMovesWithAnXlsToItsXlsx() = runTest {
        val opened = open("Old", extension = "xls")
        val xls = opened.model.file
        val id = opened.host.documentRef.id
        userSets(opened.model, 0, 0, "x")
        assertTrue(opened.model.flush())
        val xlsx = opened.model.file
        assertEquals("Old.xlsx", xlsx.name)
        assertNull(SheetsDocumentId.stored(xls))
        assertEquals(id, SheetsDocumentId.stored(xlsx))
        assertEquals("Old.xlsx", SheetsDocumentId.fileFor(id, docs)?.name)
        opened.host.sheetChanged()
        assertEquals("the ref keeps its id", id, opened.host.documentRef.id)
        assertTrue(opened.host.contextNote().startsWith("Spreadsheet: Old.xlsx\n"))
    }

    @Test fun storageWithoutAttributesGivesAnIdFromTheName() {
        SheetsDocumentId.attributes = NoAttributes
        val file = blank()
        val id = SheetsDocumentId.id(file)
        assertEquals(SheetsDocumentId.nameId(file), id)
        assertEquals("the same id every open", id, SheetsDocumentId.id(file))
        assertEquals("Book.xlsx", SheetsDocumentId.fileFor(id, docs)?.name)
    }

    // Surface

    @Test fun theToolIsSheetsAsksAndTheRefIsTheFile() = runTest {
        val (model, host) = open().let { it.model to it.host }
        assertSame("the same tool, so the schema can't drift", SheetsAsk.TOOL, host.tools.single())
        assertEquals("sheets", host.documentRef.kind)
        assertEquals(SheetsDocumentId.stored(model.file), host.documentRef.id)
        assertEquals("Book", host.documentRef.name)
        val prompt = host.promptSection
        assertTrue(prompt, prompt.startsWith(
            "You are inside the user's spreadsheet 'Book'. Change it only with senko_sheets; never recreate it as a file or " +
                "describe edits instead of making them, unless the user asks for a file. Read before you edit.",
        ))
        assertTrue(prompt, prompt.contains("- outline: ") && prompt.contains("- read: ") && prompt.contains("- edit: "))
        assertTrue(prompt, prompt.contains("ids are accepted:\n  cell.set {cell, input, sheet?}"))
        assertTrue(prompt, prompt.contains("  data.validate {cell, input}  review.workbookStatistics {}\nType numbers"))
        assertTrue(prompt, prompt.contains(SheetsAsk.COMMAND_LIST))
        assertTrue(prompt, prompt.contains("stale_revision") && prompt.contains("read it again"))
        assertTrue(prompt, prompt.contains("Don't save the document's contents to memory unless the user asks."))
        assertFalse("the chat keeps the conversation now", prompt.contains("Each request stands alone"))
        assertFalse(prompt.contains("{name}") || prompt.contains("{commands}"))
    }

    @Test fun theContextNoteIsTheAskContextText() = runTest {
        val (model, host) = open().let { it.model to it.host }
        model.select(1, 1)
        model.extendTo(8, 2)
        settle()
        assertEquals("Sheet1 · B2:C9", SheetsEditorHost.askContext(model))
        assertEquals("the host follows the editor itself", "Sheet1 · B2:C9", host.state.contextLine.value)
        assertEquals("Spreadsheet: Book.xlsx\nSheet1 · B2:C9", host.contextNote())
        host.setChip(withSelection = true)
        assertEquals("Sheet1 · B2:C9", host.state.chip.value?.label)
        assertEquals("Spreadsheet: Book.xlsx\nSheet1 · B2:C9\nSelected: Sheet1 · B2:C9 (range B2:C9)", host.contextNote())
        model.select(0, 0)
        settle()
        val note = host.contextNote()
        assertTrue("the chip stays as it was set: $note", note.contains("\nSheet1 · A1\nSelected: Sheet1 · B2:C9"))
        host.state.onRemoveChip()
        assertNull(host.state.chip.value)
        assertFalse(host.contextNote().contains("Selected"))
    }

    // Edits, Undo and the lock

    @Test fun editsAreCountedAndOneUndoReplaysThemAll() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        userSets(model, 9, 0, "mine")
        host.beginMessage()
        outline(host)
        val one = write(host, "A1", "one")
        assertTrue(one.text, one.success)
        val two = write(host, "A2", "two")
        assertTrue(two.text, two.success)
        assertEquals(2, host.edits)
        assertEquals("the lock is taken once", 1, host.holds)
        end(host)
        assertEquals(2, host.undoEdits)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.state.onUndo()
        settle()
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertNull("one Undo takes the whole message back", fake.cells["A1"] ?: fake.cells["A2"])
        assertEquals("Undo never removes the user's edit before Senko's", "mine", fake.cells["A10"])
    }

    @Test fun aMessageWithoutEditsKeepsThePreviousUndoAndANewOneReplacesIt() = runTest {
        val (_, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        write(host, "A1", "one")
        end(host)
        host.beginMessage()
        outline(host)
        end(host)
        assertEquals("reading doesn't drop the last Undo", EditorPanelUndo.Available, host.state.undo.value)
        host.beginMessage()
        outline(host)
        write(host, "B1", "two")
        end(host)
        assertEquals("only the latest message's edits", 1, host.undoEdits)
        host.undo()
        settle()
        assertEquals("one", fake.cells["A1"])
        assertNull(fake.cells["B1"])
    }

    @Test fun theLockBlocksUserInputFromTheFirstEditUntilEndMessage() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        outline(host)
        assertTrue("reading doesn't lock", model.editable)
        assertFalse(host.state.senkoEditing.value)
        userSets(model, 4, 0, "before")
        outline(host)
        val senko = write(host, "A1", "Senko")
        assertTrue(senko.text, senko.success)
        assertTrue(model.askHolding)
        assertFalse("the user's input waits", model.editable)
        assertTrue("Ask Senko stays reachable", model.canAsk)
        assertTrue(host.state.senkoEditing.value)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        model.select(4, 0)
        model.perform(SheetAction.CLEAR)
        model.select(5, 0)
        model.beginEdit("locked")
        assertFalse("the formula bar doesn't open", model.editing)
        model.undo()
        settle()
        assertNull("a user edit doesn't land while Senko edits", fake.cells["A6"])
        assertEquals("nor does the user's Undo", "Senko", fake.cells["A1"])
        assertEquals("nor Clear Contents", "before", fake.cells["A5"])
        model.select(2, 2)
        settle()
        assertEquals("selecting stays allowed", "C3", model.nameBox)
        val second = write(host, "A2", "more")
        assertTrue("the holder still edits: ${second.text}", second.success)
        end(host, EditorMessageOutcome.STOPPED)
        assertFalse(model.askHolding)
        assertTrue(model.editable)
        assertFalse(host.state.senkoEditing.value)
        userSets(model, 6, 0, "after")
        assertEquals("after", fake.cells["A7"])
        assertEquals("before", fake.cells["A5"])
    }

    /**
     * iOS review I1: the lock covers the user's input only. Another senko-sheets call (the main chat, the guest shell)
     * still finds the open editor at once, and Copy, PDF, selecting and Ask Senko keep working.
     */
    @Test fun whileHeldOtherSenkoSheetsCallsAndReadsStillWork() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        write(host, "A1", "Senko")
        assertTrue(model.askHolding)
        assertTrue("held is still open", model.isOpen)
        val env = SheetsAgentEnvironment(
            documentsDir = docs, openEditor = { f -> model.takeIf { f.canonicalFile == model.file.canonicalFile } },
            openSession = { _, _ -> error("no headless session: the editor answers") }, createSession = { FakeSheetsSession() },
        )
        val read = SheetsAgentCommand.run(listOf("read", "Book", "--range", "A1"), env)
        assertNull(read.message, read.code)
        assertEquals("read through the editor", true, read.data?.optBoolean("open"))
        // Another chat's edit goes through too: the hold blocks the user, not senko-sheets.
        val other = SheetsAgentCommand.run(listOf("edit", "Book", "--commands", set("D1", "other")), env)
        assertNull(other.message, other.code)
        assertEquals("other", fake.cells["D1"])
        val items = model.menuItems.associate { it.action to it.enabled }
        assertEquals("Copy stays enabled", true, items[SheetAction.COPY])
        assertEquals("Ask Senko stays enabled", true, items[SheetAction.ASK])
        assertEquals("Cut is an edit", false, items[SheetAction.CUT])
        assertEquals("Paste is an edit", false, items[SheetAction.PASTE])
        model.copy(cut = false)
        settle()
        assertTrue("Copy works while held", fake.log.any { it.startsWith("edit.copy") })
        assertNotNull("PDF works while held", model.pdf())
        model.select(1, 0)
        assertEquals("moving the selection stays allowed", "A2", model.nameBox)
        end(host)
    }

    /**
     * iOS review I2: the user is typing in the formula bar when Senko's first edit comes. The hold waits for the draft,
     * which the user then commits: it lands, and Senko's edit (read before it) is refused stale.
     */
    @Test fun aDraftCommittedWhileTheFirstEditWaitsIsKept() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        model.select(4, 1)
        settle()
        host.beginMessage()
        outline(host)
        model.beginEdit("kept")
        assertTrue(model.editing)
        val senko = async { write(host, "A1", "Senko") }
        runCurrent()
        advanceTimeBy(200)
        runCurrent()
        assertFalse("the hold waits for the formula bar", model.askHolding)
        model.commit(SheetsModel.Move.NONE)
        val result = senko.await()
        end(host)
        assertEquals("the user's draft is never lost", "kept", fake.cells["B5"])
        assertFalse("the user's edit came after Senko's read: re-read first. ${result.text}", result.success)
        assertEquals(result.text, "stale_revision", code(result))
        assertNull(fake.cells["A1"])
        assertFalse(model.askHolding)
    }

    /** iOS fix round 2: a formula bar still open after the wait is never committed for the user: `busy`, nothing held. */
    @Test fun aDraftLeftOpenRefusesTheEditAndStaysOpen() = runTest {
        val (model, host, fake) = open(draftWaitMs = 100).let { Triple(it.model, it.host, it.fake) }
        model.select(4, 1)
        settle()
        host.beginMessage()
        model.beginEdit("mine")
        val result = write(host, "A1", "Senko")
        assertFalse(result.success)
        assertEquals(result.text, "busy", code(result))
        assertTrue(result.text, result.text.contains("finish typing"))
        assertTrue("the formula bar stays open", model.editing)
        assertEquals("the draft is untouched", "mine", model.draft.text)
        assertFalse(model.askHolding)
        assertFalse(host.state.senkoEditing.value)
        end(host)
        assertTrue("nothing was written", fake.cells.isEmpty())
        model.commit(SheetsModel.Move.NONE)
        settle()
        assertEquals("the user still commits their own draft", "mine", fake.cells["B5"])
    }

    /**
     * Review I1: the user commits two cells while the lane is busy (the first still running, the second queued behind
     * it) when Senko's first edit comes. The hold waits until both have landed: the queued one isn't dropped by the
     * lane's guard for a held sheet, and Senko's edit (no read yet) goes out after them.
     */
    @Test fun theFirstEditWaitsForTheUsersQueuedChanges() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        val lane = CompletableDeferred<Unit>()
        fake.hold = lane
        model.select(0, 1)
        model.beginEdit("first")
        model.commit(SheetsModel.Move.NONE)
        model.select(1, 1)
        model.beginEdit("second")
        model.commit(SheetsModel.Move.NONE)
        runCurrent()
        assertTrue("the user's changes are queued", model.hasQueuedChanges)
        val senko = async(start = CoroutineStart.UNDISPATCHED) { write(host, "A1", "Senko") }
        runCurrent()
        advanceTimeBy(1_000)
        runCurrent()
        assertFalse("the hold waits for the user's queued changes", model.askHolding)
        assertEquals(0, host.holds)
        lane.complete(Unit)
        val result = senko.await()
        assertTrue(result.text, result.success)
        end(host)
        assertEquals("first", fake.cells["B1"])
        assertEquals("the queued change isn't dropped", "second", fake.cells["B2"])
        assertEquals("Senko", fake.cells["A1"])
        assertEquals(1, host.holds)
    }

    /** Review minor 2: a user change still queued is the step the first undo would take back, so Undo waits it out. */
    @Test fun undoIsOffWhileAUserChangeIsQueued() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        write(host, "A1", "Senko")
        end(host)
        assertTrue(host.canUndo)
        val lane = CompletableDeferred<Unit>()
        fake.hold = lane
        model.select(4, 4)
        model.beginEdit("mine")
        model.commit(SheetsModel.Move.NONE)
        runCurrent()
        assertTrue(model.hasQueuedChanges)
        assertFalse("not while the user's change is queued", host.canUndo)
        host.state.onUndo()
        runCurrent()
        lane.complete(Unit)
        settle()
        host.settled()
        settle()
        assertEquals("the user's change is kept", "mine", fake.cells["E5"])
        assertEquals("and Senko's edit isn't undone under it", "Senko", fake.cells["A1"])
        assertEquals(EditorPanelUndo.Unavailable("The sheet changed since, so Undo is off."), host.state.undo.value)
    }

    /** Review minor 4: an edit already running when the editor closes isn't counted, so the late end changes nothing. */
    @Test fun anEditRunningWhenTheEditorClosesIsntCounted() = runTest {
        val (_, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        write(host, "A1", "one")
        write(host, "A2", "two")
        val prepared = CompletableDeferred<Unit>()
        fake.prepareHold = prepared
        val late = async(start = CoroutineStart.UNDISPATCHED) { write(host, "A3", "three") }
        runCurrent()
        host.abandon()
        assertEquals(2, host.undoEdits)
        prepared.complete(Unit)
        late.await()
        host.endMessage(EditorMessageOutcome.STOPPED)
        host.settled()
        assertEquals("the late end keeps the message's two edits", 2, host.undoEdits)
    }

    @Test fun undoIsGuardedByRevision() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        write(host, "A1", "Senko")
        end(host)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertTrue(host.canUndo)
        userSets(model, 5, 5, "mine")
        assertEquals(EditorPanelUndo.Unavailable("The sheet changed since, so Undo is off."), host.state.undo.value)
        assertFalse(host.canUndo)
        host.undo()
        settle()
        assertEquals("Undo never undoes the user's later work", "Senko", fake.cells["A1"])
        assertEquals("mine", fake.cells["F6"])
    }

    @Test fun aStaleEditIsRefusedWithReReadGuidance() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        outline(host)
        userSets(model, 0, 1, "user")
        val stale = write(host, "A1", "Senko")
        assertFalse(stale.success)
        assertEquals(stale.text, "stale_revision", code(stale))
        assertTrue(stale.text, stale.text.contains("Read it again"))
        assertFalse("a refused first edit doesn't lock the user out", model.askHolding)
        assertFalse(host.state.senkoEditing.value)
        val blind = write(host, "A1", "Senko")
        assertEquals("never retried blindly", "stale_revision", code(blind))
        call(host, JSONObject().put("action", "read").put("range", "A1:B2"))
        val retry = write(host, "A1", "Senko")
        assertTrue(retry.text, retry.success)
        end(host)
        assertEquals(1, host.undoEdits)
        host.undo()
        settle()
        assertNull(fake.cells["A1"])
        assertEquals("the user's edit was never merged into Senko's", "user", fake.cells["B1"])
    }

    /** Task 7 review I2 (the Slides torn read): a user change queued during a read lands after it, and Senko's edit is stale. */
    @Test fun aReadTakesTheContentAndItsRevisionTogether() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        val reply = fake.agentReply
        var once = true
        fake.agentReply = { request ->
            if (once && request.optString("op") == "read") {
                once = false
                // The user commits a cell while Senko reads: the change waits for the lane, behind the read.
                model.select(3, 3)
                model.beginEdit("user")
                model.commit(SheetsModel.Move.NONE)
            }
            reply(request)
        }
        val read = call(host, JSONObject().put("action", "read").put("range", "A1"))
        assertTrue(read.text, read.success)
        settle()
        assertEquals("user", fake.cells["D4"])
        val edit = write(host, "A1", "Senko")
        assertEquals("Senko read before the user's change: ${edit.text}", "stale_revision", code(edit))
        end(host)
    }

    @Test fun notAllowedRefusesAndNeverHolds() = runTest {
        val (model, host, fake) = open(editAllowed = { false }).let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        val refused = write(host, "A1", "Senko")
        assertEquals("permission", code(refused))
        assertTrue(refused.text, refused.text.contains("Not Allowed"))
        assertFalse(model.askHolding)
        assertTrue(fake.cells.isEmpty())
        end(host)
    }

    @Test fun closingMidRunSettles() = runTest {
        val (model, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.beginMessage()
        write(host, "A1", "one")
        write(host, "A2", "two")
        assertTrue(model.askHolding)
        // The editor goes away while the message still runs: the host lets go out of turn.
        host.abandon()
        assertTrue(host.detached)
        assertFalse(model.askHolding)
        assertTrue(model.editable)
        assertFalse(host.state.senkoEditing.value)
        assertEquals("the message's edits are the panel's Undo", EditorPanelUndo.Available, host.state.undo.value)
        val late = write(host, "A3", "late")
        assertFalse("a call that outlives the close never takes the sheet back", late.success)
        assertFalse(model.askHolding)
        host.endMessage(EditorMessageOutcome.STOPPED)
        host.settled()
        assertEquals("the late end changes nothing", 2, host.undoEdits)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        settle()
        assertTrue(fake.cells.isEmpty())
    }

    @Test fun theEditorClosingMidMessageStillSettles() = runTest {
        val (model, host) = open().let { it.model to it.host }
        host.beginMessage()
        write(host, "A1", "one")
        model.close()
        val late = write(host, "A2", "two")
        settle()
        assertFalse("the editor closed", late.success)
        assertEquals("closed", code(late))
        host.endMessage(EditorMessageOutcome.STOPPED)
        host.settled()
        settle()
        assertFalse(model.askHolding)
        assertFalse(host.state.senkoEditing.value)
        assertEquals(1, host.undoEdits)
        assertEquals("nothing to undo in a closed editor", EditorPanelUndo.None, host.state.undo.value)
        assertEquals("the same file name as while open", "Spreadsheet: Book.xlsx\nThe spreadsheet isn't open.", host.contextNote())
    }

    /**
     * Ruling R4: the chat runs a turn's calls in parallel (up to 10). Fired together, they run one after the other in the
     * host, in the order they came, each at the last one's revision: no stale refusal, one lock, one Undo.
     */
    @Test fun callsFiredTogetherRunInOrderWithoutInterleaving() = runTest {
        val (_, host, fake) = open().let { Triple(it.model, it.host, it.fake) }
        host.trace = mutableListOf()
        host.beginMessage()
        outline(host)
        val calls = (1..6).map { index ->
            val batch = "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"A$index\",\"input\":\"$index\",\"sheet\":0}}," +
                "{\"id\":\"cell.set\",\"params\":{\"cell\":\"C1\",\"input\":\"$index\",\"sheet\":0}}]"
            // Started at once, as the chat fires a turn's calls: each is queued in the host before the next is made.
            async(start = CoroutineStart.UNDISPATCHED) {
                host.handle(SheetsAsk.TOOL_NAME, JSONObject().put("action", "edit").put("commands", batch).toString())
            }
        }
        host.endMessage(EditorMessageOutcome.COMPLETED)
        val results = calls.map { it.await() }
        host.settled()
        assertTrue(results.joinToString("\n") { it.text }, results.all { it.success })
        val revisions = results.map { JSONObject(it.text).getLong("revision") }
        assertEquals("applied in the order they came", revisions.sorted(), revisions)
        assertEquals(6, revisions.toSet().size)
        // Outline, then six edits: each one ended before the next started.
        assertEquals((0 until 7).flatMap { listOf("start $it", "end $it") }, host.trace)
        assertEquals(1, host.holds)
        assertEquals("the last call came last", "6", fake.cells["C1"])
        assertEquals("the end ran after the last call", 6, host.undoEdits)
        settle()
        host.undo()
        settle()
        for (index in 1..6) assertNull("A$index", fake.cells["A$index"])
    }

    @Test fun twoHostsEditOnlyTheirOwnSpreadsheets() = runTest {
        val book = open("Book")
        val other = open("Other")
        assertNotEquals(book.host.documentRef, other.host.documentRef)
        book.host.beginMessage()
        other.host.beginMessage()
        write(book.host, "A1", "book")
        write(other.host, "A1", "other")
        assertTrue(book.model.askHolding && other.model.askHolding)
        end(book.host)
        assertFalse(book.model.askHolding)
        assertTrue("one host's end never lets another's sheet go", other.model.askHolding)
        // An old host can't let go of a hold it doesn't own.
        other.model.releaseAsk(book.host)
        assertTrue(other.model.askHolding)
        end(other.host)
        assertEquals("book", book.fake.cells["A1"])
        assertEquals("other", other.fake.cells["A1"])
    }

    @Test fun refusedEditsLetGoOnlyBeforeAnEditLanded() = runTest {
        val (model, host) = open().let { it.model to it.host }
        host.beginMessage()
        val refused = call(host, JSONObject().put("action", "edit"))
        assertEquals("invalid", code(refused))
        val unknown = host.handle("senko_slides", JSONObject().put("action", "outline").toString())
        assertEquals("invalid", code(unknown))
        val save = JSONArray().put(JSONObject().put("id", "file.save").put("params", JSONObject())).toString()
        val blocked = call(host, JSONObject().put("action", "edit").put("commands", save))
        assertEquals("blocked", code(blocked))
        assertFalse("a refused first edit lets the sheet go", model.askHolding)
        assertTrue(write(host, "A1", "x").success)
        val blockedLater = call(host, JSONObject().put("action", "edit").put("commands", save))
        assertEquals("blocked", code(blockedLater))
        assertTrue("a refusal after a landed edit keeps the hold", model.askHolding)
        end(host)
        assertFalse(model.askHolding)
        assertEquals("the landed edit is the Undo", 1, host.undoEdits)
    }
}
