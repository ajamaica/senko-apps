package com.usesenko.app.code.senko

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandRequest
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.ui.engineEdited
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.chat.detach
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.replacedBuiltIn
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Code's project tools on the device, on the real engine (Phase 3 Task 6; iOS twin CodeAgentToolsTests): file_read sees
 * the live buffer, file_edit and file_write go through the engine as one undo step and refuse an old revision (also for
 * a file no tab holds that changed on disk), paths outside the project, links out of it and git's own files are refused,
 * file_search and file_delete exist, the tool list with the host attached, the stubs without it, and the override taking
 * a chat's file_edit to the engine.
 */
@RunWith(AndroidJUnit4::class)
class CodeAgentToolsTest {
    private val fx = CodeSenkoFixture("CodeAgentTools")

    @After fun tearDown() {
        fx.tearDown()
    }

    private fun revision(text: String): Long? = Regex("""revision=(\d+)""").find(text)?.groupValues?.get(1)?.toLong()

    // Revisions

    /** An old revision writes nothing: `stale_revision` with a fresh one, buffer and disk as they were. */
    @Test fun staleRevisionWritesNothing() {
        val recent = fx.project(mapOf("a.txt" to "one\ntwo\n"))
        val (model, host) = fx.workspace(recent, open = listOf("a.txt"))
        val read = fx.call(host, "file_read", args("path" to "a.txt"))
        assertTrue(read.text, read.success)
        val r = revision(read.text) ?: throw AssertionError(read.text)

        // The person types in the editor, saves, and stops typing (Task 8's pending rule would make the edit wait
        // otherwise): what this test pins is the read token.
        val session = host.session!!
        val clock = kotlin.time.TestTimeSource()
        onMain { session.timeSource = clock; host.pending.timeSource = clock }
        val tab = onMain { model.active!! }
        val typed = onMain { session.command(CodeCommandRequest(tab.buffer, tab.revision, listOf(CodeSel.caret(CodePos(0, 0))), CodeCommand.Insert("x"))) }
        assertEquals(tab.revision + 1, typed.revision)
        runBlocking(Dispatchers.IO) { session.save(tab.buffer, force = true) }
        clock += kotlin.time.Duration.parse("60s")
        val before = onMain { session.wholeText(tab.buffer) }

        val edit = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO", "revision" to r))
        assertFalse(edit.success)
        assertTrue(edit.text, edit.text.startsWith("stale_revision"))
        val fresh = revision(edit.text) ?: throw AssertionError(edit.text)
        assertNotEquals("a new revision for the text as it is now", r, fresh)
        assertEquals("the buffer is unchanged", before, onMain { session.wholeText(tab.buffer) })
        assertEquals(tab.revision + 1, onMain { session.info(tab.buffer).revision })
        assertEquals("nothing of Senko's reached the disk", "xone\ntwo\n", fx.text(recent, "a.txt"))

        val write = fx.call(host, "file_write", args("path" to "a.txt", "content" to "gone", "revision" to r))
        assertTrue(write.text, write.text.startsWith("stale_revision"))
        assertEquals("xone\ntwo\n", fx.text(recent, "a.txt"))
        assertEquals(before, onMain { session.wholeText(tab.buffer) })

        // The fresh revision works, and so does no revision at all.
        val retried = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "TWO", "revision" to fresh))
        assertTrue(retried.text, retried.success)
        assertEquals("xone\nTWO\n", fx.text(recent, "a.txt"))
        val unknown = fx.call(host, "file_write", args("path" to "a.txt", "content" to "x", "revision" to 12345))
        assertTrue("an unknown revision is stale: ${unknown.text}", unknown.text.startsWith("stale_revision"))
        val unreadable = fx.call(host, "file_write", args("path" to "a.txt", "content" to "x", "revision" to "soon"))
        assertTrue("a revision that isn't a number is stale: ${unreadable.text}", unreadable.text.startsWith("stale_revision"))
        assertEquals("xone\nTWO\n", fx.text(recent, "a.txt"))

        // A file no tab holds, changed on disk after the read: the engine starts every buffer at revision 0, so only the
        // read token tells an old read from a new one.
        File(fx.root(recent), "b.txt").writeText("one\n")
        val tabless = revision(fx.call(host, "file_read", args("path" to "b.txt")).text)!!
        File(fx.root(recent), "b.txt").writeText("changed on disk\n")
        val overwrite = fx.call(host, "file_write", args("path" to "b.txt", "content" to "stale text\n", "revision" to tabless))
        assertTrue(overwrite.text, overwrite.text.startsWith("stale_revision"))
        assertEquals("the disk is untouched", "changed on disk\n", fx.text(recent, "b.txt"))
        val staleEdit = fx.call(host, "file_edit", args("path" to "b.txt", "old_string" to "changed", "new_string" to "x", "revision" to tabless))
        assertTrue(staleEdit.text, staleEdit.text.startsWith("stale_revision"))
        assertEquals("changed on disk\n", fx.text(recent, "b.txt"))
        val current = revision(fx.call(host, "file_read", args("path" to "b.txt")).text)!!
        assertTrue(fx.call(host, "file_write", args("path" to "b.txt", "content" to "new\n", "revision" to current)).success)
        assertEquals("new\n", fx.text(recent, "b.txt"))

        // A tab closed and opened again starts its engine revision over; the old read is still stale after a change.
        val old = revision(fx.call(host, "file_read", args("path" to "a.txt")).text)!!
        runBlocking(Dispatchers.Main) { model.closeTab(model.active!!.id) }
        File(fx.root(recent), "a.txt").writeText("reopened\n")
        runBlocking(Dispatchers.Main) { model.open("a.txt") }
        val reopened = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "reopened", "new_string" to "y", "revision" to old))
        assertTrue(reopened.text, reopened.text.startsWith("stale_revision"))
        assertEquals("reopened\n", fx.text(recent, "a.txt"))
    }

    /** An edit of a file open in the editor: the tab's revision moves by one, the file is saved, one undo takes it back. */
    @Test fun editGoesThroughEngineAsOneUndoStep() {
        val recent = fx.project(mapOf("src/a.kt" to "val a = 1\nval b = 2\nval c = 3\n"))
        val (model, host) = fx.workspace(recent, open = listOf("src/a.kt"))
        val session = host.session!!
        val tab = onMain { model.active!! }
        val r = tab.revision
        val token = revision(fx.call(host, "file_read", args("path" to "src/a.kt")).text)!!
        val edit = fx.call(host, "file_edit", args("path" to "src/a.kt", "old_string" to "val", "new_string" to "var", "replace_all" to true, "revision" to token))
        assertTrue(edit.text, edit.success)
        assertNotNull(revision(edit.text))
        assertEquals("the tab took the engine's revision", r + 1, onMain { model.active!!.revision })
        assertFalse("saved", onMain { model.active!!.dirty })
        assertEquals("var a = 1\nvar b = 2\nvar c = 3\n", fx.text(recent, "src/a.kt"))
        assertNull("Senko's edit isn't the person typing", onMain { session.lastUserCommand(tab.buffer) })
        val undone = onMain { session.undo(tab.buffer, r + 1) }
        assertEquals("one undo step", "val a = 1\nval b = 2\nval c = 3\n", onMain { session.wholeText(tab.buffer) })
        onMain { model.engineEdited(tab.buffer, undone) }
        assertEquals(undone.revision, onMain { model.active!!.revision })
        // The editor shows the engine's text (the line cache was told).
        assertTrue(onMain { model.active!!.dirty })
    }

    /** file_read reads the buffer, not the disk: text the person typed and hasn't saved is what Senko sees. */
    @Test fun readSeesUnsavedUserText() {
        val recent = fx.project(mapOf("notes.md" to "hello\n"))
        val (model, host) = fx.workspace(recent, open = listOf("notes.md"))
        val session = host.session!!
        val tab = onMain { model.active!! }
        onMain { session.command(CodeCommandRequest(tab.buffer, tab.revision, listOf(CodeSel.caret(CodePos(0, 5))), CodeCommand.Insert(" world"))) }
        assertNotNull("typing is timed", onMain { session.lastUserCommand(tab.buffer) })
        assertEquals("not saved yet", "hello\n", fx.text(recent, "notes.md"))
        val read = fx.call(host, "file_read", args("path" to "notes.md"))
        assertTrue(read.text, read.success)
        assertTrue(read.text, read.text.contains("hello world"))
        assertTrue(read.text, read.text.contains(" | kind=text]"))
        assertNotNull(revision(read.text))
        // A file no tab has: opened for the read and closed again; the tab's buffer stays open.
        File(fx.root(recent), "other.txt").writeText("x\n")
        assertTrue(fx.call(host, "file_read", args("path" to "other.txt")).success)
        assertTrue(onMain { session.editorHolds(tab.buffer) })
        assertEquals("hello world\n", onMain { session.wholeText(tab.buffer) })
    }

    /** The agent's open never closes a buffer the editor has, even when the editor opened it after the agent did. */
    @Test fun agentNeverClosesTheEditorsBuffer() {
        val recent = fx.project(mapOf("a.txt" to "a\n"))
        val (model, host) = fx.workspace(recent)
        val session = host.session!!
        val agent = runBlocking(Dispatchers.IO) { session.openForAgent("a.txt") }
        runBlocking(Dispatchers.Main) { model.open("a.txt") }
        val tab = onMain { model.active!! }
        assertEquals("one buffer per file", agent.buffer, tab.buffer)
        onMain { session.releaseAgent(agent.buffer) }
        assertEquals("the tab's buffer is still open", "a", onMain { session.wholeText(tab.buffer) }.trim())
    }

    // Paths

    /** `../x`, `/etc/hosts` and another guest folder are outside the project for every tool, and nothing is made. */
    @Test fun pathsOutsideProjectAreRefused() {
        val recent = fx.project(mapOf("a.txt" to "a\n"))
        val (_, host) = fx.workspace(recent)
        val library = fx.store.library
        val before = library.list()!!.sorted()
        for (path in listOf("../x", "/etc/hosts", "/var/senko/workspace/a", "src/../../x", "a\u0000b", "/var/senko/shared/Code/${recent.title}2/a")) {
            val calls = listOf(
                "file_read" to args("path" to path),
                "file_write" to args("path" to path, "content" to "x"),
                "file_edit" to args("path" to path, "old_string" to "a", "new_string" to "b"),
                "file_search" to args("pattern" to "a", "include" to JSONArray(listOf(path))),
                "file_delete" to args("path" to path),
            )
            for ((name, call) in calls) {
                val result = fx.call(host, name, call)
                assertFalse("$name $path", result.success)
                assertTrue("$name $path: ${result.text}", result.text.startsWith("outside_project"))
            }
        }
        assertNull("nothing was asked", onMain { host.agentTools.broker.current.value })
        assertEquals("nothing was made", before, library.list()!!.sorted())
        assertEquals(listOf("a.txt"), fx.root(recent).list()!!.filter { !it.startsWith(".") }.sorted())
        // Absolute under the guest root is the project.
        val guest = host.project.guestRoot!!
        assertTrue(fx.call(host, "file_read", args("path" to "$guest/a.txt")).success)
        assertEquals("", host.agentTools.relative(guest))
        assertNull(host.agentTools.relative("${guest}2/a.txt"))
    }

    /**
     * git's own files are never written by the file tools, by name, in any case, or through a link; and a protected git
     * name isn't read either (ruling 2026-12-01: `.git/config` can hold remote URLs with credentials; the git tools answer).
     */
    @Test fun gitInternalsAreNotWritten() {
        val recent = fx.project(mapOf("a.txt" to "a\n", ".git/config" to "[core]\n", ".git/hooks/README" to "hooks\n"))
        val (_, host) = fx.workspace(recent)
        val root = fx.root(recent)
        Files.createSymbolicLink(File(root, "h").toPath(), File(".git/hooks").toPath())
        val read = fx.call(host, "file_read", args("path" to ".git/config"))
        assertFalse("refused: ${read.text}", read.success)
        assertFalse(read.text.contains("[core]"))
        for ((name, call) in listOf(
            "file_write" to args("path" to ".git/hooks/pre-commit", "content" to "git push"),
            "file_write" to args("path" to "h/pre-commit", "content" to "git push"),
            "file_write" to args("path" to ".GIT/config", "content" to "x"),
            "file_edit" to args("path" to ".git/config", "old_string" to "core", "new_string" to "x"),
            "file_delete" to args("path" to ".git"),
            "file_delete" to args("path" to "h/README"),
        )) {
            val result = fx.call(host, name, call)
            assertTrue("$name $call: ${result.text}", result.text.startsWith("git_internal"))
        }
        assertFalse(File(root, ".git/hooks/pre-commit").exists())
        assertEquals("[core]\n", fx.text(recent, ".git/config"))
        assertNull(onMain { host.agentTools.broker.current.value })
    }

    /** Links that lead out of the project are refused for every tool, whatever the link points at. */
    @Test fun linksOutOfTheProjectAreRefused() {
        val recent = fx.project(mapOf("a.txt" to "a\n"))
        val (_, host) = fx.workspace(recent)
        val root = fx.root(recent)
        val outside = File(fx.context.cacheDir, "CodeAgentToolsOutside-${UUID.randomUUID()}").apply { mkdirs() }
        try {
            File(outside, "s.txt").writeText("secret\n")
            Files.createSymbolicLink(File(root, "etc").toPath(), File("/etc").toPath())
            Files.createSymbolicLink(File(root, "out").toPath(), outside.toPath())
            Files.createSymbolicLink(File(root, "dangling").toPath(), File(outside, "nothing-yet").toPath())
            for ((name, call) in listOf(
                "file_read" to args("path" to "etc/hosts"),
                "file_read" to args("path" to "out/s.txt"),
                "file_write" to args("path" to "out/new.txt", "content" to "x"),
                "file_write" to args("path" to "out/s.txt", "content" to "x"),
                "file_write" to args("path" to "dangling", "content" to "x"),
                "file_edit" to args("path" to "out/s.txt", "old_string" to "secret", "new_string" to "x"),
                "file_delete" to args("path" to "out/s.txt"),
            )) {
                val result = fx.call(host, name, call)
                assertTrue("$name $call: ${result.text}", result.text.startsWith("outside_project"))
            }
            assertNull(onMain { host.agentTools.broker.current.value })
            assertEquals(listOf("s.txt"), outside.list()!!.toList())
            assertEquals("secret\n", File(outside, "s.txt").readText())
        } finally {
            outside.deleteRecursively()
        }
    }

    // Search and delete

    @Test fun searchAndDeleteToolsExist() {
        val recent = fx.project(mapOf(
            ".gitignore" to "build/\n",
            "Sources/App.kt" to "class Widget\n",
            "Sources/Other.swift" to "struct Widget {}\n",
            "build/Gen.kt" to "class Widget\n",
            "src/a.kt" to "a\n",
        ))
        val (model, host) = fx.workspace(recent, open = listOf("src/a.kt"))
        val found = fx.call(host, "file_search", args("pattern" to "Widget", "include" to JSONArray(listOf("*.kt"))))
        assertTrue(found.text, found.success)
        assertEquals("include filters, ignored build/ is skipped", "Sources/App.kt:1: class Widget", found.text)
        assertEquals("Sources/Other.swift:1: struct Widget {}",
            fx.call(host, "file_search", args("pattern" to "W.dget", "regex" to true, "include" to "*.swift")).text)
        assertEquals("No matches for nothing-here.", fx.call(host, "file_search", args("pattern" to "nothing-here")).text)

        // Delete asks first; Allow moves it to the trash and the tab goes.
        val deleted = runBlocking(Dispatchers.Main) {
            val call = async { host.handle("file_delete", args("path" to "src/a.kt").toString()) }
            kotlinx.coroutines.withTimeout(20_000) { while (host.agentTools.broker.current.value == null) kotlinx.coroutines.delay(20) }
            val shown = host.agentTools.broker.current.value!!
            assertEquals(CodeApprovalRequest.Kind.DeleteFile("src/a.kt"), shown.kind)
            assertEquals("src/a.kt", shown.detail)
            host.agentTools.broker.answer(shown.toolUseId, allow = true)
            kotlinx.coroutines.withTimeout(20_000) { call.await() }
        }
        assertTrue(deleted.text, deleted.success)
        assertFalse(File(fx.root(recent), "src/a.kt").exists())
        assertFalse("its tab closed", onMain { model.tabs.any { it.path == "src/a.kt" } })
        assertTrue(host.tools.map { it.name }.containsAll(listOf("file_search", "file_delete")))
    }

    /**
     * Final wave (iOS I4): delete never takes the person's typing. Open edits are saved before the question (so what goes
     * to the trash holds them), and edits that still can't be saved (a recovery copy under the path) refuse with
     * `unsaved_changes` before anything is asked; the copy and the file stay.
     */
    @Test fun deleteKeepsUnsavedEdits() {
        val recent = fx.project(mapOf("notes.md" to "hello\n", "keep/b.txt" to "b\n"))
        val (model, host) = fx.workspace(recent, open = listOf("notes.md"))
        val session = host.session!!
        val copy = onMain { model.coordinator.recoveryFileNow("keep/b.txt", model.project) }.apply { parentFile?.mkdirs(); writeText("b typed\n") }
        for (path in listOf("keep/b.txt", "keep")) {
            val refused = fx.call(host, "file_delete", args("path" to path))
            assertFalse(refused.text, refused.success)
            assertEquals("unsaved_changes: $path has unsaved edits open in the editor; nothing was deleted. Ask the user to save or discard them first.", refused.text)
            assertNull("nothing was asked", onMain { host.agentTools.broker.current.value })
        }
        assertTrue(copy.isFile)
        assertTrue(File(fx.root(recent), "keep/b.txt").exists())

        // A tab with typing that can be saved: saved before the question, then the delete asks as before.
        val tab = onMain { model.active!! }
        onMain { model.engineEdited(tab.buffer, session.command(CodeCommandRequest(tab.buffer, tab.revision, listOf(CodeSel.caret(CodePos(0, 5))), CodeCommand.Insert(" world")))) }
        assertTrue(onMain { model.active!!.dirty })
        val denied = runBlocking(Dispatchers.Main) {
            val call = async { host.handle("file_delete", args("path" to "notes.md").toString()) }
            kotlinx.coroutines.withTimeout(20_000) { while (host.agentTools.broker.current.value == null) kotlinx.coroutines.delay(20) }
            assertEquals("the typing was saved before the question", "hello world\n", fx.text(recent, "notes.md"))
            host.agentTools.broker.answer(host.agentTools.broker.current.value!!.toolUseId, allow = false)
            kotlinx.coroutines.withTimeout(20_000) { call.await() }
        }
        assertTrue(denied.text, denied.text.startsWith("authorization_denied"))
        assertTrue(File(fx.root(recent), "notes.md").exists())
    }

    // Build machines

    /**
     * Phase 4 ruling (2026-11-29): a build machine asks every time, nothing is remembered (was "asked once per project");
     * a grant left in the settings by an earlier version is not read.
     */
    @Test fun buildMachineAsksEveryTime() {
        val settings = CodeProjectSettingsStore(File(fx.context.cacheDir, "CodeAgentToolsSettings-${UUID.randomUUID()}"))
        val (_, a) = fx.workspace(fx.project(), settings = settings)
        val mac = com.usesenko.app.code.run.BuildMachine(UUID.randomUUID(), "Mac Studio", "127.0.0.1", 22, "me", "~/b")
        settings.update(a.project.id) { it.copy(trustedBuildMachines = setOf(mac.id.toString(), "mac")) }
        var cards = 0
        repeat(2) { round ->
            val answer = runBlocking(Dispatchers.Main) {
                val call = async { a.agentTools.requestOncePerProject(mac, "make", "b$round", "key-$round") }
                kotlinx.coroutines.withTimeout(5_000) { while (a.cards.record("key-$round")?.action == null) kotlinx.coroutines.delay(20) }
                cards += 1
                a.actionCards.decline("key-$round", a.cards.record("key-$round")!!.action!!.version)
                kotlinx.coroutines.withTimeout(5_000) { call.await() }
            }
            assertTrue(answer, answer.contains("\"declined\""))
        }
        assertEquals("asked every time", 2, cards)
    }

    // The chat's tools

    /** With the host attached: Code's three file tools in place of the chat's (with `revision`), its two own, each name once. */
    @Test fun toolListWithHost() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val turns = ScriptedEditorTurns(listOf(ScriptedEditorTurns.Turn("ok")), defaultName = "file_read")
        fx.provider = ScriptedEditorChatProvider(turns, app = "Code")
        val vm = fx.vm(host)
        onMain { vm.sendMessage("hi") }
        fx.awaitIdle(vm)
        val names = turns.tools.first()
        assertEquals("each name once: $names", names.size, names.toSet().size)
        // Task 6b round 1 (C2): a Code conversation is offered only the project's tools and its shell.
        // Phase 4 Task 10 adds the git, GitHub and build-machine tools on purpose.
        assertEquals(listOf("shell_execute", "file_read", "file_write", "file_edit", "file_search", "file_delete", "git_status", "git_diff",
            "git_commit", "git_push", "github_pr_create", "github_checks", "build_machine_run", "lsp_diagnostics", "lsp_definition", "lsp_references"), names)
        val tools = onMain { vm.agentTools }
        for (name in listOf("file_read", "file_write", "file_edit")) {
            assertTrue("Code's $name", tools.first { it.name == name }.description.contains("project"))
        }
        for (name in listOf("file_write", "file_edit")) assertNotNull(name, tools.first { it.name == name }.parameters["revision"])
    }

    /** A Code chat whose project isn't open: file_search and file_delete as stubs ("isn't open"), and no file tools of the chat's own. */
    @Test fun stubsWhenProjectClosed() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val vm = fx.vm(host)
        // The project goes away from under the chat (a draft chat closed by its panel is released, so detach it alone).
        onMain { vm.detach() }
        assertNull(onMain { vm.editorHost })
        EditorDocumentCatalog.register("code", CodeAgentTools.STUB_DEFINITIONS, ownsShell = true) { _, _ -> false }
        // The app's own registration comes back after, so later tests' chat-row taps still open projects.
        val turns = try { fx.send(host, "file_search", args("pattern" to "x")) } finally { CodeEditorDocuments.register(fx.context) }
        val answer = fx.awaitResult(vm)
        assertEquals("The document isn't open. Ask the user to open it to make changes.", answer)
        val names = turns.tools.first()
        assertTrue(names.containsAll(listOf("file_search", "file_delete")))
        // Task 6b round 1 (C2): with no host, no file tools and no shell are offered.
        for (name in listOf("file_read", "file_write", "file_edit", "shell_execute")) assertFalse("$name: $names", name in names)
    }

    /** A chat's file_edit on a project file (an absolute guest path, no revision) goes through the engine. */
    @Test fun overrideRoutesFileTools() {
        val recent = fx.project(mapOf("a.txt" to "alpha\n"))
        val (model, host) = fx.workspace(recent, open = listOf("a.txt"), attach = true)
        val vm = fx.vm(host)
        val r = onMain { model.active!!.revision }
        assertTrue(onMain { vm.replacedBuiltIn("file_edit") })
        fx.send(host, "file_edit", args("path" to "${host.project.guestRoot}/a.txt", "old_string" to "alpha", "new_string" to "beta"))
        val answer = fx.awaitResult(vm)
        assertTrue(answer, answer.contains("Edited a.txt"))
        assertEquals("through the engine", r + 1, onMain { model.active!!.revision })
        assertEquals("beta\n", fx.text(recent, "a.txt"))
    }

    /** The scripted chat (`codeAskFake YES`) reads and edits README.md through the project now. */
    @Test fun scriptedReadmeCallsReachTheProject() {
        val recent = fx.project(mapOf("README.md" to "# Scripted\n"))
        val (_, host) = fx.workspace(recent)
        assertTrue(fx.call(host, "file_read", args("path" to "README.md")).success)
        val edit = fx.call(host, "file_edit", args("path" to "README.md", "old_string" to "\n", "new_string" to "\n\nEdited by Senko.\n"))
        assertTrue(edit.text, edit.success)
        assertEquals("# Scripted\n\nEdited by Senko.\n", fx.text(recent, "README.md"))
    }

    /** The app going to the background closes the chat: an approval that waits is denied with no run going, nothing deleted. */
    @Test fun backgroundDeniesAWaitingApproval() {
        val recent = fx.project(mapOf("a.txt" to "a\n"))
        val (_, host) = fx.workspace(recent, attach = true)
        assertFalse(onMain { fx.vm(host).isStreaming.value })
        val result = runBlocking(Dispatchers.Main) {
            val call = async { host.handle("file_delete", args("path" to "a.txt").toString()) }
            kotlinx.coroutines.withTimeout(20_000) { while (host.agentTools.broker.current.value == null) kotlinx.coroutines.delay(20) }
            fx.background()
            // Denied at once, not at the 10-minute timeout.
            kotlinx.coroutines.withTimeoutOrNull(5_000) { call.await() } ?: run {
                host.agentTools.broker.denyAll()
                throw AssertionError("still waiting 5 s after the app went to the background")
            }
        }
        assertTrue(result.text, result.text.startsWith("authorization_denied"))
        assertNull(onMain { host.agentTools.broker.current.value })
        assertTrue(File(fx.root(recent), "a.txt").exists())
    }

    // Fix round 1

    /**
     * I1: the revision after an edit stands for the text Senko produced, not for the buffer after the save. The person
     * types while the save runs; a write with that revision is stale and the typing survives.
     */
    @Test fun revisionAfterAnEditIsSenkosOwnText() {
        val recent = fx.project(mapOf("a.txt" to "one\n"))
        val (model, host) = fx.workspace(recent, open = listOf("a.txt"))
        val session = host.session!!
        val buffer = onMain { model.active!!.buffer }
        var typed = false
        onMain {
            host.agentTools.beforeSaveForTests = { id ->
                if (!typed && id == buffer) {
                    typed = true
                    val info = session.info(id)
                    session.command(CodeCommandRequest(id, info.revision, listOf(CodeSel.caret(CodePos(0, 0))), CodeCommand.Insert("mine ")))
                }
            }
        }
        val clock = kotlin.time.TestTimeSource()
        onMain { session.timeSource = clock; host.pending.timeSource = clock }
        val edit = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "one", "new_string" to "two"))
        assertTrue(edit.text, edit.success)
        assertTrue("the person typed during the save", typed)
        val token = revision(edit.text) ?: throw AssertionError(edit.text)
        // The typing saved and a minute past (else Task 8's pending rule makes the next write wait): the token is what is pinned.
        runBlocking(Dispatchers.IO) { session.save(buffer, force = true) }
        clock += kotlin.time.Duration.parse("60s")
        val write = fx.call(host, "file_write", args("path" to "a.txt", "content" to "overwritten\n", "revision" to token))
        assertTrue(write.text, write.text.startsWith("stale_revision"))
        assertEquals("the typing survives", "mine two", onMain { session.wholeText(buffer) }.trim())
        onMain { host.agentTools.beforeSaveForTests = null }
        // With no typing, the returned revision is good for the next change.
        val again = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "three"))
        val next = fx.call(host, "file_write", args("path" to "a.txt", "content" to "four\n", "revision" to revision(again.text)!!))
        assertTrue(next.text, next.success)
        assertEquals("four\n", fx.text(recent, "a.txt"))
    }
}
