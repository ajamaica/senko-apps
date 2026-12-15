package com.usesenko.app.code.git

import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.provider.SenkoUserAgent
import java.io.File
import java.net.InetAddress
import java.net.Proxy
import java.net.UnknownHostException
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.Dns
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * The GitHub REST client (Phase 4 Task 4a): sign-in check and token kind, the commit email, paginated repos, pull
 * requests, checks with ETags, the failure context for a failed check, redirects that drop the token, and the credential
 * provider that hands the token to the engine only for github.com. Every request is answered by [GitHubStub], an
 * application interceptor that never calls the network, from `src/shared/code/github-fixtures/`. iOS twin:
 * SenkoTests/Code/GitHubClientTests.swift.
 */
class GitHubClientTest {
    private val token = "ghp_TESTTOKEN0123456789abcdefABCDEF0123"
    private val stub = GitHubStub()

    @Before fun setUp() = stub.reset()

    private fun client(token: String? = this.token) = GitHubClient({ token }, stub.client())

    // Account

    @Test fun testClassicTokenMissingWorkflowScope() = runBlocking {
        stub.route("GET /user") { json(fixture("user.json"), "X-OAuth-Scopes" to "repo") }
        stub.route("GET /user/emails") { json(fixture("user_emails.json")) }
        val account = client().account()
        assertEquals("octocat", account.login)
        assertEquals("The Octocat", account.name)
        assertEquals(583231L, account.id)
        assertEquals(GitHubAccount.TokenKind.CLASSIC, account.tokenKind)
        assertEquals(setOf("repo"), account.scopes)
        assertEquals(setOf("workflow"), account.missingScopes)
        assertEquals(GitHubClient.NEW_TOKEN_URL, GitHubClient.tokenUrl(account))
        assertEquals("https://github.com/settings/tokens/new?scopes=repo,workflow&description=Senko%20Code", GitHubClient.NEW_TOKEN_URL)
    }

    @Test fun testFineGrainedTokenHasNoScopeCheck() = runBlocking {
        stub.route("GET /user") { json(fixture("user.json")) }
        stub.route("GET /user/emails") { json(fixture("user_emails.json")) }
        val account = client("github_pat_11AAAAAAA0123456789_abcdefghijklmnopqrstuvwxyz").account()
        assertEquals(GitHubAccount.TokenKind.FINE_GRAINED, account.tokenKind)
        assertNull(account.scopes)
        assertEquals(emptySet<String>(), account.missingScopes)
        assertEquals("https://github.com/settings/personal-access-tokens/new", GitHubClient.tokenUrl(account))
    }

    @Test fun testCommitEmailFallsBackToNoreply() = runBlocking {
        stub.route("GET /user") { json(fixture("user.json"), "X-OAuth-Scopes" to "repo, workflow") }
        stub.route("GET /user/emails") { status(404, """{"message":"Not Found"}""") }
        val account = client().account()
        assertEquals("583231+octocat@users.noreply.github.com", account.commitEmail)
        assertEquals(setOf("repo", "workflow"), account.scopes)
        assertEquals(emptySet<String>(), account.missingScopes)
    }

    /** A primary, verified, public address is the commit email; a private one never is (GitHub would refuse the push). */
    @Test fun testCommitEmailUsesOnlyAPublicPrimaryAddress() = runBlocking {
        stub.route("GET /user") { json(fixture("user.json")) }
        stub.route("GET /user/emails") { json(fixture("user_emails.json")) }
        assertEquals("octocat@github.com", client().account().commitEmail)
        stub.route("GET /user/emails") {
            json("""[{"email":"octocat@github.com","verified":true,"primary":true,"visibility":"private"}]""")
        }
        assertEquals("583231+octocat@users.noreply.github.com", client().account().commitEmail)
    }

    @Test fun testNoTokenIsNotSignedInWithoutARequest() = runBlocking {
        assertFails(GitHubFailure.NotSignedIn) { client("  ").account() }
        stub.route("GET /user") { status(401, """{"message":"Bad credentials"}""") }
        assertFails(GitHubFailure.NotSignedIn) { client("ghp_bad\ntoken").account() }
        assertFails(GitHubFailure.NotSignedIn) { client(null).account() }
        assertTrue("no request without a usable token", stub.requests.isEmpty())
        assertFails(GitHubFailure.NotSignedIn) { client().account() }
        assertEquals(1, stub.requests.size)
    }

