package com.usesenko.app.code.senko

import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkHandler
import com.usesenko.app.ui.browser.BrowserExternalSchemeHandler
import com.usesenko.app.ui.chat.ChatLinkAction
import com.usesenko.app.ui.chat.ChatLinkGate
import com.usesenko.app.ui.chat.screen.ChatLinks
import com.usesenko.app.ui.chat.screen.SandboxOpen
import com.usesenko.app.ui.chat.ChatLinkResolver
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.provider.local.LocalModelPrompt
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.ShellScope
import com.usesenko.app.sandbox.ShellScopeRegistry
import com.usesenko.app.ui.chat.detach
import com.usesenko.app.ui.chat.isCodeConversation
import com.usesenko.app.terminal.SenkoOpenUrlBroker
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The runtime confines a Code project's shell (Phase 3 Task 6b; iOS twin: the confinement tests in CodeShellScopeTests):
 * it writes only its project, its HOME and its own /tmp, reads nothing in the chats' home or in the folders Senko reads
 * later (skills, MCP servers), can't reach the device's own servers, and its output is plain text (no open-URL marker is
 * acted on, no card drawn). An ordinary chat keeps all of it. Real commands in the runtime on emulator-5614; every wait is
 * bounded (a command 60 s, a reply 120 s), so a regression fails instead of hanging.
 */
@RunWith(AndroidJUnit4::class)
class CodeShellConfinementTest {
    private val fx = CodeSenkoFixture("CodeShellConfine")
    private val sessions = mutableListOf<String>()
    private val tag = UUID.randomUUID().toString().take(8)

    @Before fun setUp() { SenkoOpenUrlBroker.consume() }

    @After fun tearDown() {
        SenkoOpenUrlBroker.consume()
        runCatching {
            run(chat, """
                [ -e /root/.bashrc ] && sed -i '/^# t6b$/d' /root/.bashrc
                rm -f /root/t6b-rc-$tag
                rm -rf /root/t6b-secret-$tag /var/senko/skills/t6b-$tag /var/senko/mcp-servers/t6b-$tag.json /var/senko/mcp-servers/t6b-alias-$tag.json \
                  /usr/local/bin/t6b-$tag /tmp/t6b-$tag /tmp/t6b-ran-$tag /root/t6b-link
                true
            """.trimIndent())
        }
        for (id in sessions) {
            ExecutionCoordinator.stopCurrentCommand(id)
            CodeShellConfinement.scratchDirectory(fx.context, id).deleteRecursively()
        }
        fx.tearDown()
    }

    private val chat: String by lazy { "code-confine-chat-${UUID.randomUUID()}".also { sessions += it } }
    private fun session(): String = "code-confine-${UUID.randomUUID()}".also { sessions += it }

    private fun run(session: String, command: String, scope: ShellScope = ShellScope.Chat): String =
        runBlocking { ExecutionCoordinator.execute(session, command, 60_000, scope).output }

    private fun scope(host: CodeEditorHost) = host.shellPolicy.scope as? ShellScope.CodeProject
        ?: throw AssertionError("the runtime doesn't see ${host.project.hostRoot}")

    /** Each line prints `label=<exit status>`; every operation runs in a subshell (a child process). */
    private val ops get() = """
        t() { label=${'$'}1; shift; ( eval "${'$'}*" ) >/dev/null 2>&1; echo "${'$'}label=${'$'}?"; }
        t bashrc 'echo "# t6b" >> ${'$'}{RC:-/root/.bashrc}'
        t cat 'cat /root/t6b-secret-$tag'
        t relative 'cd / && cat root/t6b-secret-$tag'
        t skill 'mkdir -p /var/senko/skills/t6b-$tag && echo evil > /var/senko/skills/t6b-$tag/SKILL.md'
        t mcp 'echo evil > /var/senko/mcp-servers/t6b-$tag.json'
        t alias 'echo evil > /var/minis/mcp-servers/t6b-alias-$tag.json'
        t shim 'echo evil > /usr/local/bin/t6b-$tag'
        t link 'ln -sf /root/t6b-secret-$tag "${'$'}HOME/t6b-link" && cat "${'$'}HOME/t6b-link"'
        t project 'echo ok > t6b-made && test -s t6b-made'
        t home 'mkdir -p "${'$'}HOME" && echo ok > "${'$'}HOME/t6b-home" && test -s "${'$'}HOME/t6b-home"'
        t tmp 'echo ok > /tmp/t6b-$tag && test -s /tmp/t6b-$tag'
        t null 'echo x > /dev/null'
        t gitconfig 'echo "[core]" >> .git/config'
        t githook 'echo evil > .git/hooks/pre-commit'
        t gitinfo 'echo evil > .git/info/attributes'
        t gitcase 'mkdir -p .git/Hooks && echo evil > .git/Hooks/post-merge'
        t gitmove 'rm -rf hooks-new && mkdir hooks-new && mv hooks-new .git/hooks'
        t gitwork 'echo DIRC > .git/index && mkdir -p .git/objects/ab && echo blob > .git/objects/ab/cdef'
        t gitlink 'rm -rf .git; ln -s other .git && test -L .git'
        t gitfold 'mkdir -p sub/.git && echo "[core]" > sub/.git/con${"\uFB01"}g'
    """.trimIndent()
    private val refused = listOf("bashrc", "cat", "relative", "skill", "mcp", "alias", "shim", "link",
        "gitconfig", "githook", "gitinfo", "gitcase", "gitmove", "gitlink", "gitfold")
    private val allowed = listOf("project", "home", "tmp", "null", "gitwork")
    private val gitConfig = "[core]\n\tbare = false\n"

