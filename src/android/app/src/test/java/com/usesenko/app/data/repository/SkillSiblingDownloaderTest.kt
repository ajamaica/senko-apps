package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.GitHubInfo
import com.usesenko.app.data.repository.SkillRepository.SiblingDownloadOutcome
import kotlinx.coroutines.*
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files
import java.util.concurrent.TimeUnit

class SkillSiblingDownloaderTest {
    @get:Rule val temporary = TemporaryFolder()
    private lateinit var root: File
    private lateinit var server: MockWebServer
    private lateinit var client: OkHttpClient
    private val info = mutableListOf<String>()
    private val warn = mutableListOf<String>()
    private val source = GitHubInfo("owner", "repo", "main", "skills/demo")
    @Before fun start() {
        root = temporary.newFolder("skill")
        server = MockWebServer().also { it.start() }
        client = OkHttpClient.Builder().retryOnConnectionFailure(false).build()
    }
    @After fun stop() {
        client.connectionPool.evictAll()
        client.dispatcher.executorService.shutdown()
        server.shutdown()
    }
    private fun downloader(): SkillSiblingDownloader {
        val calls = Call.Factory { request ->
            val query = request.url.encodedQuery?.let { "?$it" }.orEmpty()
            client.newCall(request.newBuilder().url(server.url(request.url.encodedPath + query)).build())
        }
        return SkillSiblingDownloader(SkillDownloadHttp(calls, warn::add) {}, info::add, warn::add)
    }
    private fun file(name: String, url: String = "https://raw.githubusercontent.com/$name") =
        JSONObject().put("name", name).put("type", "file").put("download_url", url)
    private fun dir(name: String) = JSONObject().put("name", name).put("type", "dir")
    private fun listing(vararg items: Any) = MockResponse().setBody(JSONArray(items.toList()).toString())
    private suspend fun download() = downloader().download(source, root)
    private fun paths(count: Int) = List(count) { server.takeRequest().path }

    private fun limited(maxEntries: Int = 2048, maxBytes: Long = 40L * 1024 * 1024): SkillSiblingDownloader {
        val calls = Call.Factory { request ->
            val query = request.url.encodedQuery?.let { "?$it" }.orEmpty()
            client.newCall(request.newBuilder().url(server.url(request.url.encodedPath + query)).build())
        }
        return SkillSiblingDownloader(SkillDownloadHttp(calls, warn::add) {}, info::add, warn::add, maxEntries, maxBytes)
    }

    @Test fun theLimitsAreTheArchivesOwn() {
        assertEquals(2048, SkillArchiveReader.ENTRY_LIMIT)
        assertEquals(40 * 1024 * 1024, SkillArchiveReader.EXPANDED_LIMIT)
        val defaults = SkillSiblingDownloader(SkillDownloadHttp(client))
        assertEquals(SkillArchiveReader.ENTRY_LIMIT, defaults.maxEntries)
        assertEquals(SkillArchiveReader.EXPANDED_LIMIT.toLong(), defaults.maxBytes)
    }

    @Test fun moreEntriesThanTheLimitStopTheFetchWithAReason() = runBlocking {
        server.enqueue(listing(file("a"), dir("sub"), file("b")))
        server.enqueue(MockResponse().setBody("A"))
        server.enqueue(listing(file("c"), file("d"), file("e")))
        server.enqueue(MockResponse().setBody("C"))
        // a, sub and sub/c are three entries; the fourth is never fetched and nothing after it is.
        val outcome = limited(maxEntries = 3).download(source, root)
        assertFalse(outcome.isComplete)
        assertEquals("More than 3 files and folders beside the skill document; the rest was not fetched", outcome.reason)
        assertEquals(2, outcome.filesWritten)
        assertEquals(setOf("a", "sub"), root.list()!!.toSet())
        assertEquals(listOf("c"), File(root, "sub").list()!!.toList())
        assertEquals("only the listings and the two files were asked for", 4, server.requestCount)
    }

