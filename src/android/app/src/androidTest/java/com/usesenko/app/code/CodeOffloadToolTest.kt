package com.usesenko.app.code

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.senko.CodeEditorHost
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.sandbox.CodeShellHostTools
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.ShellExecutor
import com.usesenko.app.sandbox.ShellScope
import com.usesenko.app.sandbox.offload.CodeOffloadHandler
import com.usesenko.app.sandbox.offload.OffloadSession
import com.usesenko.app.ui.chat.blocks.code.CodeProjectCard
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.navigation.ShownChat
import java.util.UUID
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * `senko-code` in the main chat on the device (Phase 3 Task 10; iOS twin CodeOffloadToolTests): the main chat's agent lists
 * Code projects, opens one on Senko and hands a task to Senko inside that project's own conversation. The hand-off is a
 * user message in the project's chat and nothing else: the main chat's session and the shown chat stay as they were, the
 * person's draft stays theirs, and a Code conversation's own shell never reaches the tool. Real engine, chat store and
 * runtime; the project's chat answers from a script (no model call).
 */
@RunWith(AndroidJUnit4::class)
class CodeOffloadToolTest {
    private val fx = CodeSenkoFixture("CodeOffloadTool")
    private val chats get() = (fx.context.applicationContext as SenkoApp).chatRepositoryOrNull!!
    private var savedLevel: PermissionLevel? = null
    private val launched = java.util.Collections.synchronizedList(ArrayList<CodeProjectId>())
    private val made = mutableListOf<String>()
    private val sessions = mutableListOf<String>()
    @Volatile private var foreground = true

    @Before fun setUp() {
        savedLevel = OffloadPermissionManager.getLevel(PERMISSION)
        OffloadPermissionManager.pendingRequest.value?.let { OffloadPermissionManager.respondToRequest(OffloadPermissionManager.Response.DENY_SESSION, it.id) }
    }

    @After fun tearDown() {
        savedLevel?.let { OffloadPermissionManager.setLevel(PERMISSION, it) }
        for (id in sessions) ExecutionCoordinator.stopCurrentCommand(id)
        fx.tearDown()
        runBlocking { for (id in made) runCatching { chats.deleteSession(id) } }
    }

    // Fixtures

    /**
     * The handler on the fixture's library. Showing a project opens a workspace on it with the scripted chat (what the
     * chat-list row's CodeActivity does in the app), unless one is open already.
     */
    private fun handler(attachTimeoutMs: Long = 30_000): CodeOffloadHandler = CodeOffloadHandler(
        fx.context,
        CodeOffloadHandler.Environment(
            recents = { fx.coordinator.recents() },
            store = fx.store,
            hasChat = { ref -> chats.newestSessionForDocument(ref.kind, ref.id) != null },
            isForeground = { foreground },
            launch = { id ->
                launched += id
                if (CodeEditorHost.live(id) == null) thread {
                    val recent = runBlocking { fx.coordinator.recents() }.first { it.id == id }
                    fx.workspace(recent, attach = true)
                }
            },
            attachTimeoutMs = attachTimeoutMs,
            permissionTimeoutMs = 3_000,
        ),
        origin = { OffloadSession.Origin.Shell(it.sessionId) },
    )

    private data class Out(val exit: Int, val text: String) {
        val json: JSONObject? get() = runCatching { JSONObject(text) }.getOrNull()
        val code: String? get() = json?.optJSONObject("error")?.optString("code")
        val message: String get() = json?.optJSONObject("error")?.optString("message").orEmpty()
        val data: JSONObject? get() = json?.optJSONObject("data")
    }

    private fun call(args: List<String>, session: String? = null, handler: CodeOffloadHandler = handler()): Out {
        val result = handler.handle(NativeOffloadRequest(pid = 0, argv = listOf("senko-code") + args, env = emptyMap(), cwd = "/", sessionId = session))
        return Out(result.exitCode, result.output)
    }

    private fun level(value: PermissionLevel) = OffloadPermissionManager.setLevel(PERMISSION, value)

