package com.usesenko.app.sandbox

import android.os.Bundle
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/**
 * The runtime facts the MCP client's daemon placement rests on
 * (docs/cleanroom/shared/mcp-cli-runtime-model.md), checked in the real runtime
 * through the app's own one-shot path, which gives each command a machine of its
 * own with its chat's folders and environment (as wait checks and terminals do).
 *
 * Only the base rootfs is used (busybox sh, flock, mv, nc, ln, mktemp, and
 * python3 when present) and made-up chat ids; nothing leaves the device. Every
 * test reports the fact it established as an instrumentation status line (key
 * `senko_fact`) and in the log (tag `RuntimeFacts`). A missing applet is a loud
 * skip (key `senko_skip` and an assumption failure), never a silent pass. Every
 * failure message carries the command, its exit status, its output and its
 * error output.
 */
@RunWith(AndroidJUnit4::class)
class RuntimeLockAndFolderFactsTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val chatA = "facts-a-" + UUID.randomUUID()
    private val chatB = "facts-b-" + UUID.randomUUID()
    private val tag = UUID.randomUUID().toString().take(8)
    private var runs = 0

    @Before fun boot() = runBlocking {
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
    }

    @After fun clean() {
        ExecutionCoordinator.stopCurrentCommand()
        for (chat in listOf(chatA, chatB)) File(context.filesDir, "senko-sessions/$chat").deleteRecursively()
    }

    // -- helpers ------------------------------------------------------------------

    /** One command's outcome, with its error output kept apart from its output. */
    private data class Run(val script: String, val exitCode: Int, val stdout: String, val stderr: String) {
        val text get() = "$stdout\n$stderr"
        override fun toString() =
            "command:\n$script\nexit: $exitCode\nstdout:\n$stdout\nstderr:\n$stderr"
    }

    private fun report(key: String, text: String) {
        Log.i("RuntimeFacts", "$key: $text")
        instrumentation.sendStatus(0, Bundle().apply { putString(key, text) })
    }

    private fun fact(text: String) = report("senko_fact", text)

    /** One line for a fact: exit status, output and error output, each flattened. */
    private fun brief(run: Run) =
        "exit ${run.exitCode}, stdout [${run.stdout.replace('\n', '|')}], stderr [${run.stderr.replace('\n', '|')}]"

    /**
     * One command in a runtime machine of its own, with `chat`'s folders and
     * environment. The script runs in a subshell whose error output goes to a
     * file of its own, printed after a marker, so the two streams can be told
     * apart; the subshell's exit status is the command's.
     */
    private suspend fun machine(chat: String, script: String, timeout: Long = 60_000): Run {
        val errors = "/tmp/facts-$tag-stderr-${runs++}"
        val marker = "--senko-facts-stderr-$tag--"
        val wrapped = "( $script\n) 2>$errors\nstatus=${'$'}?\necho; echo '$marker'; cat $errors 2>/dev/null; rm -f $errors\nexit ${'$'}status"
        val (mounts, environment) = ExecutionCoordinator.oneShotContext(context, chat)
        val result = ShellExecutor.execute(context, wrapped, timeout, environment = environment,
            bindMounts = mounts, sessionId = chat)
        val split = result.output.lastIndexOf(marker)
        val stdout = if (split < 0) result.output else result.output.substring(0, split)
        val stderr = if (split < 0) "(error output not captured)" else result.output.substring(split + marker.length)
        return Run(script, result.exitCode, stdout.trim(), stderr.trim())
    }

    private suspend fun ok(chat: String, script: String): String {
        val run = machine(chat, script)
        assertEquals(run.toString(), 0, run.exitCode)
        return run.stdout
    }

    /** Skips loudly unless the base rootfs has every applet named. */
    private suspend fun need(vararg applets: String) {
        val found = ok(chatA, applets.joinToString("; ") { "command -v $it >/dev/null && echo $it" }).lines()
        val missing = applets.filter { it !in found }
        if (missing.isNotEmpty()) {
            report("senko_skip", "base rootfs lacks ${missing.joinToString()}; this fact was NOT checked")
        }
        assumeTrue("base rootfs lacks ${missing.joinToString()}", missing.isEmpty())
    }

    private suspend fun has(applet: String) =
        machine(chatA, "command -v $applet >/dev/null && echo yes").stdout == "yes"

    /** A script that holds an exclusive flock on `file` for `seconds`, marking `ready` once it has it. */
    private fun holder(file: String, ready: String, seconds: Int) =
        "( flock -x 9; : > $ready; sleep $seconds ) 9>>$file"

    // -- the facts ------------------------------------------------------------------

    @Test fun flockExcludesWithinOneMachine() = runBlocking<Unit> {
        need("flock", "sleep")
        val folder = "/var/senko/offloads/facts-$tag"
        val run = machine(chatA, """
            mkdir -p $folder
            ${holder("$folder/f", "$folder/ready", 5)} &
            i=0; until [ -e $folder/ready ] || [ ${'$'}i -ge 100 ]; do sleep 0.1; i=${'$'}((i+1)); done
            if flock -n $folder/f true; then echo SAME_MACHINE_GOT_IT; else echo SAME_MACHINE_REFUSED; fi
            wait
        """.trimIndent())
        assertEquals(run.toString(), 0, run.exitCode)
        assertEquals(run.toString(), "SAME_MACHINE_REFUSED", run.stdout.lines().last())
        fact("same machine: a second flock -n on a file another process holds is refused")
    }

    @Test fun flockDoesNotExcludeAcrossMachinesOfOneChat() = runBlocking<Unit> {
        need("flock", "sleep")
        val folder = "/var/senko/offloads/facts-$tag"
        ok(chatA, "mkdir -p $folder")
        val holding = async(Dispatchers.IO) {
            machine(chatA, holder("$folder/f", "$folder/ready", 8) + "; echo HOLDER_DONE")
        }
        val run = machine(chatA, """
            i=0; until [ -e $folder/ready ] || [ ${'$'}i -ge 150 ]; do sleep 0.1; i=${'$'}((i+1)); done
            [ -e $folder/ready ] || { echo NO_HOLDER; exit 0; }
            if flock -n $folder/f true; then echo OTHER_MACHINE_GOT_IT; else echo OTHER_MACHINE_REFUSED; fi
        """.trimIndent())
        val held = holding.await()
        assertEquals(held.toString(), 0, held.exitCode)
        assertEquals(run.toString(), 0, run.exitCode)
        assertEquals(run.toString(), "OTHER_MACHINE_GOT_IT", run.stdout.lines().last())
        fact("two machines of one chat at the same time: machine B takes a flock machine A holds (lock tables are per machine)")
    }

    @Test fun flockSurvivesRenameInTheSameFolder() = runBlocking<Unit> {
        need("flock", "sleep", "mv")
        val folder = "/var/senko/offloads/facts-$tag"
        val run = machine(chatA, """
            mkdir -p $folder
            ${holder("$folder/before", "$folder/ready", 5)} &
            i=0; until [ -e $folder/ready ] || [ ${'$'}i -ge 100 ]; do sleep 0.1; i=${'$'}((i+1)); done
            mv $folder/before $folder/after
            if flock -n $folder/after true; then echo RENAMED_FREE; else echo RENAMED_STILL_HELD; fi
            wait
        """.trimIndent())
        assertEquals(run.toString(), 0, run.exitCode)
        assertEquals(run.toString(), "RENAMED_STILL_HELD", run.stdout.lines().last())
        fact("a flock survives mv of the locked file to another name in the same folder")
    }

    @Test fun offloadsIsPrivateToOneChatAndSharedByItsMachines() = runBlocking<Unit> {
        val name = "/var/senko/offloads/facts-$tag-only-a"
        val wrote = machine(chatA, "test -d /var/senko/offloads && printf a > $name && echo WROTE")
        assertEquals(wrote.toString(), "WROTE", wrote.stdout)
        val absent = machine(chatB, "if [ -e $name ]; then echo PRESENT; else echo ABSENT; fi")
        assertEquals(absent.toString(), "ABSENT", absent.stdout)
        val read = machine(chatA, "cat $name")
        assertEquals(read.toString(), "a", read.stdout)
        fact("/var/senko/offloads exists and is writable in a chat machine; chat A's file there is invisible to chat B and visible to another machine of chat A")
    }

    @Test fun tmpIsSharedBetweenChats() = runBlocking<Unit> {
        val name = "/tmp/facts-$tag-from-a"
        ok(chatA, "printf shared > $name")
        try {
            val read = machine(chatB, "cat $name")
            assertEquals(read.toString(), "shared", read.stdout)
            fact("/tmp is shared between chats: chat B reads what chat A wrote")
        } finally { ok(chatA, "rm -f $name") }
    }

    @Test fun loopbackIsSharedBetweenMachines() = runBlocking<Unit> {
        need("nc")
        val listens = machine(chatA, "nc -h 2>&1 | grep -q -- '-l' && echo HAS_LISTEN").stdout
        if (listens != "HAS_LISTEN") report("senko_skip", "busybox nc cannot listen (-l); the loopback fact was NOT checked")
        assumeTrue("busybox nc cannot listen", listens == "HAS_LISTEN")
        val port = 40_000 + (UUID.randomUUID().hashCode() and 0x1fff)
        val listener = async(Dispatchers.IO) { machine(chatA, "echo hello-from-a | nc -l -p $port", timeout = 20_000) }
        var heard = machine(chatB, "true")
        for (attempt in 1..30) {
            delay(200)
            heard = machine(chatB, "nc -w 2 127.0.0.1 $port </dev/null")
            if (heard.stdout.contains("hello-from-a")) break
        }
        val listened = listener.await()
        assertTrue("$heard\n-- listener --\n$listened", heard.stdout.contains("hello-from-a"))
        fact("a loopback listener in a machine of chat A is reachable from a machine of chat B (shared port space)")
    }

    @Test fun chatCommandsCarryTheirChatId() = runBlocking<Unit> {
        val oneShot = machine(chatA, "printf %s \"${'$'}SENKO_CHAT_SESSION_ID\"")
        assertEquals(oneShot.toString(), chatA, oneShot.stdout)
        val script = "printf %s \"${'$'}SENKO_CHAT_SESSION_ID\""
        val shell = ExecutionCoordinator.execute(chatB, script, timeout = 30_000)
        val described = "command:\n$script\nexit: ${shell.exitCode}\noutput (both streams):\n${shell.output}"
        assertEquals(described, 0, shell.exitCode)
        assertEquals(described, chatB, shell.output.trim())
        fact("SENKO_CHAT_SESSION_ID is set to the chat's id in a chat's one-shot machine and in its persistent shell")
    }

    /**
     * The MCP client claims the chat folder with an exclusive create
     * (O_CREAT|O_EXCL|O_NOFOLLOW). Each way of creating something exactly once is
     * asked separately, each in a machine of its own unless said otherwise, and
     * every answer is reported before anything is asserted, so no failure hides
     * another.
     */
    @Test fun exclusiveCreatesInOffloads() = runBlocking<Unit> {
        val folder = "/var/senko/offloads/facts-$tag"
        val setUp = machine(chatA, "mkdir -p $folder")
        fact("8 set-up, mkdir -p $folder: ${brief(setUp)}")
        assertEquals(setUp.toString(), 0, setUp.exitCode)

        // (a) a plain create, no O_EXCL from the shell
        val plain = machine(chatA, ": > $folder/plain && test -f $folder/plain && echo PLAIN_OK")
        fact("8a plain ': > f' in offloads: ${brief(plain)}")
        // (b) the first exclusive create: set -C makes busybox sh open a new file with O_EXCL
        val first = machine(chatA, "set -C; : > $folder/claim && echo EXCL_CREATED")
        fact("8b first exclusive create (set -C; : > claim): ${brief(first)}")
        // (c) the same again, from another machine of the chat
        val again = machine(chatA, "set -C; : > $folder/claim && echo EXCL_CREATED_AGAIN")
        fact("8c second exclusive create of the same name, another machine: ${brief(again)}")
        // (c') twice within one machine
        val twice = machine(chatA, "set -C; : > $folder/claim2 && echo ONE; : > $folder/claim2 && echo TWO")
        fact("8c' two exclusive creates of one name within one machine: ${brief(twice)}")
        // (d) other ways of making a name exactly once
        val mktemp = if (has("mktemp")) machine(chatA, "mktemp $folder/claim.XXXXXX") else null
        fact("8d mktemp in offloads (O_EXCL create): ${mktemp?.let(::brief) ?: "no mktemp in the base rootfs"}")
        val mkdirOnce = machine(chatA, "mkdir $folder/claim-dir && echo DIR_CREATED")
        val mkdirAgain = machine(chatA, "mkdir $folder/claim-dir && echo DIR_CREATED_AGAIN")
        fact("8d mkdir in offloads, first: ${brief(mkdirOnce)}; second, another machine: ${brief(mkdirAgain)}")
        val symlinkOnce = machine(chatA, "ln -s target-a $folder/claim-link && echo LINK_CREATED")
        val symlinkAgain = machine(chatA, "ln -s target-b $folder/claim-link && echo LINK_CREATED_AGAIN")
        fact("8d ln -s in offloads, first: ${brief(symlinkOnce)}; second, another machine: ${brief(symlinkAgain)}")
        // (e) the client's own call, when the base rootfs has python3
        val python = if (has("python3")) {
            val code = "import os\n" +
                "try:\n" +
                "    d = os.open('$folder/claim-py', os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)\n" +
                "    os.write(d, b'tag'); os.fsync(d); os.close(d); print('PY_CREATED')\n" +
                "except OSError as e:\n" +
                "    print('PY_REFUSED', e.errno, e.strerror)\n"
            val script = "python3 -c \"${code.replace("\"", "\\\"")}\""
            machine(chatA, script) to machine(chatA, script)
        } else null
        fact("8e python os.open O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW + fsync, as the client does: " +
            (python?.let { "first: ${brief(it.first)}; second, another machine: ${brief(it.second)}" }
                ?: "no python3 in the base rootfs"))

        assertEquals(plain.toString(), 0, plain.exitCode)
        assertEquals(first.toString(), 0, first.exitCode)
        assertTrue(again.toString(), again.exitCode != 0 && again.text.contains("exist", ignoreCase = true))
        python?.let { (one, two) ->
            assertTrue(one.toString(), one.stdout.contains("PY_CREATED"))
            assertTrue(two.toString(), two.stdout.contains("PY_REFUSED 17"))
        }
    }

    /** Reports only: whether a hard link works in the host-backed offloads folder. */
    @Test fun hardLinkInOffloadsIsReported() = runBlocking<Unit> {
        need("ln")
        val folder = "/var/senko/offloads/facts-$tag"
        val run = machine(chatA, "mkdir -p $folder && printf x > $folder/source && ln $folder/source $folder/linked")
        fact("9 hard link in /var/senko/offloads (ln): ${brief(run)}")
    }
}