    /** Every API request carries the token as a bearer, GitHub's media type and API version and Senko's user agent. */
    @Test fun testRequestsCarryGitHubHeaders() = runBlocking {
        stub.route("GET /user") { json(fixture("user.json")) }
        stub.route("GET /user/emails") { json(fixture("user_emails.json")) }
        client().account()
        assertEquals(2, stub.requests.size)
        for (request in stub.requests) {
            assertTrue(request.url.isHttps)
            assertEquals("api.github.com", request.url.host)
            assertEquals("Bearer $token", request.header("Authorization"))
            assertEquals("application/vnd.github+json", request.header("Accept"))
            assertEquals("2022-11-28", request.header("X-GitHub-Api-Version"))
            assertEquals(SenkoUserAgent.DEFAULT, request.header("User-Agent"))
        }
    }

    // Repositories

    @Test fun testReposPaginate() = runBlocking {
        stub.route("GET /user/repos?per_page=100&sort=pushed&page=1") {
            json(fixture("repos_page1.json"), "Link" to
                "<https://api.github.com/user/repos?per_page=100&sort=pushed&page=2>; rel=\"next\", <https://api.github.com/user/repos?per_page=100&sort=pushed&page=2>; rel=\"last\"")
        }
        stub.route("GET /user/repos?per_page=100&sort=pushed&page=2") {
            json(fixture("repos_page2.json"), "Link" to
                "<https://api.github.com/user/repos?per_page=100&sort=pushed&page=1>; rel=\"prev\", <https://api.github.com/user/repos?per_page=100&sort=pushed&page=1>; rel=\"first\"")
        }
        val github = client()
        val first = github.repos(1)
        assertEquals(2, first.next)
        assertEquals(listOf("octocat/Hello-World", "octocat/Spoon-Knife"), first.repos.map { it.fullName })
        assertEquals("trunk", first.repos[1].defaultBranch)
        assertEquals(true, first.repos[1].isPrivate)
        assertEquals(true, first.repos[0].canPush)
        val second = github.repos(2)
        assertNull(second.next)
        assertEquals(listOf("octo-org/octo-repo"), second.repos.map { it.fullName })
        assertEquals("octo-org", second.repos[0].owner)
    }

    /** An entry whose name could not be cloned as `https://github.com/<fullName>.git` is dropped, not the page. */
    @Test fun testReposDropEntriesWithUnsafeNames() = runBlocking {
        stub.route("GET /user/repos?per_page=100&sort=pushed&page=1") {
            json("""[{"id":1,"name":"ok","full_name":"octocat/ok","owner":{"login":"octocat"},"private":false,"default_branch":"main"},{"id":2,"name":"..","full_name":"octocat/..","owner":{"login":"octocat"},"private":false,"default_branch":"main"},{"id":3,"name":"x","full_name":"octo/x?y","owner":{"login":"octo"},"private":false,"default_branch":"main"},{"id":4}]""")
        }
        assertEquals(listOf("octocat/ok"), client().repos(1).repos.map { it.fullName })
    }

    @Test fun testNoPushAccess() = runBlocking {
        stub.route("GET /repos/octo-org/octo-repo") { json(fixture("repo_permissions.json")) }
        val github = client()
        assertEquals(false, github.repository("octo-org", "octo-repo").canPush)
        assertFails(GitHubFailure.NoPushAccess("octo-org/octo-repo")) { github.requirePushAccess("octo-org", "octo-repo") }
        assertFails(GitHubFailure.InvalidRequest) { github.repository("../x", "y") }
    }

    // Pull requests

    @Test fun testCreatePullRequestBody() = runBlocking {
        stub.route("POST /repos/octocat/Hello-World/pulls") { status(201, fixture("pull_created.json")) }
        val github = client()
        val pull = github.createPullRequest("octocat", "Hello-World", "Add the settings screen",
            "Adds the settings screen and its tests.", head = "feature", base = "main")
        assertEquals(1347, pull.number)
        assertEquals("https://github.com/octocat/Hello-World/pull/1347", pull.htmlUrl)
        assertEquals("feature", pull.head)
        assertEquals("main", pull.base)
        val sent = stub.requests.first()
        assertEquals("POST", sent.method)
        assertEquals("application/json; charset=utf-8", sent.body?.contentType()?.toString())
        val expected = buildJsonObject {
            put("title", "Add the settings screen"); put("body", "Adds the settings screen and its tests.")
            put("head", "feature"); put("base", "main")
        }
        assertEquals(expected, Json.parseToJsonElement(stub.bodies.first()))

        // An open pull request for the branch already exists: its page.
        stub.reset()
        stub.route("POST /repos/octocat/Hello-World/pulls") { status(422, fixture("pull_422_exists.json")) }
        stub.route("GET /repos/octocat/Hello-World/pulls?head=octocat:feature&base=main&state=open&per_page=1") {
            json("[" + fixture("pull_created.json") + "]")
        }
        assertFails(GitHubFailure.PrExists("https://github.com/octocat/Hello-World/pull/1347")) {
            github.createPullRequest("octocat", "Hello-World", "t", "b", head = "feature", base = "main")
        }
        assertFails(GitHubFailure.InvalidRequest) {
            github.createPullRequest("octocat", "Hello-World", "t", "b", head = "a\nb", base = "main")
        }
    }

