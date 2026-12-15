package com.usesenko.app.code.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.ui.CodeServerStartCard
import java.lang.ref.WeakReference
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * The engine's language-server and no-server actions, as the language service calls them (tests give a fake). Every
 * call blocks: never on the main thread. A refusal throws [CodeNative.BridgeException] unchanged.
 */
fun interface CodeLspBackend {
    fun call(action: Int, input: ByteArray): ByteArray
}

/** The project's session ([CodeSession.lsp]): no session lock is held while the engine works, and SE_LSP_WAIT holds none while it waits. */
class CodeSessionLspBackend(session: CodeSession) : CodeLspBackend {
    private val session = WeakReference(session)

    override fun call(action: Int, input: ByteArray): ByteArray {
        val session = session.get() ?: throw CodeNative.BridgeException(CodeNative.HANDLE, null, "closed", 0)
        return session.lsp(action, input).bytes
    }
}

/** A plan as the start card shows it: the plan (person only), the facts to state, the restart limit. */
class CodeServerPlanned(val plan: CodeLspPlan, val facts: List<String>, val restartLimit: Int) {
    override fun toString(): String = "CodeServerPlanned(redacted)"
}

/** What a start card's plan came to. */
sealed interface CodeServerPlanOutcome {
    class Planned(val planned: CodeServerPlanned) : CodeServerPlanOutcome
    data class Refused(val refusal: CodeServerRefusal) : CodeServerPlanOutcome
    /** The project closed meanwhile: nothing to show. */
    data object Closed : CodeServerPlanOutcome
}

/** What a tapped Start (or Sync and restart) came to. */
sealed interface CodeServerStartOutcome {
    data class Started(val client: Long) : CodeServerStartOutcome
    /** The plan no longer matches what would run: nothing ran; the card plans again and is shown again. */
    data object Stale : CodeServerStartOutcome
    data class Refused(val refusal: CodeServerRefusal) : CodeServerStartOutcome
    data object Closed : CodeServerStartOutcome
}

/** What the status chip and the server sheet show for a language. */
sealed interface CodeServerStatus {
    /** No server row for this language: the device's word completion and outline only. */
    data object NoServer : CodeServerStatus
    /** A row, and no build machine chosen for it. */
    data class NotSetUp(val server: String) : CodeServerStatus
    /** A machine chosen, nothing started (this project open). */
    data class NotStarted(val server: String, val machine: String) : CodeServerStatus
    data class Running(val server: String, val machine: String, val state: CodeLspState) : CodeServerStatus
    data class Stopped(val server: String, val machine: String, val stop: CodeLspStop, val host: CodeLanguageService.HostStop?) : CodeServerStatus
}

/**
 * Time in the background the system lends the app: [denied] when it gives none; [remaining] (ms) before it takes it back
 * (null while unknown); [end] gives it back. Android: an expedited job keeps the process from being frozen
 * (CodeLspKeepAwake).
 */
class CodeBackgroundHold(
    val denied: Boolean,
    val remaining: () -> Long?,
    val end: () -> Unit,
    /**
     * Whether the process is held now (Android: the keep-awake job has actually started). A hold that isn't confirmed
     * within [CodeLanguageService]'s confirm bound is treated as denied.
     */
    val confirmed: () -> Boolean = { true },
)

/** Asks for background time; [hold]'s `expired` runs (main thread) when the system takes it back early. */
fun interface CodeBackgroundHolder {
    fun hold(expired: () -> Unit): CodeBackgroundHold
}

/**
 * One project's language servers (Phase 5): the catalogue (`SE_LSP_SERVERS`), which build machine serves each language
 * ([com.usesenko.app.code.senko.CodeProjectSettings.serverHosts], app data; choosing one starts nothing), the clients
 * the person's taps started and their states (one `SE_LSP_WAIT` loop on a thread of its own), and the device's fallback
 * (word completion, outline).
 *
 * Who may start what: a server starts only from the person's tap on a start card ([CodeServerStartCard], the sheet's or
 * a conversation's), with the plan the card showed passed by value; `SE_LSP_PLAN` (which connects to the machine and runs
 * the person's login shell there) runs only when the person opens such a card. Nothing here plans or starts on its own:
 * not on project open, file open, a tool call, the model, an event, a timer or state restoration. One tap covers that
 * server for this project open, the engine's crash relaunches included; the host stops it when the project closes, after
 * the app has been in the background past [backgroundLimitMs], when any host key is trusted or forgotten, or when its
 * machine is edited or removed, and the next start needs a new tap.
 *
 * What the engine answers about a plan (mirror, program, command, the person's `PATH`), a log and anything a server sends
 * stays here and in the cards: none of it is logged or handed to Senko's tools. Main thread ([main]); blocking calls on
 * [io] (never the main thread or the shared Code-native-io worker typing uses). iOS twin: Code/Core/CodeLanguageService.swift.
 */