    @Test fun moreBytesInSumThanTheLimitStopTheFetchWithAReasonAndTheFileThatPassedItIsNotWritten() = runBlocking {
        server.enqueue(listing(file("a"), file("b"), file("c")))
        server.enqueue(MockResponse().setBody("x".repeat(60)))
        server.enqueue(MockResponse().setBody("x".repeat(60)))
        val outcome = limited(maxBytes = 100).download(source, root)
        assertFalse(outcome.isComplete)
        assertEquals("The files beside the skill document are larger than 100 bytes in sum; the rest was not fetched", outcome.reason)
        assertEquals(1, outcome.filesWritten)
        assertEquals(listOf("a"), root.list()!!.toList())
        assertEquals(3, server.requestCount)
    }

    @Test fun walkIsDepthFirstAndSkipsOnlyTheRootSkillDocument() = runBlocking {
        File(root, "SKILL.md").writeText("original")
        server.enqueue(listing(file("skill.MD"), dir("scripts"), file("last.txt")))
        server.enqueue(listing(file("SKILL.md"), file("run.sh")))
        server.enqueue(MockResponse().setBody("nested"))
        server.enqueue(MockResponse().setBody("script"))
        server.enqueue(MockResponse().setBody("last"))
        assertEquals(SiblingDownloadOutcome(3, 0, null), download())
        assertEquals("original", File(root, "SKILL.md").readText())
        assertEquals("nested", File(root, "scripts/SKILL.md").readText())
        assertEquals("script", File(root, "scripts/run.sh").readText())
        assertEquals(listOf("/repos/owner/repo/contents/skills/demo?ref=main",
            "/repos/owner/repo/contents/skills/demo/scripts?ref=main", "/SKILL.md", "/run.sh", "/last.txt"), paths(5))
    }

    @Test fun unchangedFilesAreCountedWithoutBeingRewrittenOrDeletingUnlistedFiles() = runBlocking {
        val existing = File(root, "same").apply { writeBytes(byteArrayOf(0, -1)); setLastModified(1000L) }
        val untouched = File(root, "local").apply { writeText("keep") }
        server.enqueue(listing(file("same")))
        server.enqueue(MockResponse().setBody(okio.Buffer().write(byteArrayOf(0, -1))))
        assertEquals(SiblingDownloadOutcome(1, 0, null), download())
        assertEquals(1000L, existing.lastModified())
        assertEquals("keep", untouched.readText())
        assertEquals(listOf("[siblings] kept same (unchanged, 2B)"), info)
    }

    @Test fun fileFailuresAccumulateAndRetainTheFirstReasonWhileContinuing() = runBlocking {
        server.enqueue(listing(file("missing", ""), file("bad"), file("ok")))
        server.enqueue(MockResponse().setResponseCode(404))
        server.enqueue(MockResponse().setBody("works"))
        assertEquals(SiblingDownloadOutcome(1, 2, "Missing download_url for missing"), download())
        assertEquals("works", File(root, "ok").readText())
        assertFalse(File(root, "bad").exists())
    }

    @Test fun directoryFailureSetsReasonWithoutIncrementingFileFailures() = runBlocking {
        server.enqueue(listing(dir("missing"), file("ok")))
        server.enqueue(MockResponse().setResponseCode(404))
        server.enqueue(MockResponse().setBody("works"))
        val result = download()
        assertEquals(1, result.filesWritten)
        assertEquals(0, result.filesFailed)
        assertEquals("GitHub contents API HTTP 404 for https://api.github.com/repos/owner/repo/contents/skills/demo/missing?ref=•••", result.reason)
        assertFalse(result.isComplete)
    }

    @Test fun malformedDirectoryBodiesKeepATruncatedFirstLineReason() = runBlocking {
        val firstLine = "not-json-" + "x".repeat(200)
        server.enqueue(MockResponse().setBody("$firstLine\nsecond line"))
        assertEquals(SiblingDownloadOutcome(0, 0,
            "GitHub contents API returned non-array JSON for skills/demo: ${firstLine.take(160)}"), download())
        assertEquals(1, server.requestCount)
    }

    @Test fun ignoredEntriesAndEmptyListsAreComplete() = runBlocking {
        server.enqueue(listing(7, JSONObject.NULL, JSONObject(), file(""),
            JSONObject().put("name", "link").put("type", "symlink"),
            JSONObject().put("name", "submodule").put("type", "submodule")))
        assertEquals(SiblingDownloadOutcome(0, 0, null), download())
        assertEquals(1, server.requestCount)
        assertTrue(root.listFiles()!!.isEmpty())
    }