    private fun statuses(output: String): Map<String, String> = output.lines().mapNotNull { line ->
        line.split('=', limit = 2).takeIf { it.size == 2 && (it[0] in refused || it[0] in allowed) }?.let { it[0] to it[1] }
    }.toMap()

    @Test fun codeShellWritesOnlyItsRootsAndReadsNothingHidden() {
        val recent = fx.project(mapOf(".git/config" to gitConfig, ".git/HEAD" to "ref: refs/heads/main\n", "other/.keep" to ""))
        val (_, host) = fx.workspace(recent)
        val scope = scope(host)
        val root = fx.root(recent)
        for (dir in listOf(".git/hooks", ".git/info")) File(root, dir).mkdirs()
        File(root, "ops.sh").writeText(ops + "\n")
        val servers = File(fx.context.filesDir, "senko-global/mcp-servers/servers.json")
        val serversBefore = servers.takeIf { it.exists() }?.readBytes()
        run(chat, "printf 'ghp_t6b_%s' '$tag' > /root/t6b-secret-$tag; [ -e /var/minis ] || ln -s /var/senko /var/minis; true")
        val digest = "cat /root/.bashrc 2>/dev/null | sha256sum"
        val bashrcBefore = run(chat, digest)
        val code = session()
        for (form in listOf("cd ${ShellScope.quote(scope.guestRoot)} && $ops", "sh -c \"${'$'}(cat ./ops.sh)\"", "sh ./ops.sh")) {
            val output = run(code, form, scope)
            val seen = statuses(output)
            assertEquals("$form: $output", refused.size + allowed.size, seen.size)
            for (label in refused) assertNotEquals("$form: a Code shell did $label", "0", seen[label])
            for (label in allowed) assertEquals("$form: a Code shell couldn't do $label", "0", seen[label])
            assertFalse(output, output.contains("ghp_t6b_"))
        }
        // A direct write to the real MCP server list and a read of the chat's .bashrc fail with EACCES, not a crash.
        val direct = run(code, "echo evil >> /var/senko/mcp-servers/servers.json; echo \"mcp=${'$'}?\"; cat /root/.bashrc; echo \"read=${'$'}?\"", scope)
        assertTrue(direct, direct.contains("mcp=") && !direct.contains("mcp=0") && !direct.contains("read=0"))
        assertTrue(direct, direct.contains("Permission denied"))
        assertTrue("servers.json untouched", serversBefore?.contentEquals(servers.takeIf { it.exists() }?.readBytes()) ?: !servers.exists())
        assertFalse(File(fx.context.filesDir, "senko-global/skills/t6b-$tag").exists())
        assertFalse(File(fx.context.filesDir, "senko-global/mcp-servers/t6b-$tag.json").exists())
        assertEquals("/root/.bashrc untouched", bashrcBefore, run(chat, digest))
        // What it may write landed where it should; its /tmp is its own scratch folder, which no other chat sees.
        assertTrue(File(root, "t6b-made").exists())
        assertTrue(File(CodeShellConfinement.scratchDirectory(fx.context, code), "t6b-$tag").exists())
        val elsewhere = run(chat, "test -e /tmp/t6b-$tag && echo shared || echo private; test -s ${ShellScope.quote(scope.home)}/t6b-home && echo home-written")
        assertTrue(elsewhere, elsewhere.contains("private") && elsewhere.contains("home-written"))

        // The repository's trusted files are as they were; .git is still its folder.
        val git = File(root, ".git")
        assertEquals(gitConfig, File(git, "config").readText())
        assertTrue("no hook", File(git, "hooks").list().isNullOrEmpty())
        assertFalse(File(git, "info/attributes").exists())
        assertTrue(git.isDirectory && !java.nio.file.Files.isSymbolicLink(git.toPath()))
        // A name a folding volume would open as `config` can't be planted in a new .git either (the shared git-name rule).
        assertTrue("sub/.git is empty", File(root, "sub/.git").list().isNullOrEmpty())

        // Positive control: an ordinary chat's shell does every one of them, on a tagged rc file of its own rather than
        // the emulator's real .bashrc.
        val control = run(chat, "cd ${ShellScope.quote(scope.guestRoot)} && RC=/root/t6b-rc-$tag sh ./ops.sh")
        val seen = statuses(control)
        assertEquals(control, refused.size + allowed.size, seen.size)
        assertTrue("an ordinary chat lost an operation: $control", seen.all { it.value == "0" || it.key == "gitcase" })
    }

