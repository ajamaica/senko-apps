package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.GitHubInfo
import kotlinx.coroutines.runBlocking
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * Every hop of a skill fetch is checked before it is made. A local stub stands
 * in for the allowed hosts: the client is asked for the real addresses and a
 * factory sends them to the stub, recording each address that was asked for.
 * A refused address is never asked for at all.
 */
class SkillFetchPolicyTest {
    @get:Rule val temporary = TemporaryFolder()
    private lateinit var server: MockWebServer
    private lateinit var client: OkHttpClient
    private val asked = mutableListOf<String>()
    private val warnings = mutableListOf<String>()
    private val document = "https://raw.githubusercontent.com/u/r/b/SKILL.md"

    @Before fun start() {
        server = MockWebServer().also { it.start() }
        client = OkHttpClient.Builder().retryOnConnectionFailure(false).followRedirects(false).followSslRedirects(false).build()
    }
    @After fun stop() { client.connectionPool.evictAll(); client.dispatcher.executorService.shutdown(); server.shutdown() }

    /** Sends whatever is asked for to the stub, as the real hosts would be reached. */
    private val toStub = Call.Factory { request ->
        asked += request.url.toString()
        val query = request.url.encodedQuery?.let { "?$it" }.orEmpty()
        client.newCall(request.newBuilder().url(server.url(request.url.encodedPath + query)).build())
    }
    private fun http(calls: Call.Factory = toStub) = SkillDownloadHttp(calls, warnings::add) {}
    private fun redirect(to: String, status: Int = 302) = MockResponse().setResponseCode(status).setHeader("Location", to)

    @Test fun aClientThatFollowsRedirectsStillNeverAsksForAnUncheckedHop() = runBlocking {
        val other = MockWebServer().also { it.start() }
        val following = OkHttpClient.Builder().followRedirects(true).followSslRedirects(true).build()
        try {
            // Only the first stub may be fetched from; the redirect leads to another one.
            val allowed: (okhttp3.HttpUrl) -> Boolean = { it.host == server.url("/").host && it.port == server.port }
            server.enqueue(redirect(other.url("/SKILL.md").toString()))
            other.enqueue(MockResponse().setBody("made-up skill"))
            val refused = runCatching { SkillDownloadHttp(following, warnings::add, allows = allowed).document(server.url("/SKILL.md").toString()) }
                .exceptionOrNull()
            assertTrue("$refused", refused is SkillAddressRefused)
            assertEquals("the unchecked hop was asked for", 0, other.requestCount)
        } finally {
            following.dispatcher.executorService.shutdown(); following.connectionPool.evictAll(); other.shutdown()
        }
    }

    @Test fun anAddressARewritingInterceptorSendsIsCheckedBeforeItIsSent() = runBlocking {
        // An interceptor of the client sends every request to the stub instead of the checked address.
        val rewriting = OkHttpClient.Builder().addInterceptor { chain ->
            chain.proceed(chain.request().newBuilder().url(server.url("/SKILL.md")).build())
        }.build()
        try {
            server.enqueue(MockResponse().setBody("made-up skill"))
            val allowed: (okhttp3.HttpUrl) -> Boolean = { it.host == "allowed.invalid" && it.isHttps }
            val refused = runCatching { SkillDownloadHttp(rewriting, warnings::add, allows = allowed).document("https://allowed.invalid/SKILL.md") }
                .exceptionOrNull()
            assertTrue("$refused", refused is SkillAddressRefused)
            assertEquals("the rewritten address was never asked for", 0, server.requestCount)
        } finally { rewriting.dispatcher.executorService.shutdown(); rewriting.connectionPool.evictAll() }
    }

    @Test fun theClientsOwnRetryOfTheSameAddressIsNotARedirect() = runBlocking {
        val retrying = OkHttpClient.Builder().build()
        try {
            val allowed: (okhttp3.HttpUrl) -> Boolean = { it.host == server.url("/").host && it.port == server.port }
            // A 408 is asked again by the client itself, for the same checked address.
            server.enqueue(MockResponse().setResponseCode(408))
            server.enqueue(MockResponse().setBody("made-up skill"))
            assertEquals("made-up skill", SkillDownloadHttp(retrying, warnings::add, allows = allowed).document(server.url("/SKILL.md").toString()))
            assertEquals(2, server.requestCount)
        } finally { retrying.dispatcher.executorService.shutdown(); retrying.connectionPool.evictAll() }
    }

