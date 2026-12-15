package com.usesenko.app.code.senko

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandRequest
import com.usesenko.app.code.core.CodeCommandResult
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Code's lock (Phase 3 Task 8) on the device's real engine, with an injected clock: an edit of a file the person is
 * typing in (within 10 s, or with unsaved changes) waits as a suggestion and the buffer stays theirs; a keystroke between
 * the check and the write makes the engine refuse it, and it waits too; Accept matches it again (or finds it out of date),
 * Reject leaves the file; typing is never paused. iOS twin: CodePendingTests.
 */
@RunWith(AndroidJUnit4::class)
class CodePendingDeviceTest {
    private val fx = CodeSenkoFixture("CodePending")
    private val clock = TestTimeSource()

    @After fun tearDown() {
        fx.tearDown()
    }

    private fun open(files: Map<String, String>, vararg tabs: String, attach: Boolean = false): Triple<CodeWorkspaceModel, CodeEditorHost, com.usesenko.app.code.core.CodeRecent> {
        val recent = fx.project(files)
        val (model, host) = fx.workspace(recent, open = tabs.toList(), attach = attach)
        onMain {
            host.session!!.timeSource = clock
            host.pending.timeSource = clock
        }
        return Triple(model, host, recent)
    }

    private fun buffer(model: CodeWorkspaceModel, path: String) = onMain { model.tabs.first { it.path == path }.buffer }

    private fun type(host: CodeEditorHost, buffer: Long, text: String, line: Int = 0, col: Int = 0): CodeCommandResult = onMain {
        val session = host.session!!
        session.command(CodeCommandRequest(buffer, session.info(buffer).revision, listOf(CodeSel.caret(CodePos(line, col))), CodeCommand.Insert(text)))
    }

    private fun save(host: CodeEditorHost, buffer: Long) = runBlocking(Dispatchers.IO) { host.session!!.save(buffer, force = true) }

    private fun text(host: CodeEditorHost, buffer: Long) = onMain { host.session!!.wholeText(buffer) }

    private fun accept(host: CodeEditorHost, id: String) = runBlocking(Dispatchers.Main) { withTimeout(30_000) { host.pending.accept(id) } }

    // The rule

    /** Typed 9 s ago (saved): the edit waits; the buffer is the person's. */
    @Test fun recentTypingMakesEditPending() {
        val (model, host) = open(mapOf("a.txt" to "one\ntwo\n"), "a.txt")
        val b = buffer(model, "a.txt")
        type(host, b, "x")
        save(host, b)
        clock += 9.seconds
        val edit = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO"))
        assertTrue(edit.text, edit.text.startsWith("pending_suggestion: The user is editing a.txt."))
        assertEquals("the buffer is unchanged", "xone\ntwo\n", text(host, b))
        assertEquals(1, onMain { host.pending.pending("a.txt").size })
        val card = onMain { host.cards.latest("t1")?.diff }
        assertEquals(CodeDiffCard.State.PENDING, card?.state)
        assertEquals(1, card?.added)
        val note = runBlocking(Dispatchers.Main) { host.contextNote() }
        assertTrue("the note says how many wait", note.contains("Waiting suggestions: 1"))
    }

    /** Typed 11 s ago and saved: the edit lands. */
    @Test fun oldTypingAppliesDirectly() {
        val (model, host) = open(mapOf("a.txt" to "one\ntwo\n"), "a.txt")
        val b = buffer(model, "a.txt")
        type(host, b, "x")
        save(host, b)
        clock += 11.seconds
        val edit = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO"))
        assertTrue(edit.text, edit.success && edit.text.startsWith("Edited a.txt"))
        assertEquals("xone\nTWO\n", text(host, b))
        assertTrue(onMain { host.pending.all.isEmpty() })
        assertEquals(CodeDiffCard.State.APPLIED, onMain { host.cards.latest("t1")?.diff?.state })
    }

