package com.usesenko.app.code.core

import com.usesenko.app.R
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.CodeHostKeyQuestion
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.ui.CodeServerMessages
import com.usesenko.app.code.ui.CodeServerStartCard
import java.io.File
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.Executors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Phase 5 Android-A: the language service over the bridge, the start card's contract (plan only on open, read to the
 * end, re-armed after a change, single-flight, bound by value, stale shows the card again, restored is inert), the chip,
 * each refusal's words, the host's stops (project close, background, host keys, a machine edit), the wait loop's thread,
 * and the background rule with an injected clock and a fake keep-awake. Machine-facing calls go to a scripted fake
 * ([FakeLspBackend]) that behaves like the engine (STOP reports `stopped` itself; with `waitMs` it returns only after the
 * close). Everything the service does runs on one "main" thread of the test's own. The fallback and the editor run on the
 * real engine in the instrumented CodeLanguageServiceDeviceTest. iOS twin: SenkoTests/Code/CodeLanguageServiceTests.swift.
 */
class CodeLanguageServiceTest {
    private lateinit var base: File
    private val mainExecutor = Executors.newSingleThreadExecutor { Thread(it, MAIN) }
    private val main = mainExecutor.asCoroutineDispatcher()
    private var clock = 0L
    private val services = mutableListOf<CodeLanguageService>()
    private val machine = BuildMachine(UUID.fromString("6F1F3C1E-0000-4000-8000-000000000001"), "Test Mac", "127.0.0.1", 2222, "me")

    @Before fun setUp() {
        base = Files.createTempDirectory("CodeLanguageServiceTest").toFile().canonicalFile
        clock = 0
    }

    @After fun tearDown() {
        runBlocking(main) { services.forEach { it.close() } }
        mainExecutor.shutdown()
        base.deleteRecursively()
    }

    private fun test(body: suspend CoroutineScope.() -> Unit) = runBlocking(main) { body() }

    // Fixtures

    private suspend fun service(
        fake: FakeLspBackend,
        machines: () -> List<BuildMachine> = { listOf(machine) },
        limitMs: Long = 200,
        now: () -> Long = { System.nanoTime() / 1_000_000 },
        holder: CodeBackgroundHolder = FakeBackgroundTime().holder,
        graceMs: Long = 3_000,
    ): CodeLanguageService {
        val service = CodeLanguageService(CodeProjectId.random(), "Demo", fake, CodeProjectSettingsStore(base), machines,
            deviceId = { "device-1" }, backgroundLimitMs = limitMs, now = now, holder = holder, stopGraceMs = graceMs,
            main = main, io = Dispatchers.IO, cardClock = { clock })
        services += service
        service.loadServers()
        return service
    }

    /** A service with Python on the test machine and a card for it, opened (planned) and read whole, past its wait. */
    private suspend fun readyCard(fake: FakeLspBackend): Pair<CodeLanguageService, CodeServerStartCard> {
        val service = service(fake)
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        assertEquals(CodeServerStartCard.Phase.Ready, card.phase)
        read(card)
        return service to card
    }

    private fun read(card: CodeServerStartCard) {
        card.laidOut(card.version)
        card.commandSeen(top = true, end = false, version = card.version)
        card.commandSeen(top = false, end = true, version = card.version)
        clock += 1_001
    }

    private suspend fun waitFor(timeoutMs: Long = 5_000, condition: () -> Boolean): Boolean {
        val end = System.nanoTime() + timeoutMs * 1_000_000
        while (System.nanoTime() < end) {
            if (condition()) return true
            delay(20)
        }
        return condition()
    }

    // Plan only on open