class CodeLanguageService(
    val project: CodeProjectId,
    val title: String,
    val backend: CodeLspBackend,
    private val settings: CodeProjectSettingsStore,
    private val machinesSource: () -> List<BuildMachine>,
    /** The store's machine list as it changes (an edit or a removal stops that machine's clients). */
    machineChanges: Flow<List<BuildMachine>>? = null,
    /** This install's stable id (the mirror's `deviceId`, as the Run tab sends it). */
    private val deviceId: () -> String,
    private val backgroundLimitMs: Long = BACKGROUND_LIMIT_MS,
    /** A monotonic clock in ms that keeps counting while the device sleeps (SystemClock.elapsedRealtime; tests give their own). */
    private val now: () -> Long = { android.os.SystemClock.elapsedRealtime() },
    private val holder: CodeBackgroundHolder = CodeBackgroundHolder { CodeBackgroundHold(denied = true, remaining = { null }, end = {}) },
    /** How long past the stop's own wait the background time is kept at most, if a STOP call never returns. */
    private val stopGraceMs: Long = 3_000,
    /**
     * How long a hold may take to be confirmed (Android: the keep-awake job actually started) before it counts as denied
     * and the servers stop at once, while the process still runs (the cached-apps freezer waits about 10 s).
     */
    private val holdConfirmMs: Long = HOLD_CONFIRM_MS,
    val main: CoroutineDispatcher = Dispatchers.Main.immediate,
    val io: CoroutineDispatcher = Dispatchers.IO,
    /** The host-key epoch (BuildMachineStore.keyEpoch; tests the same). */
    val keyEpoch: () -> Int = { BuildMachineStore.keyEpoch },
    watchKeys: Boolean = true,
    /** The start cards' monotonic clock in ms (their one-second re-arm is measured on it; tests give their own). */
    private val cardClock: () -> Long = { System.nanoTime() / 1_000_000 },
    /** How long a request waits for its answer before it counts as failed (the engine's own timeouts are 5 s and 15 s). */
    private val requestTimeoutMs: Long = REQUEST_TIMEOUT_MS,
) {
    /** Why the host stopped a client (the engine reports such a stop as the person's own). */
    enum class HostStop { CLOSED, BACKGROUND, HOST_KEYS, MACHINE_CHANGED }

    data class Client(
        val id: Long,
        val server: String,
        /** The machine as it was at the tap: an edit to it stops the client. */
        val machine: BuildMachine,
        val state: CodeLspState,
        val hostStop: HostStop? = null,
    )

    var rows by mutableStateOf(emptyList<CodeLspServerRow>())
        private set
    var clients by mutableStateOf(emptyMap<Long, Client>())
        private set
    /** The newest client of each server row: the chip and the sheet follow it. */
    private var latest by mutableStateOf(emptyMap<String, Long>())
    /** Language → machine id ([com.usesenko.app.code.senko.CodeProjectSettings.serverHosts]). */
    var hosts by mutableStateOf(settings.settings(project).serverHosts)
        private set
    var closed by mutableStateOf(false)
        private set

    /** The service's own work (timers, watches): ends with [close]. */
    private val scope = CoroutineScope(SupervisorJob() + main)
    /**
     * The person's tapped work (a card's plan, Start, Sync and restart): it outlives the sheet and the tab, and ends with the
     * project (a start that comes back after [close] is stopped at once, [started]).
     */
    val taps = CoroutineScope(SupervisorJob() + main)
    /** STOP calls: never cancelled, so a stop always goes out. */
    private val stops = CoroutineScope(SupervisorJob() + io)

    /** When the app went to the background (null in the foreground), on [now]. */
    private var backgroundSince: Long? = null
    private var hold: CodeBackgroundHold? = null
    private var backgroundJob: Job? = null
    /** Waits for the hold to be confirmed ([holdConfirmMs]). */
    private var confirmJob: Job? = null
    private var giveBack: Job? = null
    /** SE_LSP_STOP calls sent and not yet returned (main thread). */
    private var pendingStops = 0
    /** The same, for the expiry handler, which waits without the main thread's turn. */
    private val inFlight = AtomicInteger(0)
    private var waitLoop: CodeLspWaitLoop? = null
    /** Requests waiting for their ticket's answer (main thread). */
    private val pending = HashMap<Long, CompletableDeferred<CodeLspAnswer>>()
    /** Answers whose event came before the request saw its ticket (at most [EARLY_LIMIT], oldest dropped). */
    private val answered = LinkedHashMap<Long, Pair<Long, CodeLspAnswer>>()
    /**
     * The diagnostics may have changed: a `diagnostics` event, a client started or stopped (by the person or the host),
     * or one went from running to stopped or back. The workspace reads them again.
     */
    var onDiagnosticsChanged: (() -> Unit)? = null
    private val keysListener: () -> Unit = { scope.launch { hostKeysChanged() } }
    private var keysWatched = false

    init {
        if (watchKeys) {
            BuildMachineStore.addHostKeysListener(keysListener)
            keysWatched = true
        }
        machineChanges?.let { flow -> scope.launch { flow.drop(1).collect { machinesChanged() } } }
    }

    // The catalogue and the host choice (no network)

    /** Reads the catalogue (`SE_LSP_SERVERS`: fast, no network, nothing starts). */
    suspend fun loadServers() {
        val read = withContext(io) { runCatching { CodeLspServerRow.list(backend.call(CodeNative.LSP_SERVERS, "{}".toByteArray())) } }
        if (closed) return
        read.getOrNull()?.let { rows = it }
    }

    /** The row that serves [language] (the engine's language id), or null: the device's fallback only. */
    fun row(forLanguage: String): CodeLspServerRow? = rows.firstOrNull { forLanguage in it.languages }

    val machines: List<BuildMachine> get() = machinesSource()

    /** The build machine chosen for [language], if it still exists. */
    fun machine(forLanguage: String): BuildMachine? {
        val id = hosts[forLanguage]?.let { runCatching { UUID.fromString(it) }.getOrNull() } ?: return null
        return machines.firstOrNull { it.id == id }
    }

    /** The person chose which machine serves [language] (null: none). Kept in app data (an atomic, serialized write); nothing starts. */
    fun choose(machine: UUID?, forLanguage: String) {
        settings.update(project) { current ->
            val next = current.serverHosts.toMutableMap()
            if (machine == null) next.remove(forLanguage) else next[forLanguage] = machine.toString().uppercase()
            current.copy(serverHosts = next)
        }
        hosts = settings.settings(project).serverHosts
    }

    /** The newest client of [server], if any. */
    fun client(ofServer: String): Client? = latest[ofServer]?.let { clients[it] }

    fun status(forLanguage: String): CodeServerStatus {
        val row = row(forLanguage) ?: return CodeServerStatus.NoServer
        client(row.server)?.let { client ->
            val state = client.state
            return if (state is CodeLspState.Stopped) CodeServerStatus.Stopped(row.displayName, client.machine.name, state.stop, client.hostStop)
            else CodeServerStatus.Running(row.displayName, client.machine.name, state)
        }
        val machine = machine(forLanguage) ?: return CodeServerStatus.NotSetUp(row.displayName)
        return CodeServerStatus.NotStarted(row.displayName, machine.name)
    }

    /** A running client of [server] (starting, ready, indexing, restarting). */
    fun runningClient(ofServer: String): Client? = client(ofServer)?.takeIf { it.state.isRunning }

    // Start cards (the person's taps only)

    /** A new start card for [language]'s server on its chosen machine (nothing is planned until the card is opened). */
    /** [id]: the card's key (a conversation's card takes its tool call's host-minted key). */
    fun startCard(forLanguage: String, id: String = UUID.randomUUID().toString().lowercase()): CodeServerStartCard? {
        if (closed) return null
        val row = row(forLanguage) ?: return null
        val machine = machine(forLanguage) ?: return null
        return CodeServerStartCard(this, CodeServerStartCard.Purpose.Start, row.server, row.displayName, machine, forLanguage, id = id, now = cardClock)
    }

    /** A new Sync and restart card for the running client of [language]'s server (on its own machine). */
    fun restartCard(forLanguage: String): CodeServerStartCard? {
        if (closed) return null
        val row = row(forLanguage) ?: return null
        val client = runningClient(row.server) ?: return null
        return CodeServerStartCard(this, CodeServerStartCard.Purpose.SyncRestart(client.id), row.server, row.displayName, client.machine,
            forLanguage, now = cardClock)
    }

    /** Whether the machine with [machine]'s id is still exactly [machine] (id, name, host, port, user, work folder). */
    fun unchanged(machine: BuildMachine): Boolean = machines.firstOrNull { it.id == machine.id } == machine

    /**
     * `SE_LSP_PLAN` for a card the person opened: connects to the machine (host key, the device key) and runs the
     * person's login shell there; syncs and starts nothing. Only [CodeServerStartCard] calls it (open, Check again, after
     * a stale start).
     */
    suspend fun plan(server: String, machine: BuildMachine): CodeServerPlanOutcome {
        if (closed) return CodeServerPlanOutcome.Closed
        val request = request(server, machine)
        val answer = withContext(io) { runCatching { CodeLspPlan.answer(backend.call(CodeNative.LSP_PLAN, request)) } }
        if (closed) return CodeServerPlanOutcome.Closed
        answer.getOrNull()?.let { return CodeServerPlanOutcome.Planned(CodeServerPlanned(it.plan, it.facts, it.restartLimit)) }
        return closedOr(answer.exceptionOrNull())?.let { CodeServerPlanOutcome.Refused(it) } ?: CodeServerPlanOutcome.Closed
    }

    /** `SE_LSP_START` with the plan the card showed, unchanged: the person's tap on Start only. */
    suspend fun start(server: String, machine: BuildMachine, plan: CodeLspPlan, keyEpochAtPlan: Int): CodeServerStartOutcome {
        if (closed) return CodeServerStartOutcome.Closed
        val request = request(server, machine, plan)
        val answer = withContext(io) { runCatching { clientOf(backend.call(CodeNative.LSP_START, request)) } }
        return started(answer, server, machine, keyEpochAtPlan)
    }

    /**
     * `SE_LSP_SYNC_RESTART` with the plan the card showed: the person's tap on Sync and restart only. The project's files
     * (Senko's and the person's saved changes) reach the machine now, and the server starts again.
     */
    suspend fun syncRestart(client: Long, server: String, machine: BuildMachine, plan: CodeLspPlan, keyEpochAtPlan: Int): CodeServerStartOutcome {
        if (closed) return CodeServerStartOutcome.Closed
        val request = request(server, machine, plan, client)
        val answer = withContext(io) { runCatching { clientOf(backend.call(CodeNative.LSP_SYNC_RESTART, request)) } }
        val outcome = started(answer, server, machine, keyEpochAtPlan)
        // Once its checks passed, the old client stopped whatever came after: read what the engine says it is now.
        if (outcome !is CodeServerStartOutcome.Started) refreshClients()
        else clients[client]?.takeIf { it.state.isRunning }?.let { old ->
            clients = clients + (client to old.copy(state = CodeLspState.Stopped(CodeLspStop("user"))))
        }
        return outcome
    }

    private fun clientOf(bytes: ByteArray): Long =
        (runCatching { codeJson.parseToJsonElement(String(bytes, Charsets.UTF_8)) as? JsonObject }.getOrNull()?.get("client") as? JsonPrimitive)
            ?.content?.toLongOrNull() ?: throw CodeNative.BridgeException(CodeNative.PANIC, "unreadable answer", 0)

    /**
     * A start's answer. A start takes seconds to a minute (the project is synced first): if the machine was edited or
     * removed, or a host key trusted or forgotten, while it ran, what the card showed is no longer what runs, so the new
     * client stops at once (the card says the machine changed, or is planned and shown again). One that comes back after
     * the project closed is stopped too: the engine keeps an unheld project open on Android, so nothing else would.
     */
    private fun started(answer: Result<Long>, server: String, machine: BuildMachine, keyEpochAtPlan: Int): CodeServerStartOutcome {
        val id = answer.getOrNull()
        if (id != null) {
            if (closed) {
                stopUnknown(id)
                return CodeServerStartOutcome.Closed
            }
            clients = clients + (id to Client(id, server, machine, CodeLspState.Starting))
            latest = latest + (server to id)
            startWaiting()
            if (!unchanged(machine)) {
                stop(id, HostStop.MACHINE_CHANGED)
                return CodeServerStartOutcome.Refused(CodeServerRefusal.MachineChanged)
            }
            if (keyEpoch() != keyEpochAtPlan) {
                stop(id, HostStop.HOST_KEYS)
                return CodeServerStartOutcome.Stale
            }
            // Finished while the app is away: past the limit since leaving, stopped now (the stop still held awake);
            // else watched like the others, from the moment it left.
            val since = backgroundSince
            if (since != null && now() - since >= backgroundLimitMs) stopForBackground() else watchBackground()
            onDiagnosticsChanged?.invoke()
            return CodeServerStartOutcome.Started(id)
        }
        val error = answer.exceptionOrNull()
        if (error is CodeNative.BridgeException && (error.code == "stale" || error.status == CodeNative.STALE)) {
            return if (closed) CodeServerStartOutcome.Closed else CodeServerStartOutcome.Stale
        }
        val refusal = closedOr(error) ?: return CodeServerStartOutcome.Closed
        return if (closed) CodeServerStartOutcome.Closed else CodeServerStartOutcome.Refused(refusal)
    }

    /** A refusal, or null when the project closed under the call (`SE_HANDLE`, "cancelled"). */
    private fun closedOr(error: Throwable?): CodeServerRefusal? {
        val bridge = error as? CodeNative.BridgeException ?: return CodeServerRefusal.Other
        if (bridge.status == CodeNative.HANDLE || bridge.code == "cancelled") return null
        return CodeServerRefusal.of(bridge)
    }

    // Stopping

    /** The person's Stop (`SE_LSP_STOP`). */
    fun stop(client: Long) = stop(client, null)

    /**
     * Stops [id] (marked stopped here at once). With [waitMs], the SE_LSP_STOP call returns only once the server's
     * connection has closed on its machine (or [waitMs] passed): the engine's `stopped` report comes before its shutdown
     * has left, so only the call's return says the stop went out.
     */
    private fun stop(id: Long, host: HostStop?, waitMs: Long = 0) {
        val client = clients[id] ?: return
        if (!client.state.isRunning) return
        clients = clients + (id to client.copy(state = CodeLspState.Stopped(CodeLspStop("user")), hostStop = host))
        clientEnded(id)
        onDiagnosticsChanged?.invoke()
        val request = if (waitMs > 0) "{\"client\":$id,\"waitMs\":${minOf(waitMs, 5_000)}}" else "{\"client\":$id}"
        pendingStops += 1
        inFlight.incrementAndGet()
        stops.launch {
            runCatching { backend.call(CodeNative.LSP_STOP, request.toByteArray()) }
            inFlight.decrementAndGet()
            withContext(main) { pendingStops -= 1 }
        }
    }

    /** A client the service doesn't keep (a start that came back after the close): stopped at once. */
    private fun stopUnknown(id: Long) {
        stops.launch { runCatching { backend.call(CodeNative.LSP_STOP, "{\"client\":$id}".toByteArray()) } }
    }

    private fun stopAll(host: HostStop, waitMs: Long = 0) {
        for (id in clients.keys.sorted()) if (clients[id]?.state?.isRunning == true) stop(id, host, waitMs)
    }

    /** A host key was trusted or forgotten (any machine's): every server this project's taps started stops. */
    fun hostKeysChanged() {
        if (closed) return
        stopAll(HostStop.HOST_KEYS)
    }

    /** The person's build machines changed: a client whose machine was edited or removed stops. */
    fun machinesChanged() {
        if (closed) return
        val now = machines
        for ((id, client) in clients) if (client.state.isRunning && client.machine !in now) stop(id, HostStop.MACHINE_CHANGED)
    }

    /**
     * The app left ([foreground] false: ON_STOP) or came back (ON_START). Past [backgroundLimitMs] away, the project's
     * servers stop, and the next start needs a new tap:
     * - while away, a timer stops them at the limit, with the process held awake for that time ([holder]: Android's
     *   cached-apps freezer can freeze a backgrounded app within seconds, and a frozen timer never fires);
     * - on return the time away is checked FIRST, before the timer is cancelled and before any queued work (a wait-loop
     *   event, a reconnect) runs, and past the limit every client is stopped right there.
     */
    fun lifecycleChanged(foreground: Boolean) {
        if (foreground) {
            val since = backgroundSince
            if (since != null && now() - since >= backgroundLimitMs) stopAll(HostStop.BACKGROUND)
            backgroundSince = null
            backgroundJob?.cancel()
            backgroundJob = null
            confirmJob?.cancel()
            confirmJob = null
            giveBack?.cancel()
            giveBack = null
            endHold()
            return
        }
        if (closed || backgroundSince != null) return
        backgroundSince = now()
        watchBackground()
    }

    private fun endHold() {
        hold?.end?.invoke()
        hold = null
    }

    /**
     * While away with a client running: holds the process awake and stops every client at the limit (counted from
     * leaving), or 5 s before the system takes the time back, whichever comes first. With no time at all, stops at once.
     * Also called when a start finishes while away. Does nothing in the foreground or when already watching.
     */
    private fun watchBackground() {
        val since = backgroundSince ?: return
        if (closed || hold != null || backgroundJob != null || clients.values.none { it.state.isRunning }) return
        val held = holder.hold {
            // The system takes the time back: the stop goes out with what time is safely left (1 s kept for the end), and
            // the time is given back once those calls returned, waited for on a plain thread (never the main thread).
            val left = (hold?.remaining?.invoke() ?: 0L) - 1_000
            val waitMs = left.coerceIn(0, BACKGROUND_STOP_WAIT_MS)
            stopAll(HostStop.BACKGROUND, waitMs)
            val expiring = hold
            if (waitMs <= 0) endHold() else Thread({
                val until = System.nanoTime() + (waitMs + 200) * 1_000_000
                while (inFlight.get() > 0 && System.nanoTime() < until) Thread.sleep(10)
                expiring?.end?.invoke()
            }, "code.lsp.expiry").start()
        }
        hold = held
        if (held.denied) return stopForBackground()
        // Scheduled is not held: until the system has really started the keep-awake job, the process can be frozen and
        // a timer would never fire. Not confirmed within the bound: stop now, while the process still runs.
        val confirmBy = now() + holdConfirmMs
        confirmJob?.cancel()
        confirmJob = scope.launch {
            while (hold === held && !held.confirmed()) {
                if (now() >= confirmBy) {
                    backgroundJob?.cancel()
                    backgroundJob = null
                    confirmJob = null
                    stopForBackground()
                    return@launch
                }
                delay(50)
            }
        }
        backgroundJob = scope.launch {
            var deadline = since + backgroundLimitMs
            while (true) {
                val at = now()
                hold?.remaining?.invoke()?.let { left -> deadline = minOf(deadline, at + left - 5_000) }
                if (at >= deadline) break
                delay(minOf(deadline - at, 250))
            }
            // Done watching: a start that finishes later while still away is watched (and stopped) anew.
            backgroundJob = null
            stopForBackground()
        }
    }

    /**
     * Stops every client for the background with `waitMs`, and gives the time back only when those SE_LSP_STOP calls have
     * returned (the connections closed on their machines, or the wait passed): the engine's `stopped` report comes before
     * its shutdown leaves, so it proves nothing. A safety cap of the wait plus [stopGraceMs], on [now], still gives the time
     * back if a call never returns. The clients stay stopped either way.
     */
    private fun stopForBackground() {
        if (hold == null) {
            hold = holder.hold {
                stopAll(HostStop.BACKGROUND)
                endHold()
            }
        }
        stopAll(HostStop.BACKGROUND, BACKGROUND_STOP_WAIT_MS)
        val cap = now() + BACKGROUND_STOP_WAIT_MS + stopGraceMs
        giveBack?.cancel()
        giveBack = scope.launch {
            while (pendingStops > 0 && now() < cap) delay(50)
            endHold()
            // A start that finished while this stop was given back is watched now (final review M3).
            watchBackground()
        }
    }

    /**
     * The project closed: every client stops (and a start or plan under way comes to nothing here; a start that comes
     * back is stopped), the wait loop ends, and the background hold is given back.
     */
    fun close() {
        if (closed) return
        stopAll(HostStop.CLOSED)
        closed = true
        publishes.value = Publishes(emptyMap(), emptySet(), closed = true)
        for (ticket in pending.keys.toList()) finish(ticket, CodeLspAnswer.Failed)
        answered.clear()
        onDiagnosticsChanged = null
        backgroundJob?.cancel()
        confirmJob?.cancel()
        giveBack?.cancel()
        endHold()
        waitLoop?.stop()
        waitLoop = null
        if (keysWatched) BuildMachineStore.removeHostKeysListener(keysListener)
        keysWatched = false
        scope.cancel()
    }

    // Events

    private fun startWaiting() {
        if (waitLoop != null || closed) return
        val loop = CodeLspWaitLoop(backend) { events -> scope.launch { handle(events) } }
        waitLoop = loop
        loop.start()
    }

    fun handle(events: List<CodeLspEvent>) {
        if (closed) return
        var diagnosticsChanged = false
        for (event in events) {
            when (event) {
                is CodeLspEvent.State -> {
                    val client = clients[event.client] ?: continue
                    // One the host stopped stays stopped here, whatever was queued before its stop.
                    if (client.hostStop != null && event.state.isRunning) continue
                    if (client.state.isRunning != event.state.isRunning) diagnosticsChanged = true
                    clients = clients + (event.client to client.copy(state = event.state))
                    // A server that stops or restarts won't report on what Senko changed (10b N3: a restart too).
                    if (!event.state.isRunning || event.state is CodeLspState.Restarting) clientEnded(event.client)
                }
                is CodeLspEvent.Result -> deliver(CodeLspAnswer.Result(event.result, event.revision, event.stale), event.ticket)
                is CodeLspEvent.Failed -> deliver(CodeLspAnswer.Failed, event.ticket)
                is CodeLspEvent.Diagnostics -> {
                    reported(event)
                    diagnosticsChanged = true
                }
                CodeLspEvent.Other -> Unit
            }
        }
        if (diagnosticsChanged) onDiagnosticsChanged?.invoke()
    }

    /** A ticket's answer to its waiting request, or kept a moment for a request that hasn't seen its ticket yet. */
    private fun deliver(answer: CodeLspAnswer, ticket: Long) {
        if (pending.containsKey(ticket)) return finish(ticket, answer)
        // Kept a moment only: an answer nobody claims (its request was cancelled) goes after EARLY_KEEP_MS.
        val at = System.nanoTime()
        answered.entries.removeAll { at - it.value.first > EARLY_KEEP_MS * 1_000_000 }
        answered[ticket] = at to answer
        while (answered.size > EARLY_LIMIT) answered.remove(answered.keys.first())
    }

    private fun finish(ticket: Long, answer: CodeLspAnswer) {
        pending.remove(ticket)?.complete(answer)
    }

    // Requests to a running server (completion, signature help, hover) and diagnostics

    /**
     * Whether [language]'s server has a client the person's tap started that runs now (starting, ready, indexing,
     * restarting). Only then does the editor ask it anything; nothing here plans, starts or stops one.
     */
    fun serving(language: String): Boolean {
        if (closed) return false
        val row = row(language) ?: return false
        return runningClient(row.server) != null
    }

    /** Whether any client of the project runs (diagnostics are read only then). */
    val anyRunning: Boolean get() = !closed && clients.values.any { it.state.isRunning }

    /**
     * SE_LSP_REQUEST [kind] at [pos] of [buffer] at [revision], the call off the main thread ([io], never the dispatcher
     * typing uses); the answer comes through the wait loop's `result`/`failed` event for its ticket. A cancelled caller
     * cancels the ticket (SE_LSP_CANCEL, no event follows); the project closing, or no answer within [requestTimeoutMs],
     * answers [CodeLspAnswer.Failed]. Asks only a server that already runs: the engine answers `noServer` otherwise, and
     * nothing starts.
     */
    suspend fun request(buffer: Long, revision: Long, pos: CodePos, kind: CodeLspKind): CodeLspAnswer {
        if (closed) return CodeLspAnswer.Failed
        val input = buildJsonObject {
            put("buffer", buffer); put("revision", revision)
            put("pos", buildJsonObject { put("line", pos.line); put("col", pos.col) })
            put("kind", kind.json())
        }.toString().toByteArray(Charsets.UTF_8)
        // Not cancellable while the call runs: a ticket the engine gave must be known, so it can be cancelled. A caller
        // cancelled meanwhile never sees the answer (withContext throws on the way back), so the ticket is cancelled right
        // here, on the IO thread, as soon as it is known.
        // A caller cancelled after that check, on the way back to the main thread (withContext then throws and the bytes
        // are gone), still cancels it: the ticket is kept here, and whoever sees the cancellation first sends the one cancel.
        val caller = currentCoroutineContext()[Job]
        var issued: Long? = null
        val cancelSent = AtomicBoolean(false)
        fun cancelIssued(ticket: Long) {
            if (cancelSent.compareAndSet(false, true)) runCatching { backend.call(CodeNative.LSP_CANCEL, "{\"ticket\":$ticket}".toByteArray()) }
        }
        val sent = try {
            withContext(NonCancellable + io) {
                runCatching { backend.call(CodeNative.LSP_REQUEST, input) }.also { result ->
                    val ticket = result.getOrNull()?.let(::codeLspTicket)
                    issued = ticket
                    if (caller?.isCancelled == true && ticket != null) cancelIssued(ticket)
                }
            }
        } catch (cancelled: CancellationException) {
            issued?.let { ticket ->
                answered.remove(ticket)
                if (!cancelSent.get()) stops.launch { cancelIssued(ticket) }
            }
            throw cancelled
        }
        val bytes = sent.getOrElse { error ->
            val bridge = error as? CodeNative.BridgeException ?: return CodeLspAnswer.Failed
            if (bridge.status == CodeNative.STALE) return CodeLspAnswer.NotCurrent(bridge.revision)
            return CodeLspAnswer.Refused(bridge.code?.takeIf { it.isNotEmpty() } ?: "failed")
        }
        val ticket = codeLspTicket(bytes) ?: return CodeLspAnswer.Failed
        if (closed) return CodeLspAnswer.Failed
        if (!currentCoroutineContext().isActive) {
            // Cancelled already (the IO block sent SE_LSP_CANCEL); nothing waits for it.
            answered.remove(ticket)
            return CodeLspAnswer.Failed
        }
        answered.remove(ticket)?.let { return it.second }
        val answer = CompletableDeferred<CodeLspAnswer>()
        pending[ticket] = answer
        return try {
            withTimeoutOrNull(requestTimeoutMs) { answer.await() } ?: CodeLspAnswer.Failed.also { finish(ticket, it) }
        } catch (cancelled: CancellationException) {
            cancel(ticket)
            throw cancelled
        }
    }

    /** The ticket's caller went away: it answers failed now and the engine forgets it (no event follows). */
    private fun cancel(ticket: Long) {
        finish(ticket, CodeLspAnswer.Failed)
        val input = "{\"ticket\":$ticket}".toByteArray()
        stops.launch { runCatching { backend.call(CodeNative.LSP_CANCEL, input) } }
    }

    /**
     * SE_LSP_DIAGNOSTICS for the project, or for [path] only, at [minSeverity] or worse (the engine's default: hint) (never
     * waits for a server), off the main thread: null with no server running or on any refusal (no error state: diagnostics
     * are simply absent).
     */
    suspend fun diagnostics(path: String? = null, minSeverity: String? = null): CodeDiagnosticsAnswer? {
        if (closed) return null
        val input = buildJsonObject {
            minSeverity?.let { put("minSeverity", it) }
            path?.let { put("path", it) }
        }.toString().toByteArray(Charsets.UTF_8)
        val read = withContext(io) { runCatching { CodeDiagnosticsAnswer.of(backend.call(CodeNative.LSP_DIAGNOSTICS, input)) } }
        if (closed) return null
        return read.getOrNull()
    }

    // Senko's edits and the server's own report on them (lsp_diagnostics' `settled`, Phase 5 Task 10)

    /** A file Senko changed: the client whose report is waited for, the buffer revision Senko's edit made, and when (on [now]). */
    private class Awaiting(val client: Long, val revision: Long, val since: Long)

    /**
     * Files Senko changed while a server of their language ran (path → [Awaiting]); files whose wait ended without their
     * server's report (its server stopped or restarted, its tab closed: the next wait covering one answers not settled,
     * once); and whether the project closed.
     */
    private class Publishes(val awaiting: Map<String, Awaiting>, val abandoned: Set<String>, val closed: Boolean = false)

    private val publishes = MutableStateFlow(Publishes(emptyMap(), emptySet()))

    /** Files Senko changed while a server of their language ran, until that server's own report covers Senko's edit. */
    val awaitingPublish: Set<String> get() = publishes.value.awaiting.keys

    /** Tests: files whose wait ended without a report, not yet answered. */
    internal val abandonedPublish: Set<String> get() = publishes.value.abandoned

    /** How long a file is waited for, from Senko's edit. */
    var settleTimeoutMs: Long = SETTLE_TIMEOUT_MS

    private fun setPublishes(awaiting: Map<String, Awaiting> = publishes.value.awaiting, abandoned: Set<String> = publishes.value.abandoned) {
        val now = publishes.value
        if (awaiting != now.awaiting || abandoned != now.abandoned) publishes.value = Publishes(awaiting, abandoned, now.closed)
    }

    /**
     * Senko changed [path] (a file of [language]) and the engine's buffer is at [revision] now: if a server of that
     * language runs, a report of its own covering that revision is waited for (a newer edit replaces the entry), and an
     * older wait on [path] that ended without a report no longer speaks for it. An edit while no server runs changes
     * nothing (a mark stays: a server started later never reported on it). Called right after the engine took Senko's
     * edit, before anything suspends, so a report that comes during the save counts.
     */
    fun senkoEdited(path: String, language: String, revision: Long) {
        val client = servingClient(language) ?: return
        val current = publishes.value
        setPublishes(current.awaiting + (path to Awaiting(client, revision, now())), current.abandoned - path)
    }

    /**
     * A `diagnostics` event for [path]: only a server's publish ([CodeLspEvent.Diagnostics.PUBLISH]) whose version is at or
     * after the revision of Senko's edit settles it. The engine moving its own list (`edit`), a cleared list (`cleared`,
     * the stop takes the entry anyway), an older engine's event without a source, and a publish with no version (no proof
     * which text it was for) keep it waiting, and the answer is `settled: false` at the timeout (ruling 2026-12-01).
     */
    private fun reported(event: CodeLspEvent.Diagnostics) {
        val now = publishes.value.awaiting
        val entry = now[event.path] ?: return
        if (event.source != CodeLspEvent.Diagnostics.PUBLISH) return
        val version = event.version ?: return
        if (version >= entry.revision) setPublishes(awaiting = now - event.path)
    }

    /** [client] stopped or restarts: none of its files will get its report (each answers not settled once). */
    private fun clientEnded(client: Long) {
        val now = publishes.value
        val ended = now.awaiting.filterValues { it.client == client }.keys
        if (ended.isNotEmpty()) setPublishes(now.awaiting - ended, now.abandoned + ended)
    }

    /** [path] is no longer open anywhere (its tab and Senko's hold let go): its report is no longer waited for. */
    fun fileClosed(path: String) {
        val now = publishes.value
        if (path in now.awaiting) setPublishes(now.awaiting - path, now.abandoned + path)
    }

    /**
     * Waits until no file Senko changed ([path] alone, when given) waits for its server's report, each at most
     * [settleTimeoutMs] from its own edit. True only when every one of them got its server's report (settled). False
     * when one ran out (it is then not waited for again, so a file the server never reports on costs one call), when its
     * wait ended without a report (its server stopped or restarted, or its tab closed: before this call or during it;
     * answered once), or when the project closed. Nothing polls: it wakes on the reports themselves (the wait loop's
     * events), a server stopping and the close; a cancelled caller (a stopped turn) ends it at once.
     */
    suspend fun waitForPublish(path: String?): Boolean {
        fun covers(file: String) = path == null || file == path
        var settled = true
        fun consumeAbandoned(among: (String) -> Boolean) {
            val now = publishes.value
            val gone = now.abandoned.filter(among).toSet()
            if (gone.isEmpty()) return
            settled = false
            setPublishes(abandoned = now.abandoned - gone)
        }
        consumeAbandoned(::covers)
        val first = publishes.value.awaiting.filterKeys(::covers)
        if (first.isEmpty()) return settled
        val deadline = first.values.maxOf { it.since } + settleTimeoutMs
        val left = deadline - now()
        val ended = if (left <= 0) null else withTimeoutOrNull(left) { publishes.first { state -> state.closed || first.keys.none { it in state.awaiting } } }
        if (ended == null) {
            // Ran out: what is still waited for (of those) goes, and the answer says not settled.
            val still = first.keys.filter { it in publishes.value.awaiting }.toSet()
            setPublishes(awaiting = publishes.value.awaiting - still)
            if (still.isNotEmpty()) settled = false
        }
        // A file whose wait ended during this one without its report (a stop, a restart, its tab closed).
        consumeAbandoned { it in first.keys }
        return settled && !publishes.value.closed
    }

    /** The running client that serves [language] (the one whose answers, and their tokens and handles, are its own). */
    fun servingClient(language: String): Long? {
        if (closed) return null
        val row = row(language) ?: return null
        return runningClient(row.server)?.id
    }

    /** What reading a file outside the project came to. */
    sealed interface PeekOutcome {
        class Read(val name: String, val text: String) : PeekOutcome {
            override fun toString(): String = "Read(redacted)"
        }
        /** The engine's code (`noServer`, `limit`, `notFile`, `binary`, `badRequest`, a connection's code). */
        data class Refused(val code: String) : PeekOutcome
        /** The project closed meanwhile: nothing to show. */
        data object Closed : PeekOutcome
    }

    /**
     * `SE_LSP_PEEK`: the file behind [token] (from [client]'s own definition or references answer), read on the build
     * machine, read-only, at most 1 MiB. Slow (its own connection): off the main thread. Only the person's tap on a
     * location calls this; the text is untrusted, never logged and never handed to Senko.
     */
    suspend fun peek(client: Long, token: String): PeekOutcome {
        if (closed) return PeekOutcome.Closed
        val input = buildJsonObject { put("client", client); put("token", token) }.toString().toByteArray(Charsets.UTF_8)
        val read = withContext(io) {
            runCatching {
                val obj = codeJson.parseToJsonElement(String(backend.call(CodeNative.LSP_PEEK, input), Charsets.UTF_8)) as JsonObject
                PeekOutcome.Read(obj["name"].str() ?: error("no name"), obj["untrustedText"].str() ?: error("no text"))
            }
        }
        if (closed) return PeekOutcome.Closed
        read.getOrNull()?.let { return it }
        val bridge = read.exceptionOrNull() as? CodeNative.BridgeException ?: return PeekOutcome.Refused("failed")
        if (bridge.status == CodeNative.HANDLE || bridge.code == "cancelled") return PeekOutcome.Closed
        return PeekOutcome.Refused(bridge.code?.takeIf { it.isNotEmpty() } ?: "failed")
    }

    /**
     * `SE_LSP_PREVIEW_EDIT` of a held edit (the handle is used up): every file and change, whole. Slow (reads files): off
     * the main thread. The person's path only: never Senko's tools or the model.
     */
    suspend fun previewEdit(handle: String): Result<CodeEditPreview> {
        if (closed) return Result.failure(CodeEditRefusalException(CodeEditRefusal.CLOSED))
        val input = buildJsonObject { put("edit", handle) }.toString().toByteArray(Charsets.UTF_8)
        val read = withContext(io) { runCatching { backend.call(CodeNative.LSP_PREVIEW_EDIT, input) } }
        if (closed) return Result.failure(CodeEditRefusalException(CodeEditRefusal.CLOSED))
        val bytes = read.getOrElse { return Result.failure(CodeEditRefusalException(CodeEditRefusal.of(it))) }
        // Read off the main thread too (up to 4 MiB of listed text).
        val preview = withContext(io) { CodeEditPreview.of(bytes) }
        return preview?.let { Result.success(it) } ?: Result.failure(CodeEditRefusalException(CodeEditRefusal("badEdit")))
    }

    /**
     * `SE_LSP_APPLY` of exactly what the preview [handle] showed (the handle is used up): all or nothing, or
     * `applyIncomplete` naming what was left changed. Slow (writes files): off the main thread. The person's tap only.
     */
    suspend fun applyEdit(handle: String): Result<CodeApplyAnswer> {
        if (closed) return Result.failure(CodeEditRefusalException(CodeEditRefusal.CLOSED))
        val input = buildJsonObject { put("preview", handle) }.toString().toByteArray(Charsets.UTF_8)
        val read = withContext(io) { runCatching { backend.call(CodeNative.LSP_APPLY, input) } }
        val bytes = read.getOrElse { error ->
            val refusal = CodeEditRefusal.of(error)
            // An apply that finished is reported even if the project is closing (the files changed).
            return Result.failure(CodeEditRefusalException(if (closed && refusal.code != "applyIncomplete") CodeEditRefusal.CLOSED else refusal))
        }
        return CodeApplyAnswer.of(bytes)?.let { Result.success(it) } ?: Result.failure(CodeEditRefusalException(CodeEditRefusal("failed")))
    }

    /** The clients' states as the engine has them now (`SE_LSP_SERVERS`, no network). */
    suspend fun refreshClients() {
        loadServers()
        var next = clients
        for (row in rows) for (entry in row.clients) next[entry.client]?.let { next = next + (entry.client to it.copy(state = entry.state)) }
        clients = next
    }

    // The log (the person's request only)

    /** The server's stderr and log messages (`SE_LSP_LOG`): untrusted, for the sheet's log view only; never logged, never given to Senko. */
    suspend fun log(client: Long): String? {
        val read = withContext(io) {
            runCatching {
                val obj = codeJson.parseToJsonElement(String(backend.call(CodeNative.LSP_LOG, "{\"client\":$client}".toByteArray()), Charsets.UTF_8)) as JsonObject
                obj["text"].str()
            }
        }
        if (closed) return null
        return read.getOrNull()
    }

    // The device's fallback (no server)

    /** `SE_WORD_COMPLETE` at [pos] of [buffer] at [revision]: null when it was refused (a newer revision, no buffer). */
    suspend fun wordComplete(buffer: Long, revision: Long, pos: CodePos): CodeWordCompletion? {
        if (closed) return null
        val request = buildJsonObject {
            put("buffer", buffer); put("revision", revision)
            put("pos", buildJsonObject { put("line", pos.line); put("col", pos.col) })
        }.toString().toByteArray()
        val read = withContext(io) { runCatching { CodeWordCompletion.of(backend.call(CodeNative.WORD_COMPLETE, request)) } }
        if (closed) return null
        return read.getOrNull()
    }

    /** `SE_OUTLINE` of [buffer] at [revision] (on demand, never per keystroke). */
    suspend fun outline(buffer: Long, revision: Long): CodeOutline? {
        if (closed) return null
        val request = buildJsonObject { put("buffer", buffer); put("revision", revision) }.toString().toByteArray()
        val read = withContext(io) { runCatching { CodeOutline.of(backend.call(CodeNative.OUTLINE, request)) } }
        if (closed) return null
        return read.getOrNull()
    }

    // Plumbing

    /** The project's mirror, as the Run tab names it (CodeRunController.mirror): the same folder on the machine. */
    fun mirror(): JsonObject = buildJsonObject {
        put("projectId", project.raw.lowercase())
        put("deviceId", deviceId())
        put("name", title)
        settings.settings(project).remotes["origin"]?.let { url ->
            put("remote", buildJsonObject { put("name", "origin"); put("url", url) })
        }
    }

    /** `{"client"?,"server","machine","mirror","plan"?}`, the plan as the engine answered it. */
    internal fun request(server: String, machine: BuildMachine, plan: CodeLspPlan? = null, client: Long? = null): ByteArray = buildJsonObject {
        client?.let { put("client", it) }
        put("machine", machine.engineForm())
        put("mirror", mirror())
        plan?.let { put("plan", it.raw) }
        put("server", server)
    }.toString().toByteArray(Charsets.UTF_8)

    /** A card made again inert after a recreation (the sheet's restore): same clock as the others. */
    fun restoredCard(purpose: CodeServerStartCard.Purpose, row: CodeLspServerRow, machine: BuildMachine, language: String?): CodeServerStartCard =
        CodeServerStartCard(this, purpose, row.server, row.displayName, machine, language, restored = true, now = cardClock)

    /** Tests: whether the wait loop runs. */
    internal val waiting: Boolean get() = waitLoop != null

    /** Tests: requests waiting for their answer. */
    internal val pendingRequests: Int get() = pending.size

    /**
     * Tests only (debug builds): a client of [server] as a card's tapped start would have left it (the start itself is the
     * card's business and has its own tests), with the wait loop running.
     */
    @androidx.annotation.VisibleForTesting
    internal fun adoptRunningClientForTests(id: Long, server: String, machine: BuildMachine, state: CodeLspState = CodeLspState.Ready) {
        if (!com.usesenko.app.BuildConfig.DEBUG) return
        clients = clients + (id to Client(id, server, machine, state))
        latest = latest + (server to id)
        startWaiting()
        onDiagnosticsChanged?.invoke()
    }

    companion object {
        /** The app may stay in the background this long before the project's servers stop. */
        const val BACKGROUND_LIMIT_MS = 30_000L
        /** How long a background stop waits for the machine-side close (SE_LSP_STOP `waitMs`). */
        const val BACKGROUND_STOP_WAIT_MS = 3_000L
        /** How long the keep-awake job may take to start before the hold counts as denied. */
        const val HOLD_CONFIRM_MS = 2_000L
        /** How long lsp_diagnostics waits for a running server's report on a file Senko just changed. */
        const val SETTLE_TIMEOUT_MS = 5_000L
        /** A request with no answer by then counts as failed. */
        const val REQUEST_TIMEOUT_MS = 20_000L
        /** Answers kept for requests that haven't seen their ticket yet. */
        private const val EARLY_LIMIT = 64
        /** How long an early answer is kept for its request. */
        private const val EARLY_KEEP_MS = 5_000L
    }
}

