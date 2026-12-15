package com.usesenko.app.code

import com.usesenko.app.R
import com.usesenko.app.browser.BrowserConfirmationAnswer
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineCheck
import com.usesenko.app.code.run.BuildMachineHostKey
import com.usesenko.app.code.run.BuildMachineProblem
import com.usesenko.app.code.run.BuildMachineRunEnd
import com.usesenko.app.code.run.BuildMachineRunner
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.StubMachineEngine
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.offload.OffloadPermissionManager.ActionConfirmation
import com.usesenko.app.offload.OffloadPermissionManager.ConfirmationIcon
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.sandbox.offload.MachinesOffloadHandler
import java.io.File
import java.nio.file.Files
import java.util.Collections
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * `senko-machines` in an ordinary chat: it lists the person's build machines and gives the public key without asking;
 * every add, change, removal and command shows a card and does nothing without a yes, every time; a run is exactly the
 * shown command on the shown machine; a host key is never trusted from here. Plain JVM. iOS twin:
 * SenkoTests/Code/MachinesOffloadToolTests.swift.
 */
class MachinesOffloadHandlerTest {
    private lateinit var base: File
    private lateinit var store: BuildMachineStore
    private lateinit var engine: StubMachineEngine
    private lateinit var runner: StubRunner
    private lateinit var handler: MachinesOffloadHandler
    /** The cards shown, and the answers they get in order (none left: declined). */
    private val cards = ArrayList<ActionConfirmation>()
    private val answers = ArrayList<BrowserConfirmationAnswer>()
    private var level = PermissionLevel.BYPASS
    private var foreground = true
    private val deleted = ArrayList<UUID>()
    /** Run while a card is up, before its answer. */
    private var whileAsked: (() -> Unit)? = null

    class StubRunner : BuildMachineRunner {
        val runs: MutableList<Pair<BuildMachine, String>> = Collections.synchronizedList(ArrayList())
        @Volatile var end: BuildMachineRunEnd = BuildMachineRunEnd.Finished(0, null)
        @Volatile var output = ByteArray(0)
        override suspend fun run(machine: BuildMachine, command: String, limitMs: Long): Pair<BuildMachineRunEnd, ByteArray> {
            runs += machine to command
            return end to output
        }
    }

    /** One answer of the tool, as the model reads it. */
    private class Out(val exit: Int, val text: String) {
        private val body: JSONObject? = runCatching { JSONObject(text) }.getOrNull()
        val code: String? get() = body?.optJSONObject("error")?.optString("code")
        val message: String? get() = body?.optJSONObject("error")?.optString("message")
        val data: JSONObject? get() = body?.optJSONObject("data")
    }

    @Before fun setUp() {
        base = Files.createTempDirectory("MachinesOffloadHandlerTest").toFile()
        store = BuildMachineStore(base)
        engine = StubMachineEngine()
        runner = StubRunner()
        handler = MachinesOffloadHandler(android.app.Application(), MachinesOffloadHandler.Environment(
            store = { store }, engine = engine, runner = runner, ensureKey = {}, comment = { "senko-test" },
            confirm = { card ->
                cards += card
                whileAsked?.invoke()
                if (answers.isEmpty()) BrowserConfirmationAnswer.DECLINED else answers.removeAt(0)
            },
            isForeground = { foreground }, level = { level },
            delete = { id -> deleted += id; store.delete(id) },
            text = { id -> "res:$id" },
        ))
    }

    @After fun tearDown() { base.deleteRecursively() }

    private fun call(vararg args: String): Out = runBlocking { handler.execute(args.toList()) }.let { Out(it.exitCode, it.output) }

    private fun mac(name: String = "Studio Mac"): BuildMachine =
        BuildMachine(name = name, host = "studio.local", user = "ana").also { store.save(it) }

    // Reading

