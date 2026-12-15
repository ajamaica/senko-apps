package com.usesenko.app.code.git

import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The live checks of a pushed branch (Phase 4 Task 4a): [CodeChecksModel] polls GitHub's check runs every 15 s with the
 * last ETag, stops once every run has finished, and waits out a rate limit until its reset. Time is a fake clock that
 * jumps to each wake-up at once (and stops the model past its horizon); requests go to [GitHubStub]. iOS twin:
 * SenkoTests/Code/CodeChecksModelTests.swift.
 */
class CodeChecksModelTest {
    private val stub = GitHubStub()
    private val start = 1_795_000_000_000L

    @Before fun setUp() = stub.reset()

    private fun client() = GitHubClient({ "ghp_CHECKSTOKEN0123456789" }, stub.client())

    @Test fun testChecksModelStopsPollingWhenDone() = runBlocking {
        val clock = FakeChecksClock(start, horizonMillis = 600_000)
        val answers = ArrayDeque(listOf(fixture("check_runs_running.json"), fixture("check_runs_failed.json")))
        stub.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") {
            json(if (answers.size > 1) answers.removeFirst() else answers.first(), "ETag" to "\"e1\"")
        }
        val source = TimedSource(client(), clock)
        val model = CodeChecksModel(source, clock, this)
        model.start("octocat", "Hello-World", "feature")
        assertEquals(ChecksSummary.Pending, model.summary.value)
        model.job?.join()
        assertEquals("a request at once, then one 15 s later", listOf(0L, 15_000L), source.times)
        assertEquals(ChecksSummary.Failed(1), model.summary.value)
        assertEquals(listOf("build", "test"), model.runs.value.map { it.name })
        assertFalse(model.isPolling.value)
        assertNull(model.failure.value)
        // Done: no request in the next 60 s (the model sleeps no more; the clock never moved past the last poll).
        assertEquals(15_000L, clock.elapsed)
        assertEquals(2, stub.requests.size)
        assertEquals("\"e1\"", stub.requests[1].header("If-None-Match"))
    }

    @Test fun testRateLimitBacksOff() = runBlocking {
        val clock = FakeChecksClock(start, horizonMillis = 600_000)
        val reset = start + 120_000
        var calls = 0
        stub.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") {
            if (calls++ == 0) status(403, """{"message":"API rate limit exceeded"}""",
                "X-RateLimit-Remaining" to "0", "X-RateLimit-Reset" to (reset / 1000).toString())
            else json(fixture("check_runs_failed.json"))
        }
        val source = TimedSource(client(), clock)
        val model = CodeChecksModel(source, clock, this)
        model.start("octocat", "Hello-World", "feature")
        model.job?.join()
        assertEquals("the second request waits for the reset", listOf(0L, 120_000L), source.times)
        assertEquals(listOf<GitHubFailure>(GitHubFailure.RateLimited(reset)), source.failures)
        assertEquals(ChecksSummary.Failed(1), model.summary.value)
    }

    /** Passed when every run finished without a failure; pending while one runs or none exists yet. */
    @Test fun testSummary() {
        fun run(status: String, conclusion: String?) = GitHubCheckRun(1, "x", status, conclusion, null, null, null, null, null, 0)
        assertEquals(ChecksSummary.Pending, CodeChecksModel.summary(emptyList()))
        assertEquals(ChecksSummary.Pending, CodeChecksModel.summary(listOf(run("completed", "success"), run("in_progress", null))))
        assertEquals(ChecksSummary.Passed,
            CodeChecksModel.summary(listOf(run("completed", "success"), run("completed", "skipped"), run("completed", "neutral"))))
        assertEquals(ChecksSummary.Failed(2),
            CodeChecksModel.summary(listOf(run("completed", "failure"), run("completed", "timed_out"), run("completed", "success"))))
    }

    /** Signed out: the model stops at once and says why. */
    @Test fun testStopsOnNotSignedIn() = runBlocking {
        val clock = FakeChecksClock(start, horizonMillis = 600_000)
        stub.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { status(401, """{"message":"Bad credentials"}""") }
        val model = CodeChecksModel(TimedSource(client(), clock), clock, this)
        model.start("octocat", "Hello-World", "feature")
        model.job?.join()
        assertEquals(GitHubFailure.NotSignedIn, model.failure.value)
        assertEquals(1, stub.requests.size)
        assertEquals(0L, clock.elapsed)
    }

    @Test fun testStopCancelsPolling() = runBlocking {
        val clock = FakeChecksClock(start, horizonMillis = 600_000)
        stub.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { json(fixture("check_runs_running.json")) }
        val model = CodeChecksModel(TimedSource(client(), clock), clock, this)
        clock.onSleep = { model.stop() }
        model.start("octocat", "Hello-World", "feature")
        model.job?.join()
        assertFalse(model.isPolling.value)
        assertTrue(stub.requests.size <= 2)
    }
}

/** A clock that jumps to each wake-up at once; past the horizon it stops the caller as a cancelled sleep would. */
internal class FakeChecksClock(private val start: Long, private val horizonMillis: Long) : CodeChecksClock {
    @Volatile private var current = start
    var onSleep: (() -> Unit)? = null
    val elapsed get() = current - start

    override fun now(): Long = current

    override suspend fun sleepUntil(millis: Long) {
        if (millis > current) current = millis
        onSleep?.invoke()
        yield()
        if (current - start > horizonMillis) throw CancellationException("past the test's horizon")
    }
}

/** The real client, with the fake clock's time of each request and every failure recorded. */
private class TimedSource(private val client: GitHubClient, private val clock: FakeChecksClock) : GitHubChecksSource {
    val times = mutableListOf<Long>()
    val failures = mutableListOf<GitHubFailure>()

    override suspend fun checkRuns(owner: String, repo: String, ref: String, etag: String?): GitHubCheckRuns? {
        times += clock.elapsed
        return try {
            client.checkRuns(owner, repo, ref, etag)
        } catch (failure: GitHubFailure) {
            failures += failure
            throw failure
        }
    }
}