    private fun mainChat(): String = runBlocking { chats.createSession("test-model", title = "Main chat").id }.also { made += it }

    private fun userTexts(session: String): List<String> = runBlocking { chats.loadMessages(session) }.filter { it.role == "user" }.map { row ->
        val parts = JSONArray(row.partsJson)
        (0 until parts.length()).map { parts.getJSONObject(it) }.filter { it.optString("type") == "text" }.joinToString("") { it.optString("value") }
    }

    private fun shell(command: String, session: String, backgroundCheck: Boolean = false): String =
        runBlocking { ShellExecutor.execute(fx.context, command, 60_000, sessionId = session, backgroundCheck = backgroundCheck).output }

    private fun stall(): ScriptedEditorTurns = ScriptedEditorTurns(listOf(ScriptedEditorTurns.Turn(waitForever = true)), defaultName = "file_read")
        .also { fx.provider = ScriptedEditorChatProvider(it, app = "Code") }

    // Help and list

    /** Help is iOS's text, needs no permission (Not Allowed set), and an ordinary chat's shell reaches it by name. */
    @Test fun helpNeedsNoPermission() {
        level(PermissionLevel.NOT_ALLOWED)
        for (args in listOf(emptyList(), listOf("--help"), listOf("help"), listOf("ask", "--help"))) {
            val out = call(args)
            assertEquals("$args", 0, out.exit)
            assertEquals("$args", CodeOffloadHandler.HELP + "\n", out.text)
        }
        val session = "code-tool-${UUID.randomUUID()}".also { sessions += it }
        val output = shell("senko-code --help 2>&1", session)
        assertTrue(output, output.contains("senko-code — Senko Code projects in /var/senko/shared/Code"))
        assertNull("help asks nothing", OffloadPermissionManager.pendingRequest.value)
        assertTrue(launched.isEmpty())
    }

    /** Names, paths, last opened and whether a project has a chat; no permission; nothing else of the project is read. */
    @Test fun listShowsProjects() {
        level(PermissionLevel.NOT_ALLOWED)
        val alpha = fx.project(mapOf("secret.txt" to "token=abc"))
        val beta = fx.project()
        val chat = runBlocking { chats.createSession("test-model", title = beta.title, documentRef = DocumentRef("code", beta.id.raw, beta.title).toJson()).id }
        made += chat
        val out = call(listOf("list"))
        assertEquals(out.text, 0, out.exit)
        val projects = out.data!!.getJSONArray("projects").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
        val byName = projects.associateBy { it.getString("name") }
        val a = byName.getValue(alpha.title)
        val b = byName.getValue(beta.title)
        assertEquals("/var/senko/shared/Code/${alpha.title}", a.getString("path"))
        assertFalse(a.getBoolean("hasChat"))
        assertTrue("the project's chat-list row counts", b.getBoolean("hasChat"))
        assertTrue(a.getString("lastOpened").isNotEmpty())
        assertEquals("names and paths only", setOf("name", "path", "lastOpened", "hasChat"), a.keys().asSequence().toSet())
        assertFalse("nothing of the project's files", out.text.contains("token=abc"))
        assertNull(OffloadPermissionManager.pendingRequest.value)
        assertEquals("invalid_args", call(listOf("list", "extra")).code)
    }

    // Refusals

    @Test fun unknownProjectIsNotFound() {
        level(PermissionLevel.BYPASS)
        val known = fx.project()
        for (args in listOf(listOf("open", "Nope"), listOf("ask", "Nope", "--task", "fix it"))) {
            val out = call(args)
            assertEquals("$args", "not_found", out.code)
            assertTrue("the message lists the names: ${out.message}", out.message.contains(known.title))
        }
        assertTrue("nothing opened", launched.isEmpty())
    }

