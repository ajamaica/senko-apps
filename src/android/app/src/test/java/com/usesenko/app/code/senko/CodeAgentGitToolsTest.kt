package com.usesenko.app.code.senko

import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.git.GitHubClient
import com.usesenko.app.code.git.GitHubStub
import com.usesenko.app.code.git.fixture
import com.usesenko.app.code.senko.cards.CodeActionCard
import com.usesenko.app.code.senko.cards.CodeCardRecord
import com.usesenko.app.code.senko.cards.CodeCardStore
import com.usesenko.app.code.senko.cards.shownUrl
import java.io.File
import java.nio.file.Files
import java.util.concurrent.Executors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.yield
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Phase 4 Task 10b on the JVM (the engine parts are CodeAgentCardsTest on the device): the seven tools are registered on
 * purpose (definitions, stubs, an argument allowlist that refuses a force flag, a token or a URL before anything runs), the
 * checks answer carries names and summaries only, an action card read back after a relaunch is inert, a card's taps
 * do nothing on a host with no open project, and the answers are plain JSON. iOS twin: SenkoTests/Code/CodeAgentGitToolsTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeAgentGitToolsTest {
    private val main = Executors.newSingleThreadExecutor { Thread(it, "test-main") }.asCoroutineDispatcher()
    private lateinit var base: File
    private val stub = GitHubStub()

    @Before fun setUp() {
        Dispatchers.setMain(main)
        base = Files.createTempDirectory("CodeAgentGitToolsTest").toFile().canonicalFile
        stub.reset()
    }

    @After fun tearDown() {
        Dispatchers.resetMain()
        main.close()
        base.deleteRecursively()
    }

    private val task10 = listOf("git_status", "git_diff", "git_commit", "git_push", "github_pr_create", "github_checks", "build_machine_run")

    private fun host(title: String = "Gates") = runBlocking(Dispatchers.Main) {
        CodeEditorHost(CodeProject(CodeRecent(CodeProjectId.random(), title, CodeProjectLocation.Library(title), 0L, false), File(base, title)), null, null)
    }

    @Test fun testToolsAreRegisteredOnPurpose() {
        val names = CodeAgentTools.DEFINITIONS.map { it.name }
        // Phase 5 Task 10's language-server questions follow, registered on purpose too (CodeLspToolsUnitTest).
        val lsp = listOf("lsp_diagnostics", "lsp_definition", "lsp_references")
        assertEquals(listOf("file_read", "file_write", "file_edit", "file_search", "file_delete") + task10 + lsp, names)
        assertEquals(listOf("file_search", "file_delete") + task10 + lsp, CodeAgentTools.STUB_DEFINITIONS.map { it.name })
        assertEquals((task10 + lsp).toSet(), CodeAgentTools.ALLOWED_ARGUMENTS.keys)
        for (definition in CodeAgentTools.DEFINITIONS.filter { it.name in task10 }) {
            assertEquals(definition.name, "tool_title", definition.required.first())
            assertEquals(definition.name, CodeAgentTools.ALLOWED_ARGUMENTS[definition.name], definition.parameters.keys)
        }
    }

    @Test fun testPushToolNeverForces() {
        val schema = CodeAgentTools.DEFINITIONS.first { it.name == "git_push" }
        assertNull("no force field", schema.parameters["force"])
        assertEquals(setOf("tool_title", "branch"), schema.parameters.keys)
        for (definition in CodeAgentTools.DEFINITIONS) for (field in definition.parameters.keys) {
            assertFalse("${definition.name} takes $field", field in setOf("force", "token", "key", "url", "password", "card", "cardId", "id"))
        }
        // An input with "force": true is refused before anything runs (here: before the project is even looked at).
        val host = host()
        val refused = runBlocking(Dispatchers.Main) {
            host.session  // none: a closed project
            host.agentTools.execute("git_push", JSONObject().put("tool_title", "t").put("force", true).toString(), "p0", "k0")
        }
        assertFalse(refused.success)
        assertTrue(refused.text, refused.text.startsWith("unavailable") || refused.text.startsWith("invalid_args"))
    }

    @Test fun testChecksToolReturnsSummary() = runBlocking {
        stub.route("GET /repos/octo-org/octo-repo/commits/main/check-runs?per_page=100") { json(fixture("check_runs_failed.json")) }
        val runs = GitHubClient({ "ghp_TESTTOKEN0123456789abcdefABCDEF0123" }, stub.client()).checkRuns("octo-org", "octo-repo", "main", null)!!.runs
        val text = CodeGitHubTools.summary(runs)
        val answer = JSONObject(text)
        assertEquals("failed", answer.getString("state"))
        val failed = answer.getJSONArray("failed")
        assertEquals(1, failed.length())
        assertEquals("test", failed.getJSONObject(0).getString("name"))
        assertEquals(setOf("name", "summary"), failed.getJSONObject(0).keys().asSequence().toSet())
        for (leak in listOf("http", "ghp_", "token", "Bearer")) assertFalse("$leak in $text", text.contains(leak))
    }

    @Test fun testRestoredActionCardIsInert() = runBlocking(Dispatchers.Main) {
        val folder = File(base, "cards").apply { mkdirs() }
        val store = CodeCardStore(folder)
        val ready = CodeActionCard(CodeActionCard.Kind.COMMIT, CodeActionCard.State.READY, 3,
            commit = CodeActionCard.Commit("m", CodeCommitIdentity("A", "a@example.com"), "main", "a".repeat(40), emptyList(), emptyList()))
        store.update("k1", "s") { it.copy(action = ready) }
        store.update("k2", "s") { it.copy(action = ready.copy(state = CodeActionCard.State.WORKING)) }
        store.update("k3", "s") { it.copy(action = ready.copy(state = CodeActionCard.State.DONE)) }
        store.flush()
        val reread = CodeCardStore(folder)
        assertEquals(CodeActionCard.State.RESTORED, reread.record("k1")?.action?.state)
        assertEquals(CodeActionCard.State.RESTORED, reread.record("k2")?.action?.state)
        assertEquals(CodeActionCard.State.DONE, reread.record("k3")?.action?.state)
    }

    /** A host with no open project: no tap does anything, whatever the id or version. */
    @Test fun testTapsNeedAnOpenProject() {
        val host = host()
        runBlocking(Dispatchers.Main) { tapsNeedAnOpenProject(host) }
    }

    private suspend fun tapsNeedAnOpenProject(host: CodeEditorHost) {
        val card = CodeActionCard(CodeActionCard.Kind.MACHINE_RUN, CodeActionCard.State.READY, 1,
            machineRun = CodeActionCard.MachineRun("00000000-0000-0000-0000-000000000001", "Mac", "127.0.0.1", 22, "me", "~/b", "make", 0))
        host.cards.update("k", null) { CodeCardRecord(action = card) }
        var started = 0
        host.actionCards.startRun = { _, _, _ -> started += 1; true }
        host.actionCards.look(CodeActionCard.readKey("k", 1), top = true, end = true)
        host.actionCards.confirm("k", 1)
        assertEquals(0, started)
        assertEquals(CodeActionCard.State.READY, host.cards.record("k")?.action?.state)
    }

    /** The read gate: the end seen before the top (the list following the bottom) isn't reading it. */
    @Test fun testReadGateIsTopThenEnd() {
        val host = host()
        runBlocking(Dispatchers.Main) { readGate(host.actionCards) }
    }

    private fun readGate(cards: CodeActionCards) {
        cards.look("k#1", top = false, end = true)
        assertFalse(cards.isRead("k", 1))
        cards.look("k#1", top = true, end = false)
        assertFalse(cards.isRead("k", 1))
        cards.look("k#1", top = false, end = true)
        assertTrue(cards.isRead("k", 1))
        assertFalse("another version is read again", cards.isRead("k", 2))
    }

    /** A waiting call answers "waiting" when the run ends, and the card stays. */
    @Test fun testRunEndAnswersWaiting() {
        val host = host()
        runBlocking(Dispatchers.Main) { runEnd(host) }
    }

    private suspend fun runEnd(host: CodeEditorHost) = kotlinx.coroutines.coroutineScope {
        host.cards.mint("p", "git_commit", null)
        val card = CodeActionCard(CodeActionCard.Kind.COMMIT, CodeActionCard.State.READY,
            commit = CodeActionCard.Commit("m", CodeCommitIdentity("A", "a@example.com"), "main", "a".repeat(40), emptyList(), emptyList()))
        val call = async { host.actionCards.propose("k", card) }
        yield()
        assertTrue(host.actionCards.isWaiting("k"))
        host.endMessage(com.usesenko.app.ui.editor.host.EditorMessageOutcome.STOPPED)
        assertEquals("waiting", JSONObject(call.await()).getString("status"))
        assertEquals(CodeActionCard.State.READY, host.cards.record("k")?.action?.state)
    }

    /** Fix round 1 (I1): a changed card is armed only a full window after its new content was first laid out, on the cards' own clock. */
    @Test fun testChangedCardWaitsOutTheWindow() {
        val host = host()
        var now = 0L
        runBlocking(Dispatchers.Main) {
            val cards = host.actionCards
            cards.now = { now }
            val plain = CodeActionCard(CodeActionCard.Kind.MACHINE_RUN, CodeActionCard.State.READY, 1,
                machineRun = CodeActionCard.MachineRun("00000000-0000-0000-0000-000000000001", "Mac", "127.0.0.1", 22, "me", "~/b", "make", 0))
            host.cards.update("k", null) { CodeCardRecord(action = plain) }
            assertTrue("a card as first made: no window", cards.isArmed("k", 1))
            host.cards.update("k", null) { CodeCardRecord(action = plain.copy(version = 2, changed = CodeActionCard.CHANGED_MACHINE)) }
            assertFalse("not laid out yet", cards.isArmed("k", 2))
            now = 5_000
            cards.look("k#2", top = true, end = true)
            assertTrue(cards.isRead("k", 2))
            assertFalse("laid out just now", cards.isArmed("k", 2))
            now += CodeActionCards.REARM_MILLIS - 1
            assertFalse(cards.isArmed("k", 2))
            now += 1
            assertTrue(cards.isArmed("k", 2))
            assertFalse("another version waits on its own", cards.isArmed("k", 3))
        }
    }

    @Test fun testShownUrlDropsUserinfo() {
        assertEquals("https://github.com/o/r.git", shownUrl("https://github.com/o/r.git"))
        assertEquals("https://github.com/o/r.git", shownUrl("https://x-access-token:ghp_x@github.com/o/r.git"))
        assertEquals("file:///data/r.git", shownUrl("file:///data/r.git"))
    }

    @Test fun testAnswersArePlainJson() {
        val text = CodeActionCards.answer("status" to "done", "a/b" to "x\"y", "n" to 2, "list" to listOf(mapOf("name" to "t")))
        assertEquals("""{"a/b":"x\"y","list":[{"name":"t"}],"n":2,"status":"done"}""", text)
        assertEquals("waiting", JSONObject(CodeActionCards.WAITING).getString("status"))
        assertEquals("unavailable", JSONObject(CodeActionCards.UNAVAILABLE).getString("status"))
    }

    @Test fun testPushCheckCountsWhatIsNotListed() {
        val lines = List(20) { CodeActionCard.Push.Line("a".repeat(40), "c$it") }
        assertEquals(30, CodeActionCard.PushCheck("b".repeat(40), "ahead", lines, 50, true, "c".repeat(40)).unlisted)
        assertEquals(0, CodeActionCard.PushCheck(null, "new", lines, 20, true, "c".repeat(40)).unlisted)
        assertFalse(CodeActionCard.PushCheck("b".repeat(40), "diverged", emptyList(), 0, true, "c".repeat(40)).allowsPush)
        assertFalse(CodeActionCard.PushCheck("b".repeat(40), "upToDate", emptyList(), 0, true, "c".repeat(40)).allowsPush)
    }

    @Test fun testStatusTextIsCapped() {
        val files = List(600) { com.usesenko.app.code.git.GitFileStatus("dir/" + "x".repeat(80) + it, com.usesenko.app.code.git.GitChange.MODIFIED,
            com.usesenko.app.code.git.GitChange.MODIFIED) }
        val text = CodeGitTools.statusText(com.usesenko.app.code.git.GitStatus(branch = "main", head = "a".repeat(40), files = files, outsideMerge = true))
        assertTrue(text.length <= CodeGitTools.MAX_TEXT_CHARACTERS + 20)
        assertTrue(text.endsWith(CodeContext.CUT_MARKER))
        assertTrue(text.contains("outside Senko"))
    }
}