    @Test fun planIsCalledOnlyWhenACardOpens() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        // The catalogue, the status, choosing a machine and making a card ask the machine nothing.
        assertEquals(CodeServerStatus.NotSetUp("Pyright"), service.status("python"))
        service.choose(machine.id, "python")
        assertEquals(CodeServerStatus.NotStarted("Pyright", "Test Mac"), service.status("python"))
        val card = service.startCard("python")!!
        assertEquals(CodeServerStartCard.Phase.Idle, card.phase)
        assertEquals("no plan before the card opens", 0, fake.count(CodeNative.LSP_PLAN))
        card.open()
        assertEquals("opening the card plans once", 1, fake.count(CodeNative.LSP_PLAN))
        card.open()
        assertEquals("once per card", 1, fake.count(CodeNative.LSP_PLAN))
        assertEquals("a plan starts nothing", 0, fake.count(CodeNative.LSP_START))
        // The machine choice lives in app data, not in the project, schema 3.
        val saved = CodeProjectSettingsStore(base).settings(service.project)
        assertEquals(machine.id.toString().uppercase(), saved.serverHosts["python"])
        assertEquals(3, saved.schema)
        assertEquals(listOf(CodeNative.LSP_SERVERS, CodeNative.LSP_PLAN), fake.actions())
    }

    // The button's gates

    @Test fun startDisabledUntilTheWholeCommandWasShown() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        service.choose(machine.id, "python")
        // A long command: its top on screen first, its end only after scrolling.
        val card = service.startCard("python")!!
        card.open()
        val version = card.version
        card.laidOut(version)
        clock += 5_000
        card.commandVisibility(top = true, end = false, version = version)
        assertFalse("laid out and armed, the top read, the end not yet", card.canStart(version))
        card.start(version)
        assertEquals("a tap before the end was shown does nothing", 0, fake.count(CodeNative.LSP_START))
        card.commandVisibility(top = false, end = true, version = version)
        assertTrue("scrolled to the end after the top", card.canStart(version))
        assertFalse("a tap drawn from another version does nothing", card.canStart(version + 1))
        // A short command: both edges on screen at its first report; Start comes on by itself after the wait.
        val short = service.startCard("python")!!
        short.open()
        short.laidOut(short.version)
        short.commandVisibility(top = true, end = true, version = short.version)
        assertFalse("still inside its one-second wait", short.canStart(short.version))
        clock += 1_001
        assertTrue(short.canStart(short.version))
        // Never on screen: never on.
        val unseen = service.startCard("python")!!
        unseen.open()
        unseen.laidOut(unseen.version)
        clock += 5_000
        assertFalse(unseen.canStart(unseen.version))
    }

    @Test fun startWaitsOneSecondAfterLayout() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        card.laidOut(card.version)
        card.commandSeen(top = true, end = true, version = card.version)
        card.commandSeen(top = false, end = true, version = card.version)
        clock += 900
        assertFalse(card.canStart(card.version))
        card.start(card.version)
        assertEquals(0, fake.count(CodeNative.LSP_START))
        clock += 200
        assertTrue(card.canStart(card.version))
    }

    @Test fun doubleTapStartsOnce() = test {
        val fake = FakeLspBackend().apply { startDelayMs = 300 }
        val (_, card) = readyCard(fake)
        val version = card.version
        listOf(async { card.start(version) }, async { card.start(version) }).awaitAll()
        card.start(version)
        assertEquals("one tap's start, however many taps", 1, fake.count(CodeNative.LSP_START))
        assertEquals(CodeServerStartCard.Phase.Started(7), card.phase)
    }

    // Bound by value; stale

    @Test fun theShownPlanIsThePlanStarted() = test {
        val fake = FakeLspBackend()
        val (service, card) = readyCard(fake)
        card.start(card.version)
        val request = fake.requests(CodeNative.LSP_START).single()
        val plan = request["plan"] as JsonObject
        assertEquals("the plan the card showed goes back unchanged", FakeLspBackend.planObject, plan)
        assertEquals("pyright", (request["server"] as JsonPrimitive).content)
        assertEquals(machine.id.toString().lowercase(), ((request["machine"] as JsonObject)["id"] as JsonPrimitive).content)
        assertEquals("device-1", ((request["mirror"] as JsonObject)["deviceId"] as JsonPrimitive).content)
        assertEquals(CodeServerStatus.Running("Pyright", "Test Mac", CodeLspState.Starting), service.status("python"))
    }

    @Test fun stalePlanShowsTheCardAgainAndStartsNothing() = test {
        val fake = FakeLspBackend().apply { startFailures += stale() }
        val (_, card) = readyCard(fake)
        val first = card.version
        card.start(first)
        assertEquals(1, fake.count(CodeNative.LSP_START))
        assertEquals("planned again", 2, fake.count(CodeNative.LSP_PLAN))
        assertEquals("shown again, not started", CodeServerStartCard.Phase.Ready, card.phase)
        assertEquals(first + 1, card.version)
        assertTrue("it says it changed", card.changed)
        assertFalse("to be read again", card.readEnd)
        assertFalse(card.canStart(card.version))
        card.start(first)
        card.start(card.version)
        assertEquals("nothing starts until the new version is read and tapped", 1, fake.count(CodeNative.LSP_START))
        read(card)
        card.start(card.version)
        assertEquals(2, fake.count(CodeNative.LSP_START))
        assertEquals(CodeServerStartCard.Phase.Started(7), card.phase)
    }

    @Test fun restoredCardIsInert() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        val card = service.restoredCard(CodeServerStartCard.Purpose.Start, service.rows.first(), machine, "python")
        card.open()
        assertEquals(CodeServerStartCard.Phase.Restored, card.phase)
        assertEquals("opening a restored card asks nothing", 0, fake.count(CodeNative.LSP_PLAN))
        read(card)
        card.start(card.version)
        assertEquals("nothing on it acts", 0, fake.count(CodeNative.LSP_START))
        card.checkAgain()
        assertEquals("Check again plans it anew", 1, fake.count(CodeNative.LSP_PLAN))
        assertEquals(CodeServerStartCard.Phase.Ready, card.phase)
        assertEquals(0, fake.count(CodeNative.LSP_START))
    }

    @Test fun editedMachineStopsTheCard() = test {
        val fake = FakeLspBackend()
        var list = listOf(machine)
        val service = service(fake, machines = { list })
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        read(card)
        list = listOf(machine.copy(host = "127.0.0.2"))
        card.start(card.version)
        assertEquals(CodeServerStartCard.Phase.Refused(CodeServerRefusal.MachineChanged), card.phase)
        assertEquals(0, fake.count(CodeNative.LSP_START))
    }

    // Refusals

    @Test fun eachRefusalShowsItsExplanation() = test {
        val cases = listOf(
            failure("noServer") to CodeServerRefusal.NoServer,
            failure("badPath", """{"pathEntry":"empty"}""") to CodeServerRefusal.BadPath("empty"),
            failure("badPath", """{"pathEntry":"relative"}""") to CodeServerRefusal.BadPath("relative"),
            failure("badPath", """{"pathEntry":"project"}""") to CodeServerRefusal.BadPath("project"),
            failure("badPath", """{"pathEntry":"unreadable"}""") to CodeServerRefusal.BadPath("unreadable"),
            failure("badPath") to CodeServerRefusal.BadPath(null),
            failure("hostKeyUnknown", """{"host":"127.0.0.1","port":2222,"fingerprint":"SHA256:abc"}""") to null,
            failure("hostKeyChanged", """{"host":"127.0.0.1","port":2222,"expected":"SHA256:a","actual":"SHA256:b"}""") to null,
            failure("starting") to CodeServerRefusal.Starting,
            failure("busy") to CodeServerRefusal.Busy,
            CodeNative.BridgeException(CodeNative.LIMIT, "limit", "x", 0) to CodeServerRefusal.Limit,
            failure("notConfigured") to CodeServerRefusal.NotConfigured,
            failure("network") to CodeServerRefusal.Network,
            failure("auth") to CodeServerRefusal.Auth,
            failure("invalid") to CodeServerRefusal.Invalid,
            failure("notMirror") to CodeServerRefusal.NotMirror,
            failure("conflict", """{"paths":["a.py"]}""") to CodeServerRefusal.Conflict(listOf("a.py")),
        )
        val texts = mutableSetOf<Int>()
        for ((error, expected) in cases) {
            val fake = FakeLspBackend().apply { planFailure = error }
            val service = service(fake)
            service.choose(machine.id, "python")
            val card = service.startCard("python")!!
            card.open()
            val refusal = (card.phase as CodeServerStartCard.Phase.Refused).refusal
            assertEquals(error.code, refusal.code)
            if (expected != null) assertEquals(expected, refusal)
            when (refusal) {
                is CodeServerRefusal.HostKeyUnknown -> assertTrue(refusal.question is CodeHostKeyQuestion.Unknown)
                is CodeServerRefusal.HostKeyChanged -> assertTrue(refusal.question is CodeHostKeyQuestion.Changed)
                else -> Unit
            }
            val text = CodeServerMessages.refusalText(refusal, "pyright", "Pyright", "Test Mac")
            texts += text.res
            assertFalse("no PATH text in ${error.code}", text.args.any { "PATH=" in it.toString() || "/usr/bin" in it.toString() })
            if (refusal == CodeServerRefusal.NoServer) assertEquals(listOf("pyright-langserver", "Test Mac"), text.args)
            assertEquals(0, fake.count(CodeNative.LSP_START))
        }
        assertEquals("each refusal reads differently", cases.size, texts.size)
        assertEquals(R.string.code_server_refused_path_empty,
            CodeServerMessages.refusalText(CodeServerRefusal.BadPath("empty"), "pyright", "Pyright", "Test Mac").res)
        assertEquals(R.string.code_server_refused_machine_changed,
            CodeServerMessages.refusalText(CodeServerRefusal.MachineChanged, "pyright", "Pyright", "Test Mac").res)
        // A closed project's cancel is no refusal.
        val fake = FakeLspBackend().apply { planFailure = failure("cancelled") }
        val service = service(fake)
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        assertEquals(CodeServerStartCard.Phase.Declined, card.phase)
    }

    // The chip and the states

    @Test fun chipShowsHostName() = test {
        val fake = FakeLspBackend()
        val (service, card) = readyCard(fake)
        card.start(card.version)
        service.handle(listOf(CodeLspEvent.State(7, "pyright", machine.id.toString(), CodeLspState.Ready)))
        val status = service.status("python")
        assertEquals(CodeServerStatus.Running("Pyright", "Test Mac", CodeLspState.Ready), status)
        val chip = CodeServerMessages.chip(status)
        assertEquals(listOf("Pyright", "Test Mac"), chip.raw)
        assertEquals(R.string.code_server_ready, chip.parts.single().res)
        service.handle(listOf(CodeLspEvent.State(7, "pyright", null, CodeLspState.Indexing("x", 40))))
        val indexing = CodeServerMessages.chip(service.status("python")).parts.single()
        assertEquals(R.string.code_server_indexing_percent, indexing.res)
        assertTrue(indexing.args.single().toString().contains("40"))
        assertEquals(R.string.code_server_none, CodeServerMessages.chip(CodeServerStatus.NoServer).parts.single().res)
    }

    @Test fun crashLoopShowsStoppedChip() = test {
        val fake = FakeLspBackend()
        val (service, card) = readyCard(fake)
        card.start(card.version)
        for (attempt in 1..3) {
            service.handle(listOf(CodeLspEvent.State(7, "pyright", null, CodeLspState.Restarting(attempt))))
            assertEquals(R.string.code_server_restarting, CodeServerMessages.chip(service.status("python")).parts.single().res)
        }
        service.handle(listOf(CodeLspEvent.State(7, "pyright", null, CodeLspState.Stopped(CodeLspStop("restartLimit")))))
        val status = service.status("python") as CodeServerStatus.Stopped
        assertEquals(R.string.code_card_stopped, CodeServerMessages.chip(status).parts.single().res)
        assertEquals(R.string.code_server_stopped_limit, CodeServerMessages.stopped(status.stop, status.host, "Test Mac").res)
        // The log is offered, and a new start is a new card the person must open and tap.
        assertEquals("server log", service.log(7))
        assertEquals(1, fake.count(CodeNative.LSP_START))
        val again = service.startCard("python")!!
        assertEquals("nothing restarts by itself after the limit", CodeServerStartCard.Phase.Idle, again.phase)
        assertNotEquals("a host-minted id per card", card.id, again.id)
    }

    @Test fun machineHostAsksEveryTime() = test {
        val fake = FakeLspBackend()
        val (service, card) = readyCard(fake)
        card.start(card.version)
        assertEquals(1, fake.count(CodeNative.LSP_START))
        // A started card never starts again.
        card.start(card.version)
        assertEquals(1, fake.count(CodeNative.LSP_START))
        service.stop(7)
        assertTrue(waitFor { fake.count(CodeNative.LSP_STOP) == 1 })
        // The next start is another card: opened (planned) and tapped again, nothing remembered.
        val next = service.startCard("python")!!
        assertEquals(1, fake.count(CodeNative.LSP_START))
        next.open()
        assertEquals(2, fake.count(CodeNative.LSP_PLAN))
        assertEquals("opening it starts nothing", 1, fake.count(CodeNative.LSP_START))
        read(next)
        next.start(next.version)
        assertEquals(2, fake.count(CodeNative.LSP_START))
    }

    // The host's stops

    @Test fun hostStopsOnHostKeysMachineEditAndBackground() = test {
        val fake = FakeLspBackend()
        var list = listOf(machine)
        val service = service(fake, machines = { list })
        service.choose(machine.id, "python")
        suspend fun started() {
            val card = service.startCard("python")!!
            card.open()
            read(card)
            card.start(card.version)
        }
        started()
        BuildMachineStore.hostKeysChanged()
        assertTrue(waitFor { service.client("pyright")?.hostStop == CodeLanguageService.HostStop.HOST_KEYS })
        assertTrue(waitFor { fake.count(CodeNative.LSP_STOP) == 1 })

        fake.nextClient = 8
        started()
        list = listOf(machine.copy(workFolder = "~/elsewhere"))
        service.machinesChanged()
        assertEquals(CodeLanguageService.HostStop.MACHINE_CHANGED, service.client("pyright")?.hostStop)
        assertTrue(waitFor { fake.count(CodeNative.LSP_STOP) == 2 })

        list = listOf(machine)
        fake.nextClient = 9
        started()
        service.lifecycleChanged(foreground = false)
        service.lifecycleChanged(foreground = true)
        delay(400)
        assertTrue("back in time: still running", service.client("pyright")?.state?.isRunning == true)
        service.lifecycleChanged(foreground = false)
        assertTrue(waitFor { service.client("pyright")?.hostStop == CodeLanguageService.HostStop.BACKGROUND })
        assertTrue(waitFor { fake.count(CodeNative.LSP_STOP) == 3 })
    }

    @Test fun machineChangesFromTheStoreStopItsClients() = test {
        val fake = FakeLspBackend()
        val store = MutableStateFlow(listOf(machine))
        val service = CodeLanguageService(CodeProjectId.random(), "Demo", fake, CodeProjectSettingsStore(base), { store.value }, store,
            deviceId = { "device-1" }, now = { 0 }, main = main, cardClock = { clock }).also { services += it }
        service.loadServers()
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        read(card)
        card.start(card.version)
        store.value = emptyList()
        assertTrue("a removed machine's server stops", waitFor { service.client("pyright")?.hostStop == CodeLanguageService.HostStop.MACHINE_CHANGED })
        assertTrue(waitFor { fake.stopped.contains(7L) })
    }

    @Test fun projectCloseStopsTheServer() = test {
        val fake = FakeLspBackend()
        val (service, card) = readyCard(fake)
        card.start(card.version)
        service.close()
        assertTrue(waitFor { fake.stopped.contains(7L) })
        assertEquals(CodeLanguageService.HostStop.CLOSED, service.client("pyright")?.hostStop)
        assertNull("no new card once closed", service.startCard("python"))
    }

    @Test fun startComingBackAfterCloseIsStopped() = test {
        // Android keeps an unheld engine project open: a start that finishes after the workspace closed must be stopped here.
        val fake = FakeLspBackend().apply { startDelayMs = 300 }
        val (service, card) = readyCard(fake)
        val version = card.version
        val tap = launch { card.start(version) }
        delay(100)
        service.close()
        tap.join()
        assertEquals(CodeServerStartCard.Phase.Declined, card.phase)
        assertTrue("the server that came up after the close stops at once", waitFor { fake.stopped.contains(7L) })
    }

    @Test fun waitLoopRunsOnItsOwnThread() = test {
        val fake = FakeLspBackend()
        val (service, card) = readyCard(fake)
        assertFalse("no wait loop before anything started", service.waiting)
        card.start(card.version)
        assertTrue(waitFor { fake.count(CodeNative.LSP_WAIT) > 0 })
        val threads = fake.threads(CodeNative.LSP_WAIT)
        assertTrue("never the main thread", threads.none { it == MAIN })
        assertTrue(threads.all { it == CodeLspWaitLoop.THREAD_NAME })
        assertTrue("plan off the main thread", fake.threads(CodeNative.LSP_PLAN).none { it == MAIN })
        assertTrue("start off the main thread", fake.threads(CodeNative.LSP_START).none { it == MAIN })
        assertTrue("servers off the main thread", fake.threads(CodeNative.LSP_SERVERS).none { it == MAIN })
        // Events reach the service.
        fake.push("""{"type":"state","client":7,"server":"pyright","host":{"machine":{"id":"x"}},"state":{"state":"ready"}}""")
        assertTrue(waitFor { service.client("pyright")?.state == CodeLspState.Ready })
        service.close()
        val calls = fake.count(CodeNative.LSP_WAIT)
        delay(300)
        assertTrue("the loop ends with the project", fake.count(CodeNative.LSP_WAIT) <= calls + 1)
    }

    @Test fun planAndLogNeverPrint() = test {
        val fake = FakeLspBackend()
        val (service, card) = readyCard(fake)
        val planned = card.planned!!
        val answer = CodeLspPlan.answer(FakeLspBackend.planAnswer)
        // Printing a plan, a card or what holds them shows nothing of it (logs, crash reports).
        for (printed in listOf(planned.plan.toString(), planned.toString(), answer.toString(), "$card", "$planned", card.phase.toString(),
                CodeServerPlanOutcome.Planned(planned).toString())) {
            for (marker in FakeLspBackend.markers) assertFalse(printed, printed.contains(marker))
        }
        assertEquals("server log", service.log(7))
    }

    // Fix round 1 (iOS's), built in from the start

    @Test fun backgroundPastTheLimitStopsOnReturnBeforeAnythingElse() = test {
        val fake = FakeLspBackend()
        var wall = 0L
        val service = service(fake, limitMs = 30_000, now = { wall })
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        wall += 31_000   // frozen: the 30 s timer never ran
        // An event the wait loop queued while away is already waiting for the main thread.
        launch { service.handle(listOf(CodeLspEvent.State(7, "pyright", null, CodeLspState.Ready))) }
        service.lifecycleChanged(foreground = true)
        // Stopped within the call, before the queued event or anything else ran.
        assertEquals(CodeLanguageService.HostStop.BACKGROUND, service.client("pyright")?.hostStop)
        assertEquals(false, service.client("pyright")?.state?.isRunning)
        yield()
        delay(50)
        assertEquals("a late event never revives it", false, service.client("pyright")?.state?.isRunning)
        assertTrue(waitFor { fake.stopped.contains(7L) })
        // The next start is a new card and a new tap.
        assertEquals(CodeServerStartCard.Phase.Idle, service.startCard("python")!!.phase)
        assertEquals(1, fake.count(CodeNative.LSP_START))
    }

    @Test fun backgroundWithinTheLimitKeepsRunning() = test {
        val fake = FakeLspBackend()
        var wall = 0L
        val service = service(fake, limitMs = 30_000, now = { wall })
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        wall += 10_000
        service.lifecycleChanged(foreground = true)
        delay(100)
        assertEquals(true, service.client("pyright")?.state?.isRunning)
        assertNull(service.client("pyright")?.hostStop)
        assertEquals(0, fake.count(CodeNative.LSP_STOP))
    }

    @Test fun machineEditedDuringAStartStopsTheNewServer() = test {
        val fake = FakeLspBackend().apply { startDelayMs = 400 }
        var list = listOf(machine)
        val service = service(fake, machines = { list }, now = { 0 })
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        read(card)
        launch {
            delay(100)
            list = listOf(machine.copy(port = 2200))
            service.machinesChanged()
        }
        card.start(card.version)
        assertEquals(CodeServerStartCard.Phase.Refused(CodeServerRefusal.MachineChanged), card.phase)
        assertTrue("the server that came up on the edited machine stops at once", waitFor { fake.stopped.contains(7L) })
        assertEquals(false, service.client("pyright")?.state?.isRunning)
    }

    @Test fun hostKeyChangedDuringAStartShowsTheCardAgain() = test {
        val fake = FakeLspBackend().apply { startDelayMs = 400 }
        val service = service(fake, now = { 0 })
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        read(card)
        val first = card.version
        launch {
            delay(100)
            BuildMachineStore.hostKeysChanged()
        }
        card.start(first)
        assertEquals("shown again", CodeServerStartCard.Phase.Ready, card.phase)
        assertEquals(first + 1, card.version)
        assertTrue(card.changed)
        assertTrue("the server started under the old key stops", waitFor { fake.stopped.contains(7L) })
        assertEquals(1, fake.count(CodeNative.LSP_START))
    }

    @Test fun endSeenBeforeTopStillCounts() = test {
        val fake = FakeLspBackend()
        val service = service(fake, now = { 0 })
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        card.laidOut(card.version)
        // A command that fits: both edges report on first display, the end first.
        card.commandVisibility(end = true, version = card.version)
        card.commandVisibility(top = true, version = card.version)
        clock += 2_000
        assertTrue(card.canStart(card.version))
        // The end seen and gone before the top was ever seen: the end was never on screen after the top.
        val other = service.startCard("python")!!
        other.open()
        other.laidOut(other.version)
        other.commandVisibility(end = true, version = other.version)
        other.commandVisibility(end = false, version = other.version)
        other.commandVisibility(top = true, version = other.version)
        clock += 2_000
        assertFalse(other.canStart(other.version))
    }

    @Test fun staleSyncAndRestartBecomesAPlainStart() = test {
        val fake = FakeLspBackend()
        val service = service(fake, now = { 0 })
        service.choose(machine.id, "python")
        startedClient(service)
        fake.startFailures += stale()
        fake.nextClient = 8
        val card = service.restartCard("python")!!
        card.open()
        read(card)
        card.start(card.version)
        assertEquals("the old server stopped: the card is a plain start now", CodeServerStartCard.Purpose.Start, card.purpose)
        assertEquals(CodeServerStartCard.Phase.Ready, card.phase)
        read(card)
        card.start(card.version)
        assertEquals(1, fake.count(CodeNative.LSP_SYNC_RESTART))
        assertEquals("a fresh start, not a sync and restart of the stopped client", 2, fake.count(CodeNative.LSP_START))
        assertEquals(CodeServerStartCard.Phase.Started(8), card.phase)
    }

    // Fix rounds 2 and 3 (iOS's), built in from the start

    @Test fun backgroundTimeIsKeptUntilTheMachineSideCloseReturns() = test {
        val fake = FakeLspBackend().apply { stopDelayMs = 800 }
        val time = FakeBackgroundTime()
        time.stamp = { fake.stopsReturned }
        val service = service(fake, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        assertTrue(waitFor { fake.count(CodeNative.LSP_STOP) == 1 })
        assertEquals("the background stop waits for the machine-side close", listOf<Long?>(3_000), fake.stopWaits)
        // The engine has reported the client stopped already; that proves nothing about the shutdown.
        delay(400)
        assertEquals("kept while the close is still under way", emptyList<Int>(), time.endedAt)
        assertTrue(waitFor(3_000) { time.endedAt.isNotEmpty() })
        assertEquals("given back only once the STOP with waitMs returned", listOf(1), time.endedAt)
        assertEquals(false, service.client("pyright")?.state?.isRunning)
        assertEquals(1, time.begun)
    }

    @Test fun backgroundTimeIsGivenBackOnTheInjectedClockAnyway() = test {
        val fake = FakeLspBackend().apply { stopDelayMs = 4_000 }   // a close that never comes in time
        val time = FakeBackgroundTime()
        var wall = 0L
        val service = service(fake, limitMs = 30_000, now = { wall }, holder = time.holder, graceMs = 3_000)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        wall += 31_000
        assertTrue(waitFor(2_000) { fake.count(CodeNative.LSP_STOP) == 1 })
        wall += 10_000   // past the wait and the grace on the service's own clock
        assertTrue("the cap is the injected clock's, not a real 3 s", waitFor(1_000) { time.endedAt.isNotEmpty() })
    }

    @Test fun startFinishingAfterTheFirstBackgroundStopIsStillCovered() = test {
        val fake = FakeLspBackend()
        val time = FakeBackgroundTime()
        val service = service(fake, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        assertTrue(waitFor { fake.stopped.contains(7L) })
        // Still away: a start the person tapped before leaving finishes now.
        fake.nextClient = 8
        startedClient(service, expect = 8)
        assertTrue("past the limit already: stopped at once", waitFor(3_000) { fake.stopped.contains(8L) })
    }

    @Test fun stopBeginsBeforeTheSystemTakesTheTimeBack() = test {
        val fake = FakeLspBackend()
        val time = FakeBackgroundTime().apply { remaining = 5_300 }   // the system lends 5.3 s: the stop starts 5 s before it ends
        val service = service(fake, limitMs = 30_000, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        assertTrue("stopped well before the 30 s limit, while time was left to send it", waitFor(3_000) { fake.count(CodeNative.LSP_STOP) == 1 })
        assertEquals(CodeLanguageService.HostStop.BACKGROUND, service.client("pyright")?.hostStop)
    }

    @Test fun deniedBackgroundTimeStopsAtOnce() = test {
        val fake = FakeLspBackend()
        val time = FakeBackgroundTime().apply { denied = true }
        val service = service(fake, limitMs = 30_000, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        assertEquals("no time to watch the limit: stopped now", CodeLanguageService.HostStop.BACKGROUND, service.client("pyright")?.hostStop)
        assertTrue(waitFor { fake.stopWaits == listOf<Long?>(3_000) })
    }

    @Test fun expiryStopsAndGivesTheTimeBack() = test {
        val fake = FakeLspBackend()
        val time = FakeBackgroundTime()
        val service = service(fake, limitMs = 30_000, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        time.expire!!()
        assertEquals(CodeLanguageService.HostStop.BACKGROUND, service.client("pyright")?.hostStop)
        assertEquals("the expiry handler gives the time back", 1, time.endedAt.size)
    }

    @Test fun startFinishingInTheBackgroundIsWatched() = test {
        val fake = FakeLspBackend().apply { startDelayMs = 300 }
        val time = FakeBackgroundTime()
        val service = service(fake, limitMs = 500, holder = time.holder)
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        read(card)
        launch {
            delay(100)
            service.lifecycleChanged(foreground = false)   // left while the start was under way, nothing running yet
        }
        card.start(card.version)
        assertEquals("background time is held for the server that came up while away", 1, time.begun)
        assertTrue("and it stops at the limit counted from leaving", waitFor(3_000) { fake.count(CodeNative.LSP_STOP) == 1 })
    }

    /** Final review M1: Cancel while the machine is asked sticks; the plan that comes back shows nothing. */
    @Test fun cancelWhileTheMachineIsAskedSticks() = test {
        val fake = FakeLspBackend().apply { planDelayMs = 400 }
        val service = service(fake)
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        val opening = async { card.open() }
        assertTrue(waitFor { card.phase == CodeServerStartCard.Phase.Planning })
        card.decline()
        opening.await()
        assertEquals(CodeServerStartCard.Phase.Declined, card.phase)
        assertEquals(0, card.version)
    }

    /** Final review M3: a start that finishes while a background stop is still being given back is watched once it is. */
    @Test fun startFinishingWhileTheStopIsGivenBackIsWatched() = test {
        val fake = FakeLspBackend().apply { stopDelayMs = 800 }
        val time = FakeBackgroundTime().apply { confirmed = false }
        var wall = 0L
        val service = service(fake, limitMs = 30_000, now = { wall }, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        delay(100)
        wall += 2_100   // unconfirmed past the bound: stopped, the hold kept until the close returns
        assertTrue(waitFor(2_000) { fake.count(CodeNative.LSP_STOP) == 1 })
        fake.nextClient = 8
        startedClient(service, expect = 8)
        assertTrue("the first hold given back", waitFor(3_000) { time.endedAt.isNotEmpty() })
        assertTrue("the new client is watched: a hold of its own", waitFor(1_000) { time.begun == 2 })
        wall += 2_100
        assertTrue("and stopped like the first", waitFor(3_000) { fake.stopped.contains(8L) })
    }

    @Test fun newPlanResetsTheReadGate() = test {
        val fake = FakeLspBackend().apply { startFailures += stale() }
        val service = service(fake)
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        card.laidOut(card.version)
        card.commandVisibility(top = true, version = card.version)
        card.commandVisibility(end = true, version = card.version)
        clock += 2_000
        card.start(card.version)
        assertEquals(CodeServerStartCard.Phase.Ready, card.phase)
        assertFalse("the new plan's command is read again, whatever the old one last reported", card.readEnd)
        assertFalse(card.readTop)
    }

    @Test fun staleSyncAndRestartUsesTheChosenMachine() = test {
        val fake = FakeLspBackend()
        val other = BuildMachine(UUID.randomUUID(), "Other Mac", "127.0.0.2", 22, "me")
        val service = service(fake, machines = { listOf(machine, other) })
        service.choose(machine.id, "python")
        startedClient(service)
        service.choose(other.id, "python")
        fake.startFailures += stale()
        val card = service.restartCard("python")!!
        assertEquals("a sync and restart is for the running server's machine", machine.id, card.machine.id)
        card.open()
        read(card)
        card.start(card.version)
        assertEquals(CodeServerStartCard.Purpose.Start, card.purpose)
        assertEquals("the plain start goes to the machine chosen now", other.id, card.machine.id)
        val sent = fake.requests(CodeNative.LSP_PLAN).last()["machine"] as JsonObject
        assertEquals(other.id.toString().lowercase(), (sent["id"] as JsonPrimitive).content)
    }

    // Fix round 1: a hold counts only once the keep-awake job has started

    @Test fun unconfirmedHoldStopsAtOnce() = test {
        val fake = FakeLspBackend()
        val time = FakeBackgroundTime().apply { confirmed = false }   // scheduled, but the job never starts
        var wall = 0L
        val service = service(fake, limitMs = 30_000, now = { wall }, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        delay(200)
        assertEquals("still waiting for the job inside the bound", 0, fake.count(CodeNative.LSP_STOP))
        wall += 2_100   // past the confirm bound, long before the 30 s limit
        assertTrue("not held: stopped at once, while the process still runs", waitFor(2_000) { fake.count(CodeNative.LSP_STOP) == 1 })
        assertEquals(CodeLanguageService.HostStop.BACKGROUND, service.client("pyright")?.hostStop)
        assertEquals("with the machine-side wait", listOf<Long?>(3_000), fake.stopWaits)
    }

    @Test fun confirmedHoldKeepsWatchingUntilTheLimit() = test {
        val fake = FakeLspBackend()
        val time = FakeBackgroundTime().apply { confirmed = false }
        var wall = 0L
        val service = service(fake, limitMs = 30_000, now = { wall }, holder = time.holder)
        startedClient(service)
        service.lifecycleChanged(foreground = false)
        delay(100)
        time.confirmed = true   // the job started within the bound
        wall += 5_000
        delay(400)
        assertEquals("held: nothing stops before the limit", 0, fake.count(CodeNative.LSP_STOP))
        assertEquals(true, service.client("pyright")?.state?.isRunning)
        wall += 26_000
        assertTrue(waitFor(2_000) { fake.count(CodeNative.LSP_STOP) == 1 })
    }

    // Android's own

    @Test fun serverHostsReadTolerantly() {
        val store = CodeProjectSettingsStore(base)
        val id = CodeProjectId.random()
        File(base, "${id.raw}/senko.json").apply { parentFile!!.mkdirs() }
            .writeText("""{"remotes":{"origin":"https://example.invalid/r.git"},"serverHosts":{"python":7,"rust":"ABC"},"schema":3}""")
        val read = store.settings(id)
        assertEquals("a damaged value is left out, the rest stays", mapOf("rust" to "ABC"), read.serverHosts)
        assertEquals("https://example.invalid/r.git", read.remotes["origin"])
        File(base, "${id.raw}/senko.json").writeText("""{"serverHosts":"nonsense","remotes":{"origin":"x"}}""")
        assertEquals(emptyMap<String, String>(), store.settings(id).serverHosts)
        assertEquals("x", store.settings(id).remotes["origin"])
        store.update(id) { it.copy(remotes = mapOf("origin" to "y")) }
        assertEquals("no host set: schema stays 2", 2, store.settings(id).schema)
    }

    @Test fun waitAnswerSkipsWhatDoesNotRead() {
        val answer = CodeLspWaitAnswer.of("""{"events":[{"type":"state"},{"type":"state","client":3,"server":"gopls","state":{"state":"stopped","reason":{"kind":"machineUnreachable","detail":"limit: too long"}}},{"type":"other"}],"more":true}""".toByteArray())!!
        assertEquals(2, answer.events.size)
        val state = answer.events[0] as CodeLspEvent.State
        assertEquals(CodeLspState.Stopped(CodeLspStop("machineUnreachable", "limit")), state.state)
        assertEquals(CodeLspEvent.Other, answer.events[1])
        assertTrue(answer.more)
        // A protocol stop's English text is dropped.
        val protocol = CodeLspStop.of(codeJson.parseToJsonElement("""{"kind":"protocol","detail":"MARK-SECRET"}""").jsonObject)
        assertEquals(CodeLspStop("protocol"), protocol)
        assertNull(CodeLspWaitAnswer.of("nope".toByteArray()))
    }

    @Test fun fileTreeShowsANoteForAFolderThatBecameALink() {
        val tree = CodeFileTreeState()
        var swapped = false
        tree.list = { folder ->
            when {
                folder == "" -> listOf(CodeEntry("lib", dir = true, ignored = false))
                folder == "lib" && swapped -> throw CodeFailureException(CodeFailure.LinkInPath)
                folder == "lib" -> listOf(CodeEntry("lib/a.py", dir = false, ignored = false))
                else -> emptyList()
            }
        }
        tree.load(emptyList())
        assertTrue(tree.expand("lib"))
        swapped = true
        tree.refresh(listOf("lib"))
        val note = tree.rows.single { it.note != null }
        assertEquals(CodeFileTreeState.Row.Note.LINK, note.note)
        assertEquals(1, note.depth)
        assertFalse("nothing of the folder is shown", tree.rows.any { it.entry.path == "lib/a.py" })
        // Listed again as a folder: the note goes.
        swapped = false
        tree.refresh(listOf("lib"))
        assertTrue(tree.rows.none { it.note != null })
    }

    // Plumbing

    private suspend fun startedClient(service: CodeLanguageService, expect: Long = 7) {
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        read(card)
        card.start(card.version)
        assertEquals(CodeServerStartCard.Phase.Started(expect), card.phase)
    }

    // Host keys on a start card (Task 10b fix round 1: the conversation's card and the sheet's share this rule)

    @Test fun keyRefusalPinsOnlyTheShownQuestionWhileTheCardStillAsksIt() = test {
        val q1 = """{"host":"127.0.0.1","port":2222,"fingerprint":"SHA256:first"}"""
        val fake = FakeLspBackend().apply { planFailure = failure("hostKeyUnknown", q1) }
        val service = service(fake)
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        assertNull("an unopened card asks no key question", card.hostKeyQuestion)
        assertEquals(com.usesenko.app.code.ui.CodeServerKeyDecision.Stale,
            com.usesenko.app.code.ui.CodeServerHostKeys.decide(CodeHostKeyQuestion.Unknown(com.usesenko.app.code.run.BuildMachineHostKey("127.0.0.1", 2222, "SHA256:first")),
                CodeHostKeyQuestion.Unknown(com.usesenko.app.code.run.BuildMachineHostKey("127.0.0.1", 2222, "SHA256:first")), card))
        card.open()
        val shown = card.hostKeyQuestion!!
        assertEquals(com.usesenko.app.code.ui.CodeServerKeyDecision.Trust(com.usesenko.app.code.run.BuildMachineHostKey("127.0.0.1", 2222, "SHA256:first")),
            com.usesenko.app.code.ui.CodeServerHostKeys.decide(shown, shown, card))
        // A sheet opened for another question, or handed back another one: nothing.
        val other = CodeHostKeyQuestion.Unknown(com.usesenko.app.code.run.BuildMachineHostKey("127.0.0.1", 2222, "SHA256:other"))
        assertEquals(com.usesenko.app.code.ui.CodeServerKeyDecision.Stale, com.usesenko.app.code.ui.CodeServerHostKeys.decide(other, shown, card))
        // The machine's answer changed (Check again): the old question pins nothing.
        fake.planFailure = failure("hostKeyUnknown", """{"host":"127.0.0.1","port":2222,"fingerprint":"SHA256:second"}""")
        card.checkAgain()
        assertEquals(com.usesenko.app.code.ui.CodeServerKeyDecision.Stale, com.usesenko.app.code.ui.CodeServerHostKeys.decide(shown, shown, card))
        // A changed key forgets exactly the shown host and port.
        fake.planFailure = failure("hostKeyChanged", """{"host":"127.0.0.1","port":2222,"expected":"SHA256:a","actual":"SHA256:b"}""")
        card.checkAgain()
        val changed = card.hostKeyQuestion!!
        assertEquals(com.usesenko.app.code.ui.CodeServerKeyDecision.Forget("127.0.0.1", 2222), com.usesenko.app.code.ui.CodeServerHostKeys.decide(changed, changed, card))
        // A restored card asks nothing until the person's Check again.
        val restored = service.restoredCard(CodeServerStartCard.Purpose.Start, service.row("python")!!, machine, "python")
        assertNull(restored.hostKeyQuestion)
        assertEquals(com.usesenko.app.code.ui.CodeServerKeyDecision.Stale, com.usesenko.app.code.ui.CodeServerHostKeys.decide(changed, changed, restored))
        assertEquals("the person's open and two Check agains only", 3, fake.count(CodeNative.LSP_PLAN))
    }

    private fun failure(code: String, detail: String? = null) = CodeNative.BridgeException(CodeNative.INVALID, code, "x", 0, detail)
    private fun stale() = failure("stale")

    companion object {
        const val MAIN = "test-main"
    }
}

/** A background-time provider the test drives: when it was given back, how much time it says is left, denial, expiry. */
class FakeBackgroundTime {
    var denied = false
    /** Whether the hold has really started (the keep-awake job ran). */
    @Volatile var confirmed = true
    var remaining: Long? = null
    var begun = 0
        private set
    val endedAt = java.util.Collections.synchronizedList(mutableListOf<Int>())
    var expire: (() -> Unit)? = null
        private set
    /** What the test orders the hold's end against (the fake backend's returned STOP count). */
    var stamp: () -> Int = { 0 }

    val holder = CodeBackgroundHolder { expired ->
        begun += 1
        expire = expired
        var ended = false
        CodeBackgroundHold(denied, remaining = { remaining }, end = { if (!ended) { ended = true; endedAt += stamp() } }, confirmed = { confirmed })
    }
}

/**
 * The machine side of the engine, scripted: a catalogue with Pyright, a plan holding marker strings, starts that give
 * client 7 (then [nextClient]), waits that return what [push] queued, a log. Like the engine, STOP reports the client
 * stopped itself, and with `waitMs` returns only after the machine-side close ([stopDelayMs]). Records every call with
 * its thread.
 */
/**
 * Phase 5 Android-B: requests to a running server (completion, resolve, hover, signature help) and the diagnostics read,
 * through the same scripted fake: the answer comes through the wait loop's event for its ticket (also when the event comes
 * first), a cancelled caller cancels its ticket, no answer in time is a failure, SE_STALE is "not current", a refusal keeps
 * its code, the project's close answers every waiting request, and none of it plans, starts or stops a server. iOS twin:
 * the request cases of CodeLanguageServiceTests and CodeCompletionTests.testNothingPlansStartsOrStopsAServer.
 */
class CodeLanguageRequestTest {
    private lateinit var base: File
    private val mainExecutor = Executors.newSingleThreadExecutor { Thread(it, "test-main") }
    private val main = mainExecutor.asCoroutineDispatcher()
    private val services = mutableListOf<CodeLanguageService>()
    private var cardClock = 0L
    private val machine = BuildMachine(UUID.fromString("6F1F3C1E-0000-4000-8000-000000000001"), "Test Mac", "127.0.0.1", 2222, "me")

    @Before fun setUp() { base = Files.createTempDirectory("CodeLanguageRequestTest").toFile().canonicalFile }

    @After fun tearDown() {
        runBlocking(main) { services.forEach { it.close() } }
        mainExecutor.shutdown()
        base.deleteRecursively()
    }

    private fun test(body: suspend CoroutineScope.() -> Unit) = runBlocking(main) { body() }

    private suspend fun service(fake: FakeLspBackend, timeoutMs: Long = 5_000, running: Boolean = true): CodeLanguageService {
        val service = CodeLanguageService(CodeProjectId.random(), "Demo", fake, CodeProjectSettingsStore(base), { listOf(machine) },
            deviceId = { "device-1" }, main = main, io = Dispatchers.IO, watchKeys = false, requestTimeoutMs = timeoutMs,
            cardClock = { cardClock })
        services += service
        service.loadServers()
        if (running) startClient(service, fake, 9)
        return service
    }

    /** Start through the same planned, read and armed card path in both build variants. */
    private suspend fun startClient(service: CodeLanguageService, fake: FakeLspBackend, id: Long) {
        fake.nextClient = id
        service.choose(machine.id, "python")
        val card = service.startCard("python")!!
        card.open()
        assertEquals(CodeServerStartCard.Phase.Ready, card.phase)
        card.laidOut(card.version)
        card.commandSeen(top = true, end = false, version = card.version)
        card.commandSeen(top = false, end = true, version = card.version)
        cardClock += 1_001
        card.start(card.version)
        assertEquals(CodeServerStartCard.Phase.Started(id), card.phase)
        assertEquals(id, service.servingClient("python"))
        assertTrue(service.anyRunning)
    }

    private fun result(ticket: Long, revision: Long, body: String, stale: Boolean = false) =
        """{"type":"result","client":9,"ticket":$ticket,"revision":$revision,"stale":$stale,"result":$body}"""

    // Settle (Task 10b fix round 1: only a server's publish at or after Senko's revision)

    private fun event(source: String?, version: Long?, path: String = "app.py") =
        """{"type":"diagnostics","path":"$path","errors":1,"warnings":0""" + (source?.let { ""","source":"$it"""" } ?: "") +
            (if (source != null) ""","version":${version ?: "null"}""" else "") + "}"

    private suspend fun settledAfter(service: CodeLanguageService, fake: FakeLspBackend, vararg events: String): Boolean {
        for (e in events) fake.push(e)
        delay(400)
        return service.awaitingPublish.isEmpty()
    }

    @Test fun settleCountsOnlyAServerPublishForTheRevision() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        service.senkoEdited("app.py", "python", revision = 5)
        assertEquals(setOf("app.py"), service.awaitingPublish)
        assertFalse("the engine moving its list is no report", settledAfter(service, fake, event("edit", null)))
        assertFalse("an older engine's event (no source) is no report", settledAfter(service, fake, event(null, null)))
        assertFalse("a publish for an older revision isn't this one", settledAfter(service, fake, event("publish", 4)))
        assertFalse("another file's publish", settledAfter(service, fake, event("publish", 9, path = "lib.py")))
        assertTrue("a publish at the revision", settledAfter(service, fake, event("publish", 5)))
        service.senkoEdited("app.py", "python", revision = 6)
        // A publish with no version is no proof it covers Senko's edit (ruling): the wait goes on.
        assertFalse("a publish with no version doesn't settle", settledAfter(service, fake, event("publish", null)))
        assertTrue(settledAfter(service, fake, event("publish", 6)))
        service.senkoEdited("app.py", "python", revision = 7)
        assertTrue("a later revision's publish counts", settledAfter(service, fake, event("publish", 8)))
        // The wait itself wakes on the publish.
        service.senkoEdited("app.py", "python", revision = 9)
        val waiting = async { service.waitForPublish("app.py") }
        delay(200)
        fake.push(event("edit", null))
        delay(200)
        assertFalse(waiting.isCompleted)
        fake.push(event("publish", 9))
        assertTrue(waiting.await())
    }

    /**
     * Ruling 3 (final fix wave, iOS twin `testNewEditClearsTheAbandonedMarkAndStateIsReadAfterTheWait`): a wait ended by a
     * server stop or restart, or by the tab closing, answers `settled: false` once, before or during the wait; a new Senko
     * edit (while a server runs) clears that mark so it can settle; an edit while none runs does not.
     */
    @Test fun aStopRestartOrCloseAnswersNotSettledOnceAndANewEditClearsIt() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        // A: the server stops after Senko's edit, before the call.
        service.senkoEdited("app.py", "python", revision = 5)
        service.stop(9)
        startClient(service, fake, 10)
        assertFalse("the stop ended the wait without a report", service.waitForPublish(null))
        assertTrue("once", service.waitForPublish(null))
        // C: the tab closed.
        service.senkoEdited("app.py", "python", revision = 6)
        service.fileClosed("app.py")
        assertFalse(service.waitForPublish("app.py"))
        assertTrue(service.waitForPublish("app.py"))
        // B: the server restarts (10b N3) during the wait.
        service.senkoEdited("app.py", "python", revision = 7)
        val waiting = async { service.waitForPublish("app.py") }
        delay(200)
        fake.push("""{"type":"state","client":10,"server":"pyright","state":{"state":"restarting","attempt":1}}""")
        assertFalse("a restart during the wait is no report", withTimeout(2_000) { waiting.await() })
        assertTrue("consumed", service.waitForPublish("app.py"))
        // The same, with a stop during the wait.
        service.senkoEdited("app.py", "python", revision = 8)
        val stopping = async { service.waitForPublish(null) }
        delay(200)
        service.stop(10)
        assertFalse(withTimeout(2_000) { stopping.await() })
        assertTrue(service.waitForPublish(null))
        // An edit while no server runs leaves the mark (a later call can't claim a report that never came).
        startClient(service, fake, 11)
        service.senkoEdited("app.py", "python", revision = 9)
        service.fileClosed("app.py")
        service.stop(11)
        service.senkoEdited("app.py", "python", revision = 10)
        startClient(service, fake, 12)
        assertFalse(service.waitForPublish("app.py"))
        // A new edit while a server runs clears the mark and waits for its own report.
        service.senkoEdited("app.py", "python", revision = 11)
        service.fileClosed("app.py")
        service.senkoEdited("app.py", "python", revision = 12)
        val fresh = async { service.waitForPublish("app.py") }
        delay(200)
        fake.push(event("publish", 12))
        assertTrue("the new edit settles on its own report", withTimeout(2_000) { fresh.await() })
    }

    /**
     * The engine now also stops a server that publishes for more than 4,096 new paths between two waits, as `flood`
     * (final fix wave, engine I1): Android shows it like any other flood stop, and a wait on that server's file ends.
     */
    @Test fun anEngineFloodStopShowsTheFloodWording() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        service.senkoEdited("app.py", "python", revision = 3)
        fake.push("""{"type":"state","client":9,"server":"pyright","state":{"state":"stopped","reason":{"kind":"flood"}}}""")
        assertTrue(waitFor { service.status("python") is CodeServerStatus.Stopped })
        val status = service.status("python") as CodeServerStatus.Stopped
        assertEquals(R.string.code_server_stopped_flood, CodeServerMessages.stopped(status.stop, status.host, status.machine).res)
        assertFalse("its file's wait ended without a report", service.waitForPublish("app.py"))
    }

    @Test fun answerComesThroughItsTicket() = test {
        val fake = FakeLspBackend()
        fake.answerFor = { ticket, _ -> result(ticket, 4, """{"incomplete":false,"items":[{"label":"print"}]}""") }
        val service = service(fake)
        assertTrue(service.serving("python"))
        assertFalse("no server for Rust", service.serving("rust"))
        val answer = service.request(1, 4, CodePos(0, 3), CodeLspKind.Completion) as CodeLspAnswer.Result
        assertEquals(4L, answer.revision)
        assertEquals("print", CodeCompletionList.of(answer.json)!!.items.single().label)
        val sent = fake.requests(CodeNative.LSP_REQUEST).single()
        assertEquals("completion", (sent["kind"] as JsonPrimitive).content)
        assertEquals(4L, (sent["revision"] as JsonPrimitive).content.toLong())
        assertTrue("off the main thread", fake.threads(CodeNative.LSP_REQUEST).none { it == "test-main" })
        // A resolve sends its handle.
        service.request(1, 4, CodePos(0, 3), CodeLspKind.CompletionResolve("h7"))
        assertEquals("h7", fake.requests(CodeNative.LSP_REQUEST).last()["kind"]!!.jsonObject["completionResolve"]!!.jsonObject["handle"]!!.let { (it as JsonPrimitive).content })
        assertEquals(0, service.pendingRequests)
    }

    @Test fun cancelledRequestCancelsItsTicketAndASilentServerTimesOut() = test {
        val fake = FakeLspBackend()
        val service = service(fake, timeoutMs = 300)
        val job = launch { service.request(1, 1, CodePos(0, 0), CodeLspKind.Hover) }
        assertTrue(waitFor { service.pendingRequests == 1 })
        job.cancel()
        job.join()
        assertTrue("SE_LSP_CANCEL for its ticket", waitFor { fake.requests(CodeNative.LSP_CANCEL).any { (it["ticket"] as JsonPrimitive).content == "1" } })
        assertEquals(0, service.pendingRequests)
        val started = System.nanoTime()
        assertEquals(CodeLspAnswer.Failed, service.request(1, 1, CodePos(0, 0), CodeLspKind.SignatureHelp))
        assertTrue((System.nanoTime() - started) / 1_000_000 >= 250)
        assertEquals(0, service.pendingRequests)
    }

    /** A caller cancelled while the engine call runs: the ticket it then gets is cancelled (SE_LSP_CANCEL), never lost. */
    @Test fun aRequestCancelledDuringTheCallStillCancelsItsTicket() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        val gate = java.util.concurrent.CountDownLatch(1)
        fake.requestGate = gate
        fake.nextTicket = 41
        val job = launch { service.request(1, 1, CodePos(0, 0), CodeLspKind.SignatureHelp) }
        assertTrue(waitFor { fake.count(CodeNative.LSP_REQUEST) == 1 })
        job.cancel()
        gate.countDown()
        job.join()
        assertTrue("SE_LSP_CANCEL for ticket 41", waitFor { fake.requests(CodeNative.LSP_CANCEL).any { (it["ticket"] as JsonPrimitive).content == "41" } })
        assertEquals(0, service.pendingRequests)
    }

    /**
     * N1: the caller is cancelled after the IO block's own check and before the return to the main thread (the main thread
     * is busy, so the resumption waits there): the ticket is still cancelled, once.
     */
    @Test fun aRequestCancelledOnTheWayBackStillCancelsItsTicket() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        val gate = java.util.concurrent.CountDownLatch(1)
        fake.requestGate = gate
        fake.nextTicket = 52
        val job = launch { service.request(1, 1, CodePos(0, 0), CodeLspKind.Hover) }
        assertTrue(waitFor { fake.count(CodeNative.LSP_REQUEST) == 1 })
        // Release the call and hold the main thread: the IO block returns (its check sees a live caller) and the
        // resumption queues behind this block.
        gate.countDown()
        Thread.sleep(300)
        job.cancel()
        job.join()
        assertTrue("SE_LSP_CANCEL for ticket 52", waitFor { fake.requests(CodeNative.LSP_CANCEL).any { (it["ticket"] as JsonPrimitive).content == "52" } })
        Thread.sleep(100)
        assertEquals("cancelled once", 1, fake.requests(CodeNative.LSP_CANCEL).count { (it["ticket"] as JsonPrimitive).content == "52" })
        assertEquals(0, service.pendingRequests)
    }

    @Test fun refusalsKeepTheirCodeAndCloseAnswersEveryRequest() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        fake.requestFailure = CodeNative.BridgeException(CodeNative.STALE, "stale", "x", 12)
        assertEquals(CodeLspAnswer.NotCurrent(12), service.request(1, 3, CodePos(0, 0), CodeLspKind.Completion))
        fake.requestFailure = CodeNative.BridgeException(CodeNative.INVALID, "badRequest", "x", 0)
        assertEquals(CodeLspAnswer.Refused("badRequest"), service.request(1, 3, CodePos(0, 0), CodeLspKind.CompletionResolve("gone")))
        fake.requestFailure = null
        val waiting = async { service.request(1, 3, CodePos(0, 0), CodeLspKind.Hover) }
        assertTrue(waitFor { service.pendingRequests == 1 })
        service.close()
        assertEquals(CodeLspAnswer.Failed, waiting.await())
    }

    @Test fun diagnosticsAreReadOnlyWhileAServerRunsAndAbsentOnRefusal() = test {
        val fake = FakeLspBackend()
        val service = service(fake)
        var changed = 0
        service.onDiagnosticsChanged = { changed += 1 }
        assertNull("refused: absent, no error", service.diagnostics())
        fake.diagnosticsAnswer = """{"diagnostics":[{"path":"app.py","start":{"line":1,"col":0},"end":{"line":1,"col":3},"severity":"error","message":"m","source":null,"code":null,"stale":false},{"path":"x"}],"truncated":false}"""
        val read = service.diagnostics()!!
        assertEquals("one that doesn't read is dropped", 1, read.diagnostics.size)
        fake.push("""{"type":"diagnostics","path":"app.py","errors":1,"warnings":0}""")
        assertTrue("a diagnostics event asks for a read", waitFor { changed >= 1 })
        service.stop(9)
        assertTrue("a stop too", waitFor { changed >= 2 })
        assertFalse(service.anyRunning)
    }

    @Test fun nothingPlansStartsOrStopsAServer() = test {
        val fake = FakeLspBackend()
        fake.answerFor = { ticket, _ -> result(ticket, 1, "null") }
        fake.diagnosticsAnswer = """{"diagnostics":[],"truncated":false}"""
        val service = service(fake)
        val actionsBefore = fake.actions().size
        val machineCallsBefore = fake.machineCalls
        val stopsBefore = fake.count(CodeNative.LSP_STOP)
        for (kind in listOf(CodeLspKind.Completion, CodeLspKind.CompletionResolve("h"), CodeLspKind.Hover, CodeLspKind.SignatureHelp)) {
            service.request(1, 1, CodePos(0, 0), kind)
        }
        service.diagnostics()
        assertEquals("requests and diagnostics never contact the machine", machineCallsBefore, fake.machineCalls)
        assertEquals("nothing stopped", stopsBefore, fake.count(CodeNative.LSP_STOP))
        assertEquals(setOf(CodeNative.LSP_REQUEST, CodeNative.LSP_DIAGNOSTICS), fake.actions().drop(actionsBefore).toSet())
    }

    private suspend fun waitFor(timeoutMs: Long = 5_000, condition: () -> Boolean): Boolean {
        val end = System.nanoTime() + timeoutMs * 1_000_000
        while (System.nanoTime() < end) {
            if (condition()) return true
            delay(20)
        }
        return condition()
    }
}

class FakeLspBackend : CodeLspBackend {
    class Call(val action: Int, val json: String, val thread: String)

    private val lock = Any()
    private val calls = mutableListOf<Call>()
    private val queued = mutableListOf<String>()
    @Volatile var planFailure: CodeNative.BridgeException? = null
    @Volatile var planDelayMs = 0L
    val startFailures: MutableList<CodeNative.BridgeException> = java.util.Collections.synchronizedList(mutableListOf())
    @Volatile var startDelayMs = 0L
    @Volatile var nextClient = 7L
    @Volatile var stopDelayMs = 0L
    @Volatile var stopsReturned = 0
        private set
    /** SE_LSP_REQUEST: the next ticket, a refusal, and the result event to queue for a ticket (null: none, as a silent server). */
    @Volatile var nextTicket = 1L
    @Volatile var requestFailure: CodeNative.BridgeException? = null
    /** Holds SE_LSP_REQUEST inside the engine call until released. */
    @Volatile var requestGate: java.util.concurrent.CountDownLatch? = null
    @Volatile var answerFor: ((Long, JsonObject) -> String?)? = null
    @Volatile var diagnosticsAnswer: String? = null

    override fun call(action: Int, input: ByteArray): ByteArray {
        val json = String(input, Charsets.UTF_8)
        synchronized(lock) { calls += Call(action, json, Thread.currentThread().name) }
        return when (action) {
            CodeNative.LSP_SERVERS -> """[{"server":"pyright","displayName":"Pyright","languages":["python"],"host":"machine","rootMarkers":["pyproject.toml"],"found":[],"clients":[]},{"server":"rust-analyzer","displayName":"rust-analyzer","languages":["rust"],"host":"machine","rootMarkers":["Cargo.toml"],"found":[],"clients":[]}]""".toByteArray()
            CodeNative.LSP_PLAN -> { if (planDelayMs > 0) Thread.sleep(planDelayMs); planFailure?.let { throw it }; planAnswer }
            CodeNative.LSP_START, CodeNative.LSP_SYNC_RESTART -> {
                if (startDelayMs > 0) Thread.sleep(startDelayMs)
                synchronized(startFailures) { if (startFailures.isNotEmpty()) throw startFailures.removeAt(0) }
                "{\"client\":$nextClient}".toByteArray()
            }
            CodeNative.LSP_STOP -> {
                val obj = codeJson.parseToJsonElement(json).jsonObject
                val client = (obj["client"] as JsonPrimitive).content
                // As the engine does: the client is reported stopped inside the STOP call, before its shutdown has left.
                push("""{"type":"state","client":$client,"server":"pyright","host":{"machine":{"id":"x"}},"state":{"state":"stopped","reason":{"kind":"user"}}}""")
                val wait = (obj["waitMs"] as? JsonPrimitive)?.content?.toLongOrNull() ?: 0
                if (wait <= 0) return ByteArray(0)
                Thread.sleep(stopDelayMs)
                synchronized(lock) { stopsReturned += 1 }
                """{"closed":true}""".toByteArray()
            }
            CodeNative.LSP_WAIT -> {
                val events = synchronized(lock) { queued.toList().also { queued.clear() } }
                if (events.isEmpty()) Thread.sleep(50)
                "{\"events\":[${events.joinToString(",")}],\"more\":false}".toByteArray()
            }
            CodeNative.LSP_LOG -> """{"text":"server log"}""".toByteArray()
            CodeNative.LSP_REQUEST -> {
                requestGate?.await()
                requestFailure?.let { throw it }
                val ticket = synchronized(lock) { nextTicket++ }
                answerFor?.invoke(ticket, codeJson.parseToJsonElement(json).jsonObject)?.let { push(it) }
                "{\"ticket\":$ticket}".toByteArray()
            }
            CodeNative.LSP_CANCEL -> ByteArray(0)
            CodeNative.LSP_DIAGNOSTICS -> diagnosticsAnswer?.toByteArray() ?: throw CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0)
            else -> throw CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0)
        }
    }

    fun push(event: String) = synchronized(lock) { queued += event }

    fun count(action: Int) = synchronized(lock) { calls.count { it.action == action } }
    fun actions() = synchronized(lock) { calls.map { it.action }.filter { it != CodeNative.LSP_WAIT } }
    fun requests(action: Int): List<JsonObject> =
        synchronized(lock) { calls.filter { it.action == action }.map { codeJson.parseToJsonElement(it.json).jsonObject } }
    fun threads(action: Int) = synchronized(lock) { calls.filter { it.action == action }.map { it.thread } }

    /** Calls that contact a machine (plan, start, sync and restart, peek). */
    val machineCalls: List<Int>
        get() = synchronized(lock) { calls.map { it.action }.filter { it in setOf(CodeNative.LSP_PLAN, CodeNative.LSP_START, CodeNative.LSP_SYNC_RESTART, CodeNative.LSP_PEEK) } }

    val stopped: List<Long> get() = requests(CodeNative.LSP_STOP).map { (it["client"] as JsonPrimitive).content.toLong() }
    val stopWaits: List<Long?> get() = requests(CodeNative.LSP_STOP).map { (it["waitMs"] as? JsonPrimitive)?.content?.toLongOrNull() }

    companion object {
        val markers = listOf("MARK-MIRROR", "MARK-PATH", "MARK-COMMAND", "MARK-PROGRAM")
        private const val PLAN = """{"server":"pyright","displayName":"Pyright","machineId":"6f1f3c1e-0000-4000-8000-000000000001","machineName":"Test Mac","destination":"me@127.0.0.1:2222","mirror":"/home/me/senko-builds/MARK-MIRROR","program":"/opt/MARK-PROGRAM/pyright-langserver","argv":["/opt/MARK-PROGRAM/pyright-langserver","--stdio"],"searchPath":"/opt/MARK-PATH:/usr/bin","command":"exec \"${'$'}SHELL\" -lc 'MARK-COMMAND'"}"""
        val planObject: JsonObject = codeJson.parseToJsonElement(PLAN).jsonObject
        val planAnswer: ByteArray =
            """{"plan":$PLAN,"facts":["syncsProject","runsWithYourAccount","mayRunProjectCode","projectFilesChooseWhatRuns","restartsAfterCrash","projectInterpreter","futureFact"],"restartLimit":3}""".toByteArray()
    }
}