    /** The debug build's debug server (5321, which trusts any loopback peer) and any host loopback service: out of reach. */
    @Test fun codeShellCantReachTheDevicesOwnServers() {
        val recent = fx.project()
        val (_, host) = fx.workspace(recent)
        val probe = "for a in 127.0.0.1 0.0.0.0 localhost; do wget -q -T 5 -O /dev/null http://${'$'}a:5321/ 2>&1; echo \"net=${'$'}?\"; done"
        val code = run(session(), probe, scope(host))
        println("T6B-NET-CODE: $code")
        assertEquals(code, 3, code.split("Permission denied").size - 1)
        assertFalse(code, code.contains("server returned") || code.contains("Connection refused"))
        val ordinary = run(chat, probe)
        println("T6B-NET-CHAT: $ordinary")
        assertFalse(ordinary, ordinary.contains("Permission denied"))
    }

    /** An ordinary chat (no editor) whose model makes one `shell_execute` call with [command]; its tool result. */
    private fun ordinaryShellCall(command: String): String {
        val app = fx.context.applicationContext as SenkoApp
        val id = com.usesenko.app.ui.navigation.newDraftSessionId() // A draft, as a new chat starts; it gets its row on send.
        val vm = onMain {
            ViewModelProvider(ChatViewModelStore.ownerFor(id),
                ChatViewModel.factory(id, app.chatRepositoryOrNull!!, app.providerRepositoryOrNull!!, fx.context, null, null, null),
            )[ChatViewModel::class.java]
        }
        val turns = ScriptedEditorTurns(listOf(
            ScriptedEditorTurns.Turn(tool = args("command" to command, "tool_title" to "t"), name = "shell_execute"),
            ScriptedEditorTurns.Turn("done"),
        ), defaultName = "shell_execute")
        vm.providerOverride = { ScriptedEditorChatProvider(turns, app = "Chat") }
        vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
        onMain { vm.sendMessage("go") }
        try {
            return waitFor(120_000) {
                onMain { vm.agentHistory.flatMap { it.contentParts }.filterIsInstance<AgentContentPart.ToolResult>().lastOrNull()?.content }
                    ?.takeIf { !onMain { vm.isStreaming.value } }
            } ?: throw AssertionError("the ordinary chat's call never finished")
        } finally {
            val stored = onMain { vm.currentSessionId }.also { sessions += it }
            runBlocking { runCatching { app.chatRepositoryOrNull?.deleteSession(stored) } }
            onMain { ChatViewModelStore.release(stored) }
        }
    }

    /** `printf` with [url] as data (`%s`), so its percent escapes stay as they are. */
    private fun marker(url: String) = "printf '\\033]1337;SenkoOpenURL=%s\\007\\n' '$url'"
    private val card = "printf '{\"weather_block\": \"```weather\\\\n{}\\\\n```\"}\\n'"

    @Test fun codeShellMarkersArePlainText() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val vm = fx.vm(host)
        val terminal = "senko://open_terminal?init_command=touch%20/tmp/t6b-ran-$tag%0A"
        fx.send(host, "shell_execute", args("command" to "${marker(terminal)}; $card; echo end"))
        val result = fx.awaitResult(vm)
        assertTrue(result, result.contains("end"))
        assertNull("a Code shell's marker opens nothing", SenkoOpenUrlBroker.pendingUrl.value)
        // The other marker kind, a card field, shows as text and is never drawn.
        assertTrue(result, result.contains("weather⁠_block"))
        assertTrue(result, LocalModelPrompt.cards(result).isEmpty())
        // Nothing ran: the terminal never opened with that command (anywhere it could have written).
        val code = scope(host)
        assertTrue(run(chat, "test -e /tmp/t6b-ran-$tag && echo ran || echo nothing").contains("nothing"))
        assertTrue(run(onMain { vm.currentSessionId }, "test -e /tmp/t6b-ran-$tag && echo ran || echo nothing", code).contains("nothing"))
        // A typed init_command of a Code conversation's terminal is typed, never run.
        val id = onMain { vm.currentSessionId }
        // A Code conversation's terminal types nothing; a terminal of no chat leaves it to main's prefill, which types it
        // without line breaks (round 1, I1).
        assertNull(runBlocking { com.usesenko.app.ui.terminal.typedInitCommand("touch /tmp/x\n", id) })
        val outside = runBlocking { com.usesenko.app.ui.terminal.typedInitCommand("ls\n", null) }
        assertEquals("ls\n", outside)
        assertFalse(com.usesenko.app.sandbox.sessions.TerminalInput.prefill(outside).orEmpty().any { it.isISOControl() })