    @Test fun taskTooLongIsInvalid() {
        level(PermissionLevel.ASK_ONCE)
        val recent = fx.project()
        val long = "a".repeat(CodeOffloadHandler.MAX_TASK_CHARACTERS + 1)
        for (args in listOf(listOf("ask", recent.title, "--task", long), listOf("ask", recent.title, "--task", ""), listOf("ask", recent.title),
            listOf("ask", recent.title, "--task", "x", "--env", "A=B"), listOf("open", recent.title, "--task", "x"))) {
            assertEquals("invalid_args", call(args).code)
        }
        assertTrue(launched.isEmpty())
        assertNull("an invalid call asks nothing", OffloadPermissionManager.pendingRequest.value)
    }

    /**
     * A senko-wait background check can't open or ask (the dispatch refuses it while the permission isn't Allow), and
     * nothing is asked or sent. With the app in the background the tool doesn't open Code either.
     */
    @Test fun askRefusedInBackground() {
        level(PermissionLevel.ASK_ONCE)
        val recent = fx.project()
        val session = "code-tool-${UUID.randomUUID()}".also { sessions += it }
        val output = shell("senko-code ask ${recent.title} --task 'fix it' 2>&1; echo exit=$?", session, backgroundCheck = true)
        assertTrue(output, output.contains("Background check cannot use senko-code"))
        assertTrue(output, output.contains("exit=126"))
        assertNull("nothing asked", OffloadPermissionManager.pendingRequest.value)
        assertNull(runBlocking { chats.newestSessionForDocument("code", recent.id.raw) })

        foreground = false
        level(PermissionLevel.BYPASS)
        val away = call(listOf("ask", recent.title, "--task", "fix it"))
        assertEquals(away.text, "busy", away.code)
        assertTrue("nothing opened", launched.isEmpty())
        assertNull(onMain { CodeEditorHost.live(recent.id) })
    }

    /** Not Allowed: exit 4, authorization_denied; nothing opened, no chat session made for the project. */
    @Test fun permissionDenialWritesNothing() {
        level(PermissionLevel.NOT_ALLOWED)
        val recent = fx.project()
        for (args in listOf(listOf("open", recent.title), listOf("ask", recent.title, "--task", "fix it"))) {
            val out = call(args)
            assertEquals("$args", 4, out.exit)
            assertEquals("$args", "authorization_denied", out.code)
        }
        assertTrue(launched.isEmpty())
        assertNull(onMain { CodeEditorHost.live(recent.id) })
        assertNull("no session created", runBlocking { chats.newestSessionForDocument("code", recent.id.raw) })
    }

    // The hand-off

    /**
     * `ask` opens the project on Senko, then sends the task as one user message in the project's own chat (kind "code", the
     * chat its row opens) with Code's host attached; the main chat's session and the shown chat don't change; the output is
     * a `code-project` card. A second ask while the first runs queues in the project's chat. The person's draft stays.
     */
    @Test fun askHandsOffToProjectConversation() {
        level(PermissionLevel.BYPASS)
        val recent = fx.project(mapOf("README.md" to "# senko\n"))
        val turns = stall()
        val main = mainChat()
        val shownBefore = ShownChat.id.value

        // The project is open with the person's draft in its chat.
        val (_, open) = fx.workspace(recent, attach = true)
        val vm = fx.vm(open)
        onMain { vm._inputText.value = "my own draft" }

        val first = call(listOf("ask", recent.title, "--task", "fix the blank chat"), session = main)
        assertEquals(first.text, 0, first.exit)
        assertEquals("the project was shown", listOf(recent.id), launched.toList())
        val out = first.data!!
        assertEquals("sent", out.getString("status"))
        assertEquals(recent.id.raw, out.getString("id"))
        assertEquals(recent.title, out.getString("name"))
        assertEquals("nothing of the project's files or chat comes back", setOf("id", "name", "status", "task", "card"), out.keys().asSequence().toSet())
        val card = out.getString("card")
        assertTrue(card, card.startsWith("```code-project\n") && card.endsWith("\n```"))
        assertEquals(CodeProjectCard(recent.id.raw, recent.title, "fix the blank chat"),
            CodeProjectCard.parse(card.removePrefix("```code-project\n").removeSuffix("\n```")))

        val host = onMain { CodeEditorHost.live(recent.id) }
        assertSame(open, host)
        assertSame("sent with Code's host attached", host, onMain { vm.editorHost })
        waitFor(20_000) { turns.tools.firstOrNull() } ?: throw AssertionError("the project's chat never asked its model")
        assertTrue("the request carries Code's tools: ${turns.tools[0]}", "file_search" in turns.tools[0])
        assertEquals("the person's draft stays", "my own draft", onMain { vm.inputText.value })
        val stored = waitFor(20_000) { runBlocking { chats.newestSessionForDocument("code", recent.id.raw) } }
            ?: throw AssertionError("the project's chat has no row")
        val users = waitFor(10_000) { userTexts(stored.id).takeIf { it.isNotEmpty() } }!!
        assertEquals(listOf("From the main chat: fix the blank chat"), users)

        assertTrue("the main chat's own session holds nothing new", userTexts(main).isEmpty())
        assertNull("the main chat stays an ordinary chat", runBlocking { chats.getSession(main) }?.documentRef)
        assertEquals("the shown chat doesn't change", shownBefore, ShownChat.id.value)

        // A second ask while the first turn runs waits in the project's chat.
        assertTrue(onMain { vm.isStreaming.value })
        val second = call(listOf("ask", recent.title, "--task", "and add a test"), session = main)
        assertEquals(second.text, "queued", second.data?.getString("status"))
        assertEquals(listOf("From the main chat: and add a test"), onMain { vm.promptQueue.value.map { it.text } })
        assertTrue("no attachments ride along", onMain { vm.promptQueue.value.all { it.attachments.isEmpty() } })
        assertEquals("nothing ran on the main chat's behalf", 1, turns.tools.size)
        assertTrue(userTexts(main).isEmpty())
    }

