package com.usesenko.app.office.docs.ask

import com.usesenko.app.office.core.DocsCommand
import com.usesenko.app.office.core.DocsEnvironment
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.core.OfficeDocumentId
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelChip
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.lang.ref.WeakReference
import java.util.UUID

/**
 * DocsEditorHost on a fake editor ([FakeDocsAskHost]) (phase 5 Task 5): the tool, prompt section and note; the lazy mark
 * and lock; one Undo step per message on every way out; the guarded panel Undo; the user's typing before and during
 * Senko's message; stale ids and the re-read; close mid-edit; the chat's `senko-docs` on the open document (routing);
 * the owner token, the abandoned host and two documents at once. The editor's own lock (OfficeEditorModel, WordCraft)
 * is DocsAskLockTest's, on the device. iOS twin: DocsEditorHostTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class DocsEditorHostTest {
    private val root = OfficeFixtures.temporaryDirectory()
    private val docs = File(root, "Documents").apply { mkdirs() }
    private var allowed = true
    private val inputs = mutableMapOf<String, String>()

    @Before fun setUp() {
        OfficeDocumentId.attributes = DocsDocumentIdTest.NioAttributes
    }

    @After fun tearDown() {
        OfficeDocumentId.attributes = OfficeDocumentId.OsAttributes
        root.deleteRecursively()
    }

    private fun document(name: String = "Report"): File = File(docs, "$name.docx").apply { writeText("docx") }

    private fun TestScope.host(editor: FakeDocsAskHost = FakeDocsAskHost(document()), chat: String? = CHAT) =
        DocsEditorHost(editor, UUID.randomUUID().toString(), backgroundScope, editAllowed = { allowed }).also { it.chatSessionID = { chat } }

    private suspend fun DocsEditorHost.call(args: JSONObject): EditorHostToolResult = handle(DocsAsk.TOOL_NAME, args.toString())
    private suspend fun DocsEditorHost.edit(ops: String) = call(JSONObject().put("action", "edit").put("ops", ops))
    private suspend fun DocsEditorHost.append(markdown: String) = call(JSONObject().put("action", "append").put("markdown", markdown))
    private suspend fun DocsEditorHost.read() = call(JSONObject().put("action", "read"))
    private suspend fun DocsEditorHost.outline() = call(JSONObject().put("action", "outline"))

    private suspend fun DocsEditorHost.end(outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        endMessage(outcome)
        settled()
    }

    private fun replace(id: String, markdown: String) = """[{"op":"replace","id":"$id","markdown":"$markdown"}]"""

    private fun code(result: EditorHostToolResult): String = JSONObject(result.text).optString("code")

    /** `senko-docs` as the shell runs it for chat [session]: the host of that chat's running message, else the editor. */
    private fun env(editor: FakeDocsAskHost, session: String?) = DocsEnvironment(
        documentsDir = docs, template = { ByteArray(0) }, readInput = { inputs[it] }, resolveOutput = { null },
        openDocument = { f -> DocsEditorHost.messageHost(f, session) ?: editor.model.takeIf { f.canonicalFile == editor.file.canonicalFile } },
        showInEditor = { DocsShowResult.SHOWN }, openCore = { _, _ -> throw IllegalStateException("the document is open") },
    )

    private suspend fun senkoDocs(editor: FakeDocsAskHost, session: String?, vararg args: String): DocsCommand.Output =
        DocsCommand.run(args.toList(), env(editor, session))

    private suspend fun senkoDocsEdit(editor: FakeDocsAskHost, session: String?, ops: String): DocsCommand.Output {
        val path = "/in/${inputs.size}.json"
        inputs[path] = ops
        return senkoDocs(editor, session, "edit", editor.file.name, "--ops", path)
    }

    // Surface

    @Test fun theToolPromptAndRef() = runTest {
        val editor = FakeDocsAskHost(document("Q3 Report"))
        val host = host(editor)
        assertSame("the shared tool (DocsAskTest checks it against agent-prompts.json)", DocsAsk.TOOL, host.tools.single())
        assertEquals("docs", host.documentRef.kind)
        assertEquals(host.documentId, host.documentRef.id)
        assertEquals("Q3 Report", host.documentRef.name)
        assertEquals(DocsAsk.promptSection("Q3 Report"), host.promptSection)
        assertEquals("the context line is the word count", "3 words", host.state.contextLine.value)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    @Test fun theNoteHasTheWordsTheCursorAndTheChip() = runTest {
        val editor = FakeDocsAskHost(document(), listOf("Title here", "Body one", "Body two"))
        editor.cursor = 1
        val host = host(editor)
        assertEquals("Document: Report\nWords: 6\nCursor: block ${editor.id(1)} (Normal)", host.contextNote())
        editor.selected = DocsAskSelection("one\nBody", 1, 2)
        host.setChip(withSelection = true)
        host.settled()
        assertEquals(EditorPanelChip("Selection · 2 words"), host.state.chip.value)
        assertEquals(
            "Document: Report\nWords: 6\nCursor: block ${editor.id(1)} (Normal)\nSelected: Selection · 2 words, blocks ${editor.id(1)}, ${editor.id(2)}: \"one\nBody\"",
            host.contextNote(),
        )
        host.state.onRemoveChip()
        assertNull(host.state.chip.value)
        assertFalse("✕ drops the line", host.contextNote().contains("Selected:"))
        editor.selected = null
        host.setChip(withSelection = true)
        host.settled()
        assertNull("a caret makes no chip", host.state.chip.value)
        editor.cursor = null
        assertEquals("Document: Report\nWords: 6", host.contextNote())
        editor.open = false
        assertEquals("Document: Report\nThe document isn't open.", host.contextNote())
        assertEquals("closed", code(host.outline()))
    }

    @Test fun anotherToolOrActionIsRefused() = runTest {
        val host = host()
        assertEquals(DocsAsk.Refusal.UNKNOWN_TOOL, JSONObject(host.handle("senko_sheets", "{}").text).getString("message"))
        assertEquals(DocsAsk.Refusal.UNKNOWN_ACTION, JSONObject(host.call(JSONObject().put("action", "save")).text).getString("message"))
    }

    // The mark, the lock and one Undo per message

    @Test fun readsTakeNoLock() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        val outline = host.outline()
        assertTrue(outline.text, outline.success)
        assertEquals(editor.ids, JSONObject(outline.text).getJSONArray("blocks").let { a -> List(a.length()) { a.getJSONObject(it).getString("id") } })
        val read = host.read()
        assertTrue(read.success)
        assertEquals("markdown", JSONObject(read.text).getString("format"))
        assertTrue(JSONObject(read.text).getString("content").contains("<!-- b:${editor.id(0)} -->"))
        assertFalse(host.holding)
        assertEquals(0, host.marks)
        assertEquals(0, editor.holds)
        host.end()
        assertEquals("nothing to unmark", 0, host.unmarks)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    @Test fun theFirstChangeTakesTheMarkAndTheLockOnceAndAMessageIsOneStep() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val depth = editor.undoDepth
        host.beginMessage()
        val edit = host.edit(replace(editor.id(1), "2"))
        assertTrue(edit.text, edit.success)
        assertTrue(JSONObject(edit.text).getBoolean("ok"))
        assertTrue("held", host.holding && editor.held)
        assertTrue("the panel collapses", host.state.senkoEditing.value)
        val append = host.append("Four")
        assertTrue(append.text, append.success)
        assertEquals(1, host.marks)
        assertEquals(1, host.holds)
        assertEquals(listOf("One", "2", "Three", "Four"), editor.text)
        assertEquals("the file has each change", "One\n2\nThree\nFour", editor.onDisk)
        val savesBefore = editor.saves
        host.end()
        assertEquals(1, host.squashes)
        assertEquals("one step for the message", depth + 1, editor.undoDepth)
        assertFalse(host.holding || editor.held)
        assertFalse(host.state.senkoEditing.value)
        assertEquals("saved once after the squash", savesBefore + 1, editor.saves)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertEquals(editor.revision, host.revisionAfter)
        assertTrue(host.canUndo)
        host.state.onUndo()
        host.settled()
        assertEquals("the panel's Undo takes the whole message back", listOf("One", "Two", "Three"), editor.text)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    @Test fun undoAfterAUserChangeIsOffAndKeepsTheTyping() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        host.edit(replace(editor.id(2), "3"))
        host.end()
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertTrue(editor.userTypes(0, " typed"))
        host.documentChanged()
        assertEquals(EditorPanelUndo.Unavailable("The document changed since, so Undo is off."), host.state.undo.value)
        assertFalse(host.canUndo)
        host.undo()
        assertEquals("Undo never removes the user's typing", listOf("One typed", "Two", "3"), editor.text)
    }

    /**
     * Final review I1: a reload starts WordCraft's revision over at 1, so the user's typing after it can bring the revision
     * back to the squash's. The panel's Undo must stay off: it would undo the user's own typing.
     */
    @Test fun thePanelUndoIsOffAfterAReloadEvenAtTheSameRevision() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        assertTrue(host.edit(replace(editor.id(1), "2")).success)
        host.end()
        val after = host.revisionAfter!!
        assertTrue(host.canUndo)
        editor.reload(listOf("Theirs"))
        host.documentChanged()
        var typed = 0
        while (editor.revision < after) {
            assertTrue(editor.userTypes(0, "${typed++}"))
            host.documentChanged()
        }
        assertEquals("the user's typing brought the revision back to the squash's", after, editor.revision)
        assertFalse("no panel Undo after a reload", host.canUndo)
        assertFalse(host.state.undo.value == EditorPanelUndo.Available)
        val typedText = editor.text.toList()
        host.state.onUndo()
        host.settled()
        assertEquals("the panel's Undo never takes the user's typing", typedText, editor.text)
    }

    @Test fun theUserTypesFreelyBeforeTheFirstChangeAndNotAfterIt() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        host.read()
        assertTrue("before Senko's first change the user types", editor.userTypes(0, "!"))
        host.append("Four")
        assertFalse("from it on, typing is refused", editor.userTypes(0, "?"))
        assertFalse("and so is the editor's Undo (R3)", editor.userUndo())
        host.end()
        assertTrue("after the message, typing works again", editor.userTypes(0, "?"))
        assertEquals(listOf("One!?", "Two", "Three", "Four"), editor.text)
    }

    @Test fun everyOutcomeSquashesAndLetsGo() = runTest {
        for (outcome in EditorMessageOutcome.entries) {
            val editor = FakeDocsAskHost(document(outcome.name))
            val host = host(editor)
            val depth = editor.undoDepth
            host.beginMessage()
            host.append("A")
            host.append("B")
            host.end(outcome)
            assertEquals(outcome.name, 1, host.squashes)
            assertEquals(outcome.name, depth + 1, editor.undoDepth)
            assertFalse(outcome.name, editor.held)
            assertEquals(outcome.name, EditorPanelUndo.Available, host.state.undo.value)
        }
    }

    @Test fun aTurnsParallelCallsShareOneMark() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val depth = editor.undoDepth
        host.beginMessage()
        val results = listOf("A", "B", "C").map { async { host.append(it) } }.awaitAll()
        assertTrue(results.all { it.success })
        assertEquals(1, host.marks)
        assertEquals(1, host.holds)
        host.end()
        assertEquals(depth + 1, editor.undoDepth)
        assertEquals(listOf("One", "Two", "Three", "A", "B", "C"), editor.text)
    }

    @Test fun aRefusedChangeUnmarksLetsGoAndBringsThePreviousUndoBack() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        host.append("Four")
        host.end()
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        val depth = editor.undoDepth
        host.beginMessage()
        val refused = host.edit(replace("9-gone", "x"))
        assertFalse(refused.success)
        assertEquals("stale_ids", code(refused))
        assertFalse("the user isn't locked out by a change that never happened", host.holding || editor.held)
        assertFalse(editor.marked)
        assertEquals(1, host.unmarks)
        assertEquals("the previous message's Undo is back", EditorPanelUndo.Available, host.state.undo.value)
        host.end()
        assertEquals("history untouched", depth, editor.undoDepth)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertTrue(host.canUndo)
    }

    @Test fun aBatchThatChangesNothingAddsNoStep() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val depth = editor.undoDepth
        host.beginMessage()
        val same = host.edit(replace(editor.id(0), "One"))
        assertTrue(same.text, same.success)
        assertFalse(host.holding)
        host.end()
        assertEquals(depth, editor.undoDepth)
        assertEquals(0, host.squashes)
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    @Test fun aSquashRefusedOverSeveralStepsTurnsUndoOffAndOverOneKeepsIt() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        editor.failSquash = true
        host.beginMessage()
        host.append("A")
        host.append("B")
        host.end()
        assertFalse(editor.held)
        assertFalse("the mark goes", editor.marked)
        assertEquals(EditorPanelUndo.Unavailable("The document changed since, so Undo is off."), host.state.undo.value)
        host.beginMessage()
        host.append("C")
        host.end()
        assertEquals("one step is its own Undo", EditorPanelUndo.Available, host.state.undo.value)
    }

    @Test fun thePermissionAtNotAllowedChangesNothing() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        allowed = false
        host.beginMessage()
        val refused = host.append("x")
        assertEquals("permission", code(refused))
        assertEquals(DocsAsk.Refusal.PERMISSION, JSONObject(refused.text).getString("message"))
        assertFalse(editor.held)
        assertTrue("reads still work", host.read().success)
        host.end()
    }

    // Stale ids (Review Focus 1 and 4; ruling R2)

    @Test fun aStaleEditCarriesTheIdsAndTheReReadGuidance() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        val seen = editor.id(1)
        assertTrue(editor.userTypes(1, "!"))
        val refused = host.edit(replace(seen, "2"))
        assertEquals("stale_ids", code(refused))
        assertEquals("Document changed, run `senko-docs read` again: $seen. ${DocsAsk.Refusal.STALE_IDS}", JSONObject(refused.text).getString("message"))
        assertEquals("the user's typing is kept", "Two!", editor.text[1])
        host.end()
    }

    /** R2, scripted: edit (stale) → refused → read (sees the user's typing) → edit (fresh ids): the second edit lands as one step. */
    @Test fun aScriptedTurnReReadsAfterStaleIdsAndItsSecondEditLands() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val read = editor.id(1)
        assertTrue("the user types after Senko's read", editor.userTypes(1, " typed"))
        val depth = editor.undoDepth
        // The model's turns: each answers the previous tool result, as a scripted chat model does.
        val turns: List<(String?) -> JSONObject?> = listOf(
            { _ -> JSONObject().put("action", "edit").put("ops", replace(read, "Second")) },
            { last ->
                assertTrue("told to read again: $last", last!!.contains(DocsAsk.Refusal.STALE_IDS))
                JSONObject().put("action", "read")
            },
            { last ->
                val content = JSONObject(last!!).getString("content")
                assertTrue("the read sees the typing", content.contains("Two typed"))
                val fresh = Regex("<!-- b:([^ ]+) -->\nTwo typed").find(content)!!.groupValues[1]
                assertTrue("never the same ops again", fresh != read)
                JSONObject().put("action", "edit").put("ops", replace(fresh, "Second"))
            },
        )
        host.beginMessage()
        var last: String? = null
        val results = mutableListOf<EditorHostToolResult>()
        for (turn in turns) {
            val args = turn(last) ?: break
            results += host.call(args)
            last = results.last().text
        }
        host.end()
        assertEquals(listOf(false, true, true), results.map { it.success })
        assertEquals(listOf("One", "Second", "Three"), editor.text)
        assertEquals("the message is one step", depth + 1, editor.undoDepth)
        assertEquals("the refusal dropped its mark; the fresh edit marked again", 2, host.marks)
        assertEquals(1, host.unmarks)
        host.state.onUndo()
        host.settled()
        assertEquals("its Undo leaves the user's typing", listOf("One", "Two typed", "Three"), editor.text)
    }

    // Close mid-edit (Review Focus 2)

    @Test fun anEditorClosedMidEditSquashesLetsGoAndKeepsTheEdits() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val depth = editor.undoDepth
        host.beginMessage()
        host.append("Four")
        host.append("Five")
        host.abandon()
        assertTrue(host.detached)
        assertFalse("the lock and the autosave hold go", editor.held)
        assertEquals("squashed out of turn", 1, host.squashes)
        assertEquals(depth + 1, editor.undoDepth)
        assertTrue("the file has Senko's edits", editor.onDisk.endsWith("Four\nFive"))
        host.end(EditorMessageOutcome.STOPPED)
        assertEquals("the message's own end changes nothing", 1, host.squashes)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.beginMessage()
        assertEquals("a late call is refused closed", "closed", code(host.append("Late")))
        assertNull("and the chat's writes no longer come here", DocsEditorHost.messageHost(editor.file, CHAT))
        assertFalse(editor.held)
    }

    @Test fun abandonWithNothingHeldDetaches() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.abandon()
        assertTrue(host.detached)
        assertEquals(0, host.squashes)
        host.beginMessage()
        assertEquals("closed", code(host.append("x")))
        assertEquals(0, editor.holds)
    }

    // The file changed outside Senko (review M1, fix round 2)

    @Test fun anOutsideChangeRefusesSenkosWriteAndIsCheckedNowOrAfterTheHold() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        editor.changeOutside(listOf("Theirs"))
        host.beginMessage()
        val refused = host.append("Mine")
        assertEquals("conflict", code(refused))
        assertEquals(DocsAsk.Refusal.CHANGED_OUTSIDE, JSONObject(refused.text).getString("message"))
        assertFalse(editor.held)
        assertEquals("checked right away: nothing was held", 1, editor.outsideChecks)
        assertEquals(listOf("Theirs"), editor.text)
        host.end()
        host.beginMessage()
        assertTrue("Senko's next write goes through", host.append("Mine").success)
        editor.changeOutside(listOf("Later"))
        assertEquals("conflict", code(host.append("Again")))
        assertEquals("held: the check waits for the hold to end", 1, editor.outsideChecks)
        assertTrue(editor.held)
        host.end()
        assertEquals(2, editor.outsideChecks)
    }

    // The chat's senko-docs on this document (Review Focus 3)

    @Test fun aSameChatSenkoDocsEditLandsInTheSameStepWithNoBanner() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val depth = editor.undoDepth
        host.beginMessage()
        host.append("Four")
        val out = senkoDocsEdit(editor, CHAT, replace(editor.id(0), "Uno"))
        assertEquals(out.message, 0, out.exit)
        assertEquals(1, editor.routedWrites)
        assertFalse("no banner", editor.bannerRaised)
        assertEquals("one mark", 1, host.marks)
        host.end()
        assertEquals("one step", depth + 1, editor.undoDepth)
        assertEquals(listOf("Uno", "Two", "Three", "Four"), editor.text)
        assertEquals("the command wrote the file", "Uno\nTwo\nThree\nFour", editor.file.readText())
    }

    @Test fun aSameChatSenkoDocsWriteFirstTakesTheLock() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        val out = senkoDocs(editor, CHAT, "append", editor.file.name, "--markdown", "/in/more.md".also { inputs[it] = "More" })
        assertEquals(out.message, 0, out.exit)
        assertTrue(host.holding && editor.held)
        assertEquals(1, host.marks)
        assertFalse(editor.bannerRaised)
        assertTrue(DocsEditorHost.isHeld(editor.file))
        host.end()
        assertFalse(DocsEditorHost.isHeld(editor.file))
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    @Test fun anotherChatsWriteIsRefusedBusyWhileHeldAndItsReadsWork() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        host.append("Four")
        for (session in listOf("other-chat", null)) {
            val refused = senkoDocsEdit(editor, session, replace(editor.id(0), "x"))
            assertEquals("$session", "busy", refused.code)
            assertEquals(DocsAsk.Refusal.BUSY, refused.message)
            val read = senkoDocs(editor, session, "read", editor.file.name)
            assertEquals(read.message, 0, read.exit)
        }
        host.end()
        val after = senkoDocsEdit(editor, "other-chat", replace(editor.id(0), "Uno"))
        assertEquals(after.message, 0, after.exit)
        assertTrue("once let go, another chat's write is its own step with the banner", editor.bannerRaised)
    }

    @Test fun aRoutedWriteAfterTheMessageEndedTakesNoLock() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        val routed = DocsEditorHost.messageHost(editor.file, CHAT)
        assertSame(host, routed)
        host.end(EditorMessageOutcome.STOPPED)
        val failure = runCatching { routed!!.coreSession!!.appendAgentMarkdown("Late") {} }.exceptionOrNull()
        assertEquals("busy", (failure as com.usesenko.app.office.core.DocsCoreException).code)
        assertFalse("no lock without a message to let it go", editor.held)
        assertEquals(0, host.marks)
    }

    @Test fun aRoutedWriteQueuedBeforeTheEndStillRunsInTheMessage() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        val gate = CompletableDeferred<Unit>()
        editor.stepGate = gate
        val core = DocsEditorHost.messageHost(editor.file, CHAT)!!.coreSession!!
        val write = async { core.appendAgentMarkdown("Four") {} }
        runCurrent()
        host.endMessage(EditorMessageOutcome.COMPLETED)
        gate.complete(Unit)
        write.await()
        host.settled()
        assertFalse(editor.held)
        assertEquals(1, host.squashes)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    @Test fun aDetachedHostTakesNoRouting() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        host.abandon()
        assertNull(DocsEditorHost.messageHost(editor.file, CHAT))
        val out = senkoDocsEdit(editor, CHAT, replace(editor.id(0), "Uno"))
        assertEquals("the editor's own path: its own step", 0, out.exit)
        assertTrue(editor.bannerRaised)
    }

    @Test fun routingNeedsTheSameChatAndARunningMessage() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        assertNull("no message yet", DocsEditorHost.messageHost(editor.file, CHAT))
        host.beginMessage()
        assertSame(host, DocsEditorHost.messageHost(editor.file, CHAT))
        assertSame("another spelling of the same file", host, DocsEditorHost.messageHost(File(docs, "x/../${editor.file.name}"), CHAT))
        assertNull(DocsEditorHost.messageHost(editor.file, "other-chat"))
        assertNull(DocsEditorHost.messageHost(editor.file, null))
        assertNull(DocsEditorHost.messageHost(document("Other"), CHAT))
        val newer = host(editor)
        newer.beginMessage()
        assertSame("a newer host never takes the routing from an older one", host, DocsEditorHost.messageHost(editor.file, CHAT))
        host.end()
        assertSame(newer, DocsEditorHost.messageHost(editor.file, CHAT))
        newer.end()
    }

    @Test fun twoDocumentsGetTwoHostsAndEachEditsOnlyItsOwn() = runTest {
        val first = FakeDocsAskHost(document("First"), listOf("A"))
        val second = FakeDocsAskHost(document("Second"), listOf("B"))
        val one = host(first, chat = "chat-1")
        val two = host(second, chat = "chat-2")
        assertTrue(one.documentRef.id != two.documentRef.id)
        one.beginMessage()
        two.beginMessage()
        assertSame(one, DocsEditorHost.messageHost(first.file, "chat-1"))
        assertSame(two, DocsEditorHost.messageHost(second.file, "chat-2"))
        assertNull(DocsEditorHost.messageHost(first.file, "chat-2"))
        assertTrue(one.append("A2").success)
        assertTrue(two.append("B2").success)
        one.end()
        two.end()
        assertEquals(listOf("A", "A2"), first.text)
        assertEquals(listOf("B", "B2"), second.text)
    }

    // A host nobody lets go (review fix round 1: I1, M2)

    /** A host on [editor], observed through [changes] as forOpenDocument does, holding the document; only a weak reference comes back. */
    private suspend fun TestScope.heldAndDropped(editor: FakeDocsAskHost, changes: Flow<*>): Pair<WeakReference<DocsEditorHost>, Job> {
        val host = host(editor)
        val job = DocsEditorHost.observe(host, backgroundScope, changes)
        runCurrent()
        host.beginMessage()
        assertTrue(host.append("Four").success)
        assertTrue(host.holding)
        return WeakReference(host) to job
    }

    private fun collected(ref: WeakReference<*>): Boolean {
        repeat(50) {
            System.gc()
            if (ref.get() == null) return true
            Thread.sleep(20)
        }
        return false
    }

    /**
     * I1: the editor's observer holds the host only weakly, so a host dropped mid-message without abandon (its panel's chat
     * gone) is collected and its hold is orphaned: what OfficeEditorModel.releaseOrphanedAsk then lets go (DocsAskLockTest
     * runs that last step on the device). GC-dependent: System.gc() is called up to 50 times; it cleared on the first
     * call in every run so far, once the test had suspended past the frames that resumed it.
     */
    @Test fun aHostDroppedWithoutAbandonIsNotKeptAliveByItsObserver() = runTest {
        val editor = FakeDocsAskHost(document())
        val changes = MutableStateFlow(0)
        val (ref, job) = heldAndDropped(editor, changes)
        changes.value = 1
        runCurrent()
        assertEquals("the observer follows the editor while the host lives", "4 words", ref.get()?.state?.contextLine?.value)
        // Suspend once: the frames that resumed this test (and still name the host in dead locals) unwind first.
        delay(1)
        assertTrue("nothing but the observer, the queue and the registry knew the host", collected(ref))
        assertTrue("the hold is orphaned: the editor's weak owner cleared", editor.orphaned)
        assertTrue(DocsEditorHost.attachedHosts(editor.file).isEmpty())
        changes.value = 2
        runCurrent()
        assertTrue("the observer stops at the next change", job.isCompleted)
    }

    @Test fun abandonCancelsTheObserver() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val job = DocsEditorHost.observe(host, backgroundScope, MutableStateFlow(0))
        runCurrent()
        assertTrue(job.isActive)
        host.abandon()
        runCurrent()
        assertTrue(job.isCancelled)
    }

    /**
     * M2: a tool call that reaches the host's queue after its message ended (it was queued behind a long step and the
     * message's end) is refused busy in its step and takes no hold: nothing would let it go.
     */
    @Test fun aCallThatReachesTheQueueAfterTheMessageEndedTakesNoLock() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        val gate = CompletableDeferred<Unit>()
        editor.readGate = gate
        host.beginMessage()
        val long = async { host.read() }
        runCurrent()
        host.endMessage(EditorMessageOutcome.STOPPED)
        val late = async { host.append("Late") }
        runCurrent()
        gate.complete(Unit)
        assertTrue(long.await().success)
        val refused = late.await()
        assertEquals("busy", code(refused))
        assertEquals(DocsAsk.Refusal.BUSY, JSONObject(refused.text).getString("message"))
        host.settled()
        assertFalse("no hold without a message to let it go", editor.held || host.holding)
        assertEquals(0, host.marks)
        assertEquals(listOf("One", "Two", "Three"), editor.text)
    }

    // The owner token

    @Test fun anotherHoldersStepsAndReleaseDontTouchTheHold() = runTest {
        val editor = FakeDocsAskHost(document())
        val host = host(editor)
        host.beginMessage()
        host.append("Four")
        val other = Any()
        editor.release(other)
        assertTrue("only the owner lets go", editor.held)
        val refused = runCatching { editor.apply(other, replace(editor.id(0), "x").toByteArray(), null) }.exceptionOrNull()
        assertNotNull("only the owner's steps run", refused)
        host.end()
        assertFalse(editor.held)
    }

    companion object {
        const val CHAT = "chat-1"
    }
}