    /** Unsaved changes, typed 30 s ago: the edit waits, and nothing reaches the disk. */
    @Test fun unsavedEditsMakeEditPending() {
        val (model, host, recent) = open(mapOf("a.txt" to "one\ntwo\n"), "a.txt")
        val b = buffer(model, "a.txt")
        type(host, b, "x")
        clock += 30.seconds
        assertTrue(onMain { host.session!!.info(b).dirty })
        val write = fx.call(host, "file_write", args("path" to "a.txt", "content" to "replaced\n"))
        assertTrue(write.text, write.text.startsWith("pending_suggestion"))
        assertEquals("xone\ntwo\n", text(host, b))
        assertEquals("nothing reached the disk", "one\ntwo\n", fx.text(recent, "a.txt"))
    }

    /**
     * A keystroke between the check and the write: the engine refuses the stale edit, it waits, and the typed character is
     * in the buffer at the person's revision. Accept then puts it in on top of the typing.
     */
    @Test fun typingDuringApplyBecomesPending() {
        val (model, host) = open(mapOf("a.txt" to "one\ntwo\n"), "a.txt")
        val b = buffer(model, "a.txt")
        var typed: CodeCommandResult? = null
        onMain {
            host.agentTools.beforeApplyForTests = { buffer -> if (typed == null) typed = type(host, buffer, "Z") }
        }
        val edit = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO"))
        val mine = typed ?: throw AssertionError("the person typed between the check and the write")
        assertEquals("pending_suggestion: The user is editing a.txt. Your change is waiting for them to accept or reject; don't repeat it.", edit.text)
        assertTrue(edit.success)
        assertEquals("the typing is intact, Senko's edit isn't in", "Zone\ntwo\n", text(host, b))
        assertEquals("the revision is the person's", mine.revision, onMain { host.session!!.info(b).revision })
        assertEquals(1, onMain { host.pending.all.size })
        assertEquals(CodeDiffCard.State.PENDING, onMain { host.cards.latest("t1")?.diff?.state })

        val id = onMain { host.pending.all.first().id }
        assertTrue(accept(host, id) is CodePendingSuggestions.Outcome.Applied)
        assertEquals("Zone\nTWO\n", text(host, b))
    }

    // Accept and reject

