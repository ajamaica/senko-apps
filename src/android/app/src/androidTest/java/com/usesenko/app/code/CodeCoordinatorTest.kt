package com.usesenko.app.code

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.code.core.CodeCloneFailure
import com.usesenko.app.code.core.CodeClonePhase
import com.usesenko.app.code.core.CodeCloneStarter
import com.usesenko.app.code.core.CodeCloneState
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandRequest
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeStore
import java.io.File
import java.util.UUID
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * CodeCoordinator and CodeSession on the real engine (`se_call` through code_jni.c), on a temporary library and app data
 * (Phase 2 Task 3). Every test closes what it opened: the engine keeps at most 8 projects per process. iOS twin:
 * SenkoTests/Code/CodeCoordinatorTests.swift.
 */
class CodeCoordinatorTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val base = File(app.filesDir, "code-coordinator-test-${UUID.randomUUID()}")
    private val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
    private val coordinators = mutableListOf<CodeCoordinator>()

    private fun coordinator(cloner: CodeCloneStarter? = null) =
        (if (cloner == null) CodeCoordinator(store) else CodeCoordinator(store, cloner, pollMillis = 1)).also { coordinators += it }

    @After
    fun tearDown() = runBlocking {
        coordinators.forEach { it.closeAll(); it.shutdown() }
        base.deleteRecursively()
        Unit
    }

    private suspend fun expectFailure(expected: CodeFailure, block: suspend () -> Unit) {
        try {
            block()
            fail("expected $expected")
        } catch (e: CodeFailureException) {
            assertEquals(expected, e.failure)
        }
    }

    private fun text(session: CodeSession, buffer: Long, lines: Int) =
        session.wholeText(buffer)

    @Test
    fun createOpenEditSaveReopen() = runBlocking {
        val coordinator = coordinator()
        val recent = coordinator.create("demo")
        var session = coordinator.open(recent.id).first
        coordinator.createEntry("README.md", dir = false, project = recent.id)
        var info = session.open("README.md")
        assertEquals(0L, info.revision)
        assertEquals(CodeFileKind.TEXT, info.kind)
        val result = session.command(CodeCommandRequest(info.buffer, info.revision, listOf(CodeSel.caret(CodePos(0, 0))), CodeCommand.Insert("x")))
        assertTrue(result.revision > info.revision)
        assertNotNull(result.changed)
        session.save(info.buffer, force = false)
        session.close(info.buffer)
        coordinator.close(recent.id)

        session = coordinator.open(recent.id).first
        info = session.open("README.md")
        assertEquals("x", text(session, info.buffer, info.lineCount))
        assertEquals(0L, info.revision)
        assertFalse(info.dirty)
        coordinator.close(recent.id)
    }

    @Test
    fun staleRevisionIsRefused() = runBlocking {
        val coordinator = coordinator()
        val recent = coordinator.create("stale")
        val session = coordinator.open(recent.id).first
        coordinator.createEntry("a.txt", dir = false, project = recent.id)
        val info = session.open("a.txt")
        val caret = listOf(CodeSel.caret(CodePos(0, 0)))
        val typed = session.command(CodeCommandRequest(info.buffer, info.revision, caret, CodeCommand.Insert("a")))
        expectFailure(CodeFailure.Stale) { session.command(CodeCommandRequest(info.buffer, info.revision, caret, CodeCommand.Insert("b"))) }
        expectFailure(CodeFailure.Stale) { session.undo(info.buffer, info.revision) }
        val undone = session.undo(info.buffer, typed.revision)
        assertNotEquals(typed.revision, undone)
        assertEquals("", text(session, info.buffer, 1))
        coordinator.close(recent.id)
    }

    @Test
    fun dotDotNamesAreRefused() = runBlocking {
        val coordinator = coordinator()
        for (name in listOf("..", "../escape", "a/b")) expectFailure(CodeFailure.InvalidName) { coordinator.create(name) }
        val recent = coordinator.create("inside")
        coordinator.open(recent.id)
        coordinator.createEntry("keep.txt", dir = false, project = recent.id)
        for (path in listOf("../outside.txt", "a/../../outside.txt")) {
            expectFailure(CodeFailure.InvalidPath) { coordinator.createEntry(path, dir = false, project = recent.id) }
        }
        expectFailure(CodeFailure.InvalidPath) { coordinator.rename("keep.txt", "../moved.txt", recent.id) }
        assertFalse(File(store.library, "outside.txt").exists())
        assertFalse(File(store.library, "moved.txt").exists())
        coordinator.close(recent.id)
    }

    @Test
    fun heldSessionSurvivesTheIdleLimitAndAnUnheldOneCloses() = runBlocking {
        val coordinator = coordinator()
        val ids = (0 until 6).map { coordinator.create("p$it").id }
        // p0 is held with only its file tree showing (no buffer); p1 was opened and closed (unheld, idle).
        val held = coordinator.open(ids[0]).first
        val unheld = coordinator.open(ids[1]).first
        coordinator.close(ids[1])
        for (id in ids.drop(2)) coordinator.open(id)

        assertTrue("a held session survives the idle limit", held.isOpen)
        assertEquals(emptyList<Any>(), coordinator.listDir(ids[0], ""))
        assertFalse("the unheld idle project is closed", unheld.isOpen)
        val open = coordinator.openProjects()
        assertFalse(ids[1] in open)
        assertEquals(5, open.size)

        val again = coordinator.open(ids[1]).first
        assertTrue(again.isOpen)
    }

    /** A reopen whose registry write fails still succeeds with its hold taken, so the caller's close balances it. */
    @Test
    fun reopenWithAnUnwritableRegistryKeepsHoldsBalanced() = runBlocking {
        val coordinator = coordinator()
        val recent = coordinator.create("locked")
        val session = coordinator.open(recent.id).first
        assertEquals(1, session.holders)
        assertTrue(store.appData.setWritable(false, false))
        try {
            expectFailure(CodeFailure.Storage("not saved")) { store.touch(recent.id) }
            val again = coordinator.open(recent.id).first
            assertTrue(again === session)
            assertEquals(2, session.holders)
        } finally {
            store.appData.setWritable(true, false)
        }
        coordinator.close(recent.id)
        coordinator.close(recent.id)
        assertEquals(0, session.holders)
    }

    @Test
    fun cloneStreamsStatesAndAddsRecent() = runBlocking {
        val cloner = FakeCloner()
        val coordinator = coordinator(cloner)
        val phases = coordinator.clone("https://example.com/repo.git", "repo").toList().map { it.phase }
        assertEquals(listOf(CodeClonePhase.CONNECTING, CodeClonePhase.RECEIVING, CodeClonePhase.DONE), phases)
        assertEquals("repo", cloner.startedName)
        assertEquals(store.library.canonicalPath, cloner.startedParent?.canonicalPath)
        val recents = coordinator.recents()
        assertEquals(listOf("repo"), recents.map { it.title })
        assertTrue(recents.first().isGit)
        assertEquals(CodeProjectLocation.Library("repo"), recents.first().location)

        cloner.failWith = CodeCloneFailure.NOT_FOUND
        expectFailure(CodeFailure.Clone(CodeCloneFailure.NOT_FOUND)) {
            coordinator.clone("https://example.com/missing.git", "missing").toList()
        }
        assertEquals(listOf("repo"), coordinator.recents().map { it.title })
    }

    /** A clone that never touches the network: connecting, receiving, then a folder with `.git` under the parent. */
    private class FakeCloner : CodeCloneStarter {
        @Volatile private var polls = 0
        @Volatile private var target: File? = null
        @Volatile var failWith: CodeCloneFailure? = null
        @Volatile var startedParent: File? = null
        @Volatile var startedName: String? = null

        override fun start(url: String, parent: File, name: String, depth: Int): Long {
            startedParent = parent
            startedName = name
            target = File(parent, name)
            polls = 0
            return 7
        }

        override fun poll(clone: Long): CodeCloneState {
            polls += 1
            return when (polls) {
                1 -> CodeCloneState(CodeClonePhase.CONNECTING)
                2 -> CodeCloneState(CodeClonePhase.RECEIVING, receivedBytes = 10, objects = 1, totalObjects = 2)
                else -> failWith?.let { CodeCloneState(CodeClonePhase.FAILED, failure = it) } ?: run {
                    val folder = checkNotNull(target)
                    File(folder, ".git").mkdirs()
                    CodeCloneState(CodeClonePhase.DONE, objects = 2, totalObjects = 2, path = folder.path)
                }
            }
        }

        override fun cancel(clone: Long) = Unit
    }
}
