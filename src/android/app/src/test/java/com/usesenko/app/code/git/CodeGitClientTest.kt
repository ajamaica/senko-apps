package com.usesenko.app.code.git

import com.usesenko.app.R
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeGitError
import com.usesenko.app.code.core.CodeJobEvent
import com.usesenko.app.code.core.CodeJobFailureBody
import com.usesenko.app.code.core.CodeJobPort
import com.usesenko.app.code.core.CodeJobProgress
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodeNative
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * The Git tab's client without the engine (the bridge is the device's: CodeGitClientDeviceTest runs these against a real
 * repository): the engine's answers decode, a job stream ends on its last update and stops a job its collector leaves,
 * `dirty` maps to Save first, every failure keeps its code and detail, and the model's pure rules (Push's reason,
 * github.com remotes, a remote's parts). iOS twin: SenkoTests/Code/CodeGitClientTests.swift.
 */
class CodeGitClientTest {
    /** A job that answers [updates] in turn; cancel() makes the next answer the job's `cancelled` end. */
    private class FakeJobs(private val updates: MutableList<String>) : CodeJobPort {
        val waits = java.util.Collections.synchronizedList(mutableListOf<Long>())
        @Volatile var cancels = 0
        @Volatile private var cancelled = false
        @Synchronized override fun wait(job: Long, afterSeq: Long, timeoutMs: Int): String {
            waits += afterSeq
            if (cancelled) return """{"state":"done","seq":$afterSeq,"out":"","dropped":0,"progress":null,"status":1,"result":{"failure":"cancelled","message":"x"}}"""
            if (updates.isEmpty()) { Thread.sleep(20); return """{"state":"running","seq":$afterSeq,"out":"","dropped":0,"progress":null,"status":null,"result":null}""" }
            val next = updates.removeAt(0)
            if (next == "LIMIT") throw CodeNative.BridgeException(CodeNative.LIMIT, "limit", "limit", 0)
            if (next == "NOJOB") throw CodeNative.BridgeException(CodeNative.HANDLE, "noJob", "no job", 0)
            return next
        }
        @Synchronized override fun cancel(job: Long) { cancels += 1; cancelled = true }
    }

    private fun running(seq: Long, out: String = "", progress: String = "null") =
        """{"state":"running","seq":$seq,"out":"${Base64.getEncoder().encodeToString(out.toByteArray())}","dropped":0,"progress":$progress,"status":null,"result":null}"""

    @Test(timeout = 20_000) fun testStatusDecodes() {
        val status = GitStatus.decode("""{"branch":"main","head":"${"a".repeat(40)}","upstream":"origin/main","ahead":2,"behind":1,
            "shallow":false,"merging":false,"truncated":false,"files":[
            {"path":"README.md","index":"modified","worktree":"none","conflicted":false},
            {"path":"notes.txt","index":"none","worktree":"untracked","conflicted":false},
            {"path":"both.txt","index":"added","worktree":"modified","conflicted":false},
            {"path":"c.txt","index":"modified","worktree":"modified","conflicted":true},
            {"path":"later.txt","index":"none","worktree":"somethingNew","conflicted":false}]}""")
        assertEquals("main", status.branch)
        assertEquals("origin", status.upstreamRemote)
        assertEquals(2, status.ahead)
        assertEquals(listOf("README.md", "both.txt"), status.staged.map { it.path })
        assertEquals(listOf("notes.txt", "both.txt", "later.txt"), status.unstaged.map { it.path })
        assertEquals(listOf("c.txt"), status.conflicted.map { it.path })
        assertEquals("a word this build doesn't know reads as modified", GitChange.MODIFIED, status.files.last().worktree)
        assertNull("not merging: no parents", status.mergeParents)
        val merging = GitStatus.decode("""{"branch":"main","head":"a","merging":true,"files":[],"mergeParents":["a","b"]}""")
        assertEquals(listOf("a", "b"), merging.mergeParents)
        val odd = GitStatus.decode("""{"branch":"main","head":"a","merging":true,"files":[],"mergeParents":{"x":1}}""")
        assertNull("a field of another shape reads as absent, and the status still decodes", odd.mergeParents)
        assertEquals("main", odd.branch)
        val detached = GitStatus.decode("""{"branch":null,"head":null,"upstream":null,"ahead":0,"behind":0,"shallow":true,"merging":false,"files":[],"truncated":false}""")
        assertNull(detached.branch)
        assertNull(detached.upstreamRemote)

        val diff = FileDiff.decode("""{"path":"a.txt","binary":false,"truncated":false,"hunks":[{"id":"abc","header":"@@ -1 +1 @@","oldStart":1,
            "oldLines":1,"newStart":1,"newLines":1,"lines":[{"kind":"-","text":"base","old":1,"new":null},{"kind":"+","text":"more","old":null,"new":1}]}]}""")
        assertEquals("abc", diff.hunks.single().id)
        assertEquals(listOf("-", "+"), diff.hunks.single().lines.map { it.kind })
        val abort = GitAbortResult.decode("""{"branch":"main","head":null,"upstream":null,"ahead":0,"behind":0,"shallow":false,"merging":false,"files":[],"truncated":false,"kept":["b.txt"]}""")
        assertEquals(listOf("b.txt"), abort.kept)
        assertEquals("main", abort.status.branch)
        val commit = GitCommit("x", "Edit", "Test Person <test@example.com>", 0, listOf("p"))
        assertEquals("Test Person", commit.authorName)
    }