    // Checks

    @Test fun testChecksUseETag() = runBlocking {
        val etag = "W/\"3f8c1b\""
        stub.route("GET /repos/octocat/Hello-World/commits/feature%2Fsettings/check-runs?per_page=100") { request ->
            if (request.header("If-None-Match") == etag) status(304, "")
            else json(fixture("check_runs_running.json"), "ETag" to etag)
        }
        val github = client()
        val first = github.checkRuns("octocat", "Hello-World", "feature/settings", etag = null)
        assertEquals(etag, first?.etag)
        assertEquals(listOf("build", "test"), first?.runs?.map { it.name })
        assertEquals(listOf(true, false), first?.runs?.map { it.isCompleted })
        assertNull(stub.requests[0].header("If-None-Match"))
        val second = github.checkRuns("octocat", "Hello-World", "feature/settings", etag = first?.etag)
        assertNull("304: nothing changed", second)
        assertEquals(etag, stub.requests[1].header("If-None-Match"))
    }

    @Test fun testRateLimitMapsToRateLimited() = runBlocking {
        stub.route("GET /user") {
            status(403, """{"message":"API rate limit exceeded"}""", "X-RateLimit-Remaining" to "0", "X-RateLimit-Reset" to "1795000000")
        }
        assertFails(GitHubFailure.RateLimited(1_795_000_000_000L)) { client().account() }
        stub.route("GET /user") { status(403, """{"message":"Forbidden"}""") }
        assertFails(GitHubFailure.Http(403)) { client().account() }
    }

    @Test fun testFailureContextIsBounded() = runBlocking {
        stub.route("GET /repos/octocat/Hello-World/commits/feature/check-runs?per_page=100") { json(fixture("check_runs_failed.json")) }
        stub.route("GET /repos/octocat/Hello-World/check-runs/4002/annotations?per_page=50") { json(fixture("annotations.json")) }
        stub.route("GET /repos/octocat/Hello-World/actions/jobs/4002/logs") {
            status(302, "", "Location" to "https://logs.example/jobs/4002.txt?sig=signed")
        }
        stub.route("GET logs.example /jobs/4002.txt?sig=signed") { text(fixture("job_log.txt")) }
        val github = client()
        val runs = github.checkRuns("octocat", "Hello-World", "feature", null)!!.runs
        val failed = runs.first { it.isFailure }
        assertEquals("test", failed.name)
        val context = github.failureContext("octocat", "Hello-World", failed)
        assertTrue(context.toByteArray().size <= GitHubClient.MAX_CONTEXT_BYTES)
        assertTrue(context, context.contains("src/app.ts:12: failure: TypeError: Cannot read properties of undefined (reading 'id')"))
        assertTrue(context.contains(".github:1: warning: Node.js 20 actions are deprecated."))
        val lines = context.split("\n").toSet()
        assertTrue("the 200th line from the end", "log line 61" in lines)
        assertFalse("older than the last 200 lines", "log line 60" in lines)
        assertTrue("##[error]Process completed with exit code 1." in lines)
        assertTrue("colour codes and timestamps removed", "FAIL src/app.test.ts > loads the user" in lines)
        assertFalse('\u001b' in context)
        val blob = stub.requests.last()
        assertEquals("logs.example", blob.url.host)
        assertNull("the token never leaves api.github.com", blob.header("Authorization"))

        // A log of long lines: still 16 KiB at most, and it ends with the log's last line.
        val long = (1..300).joinToString("\n") { "2026-11-29T10:00:00.0000000Z " + "x".repeat(900) + " end $it" }
        stub.route("GET logs.example /jobs/4002.txt?sig=signed") { text(long) }
        val bounded = github.failureContext("octocat", "Hello-World", failed)
        assertTrue(bounded.toByteArray().size <= GitHubClient.MAX_CONTEXT_BYTES)
        assertTrue(bounded.endsWith(" end 300"))
        assertTrue(bounded.contains("TypeError"))
    }

