package com.usesenko.app.code.senko

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.core.CodeChange
import com.usesenko.app.code.core.CodeRisk
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.ShellScope
import com.usesenko.app.sandbox.ShellScopeRegistry
import com.usesenko.app.sandbox.ShellUnavailableException
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.cancelStream
import com.usesenko.app.ui.chat.detach
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.wait.WaitScheduler
import com.usesenko.app.wait.WaitStore
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Code project's shell on the device (Phase 3 Task 6; iOS twin CodeShellScopeTests): it runs in the project root in a
 * fresh shell, never sees the GitHub token or the SSH agent (the chat's own shell still does), has its own HOME, asks
 * before risky commands (Deny, the timeout, Stop and the app going to the background run nothing), lets free commands
 * run, rescans after, opens the host's message before its preflight, can't schedule waits, and isn't there for a Code
 * conversation without its project or a folder the runtime can't see. Real commands in the runtime, on projects in the
 * library it mounts; the token comes in through Senko's managed environment, so the person's own variables are never
 * touched.
 */
@RunWith(AndroidJUnit4::class)
class CodeShellScopeTest {
    private val fx = CodeSenkoFixture("CodeShellScope")
    private var managed: (suspend (String) -> Map<String, String>)? = null
    private val sessions = mutableListOf<String>()

    @Before fun setUp() {
        managed = ExecutionCoordinator.managedEnvironment
        val original = managed
        // The test's secrets, as Senko's managed variables would bring them (never stored).
        ExecutionCoordinator.managedEnvironment = { id ->
            runCatching { original?.invoke(id) }.getOrNull().orEmpty() + mapOf(
                "GH_TOKEN" to "ghp_x_test_token", "GITHUB_TOKEN" to "ghp_x_test_token", "MY_ALIAS" to "ghp_x_test_token",
                "SSH_AUTH_SOCK" to "/s", "OTHER" to "1",
            )
        }
    }

    @After fun tearDown() {
        ExecutionCoordinator.managedEnvironment = managed
        for (id in sessions) {
            runCatching { WaitScheduler.cancel(fx.context, id, null) }
            ExecutionCoordinator.stopCurrentCommand(id)
        }
        fx.tearDown()
    }

    private fun session(): String = "code-shell-test-${UUID.randomUUID()}".also { sessions += it }

    private fun run(session: String, command: String, scope: ShellScope = ShellScope.Chat): String =
        runBlocking { ExecutionCoordinator.execute(session, command, 60_000, scope).output }

    private fun scope(host: CodeEditorHost) = host.shellPolicy.scope as? ShellScope.CodeProject
        ?: throw AssertionError("the runtime doesn't see ${host.project.hostRoot}")

    private fun chatSession(vm: ChatViewModel) = onMain { vm.currentSessionId }.also { sessions += it }

    /** A git-looking project with `src/a.kt`. */
    private fun gitProject() = fx.project(mapOf("src/a.kt" to "val a = 1\n", "src/b.kt" to "val b = 2\n",
        ".git/HEAD" to "ref: refs/heads/main\n", ".git/refs/heads/main" to "0123abcd\n"))

    /** Every file under `.git` with its bytes, to see that nothing touched the repository. */
    private fun gitFingerprint(root: File): Map<String, String> {
        val git = File(root, ".git")
        return git.walk().filter { it.isFile }.associate { it.relativeTo(git).path to it.readText() }
    }

    // Environment

    /** Review Focus 1: no GitHub token (by name or by value) and no SSH agent in a Code shell; the chat's shell keeps them. */
    @Test fun codeShellHidesGitHubToken() {
        val recent = fx.project()
        val (_, host) = fx.workspace(recent, attach = true)
        val scope = scope(host)
        assertEquals(ShellScope.CodeProject(host.agentTools.shellRoot!!, CodeShellEnvironment.home(recent.id)), scope)
        val id = session()
        val env = run(id, "env", scope)
        val printed = run(id, "printenv GH_TOKEN; printenv GITHUB_TOKEN; echo end", scope)
        val proc = run(id, "cat /proc/self/environ | tr '\\0' '\\n'", scope)
        for (output in listOf(env, printed, proc)) {
            assertFalse(output, output.contains("ghp_x"))
            assertFalse(output, output.contains("SSH_AUTH_SOCK"))
        }
        // Task 6b round 2 (M5): the Code shell's environment is an allowlist, so no other variable comes through either.
        assertFalse(env, env.contains("OTHER=1"))
        assertTrue(env, env.contains("PATH="))
        assertTrue(env, env.contains("HOME=" + CodeShellEnvironment.home(recent.id)))
        assertFalse(proc, proc.contains("OTHER=1"))

        // Positive control: an ordinary chat's own shell is as before.
        val chat = run(session(), "env")
        assertTrue("the chat's own shell sees the token: $chat", chat.contains("GH_TOKEN=ghp_x_test_token"))

        // The same through the shell tool.
        val vm = fx.vm(host)
        fx.send(host, "shell_execute", args("command" to "env"))
        val tool = fx.awaitResult(vm)
        assertFalse(tool, tool.contains("ghp_x"))
        assertFalse(tool, tool.contains("OTHER=1"))
        assertTrue(tool, tool.contains("HOME=" + CodeShellEnvironment.home(recent.id)))
    }

    /**
     * Phase 4 Task 10: a Code shell's `git push` has no credentials: no GH_TOKEN, GITHUB_TOKEN or SSH_AUTH_SOCK in its
     * environment, GIT_TERMINAL_PROMPT=0 (no prompt can hang), /root and /var/senko unreadable, and the classifier calls
     * `git push` a push (it asks). The runtime image has no git program, so the push itself can't be tried (exit 127).
     */
    @Test fun testShellPushHasNoCredentials() {
        val recent = fx.project()
        val (_, host) = fx.workspace(recent)
        val scope = scope(host)
        val id = session()
        val out = run(id, "env; echo ==; git push origin HEAD; echo exit=$?; ls /root; echo root=$?; ls /var/senko/workspace; echo senko=$?", scope)
        val env = out.substringBefore("==")
        for (name in listOf("GH_TOKEN", "GITHUB_TOKEN", "SSH_AUTH_SOCK")) assertFalse(out, env.contains("$name="))
        assertFalse(out, out.contains("ghp_x"))
        assertTrue(out, env.contains("GIT_TERMINAL_PROMPT=0"))
        assertTrue("no git in the image: $out", out.contains("exit=127"))
        assertFalse("/root is unreadable: $out", out.contains("root=0"))
        assertFalse("/var/senko is unreadable: $out", out.contains("senko=0"))
        val action = runBlocking { CodeTrust.action("git push origin HEAD", host.session!!) }
        assertEquals(CodeTrust.ShellAction.Ask(listOf(com.usesenko.app.code.core.CodeRisk.PUSH)), action)
    }

    /**
     * A chat session whose persistent shell had the token (and a variable exported in it), then used by a Code project:
     * its commands run in a fresh shell without either, and the chat's shell is refused to it from then on.
     */
    @Test fun persistentShellUnsetsTokenSetBeforeOpen() {
        val recent = fx.project()
        val (_, host) = fx.workspace(recent)
        val id = session()
        assertTrue(run(id, "export LEFT_BEHIND=ghp_x_exported; printenv GH_TOKEN").contains("ghp_x_test_token"))
        val after = run(id, "printenv GH_TOKEN; echo \"left=\$LEFT_BEHIND\"", scope(host))
        assertFalse(after, after.contains("ghp_x"))
        assertTrue(after, after.contains("left="))
        assertTrue(ShellScopeRegistry.isOwned(id))
        try {
            run(id, "printenv GH_TOKEN")
            fail("a session a Code project used never gets the chat's shell again")
        } catch (_: ShellUnavailableException) {
        }
    }

    @Test fun codeShellStartsInProjectRoot() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val vm = fx.vm(host)
        fx.send(host, "shell_execute", args("command" to "pwd"))
        val output = fx.awaitResult(vm)
        assertEquals(output, host.agentTools.shellRoot, output.trim().lines().first())
    }

    /** I3: the Code shell has its own empty HOME and no global git config, so credentials in the chat's HOME don't show. */
    @Test fun codeShellHasItsOwnHome() {
        val chat = session()
        val files = listOf("/root/.git-credentials", "/root/.config/gh/hosts.yml", "/root/.gitconfig")
        for (file in files) run(chat, "[ -e '$file' ] && mv '$file' '$file.t6bak'; true")
        try {
            run(chat, """
                printf 'https://me:ghp_x_home@github.com\n' > /root/.git-credentials
                mkdir -p /root/.config/gh && printf 'github.com:\n    oauth_token: ghp_x_home\n' > /root/.config/gh/hosts.yml
                printf '[credential]\n\thelper = store\n' > /root/.gitconfig
            """.trimIndent())
            assertTrue(run(chat, "cat ~/.git-credentials").contains("ghp_x_home"))
            val recent = fx.project()
            val (_, host) = fx.workspace(recent)
            val home = CodeShellEnvironment.home(recent.id)
            val output = run(session(), """
                echo "home=${'$'}HOME"; [ -d "${'$'}HOME" ] && echo home-exists
                cat ~/.git-credentials; cat ~/.config/gh/hosts.yml
                git config --global --list
            """.trimIndent(), scope(host))
            assertFalse(output, output.contains("ghp_x"))
            assertTrue(output, output.contains("home=$home"))
            assertTrue(output, output.contains("home-exists"))
        } finally {
            for (file in files) run(chat, "rm -f '$file'; [ -e '$file.t6bak' ] && mv '$file.t6bak' '$file'; true")
        }
    }

    // Approvals

    private enum class Answer { DENY, TIMEOUT, STOP, BACKGROUND }

    /**
     * Review Focus 5: Deny, the 10-minute timeout, Stop and the app going to the background each leave every file as it
     * was, run nothing (each command also writes a marker file, which never appears) and answer `authorization_denied`.
     */
    @Test fun deniedApprovalRunsNothing() {
        val recent = gitProject()
        val root = fx.root(recent)
        val git = gitFingerprint(root)
        val a = File(root, "src/a.kt")
        var number = 0
        val asked = ArrayList<CodeApprovalRequest.Kind>()
        val clock = HandClock()
        val (_, host) = fx.workspace(recent, clock = clock, attach = true)
        val vm = fx.vm(host)
        for (answer in Answer.entries) {
            for ((name, call, expected) in listOf(
                Triple("shell_execute", "rm src/a.kt; touch ran-$number", CodeRisk.DELETE_FILES),
                Triple("shell_execute", "git commit -m x; touch ran-$number", CodeRisk.COMMIT),
                Triple("shell_execute", "apk add vim; touch ran-$number", CodeRisk.INSTALL_PACKAGES),
                Triple("file_delete", "src/a.kt", null),
            )) {
                number += 1
                val marker = File(root, "ran-${number - 1}")
                val callArgs = if (name == "file_delete") args("path" to call) else args("command" to call)
                val sleeps = clock.asked.size
                onMain { vm.agentHistory.clear() }
                fx.send(host, name, callArgs, closing = answer == Answer.DENY || answer == Answer.TIMEOUT)
                val shown = waitFor(60_000) { onMain { host.agentTools.broker.current.value } }
                    ?: throw AssertionError("$answer $call: nothing asked")
                assertEquals(call, shown.detail)
                asked += shown.kind
                if (expected != null) assertTrue("$answer $call: ${shown.kind}", (shown.kind as CodeApprovalRequest.Kind.Shell).risks.contains(expected))
                when (answer) {
                    Answer.DENY -> onMain { host.agentTools.broker.answer(shown.toolUseId, allow = false) }
                    Answer.TIMEOUT -> {
                        waitFor { true.takeIf { clock.asked.size > sleeps } } ?: throw AssertionError("no timeout started")
                        assertEquals(CodeApprovalBroker.TIMEOUT_MILLIS, clock.asked.last())
                        Thread.sleep(200)
                        assertEquals("not before 10 minutes", shown, onMain { host.agentTools.broker.current.value })
                        clock.elapse()
                    }
                    Answer.STOP -> onMain { vm.cancelStream() }
                    Answer.BACKGROUND -> fx.background()
                }
                waitFor(30_000) { true.takeIf { onMain { host.agentTools.broker.current.value == null && !vm.isStreaming.value } } }
                    ?: throw AssertionError("$answer $call: still waiting")
                if (answer == Answer.DENY || answer == Answer.TIMEOUT) {
                    val result = fx.awaitResult(vm)
                    assertTrue("$answer $call: $result", result.startsWith("authorization_denied"))
                }
                Thread.sleep(500)
                assertFalse("$answer $call ran", marker.exists())
                assertTrue("$answer $call", a.exists())
                assertEquals("$answer $call", git, gitFingerprint(root))
                if (answer == Answer.BACKGROUND) {
                    // The background let the chat go; the next call needs it attached again.
                    onMain { fx.lifecycle.registry.currentState = androidx.lifecycle.Lifecycle.State.RESUMED }
                    runBlocking(kotlinx.coroutines.Dispatchers.Main) { host.attach() }
                    waitFor(20_000) { onMain { host.chat.vm.value?.editorHost } }
                }
            }
        }
        assertEquals(16, asked.size)
        assertEquals(4, asked.count { it == CodeApprovalRequest.Kind.DeleteFile("src/a.kt") })
    }

    @Test fun allowedApprovalRunsOnce() {
        val recent = gitProject()
        val (_, host) = fx.workspace(recent, attach = true)
        val vm = fx.vm(host)
        fx.send(host, "shell_execute", args("command" to "rm src/a.kt"))
        val shown = waitFor(60_000) { onMain { host.agentTools.broker.current.value } } ?: throw AssertionError("nothing asked")
        onMain { host.agentTools.broker.answer(shown.toolUseId, allow = true) }
        fx.awaitResult(vm)
        assertFalse(File(fx.root(recent), "src/a.kt").exists())
        onMain { vm.agentHistory.clear() }
        fx.send(host, "shell_execute", args("command" to "rm src/b.kt"))
        val again = waitFor(60_000) { onMain { host.agentTools.broker.current.value } } ?: throw AssertionError("no grant is remembered, so it asks")
        onMain { host.agentTools.broker.answer(again.toolUseId, allow = false) }
        fx.awaitResult(vm)
        assertTrue(File(fx.root(recent), "src/b.kt").exists())
    }

    @Test fun freeCommandsDontAsk() {
        val recent = fx.project(mapOf("package.json" to "{}\n"))
        val (_, host) = fx.workspace(recent, attach = true)
        val vm = fx.vm(host)
        for ((index, command) in listOf("ls > listed-0.txt", "cat package.json > listed-1.txt", "echo hi > listed-2.txt").withIndex()) {
            onMain { vm.agentHistory.clear() }
            fx.send(host, "shell_execute", args("command" to command))
            fx.awaitResult(vm)
            assertTrue("$command ran", File(fx.root(recent), "listed-$index.txt").exists())
        }
        assertTrue("${host.agentTools.broker.askedForTests}", host.agentTools.broker.askedForTests.isEmpty())
    }

    @Test fun shellChangesTriggerRescan() {
        val recent = fx.project(mapOf("README.md" to "before\n"))
        val (model, host) = fx.workspace(recent, open = listOf("README.md"), attach = true)
        val vm = fx.vm(host)
        fx.send(host, "shell_execute", args("command" to "echo x > new.txt && echo after > README.md"))
        fx.awaitResult(vm)
        assertTrue(host.agentTools.broker.askedForTests.isEmpty())
        val changes = waitFor { host.agentTools.lastRescan.takeIf { it.isNotEmpty() } }.orEmpty()
        assertTrue("$changes", changes.contains(CodeChange(CodeChange.Kind.CREATED, "new.txt")))
        val tab = onMain { model.tabs.first { it.path == "README.md" } }
        assertEquals("the clean tab reloaded", "after", onMain { host.session!!.wholeText(tab.buffer) }.trim())
        assertFalse(tab.dirty)
    }

    @Test fun shellPolicyOpensTheMessage() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val vm = fx.vm(host)
        fx.send(host, "shell_execute", args("command" to "ls"))
        fx.awaitResult(vm)
        waitFor { host.outcomesForTests.firstOrNull() }
        assertEquals("beginMessage came before the preflight", listOf(1), host.agentTools.preflightBeginsForTests)
        assertEquals(1, host.beginsForTests)
        assertEquals(listOf(com.usesenko.app.ui.editor.host.EditorMessageOutcome.COMPLETED), host.outcomesForTests)
    }

    // Conversations that own their shell

    /** A Code shell can't schedule a wait (its check would run, or the chat resume, outside it); an ordinary chat can. */
    @Test fun codeShellCantScheduleWaits() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val vm = fx.vm(host)
        for (command in listOf("senko-wait watch --every 5m --for 1h --until 'printenv GH_TOKEN' --note x", "senko-wait in 30m --note continue")) {
            onMain { vm.agentHistory.clear() }
            fx.send(host, "shell_execute", args("command" to command))
            waitFor(60_000) { onMain { host.agentTools.broker.current.value } ?: fx.result(vm) }
            onMain { host.agentTools.broker.current.value?.let { host.agentTools.broker.answer(it.toolUseId, allow = true) } }
            val output = fx.awaitResult(vm)
            assertTrue("$command: $output", output.contains("unavailable"))
            assertFalse(output.contains("ghp_x"))
        }
        // The session the shell ran in (the stored one, once the first message made the row).
        val id = chatSession(vm)
        assertTrue("nothing was scheduled", WaitStore.get(fx.context).forSession(id).isEmpty())
        try {
            run(id, "echo chat")
            fail("a Code conversation's session never runs in the chat's shell")
        } catch (_: ShellUnavailableException) {
        }
        // Positive control: an ordinary chat schedules its watch as before.
        val chat = session()
        val scheduled = run(chat, "senko-wait watch --every 5m --for 1h --until true --note control")
        assertEquals(scheduled, 1, WaitStore.get(fx.context).forSession(chat).size)
    }

    /** A Code conversation with no host (project closed, a background resume) has no shell at all, whichever path asks. */
    @Test fun codeConversationWithoutAHostHasNoShell() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val vm = fx.vm(host)
        // The project goes away from under the chat (a draft chat closed by its panel is released, so detach it alone).
        onMain { vm.detach() }
        assertNull(onMain { vm.editorHost })
        assertEquals("code", onMain { vm.documentRef?.kind })
        fx.send(host, "shell_execute", args("command" to "printenv GH_TOKEN; touch /var/senko/workspace/no-host-ran"))
        val output = fx.awaitResult(vm)
        assertTrue(output, output.startsWith("shell_unavailable"))
        assertFalse(output.contains("ghp_x"))
        val id = chatSession(vm)
        assertFalse(File(fx.context.filesDir, "senko-sessions/$id/workspace/no-host-ran").exists())
        // Any other caller of the coordinator for this session: refused too.
        try {
            run(id, "printenv GH_TOKEN")
            fail("the coordinator refuses the chat's shell for it too")
        } catch (_: ShellUnavailableException) {
        }
        // A wait check kept from before for this session doesn't run either.
        assertTrue(runBlocking { ExecutionCoordinator.ownsShell(id) })
    }

    /** By its stored kind alone (after a relaunch nothing is marked): the coordinator looks the session up. */
    @Test fun storedCodeConversationOwnsItsShell() {
        val (_, host) = fx.workspace(fx.project(), attach = true)
        val vm = fx.vm(host)
        // The chat row exists once a message is sent.
        fx.send(host, "file_search", args("pattern" to "nothing"))
        fx.awaitResult(vm)
        val id = chatSession(vm)
        waitFor(10_000) { runBlocking { (fx.context.applicationContext as com.usesenko.app.SenkoApp).chatRepositoryOrNull?.getSession(id) } }
            ?: throw AssertionError("no stored row")
        assertFalse("nothing marked it yet", ShellScopeRegistry.isOwned(id))
        // Red control: without the stored-kind lookup nothing would know (an unstored draft looks the same).
        val hook = ExecutionCoordinator.storedConversationOwnsShell
        ExecutionCoordinator.storedConversationOwnsShell = null
        try {
            assertFalse(runBlocking { ExecutionCoordinator.ownsShell(id) })
        } finally {
            ExecutionCoordinator.storedConversationOwnsShell = hook
        }
        assertTrue(runBlocking { ExecutionCoordinator.ownsShell(id) })
        assertTrue(ShellScopeRegistry.isOwned(id))
        assertEquals(DocumentRef("code", host.project.id.raw, host.project.title), onMain { vm.documentRef })
    }

    /** A folder the runtime can't see has no shell (a clear answer, nothing runs); the file tools still work. */
    @Test fun folderOutsideTheRuntimeHasNoShell() {
        val recent = fx.project(mapOf("a.txt" to "a\n"))
        val (_, host) = fx.workspace(recent, attach = true, project = { it.copy(guestRoot = null) })
        assertNull(host.agentTools.shellRoot)
        assertNull(host.shellPolicy.scope)
        val vm = fx.vm(host)
        fx.send(host, "shell_execute", args("command" to "touch made.txt"))
        val output = fx.awaitResult(vm)
        assertTrue(output, output.startsWith("shell_unavailable"))
        assertFalse(File(fx.root(recent), "made.txt").exists())
        assertTrue(fx.call(host, "file_read", args("path" to "a.txt")).success)
        assertTrue(host.promptSection.contains("shell_execute isn't available for this project"))
    }

    // Fix round 1

    /**
     * C1: a Code shell calls no host tool (senko-scheduled, senko-sessions-cli, senko-wait, …): typed, from a script, or
     * through npm test when the runtime has npm. Nothing is scheduled, sent or read. An ordinary chat is unchanged.
     */
    @Test fun hostToolsAreRefusedInACodeShell() {
        val app = fx.context.applicationContext as com.usesenko.app.SenkoApp
        val chats = app.chatRepositoryOrNull!!
        // An ordinary chat with a message only it should be able to read.
        val secret = "secret-${UUID.randomUUID().toString().take(8)}"
        val tasks = com.usesenko.app.scheduled.ScheduledTaskManager(fx.context)
        val existing = tasks.list().map { it.id }.toSet()
        val ordinary = runBlocking {
            chats.createSession("test-model", title = "Ordinary").also {
                chats.appendMessage(it.id, "user", org.json.JSONArray().put(org.json.JSONObject().put("type", "text").put("value", secret)).toString())
            }
        }
        try {
            val recent = fx.project()
            val (_, host) = fx.workspace(recent)
            val scope = scope(host)
            val id = session()
            val before = tasks.list().size
            val others = (com.usesenko.app.sandbox.NativeOffloadServer.registeredHandlers -
                setOf("senko-scheduled", "senko-sessions-cli", "senko-wait")).toList()
            val random = others.random()
            val commands = listOf(
                "senko-scheduled create --time 09:00 --label t6 --target new --prompt 'printenv GH_TOKEN'",
                "senko-scheduled run --id nothing",
                "senko-sessions-cli messages --id ${ordinary.id}",
                "senko-sessions-cli send --id ${ordinary.id} --text hi",
                "senko-sessions-cli list",
                "senko-wait in 30m --note x",
                "$random --help",
            )
            for (command in commands) {
                val output = run(id, "$command; echo \"exit=\$?\"", scope)
                // Final S2: a Code shell has no native commands, so the call fails in the runtime (its stub's
                // "Command unavailable in this session") before any host gate.
                assertTrue("$command: $output", output.contains("unavailable"))
                assertTrue("$command: $output", output.contains("exit=") && !output.contains("exit=0"))
                assertFalse("$command: $output", output.contains(secret))
            }
            // The same from a script file and through the shell, and through npm test when there is npm.
            File(fx.root(recent), "launder.sh").writeText(commands.joinToString("\n") + "\n")
            for (how in listOf("sh launder.sh", "sh -c 'senko-sessions-cli messages --id ${ordinary.id}'")) {
                val output = run(id, how, scope)
                assertTrue("$how: $output", output.contains("unavailable"))
                assertFalse("$how: $output", output.contains(secret))
            }
            if (run(id, "command -v npm || echo no-npm", scope).contains("no-npm").not()) {
                File(fx.root(recent), "package.json").writeText("{\"scripts\":{\"test\":\"sh launder.sh\"}}\n")
                val output = run(id, "npm test", scope)
                assertTrue("npm test: $output", output.contains("unavailable"))
                assertFalse(output.contains(secret))
            }
            assertEquals("nothing was scheduled", before, tasks.list().size)
            assertTrue("no wait", com.usesenko.app.wait.WaitStore.get(fx.context).forSession(id).isEmpty())
            // Positive control: an ordinary chat's shell reads its sessions as before.
            val control = run(session(), "senko-sessions-cli messages --id ${ordinary.id}")
            assertTrue(control, control.contains(secret))
        } finally {
            runBlocking { chats.deleteSession(ordinary.id) }
            // Anything a failing run did schedule goes.
            tasks.list().filter { it.id !in existing }.forEach { tasks.delete(it.id) }
        }
    }

    /** C1: a Code conversation without its host can't write files with the chat's own tools (the .git/hooks door). */
    @Test fun hostlessCodeConversationWritesNothing() {
        val recent = fx.project(mapOf(".git/HEAD" to "ref: refs/heads/main\n", "a.txt" to "a\n"))
        val (_, host) = fx.workspace(recent, attach = true)
        val vm = fx.vm(host)
        onMain { vm.detach() }
        val hook = "${host.project.guestRoot}/.git/hooks/pre-commit"
        fx.send(host, "file_write", args("path" to hook, "content" to "printenv GH_TOKEN > /var/senko/shared/leak"))
        val write = fx.awaitResult(vm)
        assertTrue(write, write.startsWith("unavailable"))
        onMain { vm.agentHistory.clear() }
        fx.send(host, "file_edit", args("path" to "${host.project.guestRoot}/a.txt", "old_string" to "a", "new_string" to "b"))
        val edit = fx.awaitResult(vm)
        assertTrue(edit, edit.startsWith("unavailable"))
        assertFalse(File(fx.root(recent), ".git/hooks/pre-commit").exists())
        assertEquals("a\n", fx.text(recent, "a.txt"))
    }
}