/**
 * The project's one `SE_LSP_WAIT` loop, on a thread of its own (never the main thread, the Code-native-io worker or the
 * session's lock): waits up to 500 ms at a time and hands the events on. Ends when stopped or when the project is gone
 * (`SE_HANDLE`). Nothing is logged: no text of the engine's or a server's.
 */
class CodeLspWaitLoop(private val backend: CodeLspBackend, private val deliver: (List<CodeLspEvent>) -> Unit) {
    private val stopped = AtomicBoolean(false)

    fun start() {
        Thread({ run() }, THREAD_NAME).apply { isDaemon = true }.start()
    }

    fun stop() = stopped.set(true)

    private fun run() {
        val request = "{\"timeoutMs\":500}".toByteArray()
        var failures = 0
        while (!stopped.get()) {
            try {
                val bytes = backend.call(CodeNative.LSP_WAIT, request)
                failures = 0
                val answer = CodeLspWaitAnswer.of(bytes)
                if (answer == null) { Thread.sleep(200); continue }
                if (answer.events.isNotEmpty() && !stopped.get()) deliver(answer.events)
            } catch (error: CodeNative.BridgeException) {
                if (error.status == CodeNative.HANDLE) return
                failures += 1
                Thread.sleep(minOf(2_000L, 200L * failures))
            } catch (_: InterruptedException) {
                return
            } catch (_: RuntimeException) {
                failures += 1
                Thread.sleep(minOf(2_000L, 200L * failures))
            }
        }
    }

    companion object {
        const val THREAD_NAME = "code.lsp.wait"
    }
}