    @Test(timeout = 20_000) fun testJobStreamEndsOnDone() = runBlocking {
        val jobs = FakeJobs(mutableListOf(
            running(0, progress = """{"phase":"receiving","done":1,"total":4}"""),
            "LIMIT",
            running(5, out = "hello"),
            running(5, progress = """{"phase":"receiving","done":1,"total":4}"""),
            """{"state":"done","seq":5,"out":"","dropped":0,"progress":null,"status":0,"result":{"updated":1,"shallow":false}}""",
        ))
        val events = CodeJobStream(7, port = jobs, dispatcher = Dispatchers.IO).events.toList()
        assertEquals(CodeJobEvent.Progress(CodeJobProgress("receiving", 1, 4)), events[0])
        assertEquals("hello", String((events[1] as CodeJobEvent.Output).bytes))
        assertEquals("a progress report seen before isn't repeated", 3, events.size)
        val done = events.last() as CodeJobEvent.Done
        assertEquals(0, done.status)
        assertEquals("seq is passed back as afterSeq", 5L, jobs.waits.last())
        assertEquals("a job that ended is never cancelled", 0, jobs.cancels)
        val fetched = CodeGitClient.finish(CodeJobStream(8, port = FakeJobs(mutableListOf(
            """{"state":"done","seq":0,"out":"","dropped":0,"progress":null,"status":0,"result":{"updated":1,"shallow":false}}"""))).events,
            GitFetchResult.serializer())
        assertEquals(GitFetchResult(1, false), fetched)
    }

    @Test(timeout = 20_000) fun testJobStreamCancelYieldsCancelled() = runBlocking {
        val jobs = FakeJobs(mutableListOf())
        val stream = CodeJobStream(9, port = jobs)
        stream.cancel()
        try {
            CodeGitClient.finish(stream.events, GitFetchResult.serializer())
            fail("a cancelled job fails")
        } catch (failure: CodeFailureException) {
            assertEquals(CodeFailure.Git(CodeGitError("cancelled")), failure.failure)
        }
        // A collector that stops early stops the job.
        val left = FakeJobs(mutableListOf(running(0, out = "a"), running(1, out = "b")))
        CodeJobStream(10, port = left).events.take(1).collect()
        assertEquals(1, left.cancels)
    }

    @Test(timeout = 20_000) fun testDirtyMapsToSaveFirst() {
        val refused = CodeNative.BridgeException(CodeNative.INVALID, "dirty", "unsaved", 0, """{"paths":["a.txt"]}""")
        assertEquals(CodeFailure.Dirty(listOf("a.txt")), (CodeFailure.fromGit(refused) as CodeFailureException).failure)
        assertEquals(CodeFailure.Dirty(listOf("a.txt")),
            CodeFailure.job(CodeJobFailureBody.parse("""{"failure":"dirty","message":"m","detail":{"paths":["a.txt"]}}""")!!))
        assertEquals(R.string.code_git_save_first, CodeGitMessages.message(CodeFailure.Dirty(listOf("a.txt"))))
    }