    /** Final fix wave (4a m1): the same host on another port is another server; the token stays on api.github.com:443 only. */
    @Test fun testOnlyTheAPIOnItsOwnPortKeepsTheToken() = runBlocking {
        stub.route("GET /repos/octocat/Hello-World") { status(301, "", "Location" to "https://api.github.com:8443/repositories/1296269") }
        stub.route("GET /repositories/1296269") { json(fixture("repo_permissions.json")) }
        client().repository("octocat", "Hello-World")
        assertEquals(2, stub.requests.size)
        assertEquals(8443, stub.requests[1].url.port)
        assertNull("another port: no token", stub.requests[1].header("Authorization"))
    }

    /** Ruling 17: the checks poll from the main thread; the token's read and the answer's parse happen off it. */
    @Test fun testChecksReadTheTokenOffTheCallersThread() {
        val caller = java.util.concurrent.Executors.newSingleThreadExecutor { Thread(it, "checks-caller") }
        try {
            val readOn = java.util.Collections.synchronizedList(mutableListOf<String>())
            stub.route("GET /repos/octocat/Hello-World/commits/main/check-runs?per_page=100") { json(fixture("check_runs_running.json")) }
            val github = GitHubClient({ readOn += Thread.currentThread().name; token }, stub.client())
            val runs = runBlocking(caller.asCoroutineDispatcher()) { github.checkRuns("octocat", "Hello-World", "main", null) }
            assertEquals(2, runs?.runs?.size)
            assertTrue("the token was read", readOn.isNotEmpty())
            assertFalse("never on the caller's thread: $readOn", readOn.any { it.startsWith("checks-caller") })
        } finally {
            caller.shutdownNow()
        }
    }

    /** A redirect to another host never carries the token, and one to plain http is refused. */
    @Test fun testCrossHostRedirectDropsAuthorization() = runBlocking {
        stub.route("GET /repos/octocat/Hello-World") { status(301, "", "Location" to "https://api.github.com/repositories/1296269") }
        stub.route("GET /repositories/1296269") { json(fixture("repo_permissions.json")) }
        val github = client()
        github.repository("octocat", "Hello-World")
        assertEquals("same host: still signed in", listOf("Bearer $token", "Bearer $token"), stub.requests.map { it.header("Authorization") })

        stub.reset()
        stub.route("GET /repos/octocat/Hello-World") { status(307, "", "Location" to "https://elsewhere.example/repo") }
        stub.route("GET elsewhere.example /repo") { json(fixture("repo_permissions.json")) }
        github.repository("octocat", "Hello-World")
        assertEquals(2, stub.requests.size)
        assertNull(stub.requests[1].header("Authorization"))

        stub.reset()
        stub.route("GET /repos/octocat/Hello-World") { status(302, "", "Location" to "http://api.github.com/repos/octocat/Hello-World") }
        assertFails(GitHubFailure.BadResponse) { github.repository("octocat", "Hello-World") }
        assertEquals(1, stub.requests.size)
    }

