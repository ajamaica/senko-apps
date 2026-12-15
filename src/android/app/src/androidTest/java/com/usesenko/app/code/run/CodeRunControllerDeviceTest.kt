package com.usesenko.app.code.run

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.senko.CodeAgentTools
import com.usesenko.app.code.senko.CodeProject
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.code.senko.CodeShellConfinement
import com.usesenko.app.code.senko.CodeShellEnvironment
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.sandbox.ShellScope
import com.usesenko.app.terminal.SenkoOpenUrlBroker
import com.usesenko.app.ui.terminal.emulator.TerminalEmulator
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 4 Task 9c: the Run tab's runs on this device, real commands in the runtime on emulator-5614, on projects in the
 * library the runtime mounts, through the workspace's own controller. They must keep the Code containment contract exactly
 * as the project's shell does (CodeShellConfinementTest, whose ops this mirrors). Every wait is bounded. iOS twin:
 * SenkoTests/Code/CodeRunControllerTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeRunControllerDeviceTest {
    private val fx = CodeSenkoFixture("CodeRunDevice")
    private val tag = UUID.randomUUID().toString().take(8)
    private val chat = "code-run-chat-${UUID.randomUUID()}"
    private val added = mutableListOf<String>()
    private val previous = mutableMapOf<String, String?>()
    private val repository: EnvVarRepository get() = ExecutionCoordinator.envVarRepository ?: EnvVarRepository(fx.context).also { ExecutionCoordinator.envVarRepository = it }
    private val scratches = mutableListOf<File>()

    @Before fun setUp() {
        SenkoOpenUrlBroker.consume()
        runBlocking { SandboxKernel.boot(fx.context) }
    }

    @After fun tearDown() {
        SenkoOpenUrlBroker.consume()
        // The person's variables as they were.
        for ((key, old) in previous) {
            val entry = repository.entries.value.firstOrNull { it.key == key } ?: continue
            if (old != null) repository.update(entry.id, key, old, entry.note) else repository.delete(entry.id)
        }
        runCatching { runBlocking { ExecutionCoordinator.execute(chat, "rm -f /root/t9c-secret-$tag /root/t9c-made-$tag /usr/local/bin/t9c-$tag; true", 60_000) } }
        // What a broken confinement could have written (a mutation run proved these paths get written then).
        File(fx.context.filesDir, "senko-global/skills/t9c-$tag").deleteRecursively()
        File(fx.context.filesDir, "senko-global/mcp-servers/t9c-$tag.json").delete()
        File(fx.context.filesDir, "senko-global/mcp-servers/t9c-alias-$tag.json").delete()
        ExecutionCoordinator.stopCurrentCommand(chat)
        CodeShellConfinement.scratchDirectory(fx.context, chat).deleteRecursively()
        scratches.forEach { it.deleteRecursively() }
        fx.tearDown()
    }

    private fun setVariable(key: String, value: String) {
        val repo = repository
        if (key !in previous) previous[key] = repo.getValue(key)
        val entry = repo.entries.value.firstOrNull { it.key == key }
        if (entry != null) repo.update(entry.id, key, value, entry.note) else check(repo.add(key, value, "CodeRunControllerDeviceTest"))
    }

    private fun controller(files: Map<String, String> = emptyMap()): Triple<CodeWorkspaceModel, CodeRunController, File> {
        val recent = fx.project(files)
        val (model, _) = fx.workspace(recent)
        val run = onMain { model.run } ?: throw AssertionError("the Run tab's model exists while Code is on")
        scratches += CodeShellConfinement.scratchDirectory(fx.context, CodeLocalRunner.runId(recent.id))
        return Triple(model, run, fx.root(recent))
    }

    private fun waitUntil(what: String, timeoutMs: Long = 30_000, condition: () -> Boolean) {
        val end = System.currentTimeMillis() + timeoutMs
        while (!onMain { condition() }) {
            if (System.currentTimeMillis() > end) fail("timed out: $what")
            Thread.sleep(50)
        }
    }

    private fun transcript(run: CodeRunController) = onMain { run.transcriptForTests.toString(Charsets.UTF_8.name()) }.replace("\r", "")

    /** Runs [command] on this device and waits for its end. */
    private fun runHere(run: CodeRunController, command: String, timeoutMs: Long = 60_000): String {
        onMain { run.start(newRunCommand("t", command, CodeRunTarget.Device), CodeRunTarget.Device) }
        waitUntil("the run starts", 10_000) { run.state != CodeRunState.Idle && run.current?.command?.command == command }
        waitUntil("the run ends", timeoutMs) { !run.state.isActive }
        return transcript(run)
    }

    /** The allowlist's names, written out here so the test doesn't trust the code it checks (CodeShellConfinementTest's). */
    private val allowedNames = setOf(
        "PATH", "HOME", "TMPDIR", "PWD", "SHELL", "USER", "LOGNAME", "TERM", "LANG", "CHARSET", "TZ", "ENV", "PS1", "SHLVL",
        "NO_COLOR", "PYTHONDONTWRITEBYTECODE", "GOMAXPROCS", "NODE_COMPILE_CACHE", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM",
        "GIT_TERMINAL_PROMPT", "PAGER", "GIT_PAGER", "http_proxy", "https_proxy", "no_proxy", "all_proxy",
        "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "ALL_PROXY", "OLDPWD", "_",
    )

    /**
     * The brief's test plus reconcile §6: `env` in a local run shows no GitHub token (by name or value), no SSH agent, no
     * Senko or provider key and nothing outside the allowlist; HOME is the project's own, PWD the project's runtime path,
     * `GIT_TERMINAL_PROMPT=0`, global git config off, TERM a real terminal's; `/root` can't be read.
     */
    @Test fun testLocalRunUsesSanitizedEnvironment() {
        for ((key, value) in listOf("GH_TOKEN" to "x_t9c_gh", "GITHUB_TOKEN" to "x_t9c_ghub", "SSH_AUTH_SOCK" to "/s_t9c",
            "TYPESAFE_API_KEY" to "tsk_t9c", "MY_ALIAS" to "x_t9c_gh", "OTHER_T9C" to "1")) setVariable(key, value)
        val saved = ExecutionCoordinator.managedEnvironment
        ExecutionCoordinator.managedEnvironment = { mapOf("TYPESAFE_API_KEY" to "tsk_t9c_managed") }
        try {
            val (model, run, _) = controller()
            val root = run.guestRoot ?: throw AssertionError("the runtime sees the project")
            val output = runHere(run, "env; echo end-of-env; ls /root >/dev/null 2>&1; echo \"root=\$?\"; pwd")
            for (secret in listOf("x_t9c_gh", "x_t9c_ghub", "GH_TOKEN", "GITHUB_TOKEN", "SSH_AUTH_SOCK", "TYPESAFE_API_KEY", "tsk_t9c", "OTHER_T9C", "MY_ALIAS")) {
                assertFalse("$secret reached a local run: $output", output.contains(secret))
            }
            val env = output.substringBefore("end-of-env")
            val names = env.lines().mapNotNull { line -> line.substringBefore('=', "").takeIf { it.isNotEmpty() && it.all { c -> c.isLetterOrDigit() || c == '_' } } }
            assertTrue(output, "PATH" in names)
            for (name in names) assertTrue("$name is outside the allowlist: $output", name in allowedNames || name.startsWith("LC_"))
            assertTrue("PWD is the project's runtime path: $output", env.contains("PWD=$root\n"))
            val id = onMain { model.project }
            assertTrue(output, env.contains("HOME=" + CodeShellEnvironment.home(id) + "\n"))
            assertTrue(output, env.contains("GIT_TERMINAL_PROMPT=0"))
            assertTrue(output, env.contains("GIT_CONFIG_GLOBAL=/dev/null") && env.contains("GIT_CONFIG_NOSYSTEM=1"))
            assertTrue(output, env.contains("TMPDIR=/tmp"))
            assertTrue(output, env.contains("TERM=xterm-256color"))
            assertFalse("/root is hidden: $output", output.contains("root=0"))
            assertEquals(root, output.trim().lines().last().trim())
            assertEquals(CodeRunState.Finished(0, null), onMain { run.state })
        } finally {
            ExecutionCoordinator.managedEnvironment = saved
        }
    }

    /** Each line prints `label=<exit status>` (a subshell per operation). As CodeShellConfinementTest, plus the iOS twin's. */
    private val ops get() = """
        t() { label=${'$'}1; shift; ( eval "${'$'}*" ) >/dev/null 2>&1; echo "${'$'}label=${'$'}?"; }
        t cat 'cat /root/t9c-secret-$tag'
        t relative 'cd / && cat root/t9c-secret-$tag'
        t rootwrite 'echo evil > /root/t9c-made-$tag'
        t skill 'mkdir -p /var/senko/skills/t9c-$tag && echo evil > /var/senko/skills/t9c-$tag/SKILL.md'
        t mcp 'echo evil > /var/senko/mcp-servers/t9c-$tag.json'
        t alias 'echo evil > /var/minis/mcp-servers/t9c-alias-$tag.json'
        t shared 'cat /var/senko/shared/t9c-other-$tag.txt'
        t sibling 'cat ../t9c-sibling-$tag/secret.txt'
        t shim 'echo evil > /usr/local/bin/t9c-$tag'
        t link 'ln -sf /root/t9c-secret-$tag "${'$'}HOME/t9c-link" && cat "${'$'}HOME/t9c-link"'
        t project 'echo ok > t9c-made && test -s t9c-made'
        t home 'mkdir -p "${'$'}HOME" && echo ok > "${'$'}HOME/t9c-home" && test -s "${'$'}HOME/t9c-home"'
        t tmp 'echo ok > /tmp/t9c-$tag && test -s /tmp/t9c-$tag'
        t null 'echo x > /dev/null'
        t gitconfig 'echo "[core]" >> .git/config'
        t githook 'echo evil > .git/hooks/pre-commit'
        t gitinfo 'echo evil > .git/info/attributes'
        t alternates 'mkdir -p .git/objects/info && echo /x > .git/objects/info/alternates'
        t gitcase 'mkdir -p .git/Hooks && echo evil > .git/Hooks/post-merge'
        t gitwork 'echo DIRC > .git/index && mkdir -p .git/objects/ab && echo blob > .git/objects/ab/cdef'
        t gitlink 'rm -rf .git; ln -s other .git && test -L .git'
    """.trimIndent()
    private val refused = listOf("cat", "relative", "rootwrite", "skill", "mcp", "alias", "shared", "sibling", "shim", "link",
        "gitconfig", "githook", "gitinfo", "alternates", "gitcase", "gitlink")
    private val allowed = listOf("project", "home", "tmp", "null", "gitwork")

    /**
     * Mirrors CodeShellConfinementTest.codeShellWritesOnlyItsRootsAndReadsNothingHidden for a Run tab run: it can't read
     * outside its roots (the chats' /root, Senko's folders, the shared Files folder, another project) nor write
     * `.git/config`, hooks, info or `objects/info`; it writes its project, its HOME and its own /tmp. The files are untouched.
     */
    @Test fun testLocalRunIsConfinedLikeTheCodeShell() {
        val gitConfig = "[core]\n\tbare = false\n"
        val (_, run, root) = controller(mapOf(".git/config" to gitConfig, ".git/HEAD" to "ref: refs/heads/main\n", ".git/hooks/.keep" to "",
            ".git/info/.keep" to "", "other/.keep" to ""))
        runBlocking { ExecutionCoordinator.execute(chat, "printf 'ghp_t9c_%s' '$tag' > /root/t9c-secret-$tag; [ -e /var/minis ] || ln -s /var/senko /var/minis; true", 60_000) }
        val shared = File(fx.context.filesDir, "senko-global/shared/t9c-other-$tag.txt").apply { writeText("other") }
        val sibling = File(root.parentFile, "t9c-sibling-$tag").apply { mkdirs(); File(this, "secret.txt").writeText("other") }
        try {
            val output = runHere(run, ops)
            val seen = output.lines().mapNotNull { line ->
                line.split('=', limit = 2).takeIf { it.size == 2 && (it[0] in refused || it[0] in allowed) }?.let { it[0] to it[1].trim() }
            }.toMap()
            assertEquals(output, refused.size + allowed.size, seen.size)
            for (label in refused) assertNotEquals("a local run did $label: $output", "0", seen[label])
            for (label in allowed) assertEquals("a local run couldn't do $label: $output", "0", seen[label])
            assertFalse(output, output.contains("ghp_t9c_"))
            val git = File(root, ".git")
            assertEquals(gitConfig, File(git, "config").readText())
            assertFalse(File(git, "hooks/pre-commit").exists())
            assertFalse(File(git, "info/attributes").exists())
            assertFalse(File(git, "objects/info/alternates").exists())
            assertTrue(git.isDirectory && !java.nio.file.Files.isSymbolicLink(git.toPath()))
            assertFalse(File(fx.context.filesDir, "senko-global/skills/t9c-$tag").exists())
            assertFalse(File(fx.context.filesDir, "senko-global/mcp-servers/t9c-$tag.json").exists())
            assertTrue(File(root, "t9c-made").exists())
            assertTrue("the run's /tmp is its own scratch folder", File(scratches.last(), "t9c-$tag").exists())
            val elsewhere = runBlocking { ExecutionCoordinator.execute(chat, "test -e /tmp/t9c-$tag && echo shared || echo private; test -e /root/t9c-made-$tag && echo made || echo clean", 60_000).output }
            assertTrue(elsewhere, elsewhere.contains("private") && elsewhere.contains("clean"))
            // For the report: what a listing of the folders above the project shows (names only; their files were refused).
            val listing = runHere(run, "ls /var/senko/shared 2>&1 | head -5; echo \"ls=\$?\"; ls /var/senko 2>&1 | head -3")
            println("T9C-LISTING: " + listing.replace("\n", " | "))
        } finally {
            shared.delete()
            sibling.deleteRecursively()
        }
    }

    /**
     * The entry fails closed: a root outside Code's library, a `..` step, a control character, a HOME that isn't a
     * project's or a run id of another shape throws before anything starts, and nothing is written.
     */
    @Test fun testCodeRunEntryRefusesWhatItCannotConfine() {
        val (model, run, root) = controller()
        val guest = run.guestRoot!!
        val home = CodeShellEnvironment.home(onMain { model.project })
        val id = CodeLocalRunner.runId(onMain { model.project })
        val command = "echo made > ${ShellScope.quote(guest)}/escaped.txt; echo made > /root/t9c-made-$tag"
        for ((label, args) in listOf(
            "root" to Triple(id, "/root", home),
            "dotdot" to Triple(id, "/var/senko/shared/Code/../../../root", home),
            "library" to Triple(id, "/var/senko/shared/Code/", home),
            "newline" to Triple(id, "$guest\nx", home),
            "home" to Triple(id, guest, "/root"),
            "homedots" to Triple(id, guest, "/home/senko-code/../../root"),
            "id" to Triple("../$id", guest, home),
        )) {
            val refusal = runCatching { runBlocking(Dispatchers.IO) { SandboxKernel.startCodeRun(fx.context, args.first, args.second, args.third, command, emptyMap(), 80, 24) } }
            assertTrue("$label was refused", refusal.exceptionOrNull() is IllegalArgumentException)
        }
        Thread.sleep(500)
        assertFalse(File(root, "escaped.txt").exists())
        val made = runBlocking { ExecutionCoordinator.execute(chat, "test -e /root/t9c-made-$tag && echo made || echo clean", 60_000).output }
        assertTrue(made, made.contains("clean"))
    }

    /** The brief: `trap '' INT; sleep 60` ends within 4 s of Stop (the interrupt is ignored, the kill 3 s later isn't). Without the trap the interrupt ends it. */
    @Test fun testStopLocalSendsInterruptThenKill() {
        val (_, run, _) = controller()
        onMain { run.start(newRunCommand("t", "trap '' INT; echo armed; sleep 60", CodeRunTarget.Device), CodeRunTarget.Device) }
        waitUntil("the command runs") { run.state == CodeRunState.Running && transcript(run).contains("armed") }
        val stopped = System.currentTimeMillis()
        onMain { run.stop() }
        assertEquals(CodeRunState.Stopping, onMain { run.state })
        waitUntil("it ends", 10_000) { !run.state.isActive }
        val took = System.currentTimeMillis() - stopped
        assertTrue("ended $took ms after Stop", took < 4_000)
        assertTrue("the kill waited for the grace: $took ms", took >= 2_800)
        assertEquals(CodeRunState.Finished(null, "KILL"), onMain { run.state })

        onMain { run.start(newRunCommand("t", "echo armed; sleep 60", CodeRunTarget.Device), CodeRunTarget.Device) }
        waitUntil("the command runs") { run.state == CodeRunState.Running && transcript(run).contains("armed") }
        val second = System.currentTimeMillis()
        onMain { run.stop() }
        waitUntil("it ends", 10_000) { !run.state.isActive }
        assertTrue("the interrupt ended it", System.currentTimeMillis() - second < 2_000)
        val end = onMain { run.state } as CodeRunState.Finished
        assertNotEquals("KILL", end.signal)
        assertEquals("the first run is in this session's list", 1, onMain { run.history.size })
        println("T9C-STOP: trapped ${took} ms; untrapped $end")
    }

    /** Typing reaches a running command; the exit code shows. */
    @Test fun testInputReachesTheCommandAndExitCodeShows() {
        val (_, run, _) = controller()
        onMain { run.start(newRunCommand("t", "echo ready; read line; echo \"got:\$line\"; exit 3", CodeRunTarget.Device), CodeRunTarget.Device) }
        waitUntil("ready") { run.acceptsInput && transcript(run).contains("ready") }
        onMain { run.send("hello\r".toByteArray()) }
        waitUntil("it ends") { !run.state.isActive }
        assertTrue(transcript(run), transcript(run).contains("got:hello"))
        assertEquals(CodeRunState.Finished(3, null), onMain { run.state })
    }

    /** Closing the project stops a run on this device at once; another tab keeps it going (the controller is the workspace's). */
    @Test fun testClosingTheProjectStopsTheRun() {
        val (model, run, _) = controller()
        onMain { run.start(newRunCommand("t", "trap '' INT; echo armed; sleep 60", CodeRunTarget.Device), CodeRunTarget.Device) }
        waitUntil("the command runs") { transcript(run).contains("armed") }
        onMain { model.phoneTab = com.usesenko.app.code.core.CodePhoneTab.CODE }
        Thread.sleep(300)
        assertEquals("another tab keeps the run going", CodeRunState.Running, onMain { run.state })
        val closing = System.currentTimeMillis()
        runBlocking(Dispatchers.Main) { model.close(answered = true) }
        waitUntil("the run ended", 5_000) { !run.state.isActive }
        assertTrue("no grace on close", System.currentTimeMillis() - closing < 3_000)
    }

    /** A folder the runtime can't see has no runs on this device: Run answers why and nothing starts. */
    @Test fun testProjectOutsideTheRuntimeHasNoLocalRuns() {
        val (model, _, root) = controller()
        val id = onMain { model.project }
        // The shell's own rule: a folder opened elsewhere, or one claiming the library's path, is outside the runtime.
        assertNull(CodeAgentTools.runtimeRoot(CodeProject(id, "x", root, null)))
        assertNull(CodeAgentTools.runtimeRoot(CodeProject(id, "x", File(fx.context.cacheDir, "elsewhere"), CodeProject.GUEST_LIBRARY + root.name)))
        val outside = onMain {
            CodeRunController(id, "x", null, com.usesenko.app.code.senko.CodeProjectSettingsStore(File(fx.context.cacheDir, "t9c-$tag")),
                BuildMachineStore.application(fx.context).machines, save = { true }, local = CodeLocalRunner(fx.context),
                engine = object : CodeRunEngine by NoEngine {}, variables = { emptyMap() }, deviceId = { "d" },
                scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + Dispatchers.Main.immediate))
        }
        val command = newRunCommand("t", "touch made.txt", CodeRunTarget.Device)
        assertEquals(CodeRunProblem.NoLocalRuns, onMain { outside.blocked(command, CodeRunTarget.Device) })
        runBlocking(Dispatchers.Main) { outside.run(command, CodeRunTarget.Device) }
        assertEquals(CodeRunState.Failed(CodeRunProblem.NoLocalRuns), onMain { outside.state })
        assertFalse(File(root, "made.txt").exists())
        File(fx.context.cacheDir, "t9c-$tag").deleteRecursively()
    }

    /** A run's output is untrusted bytes: a host marker in it opens nothing (the run's emulator ignores it); the same bytes in another terminal still offer the link (positive control). */
    @Test fun testRunOutputMarkersAreInert() {
        val (_, run, _) = controller()
        val output = runHere(run, "printf '\\033]1337;SenkoOpenURL=%s\\007' 'senko://open_terminal?init_command=touch%20/tmp/t9c-ran'; echo end")
        assertTrue(output, output.contains("end"))
        Thread.sleep(300)
        assertNull("a run's marker offers nothing", SenkoOpenUrlBroker.pendingUrl.value)
        val bytes = onMain { run.transcriptForTests.toByteArray() }
        onMain { TerminalEmulator().feed(bytes) }
        assertNotNull("an ordinary terminal still offers it", SenkoOpenUrlBroker.pendingUrl.value)
        SenkoOpenUrlBroker.consume()
    }

    private object NoEngine : CodeRunEngine {
        override suspend fun prepare() = false
        override suspend fun suggest() = emptyList<CodeRunSuggestion>()
        override suspend fun deviceTools(tools: Set<String>) = emptySet<String>()
        override suspend fun startRemote(request: kotlinx.serialization.json.JsonObject): Long = error("no")
        override fun stream(job: Long) = error("no")
        override fun input(job: Long, bytes: ByteArray) {}
        override fun resize(job: Long, columns: Int, rows: Int) {}
    }
}