    /** A project that never attaches its chat: the task isn't sent, and the answer says so (not that nothing opened). */
    @Test fun askThatCantReachTheChatSendsNothing() {
        level(PermissionLevel.BYPASS)
        val recent = fx.project()
        val quiet = CodeOffloadHandler(fx.context, CodeOffloadHandler.Environment(
            recents = { fx.coordinator.recents() }, store = fx.store, hasChat = { false }, isForeground = { true },
            launch = { id -> launched += id }, attachTimeoutMs = 1_500, permissionTimeoutMs = 3_000,
        ), origin = { OffloadSession.Origin.Shell(it.sessionId) })
        val out = call(listOf("ask", recent.title, "--task", "fix it"), handler = quiet)
        assertEquals(out.text, "unavailable", out.code)
        assertTrue(out.message, out.message.contains("wasn't sent"))
        assertEquals(listOf(recent.id), launched.toList())
        assertNull(runBlocking { chats.newestSessionForDocument("code", recent.id.raw) })
    }

    // Containment

    /**
     * senko-code is a host tool: a Code conversation's own shell never reaches it (the dispatch's empty allowlist), and an
     * ordinary chat's shell does.
     */
    @Test fun codeConversationShellRefusesSenkoCode() {
        assertFalse("senko-code" in CodeShellHostTools.ALLOWED)
        val recent = fx.project()
        val (_, host) = fx.workspace(recent)
        val scope = host.shellPolicy.scope as? ShellScope.CodeProject ?: throw AssertionError("the runtime doesn't see the project")
        val contained = "code-tool-${UUID.randomUUID()}".also { sessions += it }
        val refused = runBlocking { ExecutionCoordinator.execute(contained, "senko-code list 2>&1; echo exit=$?", 60_000, scope).output }
        assertTrue(refused, refused.contains("unavailable: senko-code"))
        assertTrue(refused, refused.contains("exit=4"))
        assertFalse(refused, refused.contains(recent.title))
        val ordinary = "code-tool-${UUID.randomUUID()}".also { sessions += it }
        val control = runBlocking { ExecutionCoordinator.execute(ordinary, "senko-code --help", 60_000).output }
        assertTrue("an ordinary chat has it: $control", control.contains("senko-code — Senko Code projects"))
    }

    private companion object {
        const val PERMISSION = "code"
    }
}