    @Test(timeout = 20_000) fun testForgottenJobIsLost() = runBlocking {
        val events = CodeJobStream(11, port = FakeJobs(mutableListOf("NOJOB"))).events.toList()
        assertEquals(listOf<CodeJobEvent>(CodeJobEvent.Lost), events)
        try {
            CodeGitClient.finish(CodeJobStream(12, port = FakeJobs(mutableListOf("NOJOB"))).events, GitPushResult.serializer())
            fail("lost is neither success nor a push failure")
        } catch (failure: CodeFailureException) {
            assertEquals(CodeFailure.Git(CodeGitError("noJob")), failure.failure)
        }
    }

    @Test(timeout = 20_000) fun testFailureCodesCarryTheirDetail() {
        fun git(code: String, detail: String?) = (CodeFailure.fromGit(CodeNative.BridgeException(CodeNative.INVALID, code, "m", 0, detail))
            as CodeFailureException).failure
        assertEquals(CodeFailure.Git(CodeGitError("conflict", listOf("a.txt"))), git("conflict", """{"paths":["a.txt"]}"""))
        assertEquals(CodeFailure.Git(CodeGitError("checkoutIncomplete", listOf("m/b.txt"), pull = true)),
            git("checkoutIncomplete", """{"paths":["m/b.txt"],"pull":true}"""))
        assertEquals("an SSH host's detail never loses the code", CodeFailure.HostKeyUnknown,
            git("hostKeyUnknown", """{"host":"h","port":22,"fingerprint":"SHA256:x"}"""))
        assertEquals(CodeFailure.Busy, git("busy", null))
        val job = CodeFailure.job(CodeJobFailureBody.parse("""{"failure":"io","message":"m","detail":{"kept":["b.txt"]}}""")!!)
        assertTrue(job is CodeFailure.Storage)
        assertEquals(CodeFailure.Git(CodeGitError("rejected")), CodeFailure.job(CodeJobFailureBody.parse("""{"failure":"rejected","message":"m"}""")!!))
        assertEquals(CodeFailure.Git(CodeGitError("auth", kept = listOf("b.txt"))),
            CodeFailure.job(CodeJobFailureBody.parse("""{"failure":"auth","message":"m","detail":{"kept":["b.txt"]}}""")!!))
        assertNull(CodeJobFailureBody.parse("""{"updated":1}"""))
    }

    /** Review of 5a, item 1: a buffer's SE_STALE carries "stale" too; outside git calls it stays the stale-revision failure. */
    @Test(timeout = 20_000) fun testStaleRevisionIsNotAGitFailure() {
        val stale = CodeNative.BridgeException(CodeNative.STALE, "stale", "revision", 3)
        assertEquals(CodeFailure.Stale, (CodeFailure.from(stale) as CodeFailureException).failure)
        val dirty = CodeNative.BridgeException(CodeNative.INVALID, "conflict", "m", 0, """{"paths":["a"]}""")
        assertFalse("the shared decoder reads no git codes", (CodeFailure.from(dirty) as? CodeFailureException)?.failure is CodeFailure.Git)
        // A push's "stale" (a job's result) is the git one.
        assertEquals(CodeFailure.Git(CodeGitError("stale")), CodeFailure.job(CodeJobFailureBody("stale")))
    }

