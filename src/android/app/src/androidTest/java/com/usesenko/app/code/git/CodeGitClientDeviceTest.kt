package com.usesenko.app.code.git

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandRequest
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeGitError
import com.usesenko.app.code.core.CodeJobEvent
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import java.io.File
import kotlin.random.Random
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The Git tab's client through the real bridge on the device, against repositories made in the app's data with a
 * `file://` bare origin in the test remotes folder (no network): status decodes, a fetch job ends on its last update, a
 * cancelled job ends `cancelled`, unsaved buffers refuse a checkout as Save first, a moved branch's push is `stale` and a
 * forgotten job reads as lost. iOS twin: SenkoTests/Code/CodeGitClientTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeGitClientDeviceTest {
    private val repos = CodeGitTestRepos(InstrumentationRegistry.getInstrumentation().targetContext)

    @After fun tearDown() = repos.cleanUp()

    private fun <T> expectFailure(body: suspend () -> T): CodeFailure = runBlocking {
        try {
            body()
            fail("expected a failure")
            error("unreachable")
        } catch (failure: CodeFailureException) {
            failure.failure
        }
    }

    @Test fun testStatusDecodes() {
        val recent = repos.project("GitStatus", mapOf("a.txt" to "base\n", "b.txt" to "b\n"))
        repos.session(recent) { session ->
            CodeGitTestRepos.stage(session, "a.txt")
            val client = CodeGitClient(session)
            val status = runBlocking { client.status() }
            assertEquals("main", status.branch)
            assertEquals(null, status.head)
            assertEquals(listOf("a.txt"), status.staged.map { it.path })
            assertEquals(GitChange.ADDED, status.staged.single().index)
            assertEquals(listOf("b.txt"), status.unstaged.map { it.path })
            assertEquals(GitChange.UNTRACKED, status.unstaged.single().worktree)
            val oid = runBlocking { client.commit("First", CodeGitTestRepos.AUTHOR) }
            val after = runBlocking { client.status() }
            assertEquals(oid, after.head)
            assertEquals(listOf("First"), runBlocking { client.log(skip = 0, limit = 10) }.map { it.summary })
            assertEquals("Test Person", runBlocking { client.log(skip = 0, limit = 1) }.single().authorName)
        }
    }

    @Test fun testJobStreamEndsOnDone() {
        val (_, url) = repos.origin()
        val first = repos.project("GitFetchA", mapOf("a.txt" to "base\n"))
        val second = repos.project("GitFetchB", emptyMap())
        val head = repos.session(first) { session ->
            CodeGitTestRepos.stage(session, "a.txt")
            CodeGitTestRepos.commit(session, "First").also { CodeGitTestRepos.push(session, url, it, setUpstream = true) }
        }
        repos.session(second) { session ->
            val client = CodeGitClient(session)
            val stream = runBlocking { client.fetch(url, "origin", unshallow = false) }
            val events = runBlocking { stream.events.toList() }
            val done = events.last() as CodeJobEvent.Done
            assertEquals("done comes once, and last", 1, events.count { it is CodeJobEvent.Done })
            assertEquals(0, done.status)
            assertEquals(1, runBlocking { CodeGitClient.finish(kotlinx.coroutines.flow.flowOf(done), GitFetchResult.serializer()) }.updated)
            val branches = runBlocking { client.branches() }
            assertTrue(branches.any { it.remote && it.name == "origin/main" })
            assertTrue("fetch never touches the folder", File(repos.root(second), "a.txt").exists().not())
        }
        assertTrue(head.length == 40)
    }

    @Test fun testJobStreamCancelYieldsCancelled() {
        val (_, url) = repos.origin()
        val big = repos.project("GitBigA", emptyMap())
        File(repos.root(big), "big.bin").writeBytes(Random(7).nextBytes(6 shl 20))
        repos.session(big) { session ->
            CodeGitTestRepos.stage(session, "big.bin")
            CodeGitTestRepos.push(session, url, CodeGitTestRepos.commit(session, "Big"), setUpstream = true)
        }
        val second = repos.project("GitBigB", emptyMap())
        repos.session(second) { session ->
            val stream = runBlocking { CodeGitClient(session).fetch(url, "origin", unshallow = false) }
            stream.cancel()
            val failure = expectFailure { CodeGitClient.finish(stream.events, GitFetchResult.serializer()) }
            assertEquals(CodeFailure.Git(CodeGitError("cancelled")), failure)
        }
    }

    @Test fun testDirtyMapsToSaveFirst() {
        val recent = repos.project("GitDirty", mapOf("a.txt" to "base\n"))
        repos.session(recent) { session ->
            CodeGitTestRepos.stage(session, "a.txt")
            CodeGitTestRepos.commit(session, "First")
            val client = CodeGitClient(session)
            runBlocking { client.createBranch("other", checkout = false) }
            val info = session.open("a.txt")
            session.command(CodeCommandRequest(info.buffer, info.revision, listOf(CodeSel.caret(CodePos(0, 0))), CodeCommand.Insert("x")))
            assertEquals(CodeFailure.Dirty(listOf("a.txt")), expectFailure { client.checkout("other") })
            assertEquals(CodeFailure.Dirty(listOf("a.txt")), expectFailure { client.stash(StashOp.Push(null, includeUntracked = false)) })
            assertEquals("main", runBlocking { client.status() }.branch)
            assertEquals("base\n", File(repos.root(recent), "a.txt").readText())
            session.close(info.buffer)
        }
    }

    @Test fun testPushOfAMovedBranchIsStale() {
        val (_, url) = repos.origin()
        val recent = repos.project("GitStale", mapOf("a.txt" to "base\n"))
        repos.session(recent) { session ->
            CodeGitTestRepos.stage(session, "a.txt")
            val shown = CodeGitTestRepos.commit(session, "First")
            File(repos.root(recent), "a.txt").writeText("moved\n")
            CodeGitTestRepos.stage(session, "a.txt")
            CodeGitTestRepos.commit(session, "Moved meanwhile")
            val client = CodeGitClient(session)
            val failure = expectFailure {
                CodeGitClient.finish(client.push(url, "origin", "main", expect = shown, setUpstream = true).events, GitPushResult.serializer())
            }
            assertEquals(CodeFailure.Git(CodeGitError("stale")), failure)
        }
    }

    /** The merge commit's parents come from the engine's status (its pull record), never from `.git/MERGE_HEAD`. */
    @Test fun testConflictedPullNamesTheMergeParents() {
        val (_, url) = repos.origin()
        val mine = repos.project("GitMergeA", mapOf("a.txt" to "base\n"))
        val other = repos.project("GitMergeB", emptyMap())
        repos.session(mine) { session ->
            CodeGitTestRepos.stage(session, "a.txt")
            CodeGitTestRepos.push(session, url, CodeGitTestRepos.commit(session, "First"), setUpstream = true)
        }
        val theirs = repos.session(other) { session ->
            CodeGitTestRepos.pull(session, url)
            File(repos.root(other), "a.txt").writeText("theirs\n")
            CodeGitTestRepos.stage(session, "a.txt")
            CodeGitTestRepos.commit(session, "Their change").also { CodeGitTestRepos.push(session, url, it, setUpstream = false) }
        }
        repos.session(mine) { session ->
            File(repos.root(mine), "a.txt").writeText("mine\n")
            CodeGitTestRepos.stage(session, "a.txt")
            val ours = CodeGitTestRepos.commit(session, "My change")
            val client = CodeGitClient(session)
            assertEquals("not merging: no parents", null, runBlocking { client.status() }.mergeParents)
            val pulled = runBlocking {
                CodeGitClient.finish(client.pull(url, "origin", PullMode.MERGE, CodeGitTestRepos.AUTHOR).events, GitPullResult.serializer())
            }
            assertEquals("conflicts", pulled.outcome)
            val status = runBlocking { client.status() }
            assertTrue(status.merging)
            assertEquals(listOf(ours, theirs), status.mergeParents)
            // A forged MERGE_HEAD changes nothing the engine commits.
            File(repos.root(mine), ".git/MERGE_HEAD").writeText(ours + "\n")
            assertEquals(listOf(ours, theirs), runBlocking { client.status() }.mergeParents)
            runBlocking { client.resolve("a.txt", ConflictTake.THEIRS) }
            val merge = runBlocking { client.commit("Merge", CodeGitTestRepos.AUTHOR) }
            assertEquals(listOf(ours, theirs), runBlocking { client.log(skip = 0, limit = 1) }.single().parents)
            assertEquals(merge, runBlocking { client.status() }.head)
            assertEquals(null, runBlocking { client.status() }.mergeParents)
        }
    }

    @Test fun testForgottenJobIsLost() {
        val events = runBlocking { CodeJobStream(987_654_321L).events.toList() }
        assertEquals(listOf<CodeJobEvent>(CodeJobEvent.Lost), events)
    }
}
