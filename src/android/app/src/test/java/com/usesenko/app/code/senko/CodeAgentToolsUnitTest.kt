package com.usesenko.app.code.senko

import com.usesenko.app.R
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeRisk
import java.io.File
import java.nio.file.Files
import java.util.concurrent.Executors
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Code's tools on the JVM (Phase 3 Task 6; the engine parts are CodeAgentToolsTest on the device): paths confined to
 * the project, the definitions and stubs, no shell for a folder the runtime can't see (and a prompt that says so), the
 * read tokens, and the approval broker (Deny, the 10-minute timeout, a Stop and denyAll each say no; an answer is bound
 * to the request on screen; requests wait their turn).
 */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeAgentToolsUnitTest {
    private val main = Executors.newSingleThreadExecutor { Thread(it, "test-main") }.asCoroutineDispatcher()
    private lateinit var base: File

    @Before fun setUp() {
        Dispatchers.setMain(main)
        base = Files.createTempDirectory("CodeAgentToolsUnitTest").toFile().canonicalFile
    }

    @After fun tearDown() {
        Dispatchers.resetMain()
        main.close()
        base.deleteRecursively()
    }

    private fun host(title: String = "Fenced", location: CodeProjectLocation = CodeProjectLocation.Library(title), clock: CodeApprovalClock = CodeApprovalClock.SYSTEM) =
        runBlocking(Dispatchers.Main) {
            CodeEditorHost(CodeProject(CodeRecent(CodeProjectId.random(), title, location, 0L, false), File(base, title)), null, null, clock = clock)
        }

    @Test fun pathsStayInTheProject() {
        val tools = host().agentTools
        assertEquals("a.txt", tools.relative("a.txt"))
        assertEquals("src/a.kt", tools.relative("./src//a.kt"))
        assertEquals("", tools.relative("/var/senko/shared/Code/Fenced"))
        assertEquals("", tools.relative("/var/senko/shared/Code/Fenced/"))
        assertEquals("src/a.kt", tools.relative("/var/senko/shared/Code/Fenced/src/a.kt"))
        assertEquals("legacy root", "a.txt", tools.relative("/var/minis/shared/Code/Fenced/a.txt"))
        for (outside in listOf("../x", "src/../../x", "a/../b", "/etc/hosts", "/var/senko/workspace/a", "/var/senko/shared/Code/Fenced2/a.txt",
            "/var/senko/shared/Code/Fenced/../Other/a", "a\u0000b")) {
            assertNull(outside, tools.relative(outside))
        }
        // A folder opened elsewhere: no absolute path is the project's.
        val elsewhere = host("Elsewhere", CodeProjectLocation.Folder("/storage/emulated/0/Elsewhere")).agentTools
        assertEquals("a.txt", elsewhere.relative("a.txt"))
        assertNull(elsewhere.relative("/storage/emulated/0/Elsewhere/a.txt"))
    }

    @Test fun toolsAndStubs() {
        // Phase 4 Task 10 adds the git, GitHub and build-machine tools after the file tools (CodeAgentGitToolsTest).
        val task10 = listOf("git_status", "git_diff", "git_commit", "git_push", "github_pr_create", "github_checks", "build_machine_run") +
            listOf("lsp_diagnostics", "lsp_definition", "lsp_references") // Phase 5 Task 10
        assertEquals(listOf("file_read", "file_write", "file_edit", "file_search", "file_delete") + task10, CodeAgentTools.DEFINITIONS.map { it.name })
        assertEquals(listOf("file_search", "file_delete") + task10, CodeAgentTools.STUB_DEFINITIONS.map { it.name })
        for (name in listOf("file_write", "file_edit")) {
            assertTrue(name, CodeAgentTools.DEFINITIONS.first { it.name == name }.parameters.containsKey("revision"))
        }
        CodeAgentTools.DEFINITIONS.forEach { assertEquals(it.name, "tool_title", it.required.first()) }
        val host = host()
        assertEquals(CodeAgentTools.REPLACED, host.replacesBuiltInTools)
        assertEquals(CodeAgentTools.DEFINITIONS, host.tools)
    }

    /** A folder the runtime can't see (here a test store's library): a policy with no scope, and a truthful prompt. */
    @Test fun folderOutsideTheRuntimeHasNoShell() {
        val host = host("NoShell")
        assertNull(host.agentTools.shellRoot)
        assertNull(host.shellPolicy.scope)
        assertTrue(host.promptSection, host.promptSection.contains("shell_execute isn't available for this project"))
        assertFalse(host.promptSection.contains("shell_execute runs in the project root"))
        val answer = runBlocking(Dispatchers.Main) { host.shellPolicy.preflight("ls", "t1") }
        assertTrue(answer.orEmpty(), answer.orEmpty().startsWith("shell_unavailable"))
    }

    @Test fun readTokensNeverRepeatAndBindTheText() {
        val tools = host().agentTools
        val first = tools.token("a.txt", "one")
        val second = tools.token("a.txt", "one")
        assertTrue(second > first)
        assertTrue(tools.isCurrent(first, "a.txt", "one"))
        assertFalse("another text", tools.isCurrent(first, "a.txt", "two"))
        assertFalse("another path", tools.isCurrent(first, "b.txt", "one"))
        assertFalse("unknown", tools.isCurrent(12345, "a.txt", "one"))
        // Only the last 256 are kept.
        repeat(CodeAgentTools.MAX_READS) { tools.token("x", "$it") }
        assertFalse("evicted", tools.isCurrent(first, "a.txt", "one"))
        // Another project's tokens are never this one's.
        val other = host("Other").agentTools
        assertFalse(other.isCurrent(second, "a.txt", "one"))
    }

    @Test fun everyRiskExplainsItselfAndTheModelHearsWhy() {
        assertEquals(listOf(R.string.code_approve_risk_commit, R.string.code_approve_risk_push, R.string.code_approve_risk_open_pr,
            R.string.code_approve_risk_delete_files, R.string.code_approve_risk_rewrite_history, R.string.code_approve_risk_install_packages,
            R.string.code_approve_risk_unparsed), CodeRisk.entries.map(CodeTrust::explanation))
        assertEquals("a commit, a command Senko can't check", CodeTrust.describe(listOf(CodeRisk.COMMIT, CodeRisk.UNPARSED)))
    }

    // The broker

    /** A clock whose sleeps end only when the test says so; it records how long each was asked to be. */
    private class HandClock : CodeApprovalClock {
        val asked = ArrayList<Long>()
        val gates = ArrayList<CompletableDeferred<Unit>>()
        override suspend fun sleep(millis: Long) {
            val gate = CompletableDeferred<Unit>()
            asked += millis
            gates += gate
            gate.await()
        }
    }

    private fun shell(id: String) = CodeApprovalRequest(id, CodeApprovalRequest.Kind.Shell(listOf(CodeRisk.DELETE_FILES)), "rm x")

    @Test fun denyTimeoutStopAndDenyAllAllSayNo() = runBlocking(Dispatchers.Main) {
        val clock = HandClock()
        val broker = CodeApprovalBroker(clock)
        // Deny.
        val denied = async { broker.request(shell("a")) }
        yield()
        assertEquals("a", broker.current.value?.toolUseId)
        broker.answer("a", allow = false)
        assertFalse(withTimeout(5_000) { denied.await() })
        assertNull(broker.current.value)
        // The timeout: 10 minutes from when it is shown, then no.
        val before = clock.asked.size
        val timed = async { broker.request(shell("b")) }
        withTimeout(5_000) { while (clock.asked.size == before) yield() }
        assertEquals(CodeApprovalBroker.TIMEOUT_MILLIS, clock.asked.last())
        assertEquals(600_000L, CodeApprovalBroker.TIMEOUT_MILLIS)
        assertEquals("not before the time is up", "b", broker.current.value?.toolUseId)
        clock.gates.last().complete(Unit)
        assertFalse(withTimeout(5_000) { timed.await() })
        assertNull(broker.current.value)
        // A Stop: the waiting call is cancelled.
        val stopped = async { broker.request(shell("c")) }
        yield()
        stopped.cancel()
        withTimeout(5_000) { while (broker.current.value != null) yield() }
        // denyAll (the message ended, the chat let go, the project closed).
        val first = async { broker.request(shell("d")) }
        val second = async { broker.request(shell("e")) }
        yield()
        assertEquals(listOf("e"), broker.queued.map { it.toolUseId })
        broker.denyAll()
        assertFalse(withTimeout(5_000) { first.await() })
        assertFalse(withTimeout(5_000) { second.await() })
        assertNull(broker.current.value)
    }

    @Test fun anAnswerIsBoundToTheRequestShown() = runBlocking(Dispatchers.Main) {
        val broker = CodeApprovalBroker(HandClock())
        val first = async { broker.request(shell("one")) }
        val second = async { broker.request(shell("two")) }
        yield()
        assertEquals("one", broker.current.value?.toolUseId)
        // An answer for the one behind it (a stale or double tap) does nothing.
        broker.answer("two", allow = true)
        assertEquals("one", broker.current.value?.toolUseId)
        // An answer carrying another request's id (a provider reusing `call_0`, an old bar): nothing.
        broker.answer("one", allow = true, shownId = (broker.shownId ?: 0) + 1000)
        assertEquals("one", broker.current.value?.toolUseId)
        broker.answer("one", allow = true, shownId = broker.shownId)
        assertTrue(withTimeout(5_000) { first.await() })
        assertEquals("two", broker.current.value?.toolUseId)
        broker.answer("one", allow = true)
        assertEquals("a second tap for the first changes nothing", "two", broker.current.value?.toolUseId)
        broker.answer("two", allow = false)
        assertFalse(withTimeout(5_000) { second.await() })
        assertEquals(listOf("one", "two"), broker.askedForTests.map { it.toolUseId })
    }

    @Test fun endingTheMessageOrDetachingDenies() = runBlocking(Dispatchers.Main) {
        val host = withContext(Dispatchers.IO) { host(clock = HandClock()) }
        val broker = host.agentTools.broker
        val waiting = async { broker.request(shell("m")) }
        yield()
        host.endMessage(com.usesenko.app.ui.editor.host.EditorMessageOutcome.STOPPED)
        assertFalse(withTimeout(5_000) { waiting.await() })
        val again = async { broker.request(shell("n")) }
        yield()
        host.chatDetached()
        assertFalse(withTimeout(5_000) { again.await() })
        val last = async { broker.request(shell("o")) }
        yield()
        host.workspaceClosed()
        assertFalse(withTimeout(5_000) { last.await() })
    }
}