    @Test fun acceptAppliesAndRejectLeavesFile() {
        val (model, host, recent) = open(mapOf("a.txt" to "one\ntwo\nthree\n"), "a.txt")
        val b = buffer(model, "a.txt")
        type(host, b, "x")
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO"), id = "e1")
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "three", "new_string" to "THREE"), id = "e2")
        assertEquals(listOf("e1", "e2"), onMain { host.pending.all.map { host.cards.record(it.cardId)?.providerId } })

        val first = onMain { host.pending.all.first().id }
        val before = onMain { host.session!!.info(b).revision }
        val outcome = accept(host, first)
        assertEquals("one edit", CodePendingSuggestions.Outcome.Applied(before + 1), outcome)
        assertEquals("xone\nTWO\nthree\n", text(host, b))
        assertEquals("saved", "xone\nTWO\nthree\n", fx.text(recent, "a.txt"))
        assertEquals(CodeDiffCard.State.ACCEPTED, onMain { host.cards.latest("e1")?.diff?.state })

        val second = onMain { host.pending.all.first().id }
        onMain { host.pending.reject(second) }
        assertEquals("reject writes nothing", "xone\nTWO\nthree\n", text(host, b))
        assertEquals(CodeDiffCard.State.REJECTED, onMain { host.cards.latest("e2")?.diff?.state })
        assertTrue(onMain { host.pending.all.isEmpty() })
    }

    /** The person changed the lines the suggestion's old_string matched: Accept is out of date and writes nothing. */
    @Test fun acceptAfterConflictingTypingIsOutOfDate() {
        val (model, host) = open(mapOf("a.txt" to "one\ntwo\n"), "a.txt")
        val b = buffer(model, "a.txt")
        type(host, b, "x")
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO"))
        type(host, b, "!", line = 1, col = 1) // "t!wo"
        val before = text(host, b)
        val revision = onMain { host.session!!.info(b).revision }
        val id = onMain { host.pending.all.first().id }
        assertEquals(CodePendingSuggestions.Outcome.OutOfDate, accept(host, id))
        assertEquals("nothing written", before, text(host, b))
        assertEquals(revision, onMain { host.session!!.info(b).revision })
        assertEquals(CodeDiffCard.State.OUT_OF_DATE, onMain { host.cards.latest("t1")?.diff?.state })
        assertTrue(onMain { host.pending.all.isEmpty() })
    }

    /**
     * Final wave minor: Accept whose save finds the file changed on disk takes Senko's change back, so the card says
     * out of date (not Accepted) and offers no engine Undo.
     */
    @Test fun acceptWhoseSaveIsRolledBackIsOutOfDate() {
        val (model, host, recent) = open(mapOf("a.txt" to "one\ntwo\n"), "a.txt")
        val b = buffer(model, "a.txt")
        type(host, b, "x")
        save(host, b)
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO"), id = "r1")
        val id = onMain { host.pending.all.first().id }
        val cardId = onMain { host.pending.all.first().cardId }
        onMain { host.agentTools.beforeSaveForTests = { File(fx.root(recent), "a.txt").writeText("changed on disk\n") } }
        val outcome = accept(host, id)
        onMain { host.agentTools.beforeSaveForTests = null }
        assertEquals(CodePendingSuggestions.Outcome.OutOfDate, outcome)
        assertEquals(CodeDiffCard.State.OUT_OF_DATE, onMain { host.cards.latest("r1")?.diff?.state })
        assertNull("no engine Undo for a change taken back", onMain { host.cards.live(cardId) })
        assertEquals("Senko's change was taken back", "xone\ntwo\n", text(host, b))
        assertEquals("changed on disk\n", fx.text(recent, "a.txt"))
    }

    // Never paused

    /** During a turn that edits two files, the person's commands in a third file and in an edited file's untouched lines land at once. */
    @Test fun typingIsNeverPaused() {
        val (model, host) = open(mapOf("a.txt" to "a1\na2\na3\n", "b.txt" to "b1\n", "c.txt" to "c1\n"), "a.txt", "b.txt", "c.txt", attach = true)
        val a = buffer(model, "a.txt")
        val c = buffer(model, "c.txt")
        val landed = ArrayList<Long>()
        val refused = ArrayList<Throwable>()
        var sawEditing = false
        onMain {
            host.agentTools.beforeSaveForTests = {
                sawEditing = sawEditing || host.state.senkoEditing.value
                for ((buffer, line) in listOf(c to 0, a to 2)) {
                    runCatching { type(host, buffer, "k", line = line) }.onSuccess { landed += it.revision }.onFailure { refused += it }
                }
            }
        }
        fx.provider = ScriptedEditorChatProvider(ScriptedEditorTurns(listOf(
            ScriptedEditorTurns.Turn(tool = args("tool_title" to "e", "path" to "a.txt", "old_string" to "a1", "new_string" to "A1"), name = "file_edit"),
            ScriptedEditorTurns.Turn(tool = args("tool_title" to "e", "path" to "b.txt", "old_string" to "b1", "new_string" to "B1"), name = "file_edit"),
            ScriptedEditorTurns.Turn("done"),
        ), defaultName = "file_edit"), app = "Code")
        val vm = fx.vm(host)
        onMain { vm.sendMessage("edit") }
        assertNotNull("the message ended", waitFor(60_000) { onMain { host.outcomesForTests.firstOrNull() } })
        assertTrue("no keystroke was refused: $refused", refused.isEmpty())
        assertEquals("every keystroke landed", 4, landed.size)
        assertTrue("Senko was editing meanwhile", sawEditing)
        assertEquals("kkc1\n", text(host, c))
        assertEquals("A1\na2\nkka3\n", text(host, a))
        assertFalse(onMain { host.state.senkoEditing.value })
    }
}