    @Test fun aRedirectThatStaysOnAnAllowedHostOverHttpsIsFollowed() = runBlocking {
        server.enqueue(redirect("https://raw.githubusercontent.com/u/r/b/moved/SKILL.md", 301))
        server.enqueue(redirect("/u/r/b/again/SKILL.md", 307))
        server.enqueue(MockResponse().setBody("made-up skill"))
        assertEquals("made-up skill", http().document(document))
        assertEquals(listOf(document, "https://raw.githubusercontent.com/u/r/b/moved/SKILL.md", "https://raw.githubusercontent.com/u/r/b/again/SKILL.md"), asked)
    }

    @Test fun aRedirectToCleartextAnotherHostOrALocalAddressFailsTheFetchAndIsNeverAskedFor() = runBlocking {
        for (target in listOf(
            "http://raw.githubusercontent.com/u/r/b/SKILL.md", "https://made-up.invalid/u/r/b/SKILL.md", "http://127.0.0.1:8080/SKILL.md",
            "https://localhost/SKILL.md", "http://10.0.2.2/SKILL.md", "https://raw.githubusercontent.com:8443/u/r/b/SKILL.md",
            "https://made-up@raw.githubusercontent.com/u/r/b/SKILL.md", "file:///made/up/SKILL.md", server.url("/SKILL.md").toString(),
        )) {
            asked.clear()
            server.enqueue(redirect(target))
            val refused = runCatching { http().document(document) }.exceptionOrNull()
            assertTrue("$target: $refused", refused is SkillAddressRefused)
            assertEquals("$target was asked for", listOf(document), asked)
        }
        assertEquals("the stub only ever saw the first hops", 9, server.requestCount)
    }

    @Test fun aChainOfRedirectsEndsAfterAFewHops() = runBlocking {
        repeat(10) { server.enqueue(redirect("https://raw.githubusercontent.com/u/r/b/loop$it/SKILL.md")) }
        val refused = runCatching { http().document(document) }.exceptionOrNull()
        assertTrue("$refused", refused is SkillAddressRefused)
        assertEquals(6, asked.size)
    }

    @Test fun anAddressThatIsNotAllowedIsRefusedBeforeAnyRequestWhicheverFetchAsksForIt() = runBlocking {
        for (address in listOf("http://raw.githubusercontent.com/u/r/b/SKILL.md", "https://made-up.invalid/x", server.url("/x").toString())) {
            assertTrue(runCatching { http().document(address) }.exceptionOrNull() is SkillAddressRefused)
            assertNull(http().bytes(address))
            assertNull(http().contents(address) {})
        }
        assertTrue(asked.isEmpty())
        assertEquals(0, server.requestCount)
    }

    @Test fun aClientThatFollowedARedirectByItselfIsNotTrusted() = runBlocking {
        // A factory whose client follows redirects: the hop it took was never checked, so the answer is refused.
        val following = OkHttpClient.Builder().retryOnConnectionFailure(false).build()
        val calls = Call.Factory { request -> following.newCall(request.newBuilder().url(server.url(request.url.encodedPath)).build()) }
        server.enqueue(redirect(server.url("/elsewhere").toString()))
        server.enqueue(MockResponse().setBody("made-up skill from elsewhere"))
        assertTrue(runCatching { http(calls).document(document) }.exceptionOrNull() is SkillAddressRefused)
        following.connectionPool.evictAll(); following.dispatcher.executorService.shutdown()
    }

    @Test fun aListingWhoseDownloadAddressPointsElsewhereFailsThatFileAndWritesNothing() = runBlocking {
        val root = temporary.newFolder("skill")
        fun file(name: String, url: String) = JSONObject().put("name", name).put("type", "file").put("download_url", url)
        server.enqueue(MockResponse().setBody(JSONArray(listOf(
            file("elsewhere.sh", "https://made-up.invalid/elsewhere.sh"),
            file("clear.sh", "http://raw.githubusercontent.com/u/r/b/clear.sh"),
            file("local.sh", "http://127.0.0.1:8080/local.sh"),
            file("good.sh", "https://raw.githubusercontent.com/u/r/b/good.sh"),
        )).toString()))
        server.enqueue(MockResponse().setBody("good"))
        val outcome = SkillSiblingDownloader(http(), {}, warnings::add).download(GitHubInfo("u", "r", "b", ""), root)
        assertEquals(1, outcome.filesWritten)
        assertEquals(3, outcome.filesFailed)
        assertFalse(outcome.isComplete)
        assertEquals(listOf("good.sh"), root.list()!!.toList())
        assertEquals("good", File(root, "good.sh").readText())
        assertEquals(listOf("https://api.github.com/repos/u/r/contents?ref=b", "https://raw.githubusercontent.com/u/r/b/good.sh"), asked)
    }
}
