package com.usesenko.app.code.git

import android.graphics.Bitmap
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.foundation.background
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeClonePhase
import com.usesenko.app.code.core.CodeCloneState
import com.usesenko.app.code.senko.CodeCommitIdentity
import com.usesenko.app.code.senko.cards.CodeChecksCard
import com.usesenko.app.code.senko.cards.CodeChecksCardView
import com.usesenko.app.code.ui.CodeCloneDialog
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 4 Task 4b's GitHub screens on the device: Clone from GitHub (picker, search, pages, the token clone and its
 * identity), the signed-out and missing-scope states, the pull-request sheet (nothing created before the tap, exactly
 * what it shows is sent), and a failed check's Fix this. GitHub answers from an interceptor that never calls the network
 * (short copies of the shared fixtures); the clone is a flow that never connects. Screenshots go to the app's external
 * files folder (`code-gates/4b/`). iOS twin: SenkoUITests/CodeGitHubUITests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeGitHubScreensDeviceTest {
    @get:Rule val compose = createComposeRule()

    private val requests = mutableListOf<Pair<String, String>>()

    private fun client(scopes: String = "repo, workflow", token: String? = "ghp_FIXTURE0000000000000000000000000000"): GitHubClient {
        val http = OkHttpClient.Builder().addInterceptor(Interceptor { chain ->
            val request = chain.request()
            val body = request.body?.let { Buffer().also { buffer -> it.writeTo(buffer) }.readUtf8() }.orEmpty()
            synchronized(requests) { requests += request.method + " " + request.url.encodedPath to body }
            val path = request.url.encodedPath
            val page = request.url.queryParameter("page")
            val (code, json, headers) = when {
                path == "/user" -> Triple(200, USER, listOf("X-OAuth-Scopes" to scopes))
                path == "/user/emails" -> Triple(200, "[]", emptyList())
                path == "/user/repos" && page == "2" -> Triple(200, "[${repo(3, "octo-org", "octo-repo", false, "main")}]", emptyList())
                path == "/user/repos" -> Triple(200, "[${repo(1, "octocat", "Hello-World", false, "main")},${repo(2, "octocat", "Spoon-Knife", true, "trunk")}]",
                    listOf("Link" to "<https://api.github.com/user/repos?per_page=100&sort=pushed&page=2>; rel=\"next\""))
                request.method == "POST" && path.endsWith("/pulls") -> Triple(201, PULL, emptyList())
                path == "/repos/octo-org/octo-repo" -> Triple(200, repo(3, "octo-org", "octo-repo", false, "main"), emptyList())
                else -> Triple(404, """{"message":"Not Found"}""", emptyList())
            }
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("stub")
                .apply { headers.forEach { (name, value) -> addHeader(name, value) } }
                .body(json.toResponseBody("application/json".toMediaType())).build()
        }).build()
        return GitHubClient({ token }, http)
    }

    private fun shot(name: String) {
        compose.waitForIdle()
        Thread.sleep(600)
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(instrumentation.targetContext.getExternalFilesDir(null), "code-gates/4b").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun cloneFromGitHubPicksSearchesAndClones() {
        var cloned: String? = null
        var asked: Triple<String, String, CodeCommitIdentity?>? = null
        compose.setContent {
            SenkoTheme {
                CodeCloneDialog(emptySet(), clone = { _, _ -> flow { } }, onCloned = { cloned = it }, onDismiss = {},
                    cloneFromGitHub = { url, name, identity ->
                        asked = Triple(url, name, identity)
                        flow {
                            for (step in 1..12) {
                                emit(CodeCloneState(CodeClonePhase.RECEIVING, receivedBytes = step * 40_960L, objects = step.toLong(), totalObjects = 12))
                                delay(250)
                            }
                            emit(CodeCloneState(CodeClonePhase.DONE, objects = 12, totalObjects = 12))
                        }
                    }, gitHub = { client() })
            }
        }
        compose.onNodeWithTag("code.clone.fromGitHub").performClick()
        compose.waitUntil(10_000) { exists("code.github.repo.octocat/Hello-World") }
        assertTrue(exists("code.github.repo.octocat/Spoon-Knife"))
        assertTrue("a token with repo and workflow needs nothing more", !exists("code.github.scopes"))
        shot("android-picker")

        compose.onNodeWithTag("code.github.search").performTextInput("spoon")
        compose.waitUntil(5_000) { !exists("code.github.repo.octocat/Hello-World") }
        assertTrue(exists("code.github.repo.octocat/Spoon-Knife"))
        compose.onNodeWithTag("code.github.search").performTextClearance()
        compose.waitUntil(5_000) { exists("code.github.repo.octocat/Hello-World") }

        compose.onNodeWithTag("code.github.more").performScrollTo().performClick()
        compose.waitUntil(10_000) { exists("code.github.repo.octo-org/octo-repo") }
        assertTrue("the last page has no Load more", !exists("code.github.more"))

        compose.onNodeWithTag("code.github.repo.octocat/Hello-World").performScrollTo().performClick()
        compose.waitUntil(5_000) { exists("code.clone.progress") }
        assertTrue(exists("code.clone.repo"))
        shot("android-clone")
        compose.waitUntil(15_000) { cloned != null }
        assertEquals("Hello-World", cloned)
        assertEquals("https://github.com/octocat/Hello-World.git", asked?.first)
        assertEquals(CodeCommitIdentity("The Octocat", "583231+octocat@users.noreply.github.com"), asked?.third)
        assertTrue("the picker only reads", synchronized(requests) { requests.all { it.first.startsWith("GET ") } })
    }

    @Test fun signedOutOffersConnectGitHub() {
        val model = CodeRepoPickerModel(client(token = null))
        compose.setContent { Screen { CodeRepoPicker(model, onPick = {}, onConnect = {}) } }
        compose.waitUntil(10_000) { exists("code.github.connect") }
        assertTrue(!exists("code.github.search"))
        assertTrue("no request without a token", synchronized(requests) { requests.isEmpty() })
        shot("android-signed-out")
    }

    @Test fun missingScopesOfferCreateToken() {
        val model = CodeRepoPickerModel(client(scopes = "repo"))
        compose.setContent { Screen { CodeRepoPicker(model, onPick = {}, onConnect = {}) } }
        compose.waitUntil(10_000) { exists("code.github.scopes") }
        compose.onNodeWithText("workflow", substring = true).assertExists()
        assertTrue(exists("code.github.createToken"))
        assertTrue("the list still shows", exists("code.github.repo.octocat/Hello-World"))
        assertTrue("the token never shows", compose.onAllNodes(androidx.compose.ui.test.hasText("ghp_", substring = true)).fetchSemanticsNodes().isEmpty())
        shot("android-scopes")
    }

    @Test fun pullRequestSheetCreatesOnlyOnTheTap() {
        val model = CodePullRequestModel(client(), "octo-org", "octo-repo", "feature/fix-tests", bases = listOf("develop"),
            title = "Fix the failing test", body = "The test check failed on main.")
        compose.setContent { SenkoTheme { CodePullRequestSheet(model, onDismiss = {}) } }
        compose.waitUntil(10_000) { model.phase.value == CodePullRequestModel.Phase.Ready }
        compose.onNodeWithTag("code.github.pr.base").assert(androidx.compose.ui.test.hasText("main", substring = true))
        compose.onNodeWithTag("code.github.pr.repo").assert(androidx.compose.ui.test.hasText("octo-org/octo-repo", substring = true))
        assertEquals("main", model.base.value)
        assertTrue("nothing is created before the tap", synchronized(requests) { requests.none { it.first.startsWith("POST") } })
        shot("android-pull-request")
        compose.onNodeWithTag("code.github.openPR").assertIsEnabled().performClick()
        compose.waitUntil(10_000) { exists("code.github.pr.opened") }
        assertTrue("Open on GitHub", exists("code.github.pr.view"))
        val posts = synchronized(requests) { requests.filter { it.first.startsWith("POST") } }
        assertEquals(1, posts.size)
        val sent = kotlinx.serialization.json.Json.parseToJsonElement(posts.single().second) as kotlinx.serialization.json.JsonObject
        assertEquals(mapOf("title" to "Fix the failing test", "body" to "The test check failed on main.", "head" to "feature/fix-tests", "base" to "main"),
            sent.mapValues { (it.value as kotlinx.serialization.json.JsonPrimitive).content })
    }

    @Test fun failedCheckFixThisAsksSenko() {
        val runs = listOf(
            GitHubCheckRun(4001, "build", "completed", "success", null, null, "github-actions", null, null, 0),
            GitHubCheckRun(4002, "test", "completed", "failure", null, null, "github-actions", "1 test failed", null, 1),
        )
        val model = CodeChecksModel({ _, _, _, _ -> GitHubCheckRuns(runs, null) }, scope = CoroutineScope(SupervisorJob() + Dispatchers.Main))
        var fixed: GitHubCheckRun? = null
        val card = CodeChecksCard("main", listOf(CodeChecksCard.Check("build", "pending")), repo = "octo-org/octo-repo")
        compose.setContent { Screen { CodeChecksCardView(card, model) { run -> fixed = run } } }
        compose.waitUntil(10_000) { exists("code.card.checks.fix") }
        compose.onNodeWithTag("code.card.checks.summary").assertExists()
        shot("android-checks")
        assertNull(fixed)
        compose.onNodeWithTag("code.card.checks.fix").performClick()
        compose.waitUntil(5_000) { fixed != null }
        assertEquals("test", fixed?.name)
    }

    private fun exists(tag: String) = compose.onAllNodes(androidx.compose.ui.test.hasTestTag(tag)).fetchSemanticsNodes().isNotEmpty()

    @androidx.compose.runtime.Composable
    private fun Screen(content: @androidx.compose.runtime.Composable () -> Unit) {
        SenkoTheme {
            Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).verticalScroll(rememberScrollState()).padding(20.dp)) {
                content()
            }
        }
    }

    private companion object {
        const val USER = """{"login":"octocat","id":583231,"name":"The Octocat"}"""
        const val PULL = """{"number":1347,"html_url":"https://github.com/octo-org/octo-repo/pull/1347","state":"open","title":"Fix the failing test","head":{"ref":"feature/fix-tests"},"base":{"ref":"main"},"draft":false}"""

        fun repo(id: Int, owner: String, name: String, private: Boolean, branch: String) =
            """{"id":$id,"name":"$name","full_name":"$owner/$name","owner":{"login":"$owner"},"private":$private,"default_branch":"$branch","html_url":"https://github.com/$owner/$name","permissions":{"push":true}}"""
    }
}