    /**
     * The same rule through OkHttp's own redirect handling, on loopback servers: an interceptor sends each request for
     * api.github.com or elsewhere.example to its server over plain http, and the client resolves nothing else. The
     * 307 reaches OkHttp's follow-up step; only `followRedirects(false)` keeps OkHttp from following it (it would fail
     * to resolve elsewhere.example, with the token's request already made), so the second request is the client's own
     * hop, without `Authorization`.
     */
    @Test fun testOkHttpNeverFollowsARedirect() = runBlocking {
        val loopback = InetAddress.getByName("127.0.0.1")
        val api = MockWebServer().apply { start(loopback, 0) }
        val other = MockWebServer().apply { start(loopback, 0) }
        try {
            api.enqueue(MockResponse().setResponseCode(307).setHeader("Location", "https://elsewhere.example/repo"))
            other.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody(fixture("repo_permissions.json")))
            val servers = mapOf("api.github.com" to api, "elsewhere.example" to other)
            val client = OkHttpClient.Builder()
                .proxy(Proxy.NO_PROXY)
                .dns(object : Dns {
                    override fun lookup(hostname: String): List<InetAddress> =
                        if (hostname == "127.0.0.1") listOf(loopback) else throw UnknownHostException("no network in tests")
                })
                .addInterceptor(Interceptor { chain ->
                    val request = chain.request()
                    val server = servers[request.url.host] ?: throw AssertionError("unexpected host")
                    chain.proceed(request.newBuilder()
                        .url(request.url.newBuilder().scheme("http").host("127.0.0.1").port(server.port).build()).build())
                })
                .build()
            val repo = GitHubClient({ token }, client).repository("octocat", "Hello-World")
            assertEquals("octo-org/octo-repo", repo.fullName)
            assertEquals(1, api.requestCount)
            assertEquals("Bearer $token", api.takeRequest().getHeader("Authorization"))
            assertEquals(1, other.requestCount)
            val hop = other.takeRequest()
            assertEquals("/repo", hop.path)
            assertNull("the token never leaves api.github.com", hop.getHeader("Authorization"))
        } finally {
            api.shutdown()
            other.shutdown()
        }
    }

    /** No failure's text names the token, a repository or a URL (they end up in crash reports). */
    @Test fun testFailuresDescribeNoSecrets() {
        val failures = listOf(GitHubFailure.NotSignedIn, GitHubFailure.MissingScopes(setOf("workflow")),
            GitHubFailure.NoPushAccess("octo-org/secret-repo"), GitHubFailure.PrExists("https://github.com/octo-org/secret-repo/pull/1"),
            GitHubFailure.RateLimited(0), GitHubFailure.Http(500), GitHubFailure.InvalidRequest, GitHubFailure.BadResponse,
            GitHubFailure.Network)
        for (failure in failures) {
            for (text in listOf(failure.toString(), failure.message.orEmpty(), failure.stackTraceToString())) {
                assertFalse(text, text.contains("secret-repo"))
                assertFalse(text, text.contains(token))
            }
        }
    }

    // Credential provider

    @Test fun testProviderGivesTokenOnlyToGitHub() {
        val given = "ghp_PROVIDERTOKEN0123456789"
        val provider = CodeCredentialProvider { key -> if (key == "GH_TOKEN") given else null }
        fun answer(url: String, host: String, kind: Int = CodeNative.CRED_GITHUB_TOKEN, purpose: String = "push"): String? {
            val request = JsonObject(mapOf("kind" to JsonPrimitive(if (kind == CodeNative.CRED_SSH_SEED) "sshSeed" else "githubToken"),
                "url" to JsonPrimitive(url), "host" to JsonPrimitive(host), "purpose" to JsonPrimitive(purpose),
                "project" to JsonPrimitive(1))).toString().toByteArray()
            return provider.credential(kind, request)?.toString(Charsets.UTF_8)
        }
        assertEquals(given, answer("https://github.com/octocat/Hello-World.git", "github.com"))
        assertEquals(given, answer("https://github.com:443/octocat/Hello-World.git", "github.com"))
        assertEquals("trailing dot and case normalized", given, answer("https://GITHUB.COM./octocat/Hello-World.git", "github.com."))
        assertEquals(given, answer("https://github.com/octocat/Hello-World.git", "github.com", purpose = "clone"))
        for ((url, host) in listOf(
            "https://gitlab.com/octocat/x.git" to "gitlab.com",
            "https://github.com.evil.example/octocat/x.git" to "github.com.evil.example",
            "https://127.0.0.1/octocat/x.git" to "127.0.0.1",
            "https://github.com:8443/octocat/x.git" to "github.com",
            "http://github.com/octocat/x.git" to "github.com",
            "https://x@github.com/octocat/x.git" to "github.com",
            "https://github.com/octocat/x.git" to "gitlab.com",
            "https://gitlab.com/octocat/x.git" to "github.com",
            "https://gіthub.com/octocat/x.git" to "gіthub.com",
            "https://xn--gthub-n4a.com/octocat/x.git" to "xn--gthub-n4a.com",
            "https://github.com../octocat/x.git" to "github.com..",
            "https://github%2Ecom/octocat/x.git" to "github%2Ecom",
            "https://gist.github.com/x.git" to "gist.github.com",
            "https://github.com/x.git?a=b" to "github.com",
            "https://github.com/x .git" to "github.com",
            "https://github.com" to "",
        )) {
            assertNull("$url $host", answer(url, host))
        }
        assertNull(answer("https://github.com/x.git", "github.com", purpose = "ssh"))
        assertNull("the seed is Task 7's", answer("https://github.com/x.git", "github.com", kind = CodeNative.CRED_SSH_SEED))
        assertNull(answer("https://github.com/x.git", "github.com", kind = 9))
        assertNull(provider.credential(CodeNative.CRED_GITHUB_TOKEN, "not json".toByteArray()))

        // No token stored, or one that isn't printable ASCII: none.
        val request = """{"kind":"githubToken","url":"https://github.com/x.git","host":"github.com","purpose":"push","project":0}""".toByteArray()
        for (stored in listOf(null, "", "  ", "ghp_bad token", "ghp_tökén", "x".repeat(5000))) {
            assertNull(stored, CodeCredentialProvider { stored }.credential(CodeNative.CRED_GITHUB_TOKEN, request))
        }
    }

    /** The token comes from the GitHub integration's keys, GH_TOKEN first, read at the moment of use (never kept). */
    @Test fun testStoredTokenOrder() {
        assertEquals(listOf("GH_TOKEN", "GITHUB_TOKEN"), CodeCredentialProvider.TOKEN_KEYS)
        assertEquals("a", CodeCredentialProvider.token { mapOf("GH_TOKEN" to " a ", "GITHUB_TOKEN" to "b")[it] })
        assertEquals("b", CodeCredentialProvider.token { mapOf("GH_TOKEN" to "  ", "GITHUB_TOKEN" to "b")[it] })
        assertNull(CodeCredentialProvider.token { null })
        var reads = 0
        val provider = CodeCredentialProvider { reads++; "ghp_x" }
        val request = """{"kind":"githubToken","url":"https://github.com/x.git","host":"github.com","purpose":"push","project":0}""".toByteArray()
        provider.credential(CodeNative.CRED_GITHUB_TOKEN, request)
        provider.credential(CodeNative.CRED_GITHUB_TOKEN, request)
        assertEquals("read on every ask", 2, reads)
    }
}