    @Test fun depthFiveIsVisitedAndDepthSixIsReportedWithoutARequest() = runBlocking {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) = listing(dir("nested"))
        }
        val result = download()
        assertEquals(6, server.requestCount)
        assertEquals(0, result.filesFailed)
        assertEquals("Max recursion depth (5) at skills/demo/" + List(6) { "nested" }.joinToString("/") + " — stopping", result.reason)
    }

    @Test fun directoryNamesAreEncodedWithoutLosingPathSeparators() = runBlocking {
        server.enqueue(listing())
        val custom = source.copy(dirPath = "space here/雪+%")
        assertTrue(downloader().download(custom, root).isComplete)
        assertEquals("/repos/owner/repo/contents/space%20here/%E9%9B%AA+%25?ref=main", server.takeRequest().path)
    }

    @Test fun invalidComponentsNeverFetchOrWriteOutsideTheRoot() = runBlocking {
        val outside = File(root.parentFile, "outside").apply { writeText("original") }
        server.enqueue(listing(file("../outside"), dir(".."), file("/absolute"), file("."), file("bad\u0000name")))
        val result = download()
        assertEquals(SiblingDownloadOutcome(0, 5, "Unsafe sibling path: ../outside"), result)
        assertEquals(1, server.requestCount)
        assertEquals("original", outside.readText())
        assertTrue(root.listFiles()!!.isEmpty())
    }

    @Test fun existingDirectoryAndFileSymlinksCannotEscapeTheInstallationRoot() = runBlocking {
        val outside = temporary.newFolder("outside")
        val original = File(outside, "file").apply { writeText("original") }
        Files.createSymbolicLink(File(root, "scripts").toPath(), outside.toPath())
        Files.createSymbolicLink(File(root, "linked").toPath(), original.toPath())
        server.enqueue(listing(dir("scripts"), file("linked")))
        assertEquals(SiblingDownloadOutcome(0, 2, "Unsafe sibling path: scripts"), download())
        assertEquals(1, server.requestCount)
        assertEquals("original", original.readText())
    }

    @Test fun internalSymlinksRemainUsable() = runBlocking {
        val target = File(root, "actual").apply { writeText("old") }
        Files.createSymbolicLink(File(root, "linked").toPath(), target.toPath())
        server.enqueue(listing(file("linked")))
        server.enqueue(MockResponse().setBody("new"))
        assertEquals(SiblingDownloadOutcome(1, 0, null), download())
        assertEquals("new", target.readText())
    }

    @Test fun pathIsCheckedAgainAfterTheNetworkSuspension() = runBlocking {
        val outside = temporary.newFolder("outside")
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = when (request.path) {
                "/repos/owner/repo/contents/skills/demo?ref=main" -> listing(dir("scripts"))
                "/repos/owner/repo/contents/skills/demo/scripts?ref=main" -> listing(file("run.sh"))
                "/run.sh" -> {
                    Files.createSymbolicLink(File(root, "scripts").toPath(), outside.toPath())
                    MockResponse().setBody("downloaded")
                }
                else -> MockResponse().setResponseCode(404)
            }
        }
        assertEquals(SiblingDownloadOutcome(0, 1, "Unsafe sibling path: scripts/run.sh"), download())
        assertFalse(File(outside, "run.sh").exists())
    }

    @Test fun filesystemErrorsStillPropagateInsteadOfClaimingSuccess() = runBlocking {
        File(root, "collision").mkdir()
        server.enqueue(listing(file("collision")))
        server.enqueue(MockResponse().setBody("data"))
        assertTrue(runCatching { download() }.exceptionOrNull() is java.io.IOException)
    }

    @Test fun cancelledBlobDownloadDoesNotInstallAFileOrStartTheNextOne() = runBlocking {
        server.enqueue(listing(file("first"), file("second")))
        server.enqueue(MockResponse().setHeadersDelay(2, TimeUnit.SECONDS).setBody("late"))
        val work = launch(Dispatchers.IO) { download() }
        assertNotNull(server.takeRequest(2, TimeUnit.SECONDS))
        assertNotNull(server.takeRequest(2, TimeUnit.SECONDS))
        withTimeout(500) { work.cancelAndJoin() }
        assertFalse(File(root, "first").exists())
        assertFalse(File(root, "second").exists())
        assertEquals(2, server.requestCount)
    }
}