    @Test(timeout = 20_000) fun testPushReasons() {
        val base = GitStatus(branch = "main", head = "a".repeat(40), upstream = "origin/main", ahead = 1)
        fun reason(status: GitStatus?, running: Boolean = false, stored: Boolean = true, repo: Boolean = false) =
            CodeGitModel.pushState(status, running, busy = false, hasStoredRemote = stored, hasRepoRemote = repo)
        assertEquals(CodeGitModel.PushState.Ready, reason(base))
        assertEquals(CodeGitModel.PushState.Waiting, reason(base, running = true))
        assertEquals(CodeGitModel.PushState.Blocked(R.string.code_git_nothing_to_push), reason(base.copy(ahead = 0)))
        assertEquals("no upstream yet: push sets it", CodeGitModel.PushState.Ready, reason(base.copy(upstream = null, ahead = 0)))
        assertEquals(CodeGitModel.PushState.Blocked(R.string.code_git_finish_merge), reason(base.copy(merging = true)))
        assertEquals(CodeGitModel.PushState.Blocked(R.string.code_git_switch_to_push), reason(base.copy(branch = null)))
        assertEquals(CodeGitModel.PushState.Blocked(R.string.code_git_commit_first), reason(base.copy(head = null)))
        assertEquals(CodeGitModel.PushState.Blocked(R.string.code_git_no_remote), reason(base, stored = false))
        assertEquals("a repository remote asks first, then pushes", CodeGitModel.PushState.Ready, reason(base, stored = false, repo = true))
    }

    @Test(timeout = 20_000) fun testGitHubRemotes() {
        assertEquals("o" to "r", CodeGitModel.gitHubRepo("https://github.com/o/r.git"))
        assertEquals("o" to "r", CodeGitModel.gitHubRepo("https://github.com/o/r"))
        assertEquals("o" to "r", CodeGitModel.gitHubRepo("git@github.com:o/r.git"))
        assertEquals("o" to "r", CodeGitModel.gitHubRepo("ssh://git@github.com/o/r.git"))
        for (url in listOf("https://gitlab.com/o/r.git", "http://github.com/o/r", "https://github.com:8443/o/r", "https://github.com/o/r/x",
            "https://github.com/o/r?x=1", "https://github.com.evil.example/o/r", "ssh://root@github.com/o/r.git", "file:///tmp/o/r")) {
            assertNull(url, CodeGitModel.gitHubRepo(url))
        }
    }

    /** Final fix wave (ruling 12): every part exactly as written, put back to exactly the address, or nothing. */
    @Test(timeout = 20_000) fun testRemotePartsAreExactOrNothing() {
        assertEquals(GitRemoteParts("https", "", "example.com", "", "/o/r.git", false), GitRemoteParts.of("https://example.com/o/r.git"))
        assertEquals(GitRemoteParts("ssh", "git", "example.com", "", "o/r.git", true), GitRemoteParts.of("git@example.com:o/r.git"))
        assertEquals(GitRemoteParts("ssh", "deploy", "git.example.com", "2222", "/srv/r.git", false),
            GitRemoteParts.of("ssh://deploy@git.example.com:2222/srv/r.git"))
        assertEquals(GitRemoteParts("ssh", "", "[::1]", "22", "/r.git", false), GitRemoteParts.of("ssh://[::1]:22/r.git"))
        assertEquals("a query stays in the path, shown", "/o/r.git?x=1", GitRemoteParts.of("https://example.com/o/r.git?x=1")!!.path)
        val file = GitRemoteParts.of("file:///data/x/origin.git")!!
        assertEquals("", file.host)
        assertFalse("no host: never stored", file.usable())
        assertTrue("file:// only for DEBUG test remotes", file.usable(fileAllowed = true))
        for (odd in listOf("https://a.example/x", "git@h:p", "ssh://u@h:22/p")) assertEquals(odd, GitRemoteParts.of(odd)!!.url)
        assertNull("no scheme and no scp colon", GitRemoteParts.of("/local/path"))
        assertNull("a slash before the colon isn't scp-like", GitRemoteParts.of("./a:b"))
    }

    /** The push card's binding goes in SE_GIT_PUSH exactly as the engine reads it (remoteOid null when the remote had none). */
    @Test(timeout = 20_000) fun testPushRequestCarriesTheShownList() {
        val digest = "d".repeat(64)
        val bound = String(CodeGitClient.pushRequest("https://h/r.git", "origin", "main", "a".repeat(40), false,
            GitPushShown("b".repeat(40), 2, digest)))
        assertTrue(bound, bound.contains("\"outgoing\":{\"remoteOid\":\"${"b".repeat(40)}\",\"count\":2,\"digest\":\"$digest\"}"))
        val new = String(CodeGitClient.pushRequest("https://h/r.git", "origin", "main", "a".repeat(40), true, GitPushShown(null, 1, digest)))
        assertTrue(new, new.contains("\"outgoing\":{\"remoteOid\":null,\"count\":1,\"digest\":\"$digest\"}"))
        assertFalse("the Git tab's own Push shows no list", String(CodeGitClient.pushRequest("u", "o", "b", "e", false, null)).contains("outgoing"))
    }