private suspend fun assertFails(expected: GitHubFailure, body: suspend () -> Unit) {
    try {
        body()
        fail("no failure; expected $expected")
    } catch (failure: GitHubFailure) {
        assertEquals(expected, failure)
    }
}

/** A file of src/shared/code/github-fixtures (the tests run from src/android/app). */
internal fun fixture(name: String): String {
    var dir: File? = File("").absoluteFile
    while (dir != null) {
        val candidate = File(dir, "src/shared/code/github-fixtures/$name")
        if (candidate.isFile) return candidate.readText()
        dir = dir.parentFile
    }
    throw AssertionError("github-fixtures/$name not found above ${File("").absolutePath}")
}

/**
 * The test transport: an application interceptor that answers each request from its route ("METHOD /path?query" for
 * api.github.com, "METHOD host /path?query" for another host) and records it. It never calls `proceed`, so nothing
 * reaches the network; an unknown route is a test failure.
 */
internal class GitHubStub {
    class Reply(val code: Int, val body: String, val headers: List<Pair<String, String>>, val type: String?)

    private val routes = mutableMapOf<String, (Request) -> Reply>()
    val requests = mutableListOf<Request>()
    val bodies = mutableListOf<String>()

    @Synchronized fun reset() { routes.clear(); requests.clear(); bodies.clear() }

    @Synchronized fun route(key: String, reply: GitHubStub.(Request) -> Reply) { routes[key] = { reply(it) } }

    fun json(body: String, vararg headers: Pair<String, String>) = Reply(200, body, headers.toList(), "application/json")
    fun text(body: String) = Reply(200, body, emptyList(), "text/plain")
    fun status(code: Int, body: String, vararg headers: Pair<String, String>) = Reply(code, body, headers.toList(), null)

    fun client(): OkHttpClient = OkHttpClient.Builder().addInterceptor(Interceptor { chain -> answer(chain.request()) }).build()

    private fun answer(request: Request): Response {
        val url = request.url
        val target = url.encodedPath + (url.encodedQuery?.let { "?$it" } ?: "")
        val key = request.method + " " + (if (url.host == "api.github.com") "" else url.host + " ") + target
        val body = request.body?.let { Buffer().also { buffer -> it.writeTo(buffer) }.readUtf8() }.orEmpty()
        val handler = synchronized(this) {
            requests += request
            bodies += body
            routes[key]
        } ?: throw AssertionError("unexpected request: $key")
        val reply = handler(request)
        return Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(reply.code).message("stub")
            .apply { reply.headers.forEach { (name, value) -> addHeader(name, value) } }
            .body(reply.body.toResponseBody(reply.type?.toMediaType()))
            .build()
    }
}