    @Test fun listAndKeyNeverAsk() {
        mac()
        val list = call("list")
        assertEquals(0, list.exit)
        val rows = list.data!!.getJSONArray("machines")
        assertEquals(1, rows.length())
        assertEquals("Studio Mac", rows.getJSONObject(0).getString("name"))
        assertEquals("ana@studio.local:22", rows.getJSONObject(0).getString("address"))
        assertEquals("~/senko-builds", rows.getJSONObject(0).getString("workFolder"))
        val key = call("key")
        assertEquals(StubMachineEngine.OPENSSH, key.data!!.getString("publicKey"))
        assertEquals("SHA256:device", key.data!!.getString("fingerprint"))
        assertTrue(engine.calls.contains("publicKey senko-test"))
        assertTrue(cards.isEmpty())
    }

    /** iOS's `MachinesAgentTool.help`, read from its source: the Swift multi-line literal with its indentation taken off. */
    private fun iosHelp(): String {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val file = File(dir, "src/ios/Code/Senko/MainChat/MachinesOffloadBridge.swift")
            if (file.isFile) {
                val source = file.readText()
                val start = source.indexOf("static let help = \"\"\"\n").also { check(it >= 0) } + "static let help = \"\"\"\n".length
                val end = source.indexOf("\"\"\"", start)
                return source.substring(start, end).trimEnd(' ').removeSuffix("\n").trimIndent()
            }
            dir = dir.parentFile
        }
        throw AssertionError("the iOS bridge isn't above ${File("").absolutePath}")
    }

    @Test fun helpAndBadArguments() {
        assertEquals(iosHelp(), MachinesOffloadHandler.HELP)
        assertEquals("senko-machines", MachinesOffloadHandler.TOOL)
        val help = call("--help")
        assertEquals(0, help.exit)
        assertEquals(MachinesOffloadHandler.HELP + "\n", help.text)
        assertTrue(MachinesOffloadHandler.wantsHelp(emptyList()))
        assertTrue(MachinesOffloadHandler.wantsHelp(listOf("help")))
        assertFalse("a command can be --help", MachinesOffloadHandler.wantsHelp(listOf("run", "m", "--command", "--help")))
        for (args in listOf(listOf("list", "x"), listOf("nope"), listOf("add", "--name", "a"), listOf("update", "Studio Mac"),
            listOf("run", "Studio Mac"), listOf("add", "--name"), listOf("add", "--name", "a", "--name", "b"))) {
            val code = call(*args.toTypedArray()).code
            assertTrue("$args: $code", code in listOf("invalid_args", "not_found"))
        }
        assertTrue(cards.isEmpty())
        for (action in listOf("add", "update", "remove", "run")) assertTrue(action, MachinesOffloadHandler.asks(action))
        for (action in listOf("list", "key", "test", null)) assertFalse("$action", MachinesOffloadHandler.asks(action))
    }

    @Test fun turnedOffRefusesEverything() {
        mac()
        level = PermissionLevel.NOT_ALLOWED
        for (args in listOf(listOf("list"), listOf("key"), listOf("run", "Studio Mac", "--command", "ls"))) {
            val out = call(*args.toTypedArray())
            assertEquals("$args", 4, out.exit)
            assertEquals("authorization_denied", out.code)
        }
        assertTrue(cards.isEmpty())
        assertTrue(runner.runs.isEmpty())
        // Ask Once is not a way to turn it off: the tool asks on its own card either way.
        level = PermissionLevel.ASK_ONCE
        assertEquals(0, call("list").exit)
    }

    // Setting up

    @Test fun addAsksAndSavesOnlyOnYes() {
        var out = call("add", "--name", "Studio Mac", "--host", "studio.local", "--user", "ana")
        assertEquals("declined", out.code)
        assertEquals(4, out.exit)
        assertTrue(store.machines.value.isEmpty())
        assertEquals(1, cards.size)
        assertEquals("Studio Mac", cards[0].subject)
        assertEquals("the card shows what would be saved", "Studio Mac\nana@studio.local:22\n~/senko-builds", cards[0].code)
        assertEquals("res:${R.string.code_machines_confirm_add_title}", cards[0].title)
        assertEquals("res:${R.string.code_machines_title}", cards[0].app)
        assertEquals("res:${R.string.code_machines_confirm_save_detail}", cards[0].detail)
        assertEquals(ConfirmationIcon.BUILD_MACHINE, cards[0].icon)
        assertNull("Allow and Don't allow say it", cards[0].allowLabel)

        answers += BrowserConfirmationAnswer.ALLOWED
        out = call("add", "--name", "Studio Mac", "--host", "studio.local", "--user", "ana", "--port", "2222", "--folder", "/srv/builds")
        assertEquals("added", out.data!!.getString("status"))
        assertEquals(listOf("ana@studio.local:2222"), store.machines.value.map { it.address })
        assertEquals("/srv/builds", store.machines.value.first().workFolder)
        assertTrue("the chat is told the host key is the person's to check", out.data!!.has("next"))
        assertFalse(engine.calls.any { it.startsWith("trust") })

        answers += BrowserConfirmationAnswer.ALLOWED
        out = call("add", "--name", "Studio Mac", "--host", "other.local", "--user", "ana")
        assertEquals("names are how the chat tells machines apart", "invalid_args", out.code)
        assertEquals("a refused add shows no card", 2, cards.size)
    }

    @Test fun addRefusesWhatSettingsRefuses() {
        answers += listOf(BrowserConfirmationAnswer.ALLOWED, BrowserConfirmationAnswer.ALLOWED, BrowserConfirmationAnswer.ALLOWED)
        val cases = listOf(
            listOf("--host", "ana@studio.local") to "host", listOf("--host", "-oProxyCommand=sh") to "host",
            listOf("--host", "studio.local", "--folder", "~") to "folder", listOf("--host", "studio.local", "--port", "0") to "port",
            listOf("--host", "studio.local", "--port", "ssh") to "port",
        )
        for ((flags, word) in cases) {
            val out = call(*(listOf("add", "--name", "M", "--user", "ana") + flags).toTypedArray())
            assertEquals("$flags", "invalid_args", out.code)
            assertTrue("$flags", out.message!!.contains(word))
        }
        assertTrue(store.machines.value.isEmpty())
        assertTrue("nothing invalid is ever put to the person", cards.isEmpty())
    }

    @Test fun updateAndRemoveAskEveryTime() {
        val machine = mac()
        store.recordTest(machine.id, passed = true)
        var out = call("update", "Studio Mac", "--host", "studio2.local")
        assertEquals("declined", out.code)
        assertEquals("studio.local", store.machine(machine.id)?.host)
        assertEquals("res:${R.string.code_machines_confirm_change_title}", cards.last().title)
        answers += BrowserConfirmationAnswer.ALLOWED
        out = call("update", "studio mac", "--host", "studio2.local", "--name", "Studio")
        assertEquals("updated", out.data!!.getString("status"))
        assertEquals("ana@studio2.local:22", store.machine(machine.id)?.address)
        assertEquals("Studio Mac → Studio", cards.last().subject)
        assertNull("another address was never tested", store.lastTests.value[machine.id])
        out = call("update", "Studio", "--host", "studio2.local")
        assertEquals("unchanged", out.data!!.getString("status"))
        assertEquals(2, cards.size)

        out = call("remove", "Studio")
        assertEquals("declined", out.code)
        assertEquals(1, store.machines.value.size)
        assertEquals("res:${R.string.code_machines_confirm_remove_title}", cards.last().title)
        answers += BrowserConfirmationAnswer.ALLOWED
        out = call("remove", "Studio")
        assertEquals("removed", out.data!!.getString("status"))
        assertEquals(listOf(machine.id), deleted)
        assertTrue(store.machines.value.isEmpty())
        assertEquals(4, cards.size)
    }

    @Test fun aMachineIsFoundByItsNameIgnoringCaseAndAccents() {
        val cafe = mac("Café")
        assertEquals("not_found", call("test", "Cafe2").code)
        engine.tests += BuildMachineCheck.Connected("Linux", "/home/ana/senko-builds")
        assertEquals("connected", call("test", "cafe").data!!.getString("status"))
        mac("CAFE")
        assertEquals("two loose matches name no machine", "not_found", call("test", "cafe").code)
        assertEquals(cafe, MachinesOffloadHandler.one(MachinesOffloadHandler.Arguments.parse(listOf("Café"))!!, store))
    }

    // Testing and running

    @Test fun testNeverTrustsAHostKey() {
        val machine = mac()
        engine.tests += listOf(
            BuildMachineCheck.HostKeyUnknown(BuildMachineHostKey("studio.local", 22, "SHA256:x")),
            BuildMachineCheck.HostKeyChanged("studio.local", 22, "SHA256:a", "SHA256:b"),
            BuildMachineCheck.Connected("Darwin studio 27.0", "/Users/ana/senko-builds"),
            BuildMachineCheck.Failed(BuildMachineProblem.AUTH),
        )
        var out = call("test", "Studio Mac")
        assertEquals("host_key_unknown", out.code)
        assertTrue(out.message!!.contains("senko://settings/build-machines"))
        assertFalse("the fingerprint is the person's to read, in Settings", out.message!!.contains("SHA256:x"))
        out = call("test", "Studio Mac")
        assertEquals("host_key_changed", out.code)
        out = call("test", "Studio Mac")
        assertEquals("connected", out.data!!.getString("status"))
        assertEquals(true, store.lastTests.value[machine.id]?.passed)
        out = call("test", "Studio Mac")
        assertEquals("auth", out.code)
        assertEquals(false, store.lastTests.value[machine.id]?.passed)
        assertFalse(engine.calls.any { it.startsWith("trust") || it.startsWith("forget") })
        assertTrue(cards.isEmpty())
    }

    @Test fun runAsksEveryTimeAndRunsWhatWasShown() {
        val machine = mac()
        var out = call("run", "Studio Mac", "--command", "make test")
        assertEquals("declined", out.code)
        assertTrue(runner.runs.isEmpty())
        val card = cards.first()
        assertEquals("Studio Mac", card.subject)
        assertEquals("ana@studio.local:22 · ~/senko-builds", card.detail)
        assertEquals("make test", card.code)
        assertEquals("res:${R.string.code_machines_confirm_run_title}", card.title)
        assertEquals("res:${R.string.code_action_run_once}", card.allowLabel)
        assertEquals("res:${R.string.code_action_dont_run}", card.denyLabel)

        answers += BrowserConfirmationAnswer.UNANSWERED
        out = call("run", "Studio Mac", "--command", "make test")
        assertEquals("no answer is a no", "declined", out.code)
        assertTrue(runner.runs.isEmpty())

        runner.end = BuildMachineRunEnd.Finished(2, null)
        runner.output = "\u001B[31mone\u001B[0m\r\ntwo\r\n\u001B]0;title\u0007".toByteArray()
        answers += listOf(BrowserConfirmationAnswer.ALLOWED, BrowserConfirmationAnswer.ALLOWED)
        out = call("run", "Studio Mac", "--command", "make test")
        assertEquals(0, out.exit)
        assertEquals(2, out.data!!.getInt("exitCode"))
        assertEquals("one\ntwo", out.data!!.getString("output"))
        assertFalse(out.data!!.has("signal"))
        assertEquals(1, runner.runs.size)
        assertEquals(machine, runner.runs[0].first)
        assertEquals("make test", runner.runs[0].second)
        runner.end = BuildMachineRunEnd.Finished(null, "TERM")
        out = call("run", "Studio Mac", "--command", "make test")
        assertEquals("the same command asks again", 4, cards.size)
        assertEquals(2, runner.runs.size)
        assertTrue("no exit status is null, not 0", out.data!!.isNull("exitCode"))
        assertEquals("TERM", out.data!!.getString("signal"))
    }

    @Test fun runStopsWhenTheMachineOrAKeyChangedUnderTheCard() {
        val machine = mac()
        answers += BrowserConfirmationAnswer.ALLOWED
        whileAsked = { store.save(machine.copy(host = "elsewhere.example")) }
        var out = call("run", "Studio Mac", "--command", "make")
        assertEquals("conflict", out.code)
        store.save(machine)
        answers += BrowserConfirmationAnswer.ALLOWED
        whileAsked = { BuildMachineStore.hostKeysChanged() }
        out = call("run", "Studio Mac", "--command", "make")
        assertEquals("conflict", out.code)
        assertTrue(runner.runs.isEmpty())
    }

    @Test fun runRefusals() {
        mac()
        answers += listOf(BrowserConfirmationAnswer.ALLOWED, BrowserConfirmationAnswer.ALLOWED, BrowserConfirmationAnswer.ALLOWED)
        var out = call("run", "Studio Mac", "--command", "a".repeat(MachinesOffloadHandler.MAX_COMMAND_CHARACTERS + 1))
        assertEquals("invalid_args", out.code)
        out = call("run", "Studio Mac", "--command", "  ")
        assertEquals("invalid_args", out.code)
        out = call("run", "Studio Mac", "--command", "a\u0000b")
        assertEquals("invalid_args", out.code)
        out = call("run", "Other", "--command", "ls")
        assertEquals("not_found", out.code)
        foreground = false
        out = call("run", "Studio Mac", "--command", "ls")
        assertEquals("nobody can be asked in the background", "busy", out.code)
        assertTrue(cards.isEmpty())
        foreground = true
        runner.end = BuildMachineRunEnd.HostKey(changed = false)
        out = call("run", "Studio Mac", "--command", "ls")
        assertEquals("host_key_unknown", out.code)
        runner.end = BuildMachineRunEnd.Failed(BuildMachineProblem.NETWORK)
        out = call("run", "Studio Mac", "--command", "ls")
        assertEquals("network", out.code)
        assertTrue(out.message!!.contains("Nothing ran"))
        runner.end = BuildMachineRunEnd.TimedOut
        runner.output = "half\r\n".toByteArray()
        out = call("run", "Studio Mac", "--command", "ls")
        assertEquals("timeout", out.code)
        assertEquals(1, out.exit)
        assertEquals("a stopped run still tells its last lines", "half", out.data!!.getString("output"))
    }

    @Test fun tailKeepsTheLastLines() {
        val lines = (1..60).joinToString("\r\n") { "line $it" } + "\r\n\r\n"
        val tail = MachinesOffloadHandler.tail(lines.toByteArray())
        assertEquals(MachinesOffloadHandler.TAIL_LINES, tail.split("\n").size)
        assertTrue(tail.endsWith("line 60"))
        assertTrue(tail.startsWith("line 21"))
        assertEquals(MachinesOffloadHandler.TAIL_CHARACTERS, MachinesOffloadHandler.tail("x".repeat(9_000).toByteArray()).length)
    }

    /** A run job's end as the engine words it (SE_SSH_RUN's job, like SE_RUN_REMOTE's). */
    @Test fun runEndsAreReadFromTheJob() {
        assertEquals(BuildMachineRunEnd.Finished(0, null), BuildMachineRunEnd.job(CodeNative.OK, """{"exit":0}"""))
        assertEquals(BuildMachineRunEnd.Finished(null, "KILL"), BuildMachineRunEnd.job(CodeNative.OK, """{"exit":null,"signal":"KILL"}"""))
        assertEquals(BuildMachineRunEnd.Failed(BuildMachineProblem.OTHER), BuildMachineRunEnd.job(CodeNative.OK, "{}"))
        assertEquals(BuildMachineRunEnd.Failed(BuildMachineProblem.OTHER), BuildMachineRunEnd.job(CodeNative.OK, null))
        assertEquals(BuildMachineRunEnd.HostKey(changed = false), BuildMachineRunEnd.job(CodeNative.INVALID, """{"failure":"hostKeyUnknown"}"""))
        assertEquals(BuildMachineRunEnd.HostKey(changed = true), BuildMachineRunEnd.job(CodeNative.INVALID, """{"failure":"hostKeyChanged"}"""))
        assertEquals(BuildMachineRunEnd.Failed(BuildMachineProblem.AUTH), BuildMachineRunEnd.job(CodeNative.INVALID, """{"failure":"auth"}"""))
        assertEquals(BuildMachineRunEnd.Failed(BuildMachineProblem.OTHER), BuildMachineRunEnd.job(CodeNative.INVALID, """{"failure":"new"}"""))
        assertNotNull(BuildMachineRunEnd.of("network"))
    }
}
