package com.usesenko.app.code.run

import com.usesenko.app.code.core.CodeJobPort
import com.usesenko.app.code.core.CodeJobProgress
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.senko.CodeRunCommand
import com.usesenko.app.data.ServiceIntegration
import java.io.File
import java.nio.file.Files
import java.util.Base64
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Phase 4 Task 9c: the Run tab's controller on the JVM, with a stub runner and a stub engine (the real runtime and the
 * loopback build machine are the device tests: CodeRunControllerDeviceTest, CodeRunTabTest). What never starts a run, how
 * a run's end is decoded, saved commands, the local environment, Stop's interrupt-then-kill and Run again.
 * iOS twin: SenkoTests/Code/CodeRunControllerTests.swift.
 */
class CodeRunControllerTest {
    private val folder: File = Files.createTempDirectory("t9c-run").toFile()
    private val project = CodeProjectId(UUID.randomUUID().toString())
    private val settings = CodeProjectSettingsStore(folder)
    private val executor = Executors.newSingleThreadExecutor { Thread(it, "t9c-main") }
    private val main = executor.asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + main)
    private val machine = BuildMachine(name = "Test Mac", host = "127.0.0.1", port = 2222, user = "me")
    private val machines = MutableStateFlow(listOf(machine))

    @After fun tearDown() {
        scope.cancel()
        executor.shutdownNow()
        folder.deleteRecursively()
    }

    private fun <T> onMain(block: suspend () -> T): T = runBlocking { withContext(main) { block() } }

    private fun waitUntil(what: String, timeoutMs: Long = 10_000, condition: () -> Boolean) {
        val end = System.currentTimeMillis() + timeoutMs
        while (!onMain { condition() }) {
            if (System.currentTimeMillis() > end) throw AssertionError("timed out: $what")
            Thread.sleep(10)
        }
    }

    // Stubs

    class StubRun : CodeLocalRun {
        val events = CopyOnWriteArrayList<String>()
        @Volatile var alive = true
        var exit: ((Int) -> Unit)? = null
        override val isAlive get() = alive
        override fun write(bytes: ByteArray) { events += "write:" + String(bytes) }
        override fun resize(columns: Int, rows: Int) { events += "resize:$columns x $rows" }
        override fun interrupt() { events += "interrupt@" + System.nanoTime() }
        override fun kill() { events += "kill@" + System.nanoTime(); if (alive) { alive = false; exit?.invoke(130) } }
    }

    class StubLocal(private val endsOnInterrupt: Boolean = false) : CodeLocalRunning {
        val started = CopyOnWriteArrayList<CodeLocalRunRequest>()
        val runs = CopyOnWriteArrayList<StubRun>()
        override suspend fun start(request: CodeLocalRunRequest, output: (ByteArray) -> Unit, onExit: (Int) -> Unit): CodeLocalRun {
            started += request
            val stub = StubRun().also { runs += it }
            stub.exit = onExit
            output("armed\r\n".toByteArray())
            if (endsOnInterrupt) {
                return object : CodeLocalRun by stub {
                    override fun interrupt() { stub.interrupt(); stub.alive = false; onExit(130) }
                }
            }
            return stub
        }
    }

    /** SE_JOB_WAIT answers queued by the test; an empty queue waits 20 ms and answers nothing new. */
    class StubPort : CodeJobPort {
        val answers = LinkedBlockingQueue<String>()
        val cancelled = CopyOnWriteArrayList<Long>()
        override fun wait(job: Long, afterSeq: Long, timeoutMs: Int): String =
            answers.poll(20, TimeUnit.MILLISECONDS) ?: """{"seq":$afterSeq,"state":"running"}"""
        override fun cancel(job: Long) {
            cancelled += job
            answers += """{"seq":99,"state":"done","status":5,"result":{"failure":"cancelled","message":"x"}}"""
        }
    }

    class StubEngine(val port: StubPort = StubPort()) : CodeRunEngine {
        var suggestions: List<CodeRunSuggestion> = emptyList()
        var tools: Set<String> = emptySet()
        val requests = CopyOnWriteArrayList<JsonObject>()
        val inputs = CopyOnWriteArrayList<String>()
        var refuse: CodeNative.BridgeException? = null
        override suspend fun prepare() = true
        override suspend fun suggest(): List<CodeRunSuggestion> = suggestions
        override suspend fun deviceTools(tools: Set<String>): Set<String> = tools.intersect(this.tools)
        override suspend fun startRemote(request: JsonObject): Long { refuse?.let { throw it }; requests += request; return 7 }
        override fun stream(job: Long) = CodeJobStream(job, 250, port, Dispatchers.IO)
        override fun input(job: Long, bytes: ByteArray) { inputs += String(bytes) }
        override fun resize(job: Long, columns: Int, rows: Int) { inputs += "resize:$columns x $rows" }
    }

    private fun controller(
        guestRoot: String? = "/var/senko/shared/Code/p",
        local: CodeLocalRunning = StubLocal(),
        engine: CodeRunEngine = StubEngine(),
        save: suspend () -> Boolean = { true },
        graceMs: Long = CodeRunController.STOP_GRACE_MS,
    ) = onMain {
        CodeRunController(project, "Demo", guestRoot, settings, machines, save, local, engine,
            variables = { mapOf("GH_TOKEN" to "x_t9c") }, deviceId = { "device-1" }, scope = scope, io = Dispatchers.IO, stopGraceMs = graceMs)
    }

    private fun command(text: String, target: CodeRunTarget = CodeRunTarget.Device) = newRunCommand("t", text, target)

    // Containment of what reaches a run

    /** The environment a local run gets is the Code shell's allowlist: no GitHub token by name or value, no SSH agent, no managed key. */
    @Test fun testLocalEnvironmentIsTheAllowlist() {
        val github = ServiceIntegration("github", "GitHub", "", listOf("GH_TOKEN", "GITHUB_TOKEN"), "", "", "", "", "")
        val env = CodeLocalRunner.environment(mapOf("GH_TOKEN" to "x_t9c_token", "GITHUB_TOKEN" to "y", "SSH_AUTH_SOCK" to "/s",
            "TYPESAFE_API_KEY" to "tsk", "MY_ALIAS" to "x_t9c_token", "OTHER" to "1", "PATH" to "/bin", "HOME" to "/root"),
            listOf(github), "/home/senko-code/abc")
        for (name in listOf("GH_TOKEN", "GITHUB_TOKEN", "SSH_AUTH_SOCK", "TYPESAFE_API_KEY", "MY_ALIAS", "OTHER")) assertFalse(name, name in env)
        assertFalse(env.values.any { "x_t9c_token" in it })
        assertEquals("/home/senko-code/abc", env["HOME"])
        assertEquals("0", env["GIT_TERMINAL_PROMPT"])
        assertEquals("/dev/null", env["GIT_CONFIG_GLOBAL"])
        assertEquals("1", env["GIT_CONFIG_NOSYSTEM"])
        assertEquals("/tmp", env["TMPDIR"])
        assertEquals("/bin", env["PATH"])
    }

    // What never runs

    @Test fun testProjectOutsideTheRuntimeHasNoLocalRuns() {
        val local = StubLocal()
        val run = controller(guestRoot = null, local = local)
        assertFalse(run.localRunsAvailable)
        val cmd = command("touch made.txt")
        assertEquals(CodeRunProblem.NoLocalRuns, onMain { run.blocked(cmd, CodeRunTarget.Device) })
        onMain { run.run(cmd, CodeRunTarget.Device) }
        assertEquals(CodeRunState.Failed(CodeRunProblem.NoLocalRuns), onMain { run.state })
        assertTrue(local.started.isEmpty())
    }

    @Test fun testStopWhileSavingRunsNothing() {
        val gate = CompletableDeferred<Unit>()
        val local = StubLocal()
        val engine = StubEngine()
        val run = controller(local = local, engine = engine, save = { gate.await(); true })
        onMain { run.start(command("echo hi"), CodeRunTarget.Device) }
        waitUntil("saving") { run.state == CodeRunState.Saving }
        onMain { run.stop() }
        gate.complete(Unit)
        waitUntil("ended") { !run.state.isActive }
        assertEquals(CodeRunState.Failed(CodeRunProblem.StoppedBeforeStart), onMain { run.state })
        assertTrue(local.started.isEmpty())
        // The same on a machine: no request reaches the engine.
        val gate2 = CompletableDeferred<Unit>()
        val run2 = controller(local = local, engine = engine, save = { gate2.await(); true })
        onMain { run2.start(command("echo hi", CodeRunTarget.Machine(machine.id)), CodeRunTarget.Machine(machine.id)) }
        waitUntil("saving") { run2.state == CodeRunState.Saving }
        onMain { run2.stop() }
        gate2.complete(Unit)
        waitUntil("ended") { !run2.state.isActive }
        assertTrue(engine.requests.isEmpty())
    }

    @Test fun testFailedSaveRunsNothing() {
        val local = StubLocal()
        val engine = StubEngine()
        val run = controller(local = local, engine = engine, save = { false })
        onMain { run.run(command("echo hi"), CodeRunTarget.Device) }
        assertEquals(CodeRunState.Failed(CodeRunProblem.SaveFailed), onMain { run.state })
        onMain { run.run(command("echo hi"), CodeRunTarget.Machine(machine.id)) }
        assertEquals(CodeRunState.Failed(CodeRunProblem.SaveFailed), onMain { run.state })
        assertTrue(local.started.isEmpty() && engine.requests.isEmpty())
    }

    @Test fun testRemovedMachineAndBadCommandRunNothing() {
        val engine = StubEngine()
        val run = controller(engine = engine)
        val gone = CodeRunTarget.Machine(UUID.randomUUID())
        onMain { run.run(command("echo", gone), gone) }
        assertEquals(CodeRunState.Failed(CodeRunProblem.MachineMissing), onMain { run.state })
        onMain { run.run(command("a\u0000b"), CodeRunTarget.Device) }
        assertEquals(CodeRunState.Failed(CodeRunProblem.Refused), onMain { run.state })
        assertTrue(engine.requests.isEmpty())
    }

    // Suggestions

    @Test fun testSuggestionsAreDataAndHiddenOnceSaved() {
        val engine = StubEngine()
        engine.suggestions = CodeRunSuggestion.decode("""[
            {"title":"cargo test","command":"cargo test","target":"device","needsEdit":false,"kind":"cargoTest","name":"cargo"},
            {"title":"npm run lint","command":"npm run lint","target":"device","needsEdit":false,"kind":"npmScript","name":"lint"},
            {"title":"./gradlew test","command":"./gradlew test","target":"machine","needsEdit":false,"kind":"gradleTest","name":"."},
            {"title":"x","command":"rm -rf /","target":"device","needsEdit":false,"kind":"somethingNew","name":"x"}]""")
        engine.tools = setOf("npm")
        val local = StubLocal()
        val run = controller(engine = engine, local = local)
        onMain { run.loadSuggestions() }
        val shown = onMain { run.visibleSuggestions }
        assertEquals(listOf("cargo test", "npm run lint", "./gradlew test"), shown.map { it.command })
        assertEquals(CodeRunSuggestionBlock.MissingTool("cargo"), onMain { run.unavailableReason(shown[0]) })
        assertNull(onMain { run.unavailableReason(shown[1]) })
        assertNull(onMain { run.unavailableReason(shown[2]) })
        assertTrue("showing suggestions runs nothing", local.started.isEmpty() && engine.requests.isEmpty())
        onMain { run.commands.save(newRunCommand("Lint", "npm run lint", CodeRunTarget.Device)) }
        assertEquals(listOf("cargo test", "./gradlew test"), onMain { run.visibleSuggestions }.map { it.command })
        // Without local runs, device suggestions say so.
        val outside = controller(guestRoot = null, engine = engine)
        onMain { outside.loadSuggestions() }
        assertEquals(CodeRunSuggestionBlock.NoLocalRuns, onMain { outside.unavailableReason(outside.visibleSuggestions.first()) })
    }

    // Saved commands

    @Test fun testSavedCommandsPersistInProjectSettings() {
        val store = onMain { CodeRunCommandStore(project, settings) }
        val a = newRunCommand("Tests", "npm test", CodeRunTarget.Device)
        val b = newRunCommand("Build", "make", CodeRunTarget.Machine(machine.id))
        assertTrue(onMain { store.save(a) && store.save(b) })
        assertFalse("a bad command isn't saved", onMain { store.save(newRunCommand("x", "  ", CodeRunTarget.Device)) })
        val again = onMain { CodeRunCommandStore(project, settings) }
        assertEquals(listOf(a, b), onMain { again.commands })
        assertEquals(CodeRunTarget.Machine(machine.id), onMain { again.commands[1].target })
        assertTrue(onMain { again.save(a.copy(command = "npm test -- --ci")) })
        assertEquals("npm test -- --ci", onMain { again.command(a.key)?.command })
        assertTrue(onMain { again.delete(b.key) })
        assertEquals(listOf(a.key), onMain { CodeRunCommandStore(project, settings).commands.map { it.key } })
        // Task 4b's shape (no id) reads with an id derived from its fields, the same each time; a repeated id keeps the first.
        settings.update(project) { it.copy(runCommands = listOf(CodeRunCommand("Old", "swift test"), CodeRunCommand("Old", "swift test"),
            CodeRunCommand("X", "x", null, "not-a-uuid"))) }
        val old = onMain { CodeRunCommandStore(project, settings).commands }
        assertEquals(2, old.size)
        assertEquals(CodeRunCommand.derivedId("Old", "swift test", null), old[0].key)
        assertEquals(old.map { it.key }, onMain { CodeRunCommandStore(project, settings).commands.map { it.key } })
        // A machine id that isn't a UUID is a removed machine, never this device.
        assertTrue(CodeRunCommand("x", "x", "nonsense").target is CodeRunTarget.Machine)
        // At most 50.
        val many = onMain { CodeRunCommandStore(project, settings) }
        repeat(60) { onMain { many.save(newRunCommand("c$it", "echo $it", CodeRunTarget.Device)) } }
        assertEquals(CodeRunCommandStore.MAX_COMMANDS, onMain { many.commands.size })
    }

    // Ends

    @Test fun testRemoteEndingsDecodeAsTheirOwnAnswers() {
        fun end(status: Int, json: String, running: Boolean = false, progressed: Boolean = false) =
            CodeRunProblem.ending(status, json, running, progressed)
        assertEquals(CodeRunState.Finished(3, null), end(0, """{"exit":3}""", running = true))
        assertEquals(CodeRunState.Finished(null, "TERM"), end(0, """{"exit":null,"signal":"TERM"}""", running = true))
        assertEquals(CodeRunState.Finished(null, null), end(0, """{"exit":null}"""))
        val network = """{"failure":"network","message":"x"}"""
        assertEquals("no progress: never connected, nothing ran", CodeRunState.Failed(CodeRunProblem.Network), end(5, network))
        assertEquals("past connecting the command may have started", CodeRunState.Failed(CodeRunProblem.ConnectionLost), end(5, network, progressed = true))
        assertEquals(CodeRunState.Failed(CodeRunProblem.ConnectionLost), end(5, network, running = true, progressed = true))
        assertEquals(CodeRunState.Failed(CodeRunProblem.HostKeyChanged), end(1, """{"failure":"hostKeyChanged","detail":{"host":"h","port":22,"expected":"a","actual":"b"}}"""))
        assertEquals(CodeRunState.Failed(CodeRunProblem.HostKeyUnknown), end(1, """{"failure":"hostKeyUnknown"}"""))
        assertEquals(CodeRunState.Failed(CodeRunProblem.NotMirror), end(1, """{"failure":"notMirror"}"""))
        assertEquals(CodeRunState.Failed(CodeRunProblem.StoppedBeforeStart), end(1, """{"failure":"cancelled"}"""))
        assertEquals(CodeRunState.Failed(CodeRunProblem.Refused), end(1, """{"failure":"invalid"}""", progressed = true))
        assertEquals(CodeRunState.Failed(CodeRunProblem.Conflict(listOf("a/b"))), end(1, """{"failure":"conflict","detail":{"paths":["a/b"]}}"""))
        assertEquals(CodeRunState.Failed(CodeRunProblem.Other), end(1, """{"failure":"somethingElse"}"""))
        assertEquals(CodeRunState.Failed(CodeRunProblem.Other), end(0, "not json"))
        assertTrue(CodeRunProblem.HostKeyChanged.opensMachines && CodeRunProblem.Auth.opensMachines && !CodeRunProblem.Network.opensMachines)
    }

    // Stop

    /** Stop sends the interrupt at once and kills only after the grace; the constant is the engine's 3 s. */
    @Test fun testStopLocalSendsInterruptThenKill() {
        assertEquals(3_000L, CodeRunController.STOP_GRACE_MS)
        val local = StubLocal()
        val run = controller(local = local, graceMs = 400)
        onMain { run.start(command("trap '' INT; sleep 60"), CodeRunTarget.Device) }
        waitUntil("running") { run.state == CodeRunState.Running }
        val stopped = System.nanoTime()
        onMain { run.stop() }
        assertEquals(CodeRunState.Stopping, onMain { run.state })
        waitUntil("ended") { !run.state.isActive }
        val events = local.runs.single().events
        val interrupt = events.first { it.startsWith("interrupt@") }.substringAfter('@').toLong()
        val kill = events.first { it.startsWith("kill@") }.substringAfter('@').toLong()
        assertTrue("interrupt first, at once", interrupt - stopped < 200_000_000)
        assertTrue("kill after the grace: ${(kill - interrupt) / 1_000_000} ms", kill - interrupt >= 380_000_000)
        assertEquals(CodeRunState.Finished(null, "KILL"), onMain { run.state })
        // A command that honours the interrupt ends with it, never a kill.
        val honours = StubLocal(endsOnInterrupt = true)
        val second = controller(local = honours, graceMs = 400)
        onMain { second.start(command("sleep 60"), CodeRunTarget.Device) }
        waitUntil("running") { second.state == CodeRunState.Running }
        onMain { second.stop() }
        waitUntil("ended") { !second.state.isActive }
        Thread.sleep(600)
        assertEquals(CodeRunState.Finished(130, "INT"), onMain { second.state })
        assertTrue(honours.runs.single().events.none { it.startsWith("kill@") })
    }

    /** A run started by a tap belongs to the controller: the caller's scope going away (a dialog, the tab) doesn't stop it. */
    @Test fun testRunOutlivesItsCaller() {
        val local = StubLocal()
        val run = controller(local = local)
        val caller = CoroutineScope(SupervisorJob() + main)
        caller.launch { run.start(command("sleep 60"), CodeRunTarget.Device) }
        waitUntil("running") { run.state == CodeRunState.Running }
        caller.cancel()
        Thread.sleep(200)
        assertEquals(CodeRunState.Running, onMain { run.state })
        // Closing the project stops it at once (no grace).
        onMain { run.close() }
        waitUntil("closed", 2_000) { !run.state.isActive }
        assertTrue(local.runs.single().events.any { it.startsWith("kill@") })
    }

    // Machines

    private fun answer(seq: Int, out: String? = null, progress: String? = null, done: String? = null): String = buildString {
        append("{\"seq\":$seq")
        out?.let { append(",\"out\":\"" + Base64.getEncoder().encodeToString(it.toByteArray()) + "\"") }
        progress?.let { append(",\"progress\":$it") }
        if (done != null) append(",\"state\":\"done\",$done") else append(",\"state\":\"running\"")
        append("}")
    }

    /** Save, then one job that syncs and runs; typing only once `running` came; the end's exit code. */
    @Test fun testMachineRunSyncsRunsAndEnds() {
        val engine = StubEngine()
        val run = controller(engine = engine)
        val target = CodeRunTarget.Machine(machine.id)
        onMain { run.start(command("printf 'a\\nb\\n'; exit 3", target), target) }
        waitUntil("request") { engine.requests.isNotEmpty() }
        val request = engine.requests.single()
        assertEquals(machine.engineForm(), request["machine"])
        val mirror = request["mirror"] as JsonObject
        assertEquals(JsonPrimitive(project.raw.lowercase()), mirror["projectId"])
        assertEquals(JsonPrimitive("device-1"), mirror["deviceId"])
        assertEquals(JsonPrimitive("Demo"), mirror["name"])
        assertEquals(JsonPrimitive("printf 'a\\nb\\n'; exit 3"), request["command"])
        assertFalse("no environment is sent", request.containsKey("env"))
        engine.port.answers += answer(1, progress = """{"phase":"syncing","done":1,"total":4}""")
        waitUntil("syncing") { run.state is CodeRunState.Syncing }
        onMain { run.send("early".toByteArray()) }
        engine.port.answers += answer(2, progress = """{"phase":"running","done":0,"total":0}""")
        waitUntil("running") { run.state == CodeRunState.Running }
        onMain { run.send("typed".toByteArray()) }
        engine.port.answers += answer(3, out = "a\r\nb\r\n")
        engine.port.answers += answer(4, done = """"status":0,"result":{"exit":3}""")
        waitUntil("ended") { !run.state.isActive }
        assertEquals(CodeRunState.Finished(3, null), onMain { run.state })
        waitUntil("typed sent") { engine.inputs.contains("typed") }
        assertFalse("bytes typed before running are not sent", engine.inputs.contains("early"))
        assertTrue(onMain { run.hasOutput })
        assertEquals(CodeRunMachineShown.of(machine), onMain { run.current?.machine })
    }

    /** The changed host key stops before anything runs; a drop after connecting says the command may still be running. */
    @Test fun testMachineFailuresAreTheirOwnNotices() {
        val engine = StubEngine()
        val run = controller(engine = engine)
        val target = CodeRunTarget.Machine(machine.id)
        engine.refuse = CodeNative.BridgeException(CodeNative.INVALID, "badRequest", "x", 0)
        onMain { run.run(command("echo", target), target) }
        assertEquals(CodeRunState.Failed(CodeRunProblem.Other), onMain { run.state })
        engine.refuse = null
        onMain { run.start(command("echo", target), target) }
        waitUntil("request") { engine.requests.isNotEmpty() }
        engine.port.answers += answer(1, done = """"status":1,"result":{"failure":"hostKeyChanged","message":"x"}""")
        waitUntil("ended") { !run.state.isActive }
        assertEquals(CodeRunState.Failed(CodeRunProblem.HostKeyChanged), onMain { run.state })
        assertFalse(onMain { run.hasOutput })
        onMain { run.start(command("echo", target), target) }
        waitUntil("request 2") { engine.requests.size == 2 }
        engine.port.answers += answer(1, progress = """{"phase":"syncing","done":4,"total":4}""")
        engine.port.answers += answer(2, done = """"status":1,"result":{"failure":"network","message":"x"}""")
        waitUntil("ended 2") { !run.state.isActive }
        assertEquals(CodeRunState.Failed(CodeRunProblem.ConnectionLost), onMain { run.state })
    }

    /**
     * Run again runs exactly what the output panel shows: the run's own command text on its own target. The saved command
     * edited since doesn't change it; a machine whose name or address changed since (or that was removed) disables it.
     */
    @Test fun testRunAgainRunsWhatIsShown() {
        val engine = StubEngine()
        val run = controller(engine = engine)
        val target = CodeRunTarget.Machine(machine.id)
        val saved = command("make test", target)
        onMain { run.commands.save(saved) }
        onMain { run.start(saved, target) }
        waitUntil("request") { engine.requests.size == 1 }
        engine.port.answers += answer(1, done = """"status":0,"result":{"exit":0}""")
        waitUntil("ended") { !run.state.isActive }
        onMain { run.commands.save(saved.copy(command = "make deploy")) }
        assertEquals("make test", onMain { run.current?.command?.command })
        assertNull(onMain { run.againBlock() })
        onMain { run.runAgain() }
        waitUntil("request 2") { engine.requests.size == 2 }
        assertEquals(JsonPrimitive("make test"), engine.requests[1]["command"])
        engine.port.answers += answer(1, done = """"status":0,"result":{"exit":0}""")
        waitUntil("ended 2") { !run.state.isActive }
        machines.value = listOf(machine.copy(host = "10.0.0.9"))
        assertEquals(CodeRunAgainBlock.MACHINE_CHANGED, onMain { run.againBlock() })
        onMain { run.runAgain() }
        Thread.sleep(200)
        assertEquals("nothing ran on a machine not shown", 2, engine.requests.size)
        machines.value = emptyList()
        assertEquals(CodeRunAgainBlock.MACHINE_CHANGED, onMain { run.againBlock() })
    }

    @Test fun testLostJobIsLost() {
        val port = object : CodeJobPort {
            override fun wait(job: Long, afterSeq: Long, timeoutMs: Int): String = throw CodeNative.BridgeException(CodeNative.HANDLE, "noJob", "", 0)
            override fun cancel(job: Long) {}
        }
        val engine = StubEngine(StubPort())
        val lostEngine = object : CodeRunEngine by engine { override fun stream(job: Long) = CodeJobStream(job, 250, port, Dispatchers.IO) }
        val run = controller(engine = lostEngine)
        val target = CodeRunTarget.Machine(machine.id)
        onMain { run.start(command("echo", target), target) }
        waitUntil("ended") { !run.state.isActive }
        assertEquals(CodeRunState.Lost, onMain { run.state })
        assertNotNull(onMain { run.current })
    }

    // Final fix wave

    /** Ruling 11: Run again is off once the machine's work folder or account changed, not only its name or address. */
    @Test fun testRunAgainIsOffWhenTheWorkFolderChanged() {
        val engine = StubEngine()
        val run = controller(engine = engine)
        val target = CodeRunTarget.Machine(machine.id)
        onMain { run.start(command("make test", target), target) }
        waitUntil("request") { engine.requests.size == 1 }
        engine.port.answers += answer(1, done = """"status":0,"result":{"exit":0}""")
        waitUntil("ended") { !run.state.isActive }
        assertNull(onMain { run.againBlock() })
        machines.value = listOf(machine.copy(workFolder = "~/elsewhere"))
        assertEquals("another mirror is another place to run", CodeRunAgainBlock.MACHINE_CHANGED, onMain { run.againBlock() })
        machines.value = listOf(machine.copy(user = "root"))
        assertEquals(CodeRunAgainBlock.MACHINE_CHANGED, onMain { run.againBlock() })
        machines.value = listOf(machine)
        assertNull(onMain { run.againBlock() })
    }

    /** Ruling 18: a Stop while the command was being started on the machine never says "Nothing ran". */
    @Test fun testStopWhileStartingNeverSaysNothingRan() {
        val port = object : CodeJobPort {
            val answers = LinkedBlockingQueue<String>()
            override fun wait(job: Long, afterSeq: Long, timeoutMs: Int): String =
                answers.poll(20, TimeUnit.MILLISECONDS) ?: """{"seq":$afterSeq,"state":"running"}"""
            // The engine's answer to a stop while the command is being started: it may be running (`network`).
            override fun cancel(job: Long) { answers += """{"seq":99,"state":"done","status":5,"result":{"failure":"network","message":"x"}}""" }
        }
        val engine = StubEngine(StubPort())
        val starting = object : CodeRunEngine by engine { override fun stream(job: Long) = CodeJobStream(job, 250, port, Dispatchers.IO) }
        val run = controller(engine = starting)
        val target = CodeRunTarget.Machine(machine.id)
        onMain { run.start(command("make", target), target) }
        waitUntil("request") { engine.requests.isNotEmpty() }
        port.answers += answer(1, progress = """{"phase":"syncing","done":4,"total":4}""")
        waitUntil("syncing") { run.state is CodeRunState.Syncing }
        onMain { run.stop() }
        waitUntil("ended") { !run.state.isActive }
        assertEquals(CodeRunState.Failed(CodeRunProblem.StoppedWhileStarting), onMain { run.state })
    }

    /** Ruling 16: output waiting for the main thread is bounded (oldest dropped, said once), drained in pieces, exit last. */
    @Test fun testOutputPumpBoundsWhatWaitsAndKeepsTheExitLast() {
        val posted = java.util.ArrayDeque<() -> Unit>()
        val delivered = mutableListOf<Pair<Int, Boolean>>()
        var lastByte = 0
        val ends = mutableListOf<String>()
        val pump = CodeRunOutputPump(post = { posted += it }, deliver = { bytes, skipped ->
            delivered += bytes.size to skipped
            if (bytes.isNotEmpty()) lastByte = bytes.last().toInt()
            ends += "out"
        }, exited = { ends += "exit:$it" })
        val chunk = ByteArray(8 * 1024) { 1 }
        repeat(400) { pump.output(chunk) }  // 3.2 MiB with nothing drained yet
        pump.output(byteArrayOf(9))
        pump.exited(0)
        assertEquals("one drain waits at a time", 1, posted.size)
        assertTrue("what waits never passes the cap", pump.pendingBytesForTests <= CodeRunOutputPump.CAP)
        while (posted.isNotEmpty()) posted.poll()!!.invoke()
        assertTrue("every piece is bounded", delivered.all { it.first <= CodeRunOutputPump.CHUNK })
        assertTrue("the first piece says output was skipped", delivered.first().second)
        assertEquals("said once", 1, delivered.count { it.second })
        assertEquals("the newest byte arrives", 9, lastByte)
        assertEquals("the exit comes after the last output", "exit:0", ends.last())
        assertEquals(1, ends.count { it.startsWith("exit") })
    }
}