    private fun done(result: String) = "{\"state\":\"done\",\"seq\":0,\"out\":\"\",\"dropped\":0,\"progress\":null,\"status\":1,\"result\":$result}"

    /** A git job's host-key failure carries what the person checks (ruling 8); the shared decoder is untouched (ruling 7). */
    @Test(timeout = 20_000) fun testGitJobHostKeyFailureIsTheQuestion() = runBlocking {
        val unknown = done("{\"failure\":\"hostKeyUnknown\",\"message\":\"m\",\"detail\":{\"host\":\"git.example.com\",\"port\":22,\"fingerprint\":\"SHA256:abc\"}}")
        try {
            CodeGitClient.finish(CodeJobStream(11, port = FakeJobs(mutableListOf(unknown))).events, GitFetchResult.serializer())
            fail("a host-key failure fails")
        } catch (failure: com.usesenko.app.code.core.CodeHostKeyFailure) {
            assertEquals(com.usesenko.app.code.run.CodeHostKeyQuestion.Unknown(
                com.usesenko.app.code.run.BuildMachineHostKey("git.example.com", 22, "SHA256:abc")), failure.question)
            assertEquals(CodeFailure.HostKeyUnknown, failure.failure)
        }
        val changed = done("{\"failure\":\"hostKeyChanged\",\"message\":\"m\",\"detail\":{\"host\":\"h\",\"port\":2222,\"expected\":\"SHA256:a\",\"actual\":\"SHA256:b\"}}")
        try {
            CodeGitClient.finish(CodeJobStream(12, port = FakeJobs(mutableListOf(changed))).events, GitFetchResult.serializer())
            fail()
        } catch (failure: com.usesenko.app.code.core.CodeHostKeyFailure) {
            assertEquals(com.usesenko.app.code.run.CodeHostKeyQuestion.Changed("h", 2222, "SHA256:a", "SHA256:b"), failure.question)
        }
        // Without its detail there is nothing to check: the plain failure.
        val bare = done("{\"failure\":\"hostKeyUnknown\",\"message\":\"m\"}")
        try {
            CodeGitClient.finish(CodeJobStream(13, port = FakeJobs(mutableListOf(bare))).events, GitFetchResult.serializer())
            fail()
        } catch (failure: CodeFailureException) {
            assertFalse(failure is com.usesenko.app.code.core.CodeHostKeyFailure)
            assertEquals(CodeFailure.HostKeyUnknown, failure.failure)
        }
    }

    @Test(timeout = 20_000) fun testNewAnswerFieldsDecode() {
        val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }
        assertEquals("main", json.decodeFromString(GitCommitPreview.serializer(), "{\"tree\":\"t\",\"parents\":[\"p\"],\"files\":[],\"branch\":\"main\"}").branch)
        assertEquals("e".repeat(64), json.decodeFromString(GitOutgoing.serializer(),
            "{\"remoteOid\":null,\"state\":\"new\",\"commits\":[],\"count\":0,\"countExact\":true,\"digest\":\"${"e".repeat(64)}\"}").digest)
    }

    @Test(timeout = 20_000) fun testMessagesHaveAString() {
        for (code in CodeGitError.CODES) assertTrue(code, CodeGitMessages.message(CodeFailure.Git(CodeGitError(code))) != 0)
        assertEquals(R.string.code_git_network, CodeGitMessages.message(CodeFailure.Git(CodeGitError("unsupportedUrl"))))
        assertEquals(R.string.code_git_network, CodeGitMessages.message(CodeFailure.Git(CodeGitError("network"))))
        assertEquals(R.string.code_failure_host_key_changed, CodeGitMessages.message(CodeFailure.HostKeyChanged))
    }
}