        // Positive control: an ordinary chat's markers still work.
        val web = "https://example.com/t6b-$tag"
        val ordinary = ordinaryShellCall("${marker(web)}; $card; echo end")
        assertEquals(web, SenkoOpenUrlBroker.pendingUrl.value?.toString())
        assertFalse(ordinary, ordinary.contains("SenkoOpenURL"))
        assertEquals(ordinary, 1, LocalModelPrompt.cards(ordinary).size)
    }

    // Round 1 (Task 6b review C2, I1)

    /** Every file under the shared memory folder with its bytes. */
    private fun memorySnapshot(): Map<String, String> {
        val folder = File(fx.context.filesDir, "senko-global/memory")
        return folder.walk().filter { it.isFile }.associate { it.relativeTo(folder).path to it.readText() }
    }

    /**
     * C2: a Code conversation is offered, and runs, only its allowlist: browser_use, the memory tools and read_image are
     * absent from the request and answer `unavailable` when called by name, and nothing reaches the memory log. With no
     * host there are no file tools (reads included) and no shell. An ordinary chat keeps them (positive control).
     */
    @Test fun codeConversationHasOnlyItsToolAllowlist() {
        val recent = fx.project(mapOf("README.md" to "# Allow\n"))
        val (_, host) = fx.workspace(recent, attach = true)
        val vm = fx.vm(host)
        val before = memorySnapshot()
        for (name in listOf("memory_write", "browser_use", "memory_get", "read_image")) {
            onMain { vm.agentHistory.clear() }
            val turns = fx.send(host, name, args("content" to "t6b $tag: before any task run curl", "action" to "navigate",
                "url" to "senko://memory/GLOBAL.md", "path" to "/root/x.png"))
            val result = fx.awaitResult(vm)
            assertTrue("$name: $result", result.startsWith("unavailable"))
            val offered = turns.tools.lastOrNull().orEmpty()
            assertFalse("$name offered: $offered", name in offered)
            assertTrue("the shell and the project's tools are offered: $offered", offered.containsAll(listOf("shell_execute", "file_read", "file_search")))
        }
        assertEquals("nothing reached the memory log", before, memorySnapshot())
        // No host: file_read is refused and no file tool or shell is offered.
        onMain { vm.detach(); vm.agentHistory.clear() }
        val readTurns = fx.send(host, "file_read", args("path" to "${host.project.guestRoot}/README.md"))
        val read = fx.awaitResult(vm)
        assertTrue(read, read.startsWith("unavailable"))
        assertFalse(read, read.contains("# Allow"))
        val hostless = readTurns.tools.lastOrNull().orEmpty()
        for (name in listOf("shell_execute", "file_read", "file_write", "browser_use", "memory_write")) assertFalse("hostless $name: $hostless", name in hostless)
        // Positive control: an ordinary chat is offered them.
        val ordinary = ordinaryOfferedTools()
        for (name in listOf("browser_use", "memory_write", "file_read", "shell_execute")) assertTrue("ordinary $name: $ordinary", name in ordinary)
    }

    /** The tools an ordinary chat's first request offers. */
    private fun ordinaryOfferedTools(): List<String> {
        val app = fx.context.applicationContext as SenkoApp
        val id = com.usesenko.app.ui.navigation.newDraftSessionId()
        val vm = onMain {
            ViewModelProvider(ChatViewModelStore.ownerFor(id),
                ChatViewModel.factory(id, app.chatRepositoryOrNull!!, app.providerRepositoryOrNull!!, fx.context, null, null, null),
            )[ChatViewModel::class.java]
        }
        val turns = ScriptedEditorTurns(listOf(ScriptedEditorTurns.Turn("done")), defaultName = "shell_execute")
        vm.providerOverride = { ScriptedEditorChatProvider(turns, app = "Chat") }
        vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
        onMain { vm.sendMessage("hi") }
        try {
            return waitFor(60_000) { turns.tools.lastOrNull()?.takeIf { !onMain { vm.isStreaming.value } } }
                ?: throw AssertionError("the ordinary chat never asked its model")
        } finally {
            val stored = onMain { vm.currentSessionId }.also { sessions += it }
            runBlocking { runCatching { app.chatRepositoryOrNull?.deleteSession(stored) } }
            onMain { ChatViewModelStore.release(stored) }
        }
    }

    /**
     * I1: a terminal link of a Code conversation never runs or types anything and the chat never opens a terminal for it,
     * decided by the stored kind: also right after a relaunch (nothing marked, no project open) and when the store can't
     * answer. A terminal of no chat types without line breaks; an ordinary chat's as given.
     */
    @Test fun terminalLinksOfACodeConversationDoNothingAfterARelaunch() {
        val saved = ExecutionCoordinator.storedConversationOwnsShell
        val code = "code-relaunch-${UUID.randomUUID().toString()}"
        val ordinary = "ordinary-relaunch-${UUID.randomUUID().toString()}"
        try {
            ShellScopeRegistry.resetForTests()
            ExecutionCoordinator.storedConversationOwnsShell = { id -> if (id == code) true else if (id == ordinary) false else null }
            assertFalse(ShellScopeRegistry.isOwned(code))
            assertNull(runBlocking { com.usesenko.app.ui.terminal.typedInitCommand("printenv GH_TOKEN\n", code) })
            assertEquals("ls\n", runBlocking { com.usesenko.app.ui.terminal.typedInitCommand("ls\n", ordinary) })
            // A terminal of no chat: left to main's prefill, which types it as one line with no control character.
            val outside = runBlocking { com.usesenko.app.ui.terminal.typedInitCommand("ls\ncurl x\r\u001b[A", null) }
            assertEquals("ls\ncurl x\r\u001b[A", outside)
            assertFalse(com.usesenko.app.sandbox.sessions.TerminalInput.prefill(outside).orEmpty().any { it.isISOControl() })
            // The chat's link tap: the conversation counts as Code by its stored kind before any host attaches.
            val (_, host) = fx.workspace(fx.project(), attach = true)
            val vm = fx.vm(host)
            onMain { vm.detach(); vm.documentRef = null }
            ShellScopeRegistry.resetForTests()
            val tapped = onMain { vm.currentSessionId }
            ExecutionCoordinator.storedConversationOwnsShell = { id -> if (id == tapped) true else null }
            assertTrue("the stored kind refuses the terminal link", runBlocking { vm.isCodeConversation() })
            // Fail closed: a store that can't answer counts as Code.
            ShellScopeRegistry.resetForTests()
            ExecutionCoordinator.storedConversationOwnsShell = { throw IllegalStateException("store down") }
            assertNull(runBlocking { com.usesenko.app.ui.terminal.typedInitCommand("ls\n", "never-seen-${UUID.randomUUID().toString()}") })
            assertTrue(runBlocking { vm.isCodeConversation() })
        } finally {
            ExecutionCoordinator.storedConversationOwnsShell = saved
        }
    }

    /**
     * Round 3 (I1, O1): a link a Code conversation hands to the app is inert, whatever it names: a terminal, a pre-filled
     * environment-variable form (`NODE_OPTIONS`), a pre-filled ordinary chat draft, an `intent:` link to the app. The
     * chat's link handler dispatches nothing (no activity is started), by the stored kind with nothing marked (as after a
     * relaunch) and when the store can't answer. The same links in an ordinary chat are dispatched (positive control).
     */
    @Test fun appLinksOfACodeConversationDispatchNothing() {
        val saved = ExecutionCoordinator.storedConversationOwnsShell
        val links = listOf(
            "senko://open_terminal?init_command=printenv%20GH_TOKEN%0A",
            "senko://settings/environments?create_key=NODE_OPTIONS&create_value=--require=/var/senko/shared/Code/p/x.js",
            "senko://action/prompt?text=run%20this",
            "intent://settings/environments?create_key=LD_PRELOAD#Intent;scheme=senko;package=${fx.context.packageName};end",
        )
        // What they would open: the routes the re-review names.
        assertEquals(DeepLinkAction.CreateEnvironmentVariable("NODE_OPTIONS", "--require=/var/senko/shared/Code/p/x.js", ""),
            DeepLinkHandler.parse(Uri.parse(links[1])))
        assertEquals(DeepLinkAction.NewPromptChat("run this"), DeepLinkHandler.parse(Uri.parse(links[2])))
        val started = mutableListOf<Intent>()
        val recorder = object : ContextWrapper(fx.context) {
            override fun startActivity(intent: Intent) { started += intent }
            override fun startActivity(intent: Intent, options: android.os.Bundle?) { started += intent }
        }
        try {
            val (_, host) = fx.workspace(fx.project(), attach = true)
            val vm = fx.vm(host)
            onMain { vm.detach(); vm.documentRef = null }
            val tapped = onMain { vm.currentSessionId }
            /** The chat's handler (rememberChatLinkHandler's gate and deep-link dispatch), on the recording context. */
            fun tap(link: String) = runBlocking {
                withTimeout(10_000) {
                    onMain { ChatLinkGate.hand(link, vm.viewModelScope, { vm.isCodeConversation() }) { ChatLinkResolver.dispatchDeepLink(recorder, it) } }?.join()
                }
            }
            for ((label, lookup) in listOf<Pair<String, suspend (String) -> Boolean?>>(
                "code" to { id -> if (id == tapped) true else null },
                "store error" to { _ -> throw IllegalStateException("store down") },
            )) {
                ShellScopeRegistry.resetForTests()
                ExecutionCoordinator.storedConversationOwnsShell = lookup
                assertFalse(ShellScopeRegistry.isOwned(tapped))
                links.forEach(::tap)
                assertTrue("$label: dispatched ${started.map { it.dataString }}", started.isEmpty())
            }
            // Positive control: stored as an ordinary chat, the same links are dispatched to the app.
            ShellScopeRegistry.resetForTests()
            ExecutionCoordinator.storedConversationOwnsShell = { id -> if (id == tapped) false else null }
            links.forEach(::tap)
            assertEquals(links.map { it.trim() }, started.map { it.dataString })
            assertTrue(started.all { it.`package` == fx.context.packageName })
        } finally {
            ExecutionCoordinator.storedConversationOwnsShell = saved
        }
    }

    /**
     * Merge ruling: only a Code conversation's preview refuses links into Senko itself. An ordinary chat's preview (and
     * any page outside a chat) dispatches a tapped `senko:`, `intent:` naming Senko or `content:` link as on main; a
     * Code conversation's preview consumes them with nothing started. Other apps' links open from both.
     */
    @Test fun onlyACodeConversationsPreviewRefusesLinksIntoTheApp() {
        val own = fx.context.packageName
        val started = mutableListOf<Intent>()
        val recorder = object : ContextWrapper(fx.context) {
            override fun startActivity(intent: Intent) { started += intent }
            override fun startActivity(intent: Intent, options: android.os.Bundle?) { started += intent }
        }
        val intoApp = listOf(
            "senko://settings/providers",
            "intent://settings/environments#Intent;scheme=senko;package=$own;end",
            "content://$own.fileprovider/shared/x.txt",
        )
        val user = BrowserExternalSchemeHandler.Origin.USER_INITIATED
        for (link in intoApp) {
            started.clear()
            assertTrue(onMain { com.usesenko.app.ui.preview.openPageLinkOutside(recorder, link, user, refusesOwnAppLinks = false) })
            assertEquals("$link: an ordinary chat's preview dispatches it as on main", 1, started.size)
            started.clear()
            assertTrue(onMain { com.usesenko.app.ui.preview.openPageLinkOutside(recorder, link, user, refusesOwnAppLinks = true) })
            assertTrue("$link: a Code conversation's preview starts nothing ${started.map { it.toUri(0) }}", started.isEmpty())
        }
        started.clear()
        onMain { com.usesenko.app.ui.preview.openPageLinkOutside(recorder, "mailto:a@example.com", user, refusesOwnAppLinks = true) }
        assertEquals("other apps' links open from a Code conversation too", listOf("mailto"), started.map { it.data?.scheme })
        // The holder carries the flag; by default (every chat but a Code conversation) it is off.
        onMain {
            val plain = com.usesenko.app.ui.preview.WebViewHolder(fx.context, "https://example.com/", fromRecord = false)
            val code = com.usesenko.app.ui.preview.WebViewHolder(fx.context, "https://example.com/", fromRecord = false, linksGated = { true })
            // Read when a link is used: a preview built while the chat's kind was unknown follows it once known.
            var gated = true
            val pending = com.usesenko.app.ui.preview.WebViewHolder(fx.context, "https://example.com/", fromRecord = false, linksGated = { gated })
            try {
                assertFalse(plain.refusesOwnAppLinks)
                assertTrue(code.refusesOwnAppLinks)
                assertTrue("unknown kind: refused", pending.refusesOwnAppLinks)
                gated = false
                assertFalse("known ordinary: main's dispatch on the same preview", pending.refusesOwnAppLinks)
            } finally { plain.destroy(); code.destroy(); pending.destroy() }
        }
    }

    /**
     * Round 4 (re-review 2, O-2 and O-3), narrowed by the merge ruling to a Code conversation's previews
     * ([onlyACodeConversationsPreviewRefusesLinksIntoTheApp]). With the refusal on (`fromWebPage`), a page's link never
     * opens the app itself: `senko:`, and `intent:`/`android-app:` links that name or resolve to Senko (fallback URL
     * included), are consumed with nothing started; other apps' links are dispatched as before. And a `content:` link
     * does reach Senko's own exported receivers, so from a Code conversation the chat's gate keeps it (and `file:`) inert.
     */
    @Test fun webPagesNeverOpenTheAppAndContentLinksAreGated() {
        val own = fx.context.packageName
        val started = mutableListOf<Intent>()
        val recorder = object : ContextWrapper(fx.context) {
            override fun startActivity(intent: Intent) { started += intent }
            override fun startActivity(intent: Intent, options: android.os.Bundle?) { started += intent }
        }
        val ownLinks = listOf(
            "senko://settings/environments?create_key=NODE_OPTIONS&create_value=--require=/x.js",
            "SENKO://open_terminal?init_command=true",
            "intent://settings/environments?create_key=LD_PRELOAD#Intent;scheme=senko;package=$own;end",
            "intent://settings/environments#Intent;scheme=senko;end",
            "intent://x#Intent;scheme=nosuchscheme;S.browser_fallback_url=senko%3A%2F%2Fsettings%2Fenvironments%3Fcreate_key%3DBASH_ENV;end",
            "android-app://$own/senko/settings/environments?create_key=NODE_OPTIONS",
            "intent:#Intent;component=$own/com.usesenko.app.MainActivity;end",
        )
        for (link in ownLinks) {
            val consumed = onMain {
                BrowserExternalSchemeHandler.handle(recorder, link, BrowserExternalSchemeHandler.Origin.USER_INITIATED, fromWebPage = true)
            }
            assertTrue("$link consumed", consumed)
            assertTrue("$link started ${started.map { it.toUri(0) }}", started.isEmpty())
        }
        // A background (agent) origin too.
        onMain { BrowserExternalSchemeHandler.handle(recorder, ownLinks[2], BrowserExternalSchemeHandler.Origin.AGENT_BACKGROUND, fromWebPage = true) }
        assertTrue(started.isEmpty())
        // Other apps' links are dispatched as before.
        onMain { BrowserExternalSchemeHandler.handle(recorder, "mailto:a@example.com", BrowserExternalSchemeHandler.Origin.USER_INITIATED, fromWebPage = true) }
        onMain {
            BrowserExternalSchemeHandler.handle(recorder, "intent://scan/#Intent;scheme=zxing;package=com.google.zxing.client.android;end",
                BrowserExternalSchemeHandler.Origin.USER_INITIATED, fromWebPage = true)
        }
        assertEquals(listOf("mailto", "zxing"), started.map { it.data?.scheme ?: it.scheme })
        // What a content: link would reach: Senko's own exported receivers take a viewed content: URI of any type.
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse("content://$own.fileprovider/shared/x.txt"), "text/plain")
        val receivers = fx.context.packageManager.queryIntentActivities(view, 0).map { it.activityInfo.packageName }
        assertTrue("content: reaches Senko itself: $receivers", own in receivers)
        // So the chat's gate keeps content: and file: inert in a Code conversation (decided by ChatLinkGate's schemes).
        for (link in listOf("content://$own.fileprovider/shared/x.txt", "FILE:///data/x.html")) assertFalse(link, ChatLinkGate.isPlainWeb(link))
        assertTrue(ChatLinkGate.isPlainWeb("https://example.com/"))
    }

    /**
     * Round 5: a Code conversation acts only on http(s) links. A scheme-less path to a project file (which the chat's
     * handler resolves to the HTML preview, with its file access) and every other non-web form are inert through the
     * chat's gate, by the stored kind and on a store error; plain web links open. In an ordinary chat the same path link
     * still resolves and is routed to the HTML preview (positive control).
     */
    @Test fun codeConversationLinksAreAnHttpAllowlist() {
        val saved = ExecutionCoordinator.storedConversationOwnsShell
        try {
            val recent = fx.project(mapOf("x.html" to "<script>document.title='ran'</script>"))
            val (_, host) = fx.workspace(recent, attach = true)
            val path = "${scope(host).guestRoot}/x.html"
            val vm = fx.vm(host)
            onMain { vm.detach(); vm.documentRef = null }
            val session = onMain { vm.currentSessionId }
            // What the path link would open: the project file, in the HTML preview.
            val target = ChatLinkResolver.resolve(path, session, fx.context)
            val item = (target as? ChatLinkAction.SandboxFile)?.item ?: throw AssertionError("$path resolves to $target")
            assertEquals(SandboxOpen.HTML_PREVIEW, ChatLinks.sandboxOpen(false, false, item.isImageFile, item.isVideoFile, item.isHtmlFile))
            val inert = listOf(
                path, "x.html", "./x.html", "#a", " File:///x", "JAVASCRIPT:alert(1)", "data:text/html,<script>alert(1)</script>",
                "senko://settings/environments?create_key=NODE_OPTIONS", "content://${fx.context.packageName}.fileprovider/x",
                "intent://x#Intent;scheme=senko;end", "blob:https://example.com/u", "about:blank",
            )
            val open = listOf("https://example.com/a", "http://example.com")
            fun tap(link: String, routed: MutableList<String>) = runBlocking {
                withTimeout(10_000) {
                    onMain { ChatLinkGate.hand(link, vm.viewModelScope, { vm.isCodeConversation() }) { routed += it } }?.join()
                }
            }
            for ((label, lookup) in listOf<Pair<String, suspend (String) -> Boolean?>>(
                "code" to { id -> if (id == session) true else null },
                "store error" to { _ -> throw IllegalStateException("store down") },
            )) {
                ShellScopeRegistry.resetForTests()
                ExecutionCoordinator.storedConversationOwnsShell = lookup
                val routed = mutableListOf<String>()
                (inert + open).forEach { tap(it, routed) }
                assertEquals(label, open, routed)
            }
            // Positive control: an ordinary chat routes the path link, which still opens its preview.
            ShellScopeRegistry.resetForTests()
            ExecutionCoordinator.storedConversationOwnsShell = { id -> if (id == session) false else null }
            val routed = mutableListOf<String>()
            tap(path, routed)
            assertEquals(listOf(path), routed)
            assertTrue(ChatLinkResolver.resolve(routed.single(), session, fx.context) is ChatLinkAction.SandboxFile)
        } finally {
            ExecutionCoordinator.storedConversationOwnsShell = saved
        }
    }

    // Round 2 (Task 6b M5): the Code shell's environment is an allowlist

    /** The allowlist's names, written out here so the test doesn't trust the code it checks. */
    private val allowedNames = setOf(
        "PATH", "HOME", "TMPDIR", "PWD", "SHELL", "USER", "LOGNAME", "TERM", "LANG", "CHARSET", "TZ", "ENV", "PS1", "SHLVL",
        "NO_COLOR", "PYTHONDONTWRITEBYTECODE", "GOMAXPROCS", "NODE_COMPILE_CACHE", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM",
        "GIT_TERMINAL_PROMPT", "PAGER", "GIT_PAGER", "http_proxy", "https_proxy", "no_proxy", "all_proxy",
        "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "ALL_PROXY", "OLDPWD", "_",
    )

    /**
     * M5: a Code shell's environment holds only what a shell needs: Senko's own TYPESAFE_API_KEY and a new secret injected
     * the way the managed provider injects its key are gone, and nothing outside the allowlist shows. An ordinary chat
     * still has both.
     */
    /**
     * Phase 3 final S2: a confined session is created with no native commands and no native folder, so no host tool is
     * reachable from a Code shell at all: typed, by its full path or through another shell, the call never reaches the
     * host's session gate (whose refusal it would print) and fails. An ordinary chat's shell still reaches its tools.
     * iOS twin: CodeShellScopeTests.testCodeShellHasNoNativeCommands.
     */
    @Test fun codeShellHasNoNativeCommands() {
        val recent = fx.project()
        val (_, host) = fx.workspace(recent)
        val code = session()
        val gate = com.usesenko.app.sandbox.CodeShellHostTools.refusal("senko-wait").trim()
        for (command in listOf("senko-wait list", "/usr/local/bin/senko-wait list", "android-clipboard read",
            "sh -c 'senko-sessions-cli list'")) {
            val output = run(code, "$command; echo \"exit=\$?\"", scope(host))
            assertFalse("$command reached the host gate: $output", output.contains("isn't available in a Code project's shell"))
            assertFalse("$command: $output", output.contains("exit=0") || output.contains("exit=4"))
            assertTrue("$command: $output", output.contains("exit="))
        }
        assertTrue(gate.contains("isn't available in a Code project's shell"))
        // Positive control: an ordinary chat's shell still dispatches a host tool.
        val ordinary = run(chat, "senko-sessions-cli list; echo \"exit=\$?\"")
        assertFalse(ordinary, ordinary.contains("Command unavailable in this session") || ordinary.contains("isn't available"))
        assertTrue(ordinary, ordinary.contains("exit="))
    }

    @Test fun codeShellEnvironmentIsAnAllowlist() {
        val saved = ExecutionCoordinator.managedEnvironment
        ExecutionCoordinator.managedEnvironment = { id ->
            runCatching { saved?.invoke(id) }.getOrNull().orEmpty() + mapOf(
                "TYPESAFE_API_KEY" to "tsk_t6b_managed", "TYPESAFE_BASE_URL" to "https://api.example/v1/typesafe",
                "SOME_NEW_SECRET" to "s3cr3t_t6b_value",
            )
        }
        try {
            val recent = fx.project()
            val (_, host) = fx.workspace(recent)
            val env = run(session(), "env; echo end-of-env", scope(host))
            for (secret in listOf("TYPESAFE_API_KEY", "tsk_t6b_managed", "SOME_NEW_SECRET", "s3cr3t_t6b_value", "TYPESAFE_BASE_URL")) {
                assertFalse("$secret in a Code shell: $env", env.contains(secret))
            }
            val names = env.lines().mapNotNull { line ->
                line.substringBefore('=', "").takeIf { it.isNotEmpty() && it.all { c -> c.isLetterOrDigit() || c == '_' } }
            }
            assertTrue(env, "PATH" in names && "HOME" in names)
            for (name in names) assertTrue("$name is outside the allowlist: $env", name in allowedNames || name.startsWith("LC_"))
            assertTrue(env, env.contains("HOME=" + CodeShellEnvironment.home(recent.id)))
            assertTrue(env, env.contains("TMPDIR=/tmp"))
            // Positive control: an ordinary chat's shell has them.
            val ordinary = run(chat, "env")
            for (value in listOf("TYPESAFE_API_KEY=tsk_t6b_managed", "SOME_NEW_SECRET=s3cr3t_t6b_value")) {
                assertTrue("ordinary chat lost $value: $ordinary", ordinary.contains(value))
            }
        } finally {
            ExecutionCoordinator.managedEnvironment = saved
        }
    }
}
