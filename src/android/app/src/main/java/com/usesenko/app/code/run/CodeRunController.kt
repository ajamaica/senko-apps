package com.usesenko.app.code.run

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.BuildConfig
import com.usesenko.app.code.core.CodeJobEvent
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.senko.CodeRunCommand
import com.usesenko.app.code.senko.CodeShellEnvironment
import com.usesenko.app.data.ServiceIntegration
import com.usesenko.app.ui.terminal.emulator.TerminalEmulator
import java.io.ByteArrayOutputStream
import java.util.UUID
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Why Run again is off for the run on screen. */
enum class CodeRunAgainBlock {
    /** The run's build machine was removed, or its name or address changed since: what the panel shows is no longer where it would run. */
    MACHINE_CHANGED,
}

/**
 * One project's runs (the Run tab): saved commands, suggestions, and one run at a time, on this device ([CodeLocalRunner],
 * confined like the project's shell) or on a build machine (SE_RUN_REMOTE: the engine syncs the project to its mirror,
 * then runs the command there on a terminal, in one job). Output is the process's or the machine's bytes: it goes to
 * [emulator] and nowhere else (never parsed, never to the model; the emulator acts on no host marker). The controller lives
 * as long as the project's workspace and runs everything in the workspace's [scope]: leaving the tab, or a dialog or the
 * screen that started a run going away, keeps it going; closing the project ([close]) stops a run on this device at once
 * and cancels a machine's job. Engine and runtime calls run on [io]; a job is followed by its own [CodeJobStream].
 *
 * [start] (and [run]) perform no approval: every caller must hold a person's tap on a command whose whole text and target
 * were on screen. Today only the Run tab's Run and Run again call them; Task 10's approved agent runs will call [start]
 * after the card's Allow, with the text the card showed. iOS twin: Code/Run/CodeRunController.swift.
 */
class CodeRunController(
    private val project: CodeProjectId,
    private val title: String,
    /** The project's folder in the runtime; null when the runtime can't see it (an opened folder): no runs on this device. */
    val guestRoot: String?,
    private val settings: CodeProjectSettingsStore,
    /** The person's build machines (BuildMachineStore.machines). */
    val machines: StateFlow<List<BuildMachine>>,
    /** Saves the open files (the workspace's Save all); false when one couldn't be saved. */
    private val save: suspend () -> Boolean,
    private val local: CodeLocalRunning,
    private val engine: CodeRunEngine,
    /** The runtime's own variables and the person's (never Senko's managed ones); read on [io]. */
    private val variables: suspend () -> Map<String, String>,
    private val integrations: () -> List<ServiceIntegration> = { emptyList() },
    /** This install's stable id (the mirror's `deviceId`). */
    private val deviceId: () -> String,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher = Dispatchers.IO,
    private val stopGraceMs: Long = STOP_GRACE_MS,
    /** The terminal's line when output had to be skipped to keep up (the app's localized sentence). */
    private val skippedNote: () -> String = { "Some output was skipped to keep up." }, // l10n-ok: the app passes its string
) {
    var state by mutableStateOf<CodeRunState>(CodeRunState.Idle)
        private set
    /** The terminal the current (or last) run draws in: a new one per run. */
    var emulator by mutableStateOf(newEmulator(80, 24))
        private set
    /** The run on screen, active or ended. */
    var current by mutableStateOf<CodeRunRecord?>(null)
        private set
    /** Earlier runs this session, newest first. */
    var history by mutableStateOf(emptyList<CodeRunRecord>())
        private set
    /** From the project's files (SE_RUN_SUGGEST), untrusted data. */
    var suggestions by mutableStateOf(emptyList<CodeRunSuggestion>())
        private set
    /** Programs the runtime has, of those `device` suggestions need (null until checked). */
    var deviceTools by mutableStateOf<Set<String>?>(null)
        private set
    /** The current run has drawn something (a run that failed before it started has no terminal to show). */
    var hasOutput by mutableStateOf(false)
        private set
    /** Typing reaches the command (a machine's job drops bytes sent before its `running` phase). */
    val acceptsInput: Boolean get() = state == CodeRunState.Running

    val commands = CodeRunCommandStore(project, settings)
    val localRunsAvailable: Boolean get() = guestRoot != null

    private var localRun: CodeLocalRun? = null
    private var stream: CodeJobStream? = null
    private var job: Long? = null
    private var runJob: Job? = null
    private var killJob: Job? = null
    private var stopRequested = false
    private var killed = false
    private var interrupted = false
    private var closed = false
    /** Increases with each run: a callback from an older run is dropped. */
    private var generation = 0

    /** Tests (debug builds only): every byte the current run's terminal was fed. */
    internal val transcriptForTests = ByteArrayOutputStream()

    private val tail = CodeRunTail(OUTPUT_TAIL_BYTES)

    /** The current run's last output ([OUTPUT_TAIL_BYTES] at most): what a build-machine card tells the model, as plain text. */
    val outputTail: ByteArray get() = tail.bytes()

    /**
     * A command Open in Run asked to show (a command card's, as it ran): the run panel shows it, with where it ran, until the
     * person picks a saved command. Showing it runs nothing; Run under it is the person's own tap, as for any command.
     */
    var revealed by mutableStateOf<CodeRunCommand?>(null)

    /** The command in the editor sheet: a new one (the bar's Add command, a suggestion) or a saved one. */
    var editing by mutableStateOf<CodeRunEditing?>(null)

    /** Shows [command] in the run panel (Open in Run). Nothing runs. */
    fun reveal(command: CodeRunCommand) {
        revealed = command
    }

    /** Who hears how a run started by [start] ended (a build-machine card), by the run's record id. */
    private val endWatchers = HashMap<UUID, (CodeRunRecord?) -> Unit>()

    fun machine(id: UUID): BuildMachine? = machines.value.firstOrNull { it.id == id }

    private fun newEmulator(cols: Int, rows: Int) = TerminalEmulator(cols, rows).apply {
        ignoresHostMarkers = true
        onResponse = { bytes -> send(bytes) }
    }

    // Suggestions

    /** Reads the project's suggestions and, when runs on this device are possible, which programs the runtime has. Showing them runs nothing. */
    suspend fun loadSuggestions() {
        val read = runCatching { engine.suggest() }.getOrNull()
        if (closed) return
        suggestions = read.orEmpty().filter { it.knownKind != null }
        val tools = suggestions.mapNotNull { it.deviceTool }.toSet()
        if (!localRunsAvailable || tools.isEmpty() || deviceTools != null) return
        val found = runCatching { engine.deviceTools(tools) }.getOrDefault(emptySet())
        if (!closed) deviceTools = found
    }

    fun unavailableReason(suggestion: CodeRunSuggestion): CodeRunSuggestionBlock? {
        if (!suggestion.runsOnDevice) return null
        if (!localRunsAvailable) return CodeRunSuggestionBlock.NoLocalRuns
        val tool = suggestion.deviceTool ?: return null
        val tools = deviceTools ?: return null
        return if (tool in tools) null else CodeRunSuggestionBlock.MissingTool(tool)
    }

    /** Suggestions not saved already (by command text). */
    val visibleSuggestions: List<CodeRunSuggestion>
        get() {
            val saved = commands.commands.map { it.command }.toSet()
            return suggestions.filter { it.command !in saved }
        }

    // Running

    fun blocked(command: CodeRunCommand, target: CodeRunTarget): CodeRunProblem? = when (target) {
        CodeRunTarget.Device -> if (localRunsAvailable) null else CodeRunProblem.NoLocalRuns
        is CodeRunTarget.Machine -> if (machine(target.id) == null) CodeRunProblem.MachineMissing else null
    }

    /**
     * Runs [command] on [target]: the person tapped Run under its whole text. Open files are saved first; a machine's run
     * then syncs (progress) and runs. No approval here: see the class comment.
     */
    internal suspend fun run(command: CodeRunCommand, target: CodeRunTarget, id: UUID = UUID.randomUUID()) {
        if (closed || state.isActive) return
        val generation = ++generation
        stopRequested = false
        killed = false
        interrupted = false
        val machine = (target as? CodeRunTarget.Machine)?.let { machine(it.id) }
        current?.takeIf { !it.state.isActive }?.let { history = (listOf(it) + history).take(HISTORY_LIMIT) }
        emulator = newEmulator(emulator.cols, emulator.rows)
        hasOutput = false
        transcriptForTests.reset()
        tail.clear()
        current = CodeRunRecord(id, command, target, machine?.let(CodeRunMachineShown::of), System.currentTimeMillis(), CodeRunState.Saving)
        blocked(command, target)?.let { return finish(CodeRunState.Failed(it), generation) }
        if (CodeRunCommands.problem(command.command) != null) return finish(CodeRunState.Failed(CodeRunProblem.Refused), generation)
        set(CodeRunState.Saving, generation)
        val saved = runCatching { save() }.getOrDefault(false)
        if (generation != this.generation || closed) return
        if (!saved) return finish(CodeRunState.Failed(CodeRunProblem.SaveFailed), generation)
        if (stopRequested) return finish(CodeRunState.Failed(CodeRunProblem.StoppedBeforeStart), generation)
        when (target) {
            CodeRunTarget.Device -> runHere(command, generation)
            is CodeRunTarget.Machine -> runThere(command, machine ?: return finish(CodeRunState.Failed(CodeRunProblem.MachineMissing), generation), generation)
        }
    }

    /**
     * [run] on the controller's own scope (a button, or a build-machine card's Run once): it belongs to the workspace, not to
     * the caller. False when nothing started (a run is going, or the project closed). [ended] hears the run's record once it
     * ends, or null when it never ran. No approval: see the class comment.
     */
    internal fun start(command: CodeRunCommand, target: CodeRunTarget, ended: ((CodeRunRecord?) -> Unit)? = null): Boolean {
        if (closed || state.isActive) return false
        val id = UUID.randomUUID()
        if (ended != null) endWatchers[id] = ended
        runJob = scope.launch {
            try {
                run(command, target, id)
            } finally {
                // It never became the run on screen (the project closed first): it never ran.
                if (current?.id != id) endWatchers.remove(id)?.invoke(null)
            }
        }
        return true
    }

    /**
     * Why Run again is off for the run on screen, or null. A machine run's machine must be exactly as it was (name, address
     * with its user and port, and work folder): what the panel shows is where it would run again.
     */
    fun againBlock(): CodeRunAgainBlock? {
        val record = current ?: return null
        val target = record.target as? CodeRunTarget.Machine ?: return null
        val now = machine(target.id)?.let(CodeRunMachineShown::of)
        return if (now == null || now != record.machine) CodeRunAgainBlock.MACHINE_CHANGED else null
    }

    /** Run again: exactly the command text and target the output panel shows for the run on screen. */
    fun runAgain() {
        val record = current ?: return
        if (state.isActive || againBlock() != null) return
        start(record.command, record.target)
    }

    private suspend fun runHere(command: CodeRunCommand, generation: Int) {
        val root = guestRoot ?: return finish(CodeRunState.Failed(CodeRunProblem.NoLocalRuns), generation)
        set(CodeRunState.Starting, generation)
        val home = CodeShellEnvironment.home(project)
        val started = runCatching {
            withContext(io) {
                val environment = CodeLocalRunner.environment(variables(), integrations(), home)
                val request = CodeLocalRunRequest(CodeLocalRunner.runId(project), root, home, command.command, emulator.cols, emulator.rows, environment)
                // Output is gathered off the main thread and drained one bounded piece at a time (CodeRunOutputPump): a
                // command that prints faster than the terminal draws never queues the main thread without bound, and Stop
                // stays quick. The pump keeps the runtime's order: output, then the exit.
                val pump = CodeRunOutputPump(post = { work -> scope.launch { work() } },
                    deliver = { bytes, skipped -> output(bytes, generation, skipped) },
                    exited = { status -> localExited(status, generation) })
                local.start(request, output = pump::output, onExit = pump::exited)
            }
        }
        val run = started.getOrElse {
            // Never the command, a path or the output.
            Log.e(TAG, "local run start failed")
            return finish(CodeRunState.Failed(CodeRunProblem.StartFailed), generation)
        }
        if (generation != this.generation || closed) { run.kill(); return }
        // It may have ended already (its exit came first).
        if (!state.isActive) return
        localRun = run
        if (state == CodeRunState.Starting) set(CodeRunState.Running, generation)
        if (stopRequested) stop()
    }

    private fun localExited(status: Int, generation: Int) {
        if (generation != this.generation || !state.isActive) return
        killJob?.cancel()
        localRun = null
        when {
            killed -> finish(CodeRunState.Finished(null, "KILL"), generation)
            interrupted && status == 130 -> finish(CodeRunState.Finished(130, "INT"), generation)
            else -> finish(CodeRunState.Finished(status, null), generation)
        }
    }

    private suspend fun runThere(command: CodeRunCommand, machine: BuildMachine, generation: Int) {
        set(CodeRunState.Syncing(null), generation)
        if (!runCatching { engine.prepare() }.getOrDefault(false)) return finish(CodeRunState.Failed(CodeRunProblem.Other), generation)
        if (generation != this.generation || closed) return
        if (stopRequested) return finish(CodeRunState.Failed(CodeRunProblem.StoppedBeforeStart), generation)
        val mirror = withContext(io) { mirror() }
        val request = buildJsonObject {
            put("machine", machine.engineForm())
            put("mirror", mirror)
            put("command", command.command)
            put("cols", emulator.cols.coerceIn(1, 500))
            put("rows", emulator.rows.coerceIn(1, 300))
        }
        val id = try {
            engine.startRemote(request)
        } catch (refused: CodeNative.BridgeException) {
            return finish(CodeRunState.Failed(CodeRunProblem.of(refused.code, CodeRunProblem.detailOf(refused.detailJson), mayHaveStarted = false)), generation)
        } catch (_: Exception) {
            return finish(CodeRunState.Failed(CodeRunProblem.Other), generation)
        }
        val stream = engine.stream(id)
        if (generation != this.generation) { stream.cancel(); return }
        this.stream = stream
        this.job = id
        if (closed || stopRequested) stream.cancel()
        var running = false
        var progressed = false
        stream.events.collect { event ->
            if (generation != this.generation) return@collect
            when (event) {
                is CodeJobEvent.Output -> output(event.bytes, generation)
                is CodeJobEvent.Progress -> {
                    progressed = true
                    if (event.progress.phase == "running") {
                        running = true
                        if (state != CodeRunState.Stopping) set(CodeRunState.Running, generation)
                        // The terminal's first size is the newest one: the one on screen now.
                        engine.resize(id, emulator.cols, emulator.rows)
                    } else if (!running && state != CodeRunState.Stopping) {
                        set(CodeRunState.Syncing(event.progress), generation)
                    }
                }
                is CodeJobEvent.Done -> {
                    var end = CodeRunProblem.ending(event.status, event.result, running, progressed)
                    // Stopped while the command was being started: it may have started (never "nothing ran").
                    val problem = (end as? CodeRunState.Failed)?.problem
                    if (stopRequested && !running && (problem == CodeRunProblem.ConnectionLost || problem == CodeRunProblem.Network)) {
                        end = CodeRunState.Failed(CodeRunProblem.StoppedWhileStarting)
                    }
                    finish(end, generation)
                }
                CodeJobEvent.Lost -> finish(CodeRunState.Lost, generation)
            }
        }
        if (generation == this.generation && state.isActive) finish(CodeRunState.Lost, generation)
    }

    /** The project's mirror: its id, this install's stable id, its name and the remote Senko stored for it (`origin`), if any. */
    private fun mirror(): JsonObject = buildJsonObject {
        put("projectId", project.raw.lowercase())
        put("deviceId", deviceId())
        put("name", title)
        settings.settings(project).remotes["origin"]?.let { url ->
            put("remote", buildJsonObject { put("name", "origin"); put("url", url) })
        }
    }

    // Stop, input, size

    /**
     * Stop: before the command started nothing runs; on this device the command gets an interrupt, then is killed after
     * the grace ([STOP_GRACE_MS]); on a machine the job is cancelled (the engine sends INT, then KILL after the same grace).
     */
    fun stop() {
        if (!state.isActive) return
        stopRequested = true
        when (state) {
            CodeRunState.Saving -> return
            CodeRunState.Starting -> if (localRun == null) return
            else -> Unit
        }
        set(CodeRunState.Stopping, generation)
        val run = localRun
        if (run != null) {
            interrupted = true
            run.interrupt()
            killJob?.cancel()
            killJob = scope.launch {
                delay(stopGraceMs)
                if (localRun === run && run.isAlive) {
                    killed = true
                    run.kill()
                }
            }
        } else {
            stream?.cancel()
        }
    }

    /** Typed bytes (and the emulator's replies). Dropped unless the command is running. */
    fun send(bytes: ByteArray) {
        if (bytes.isEmpty() || !(acceptsInput || state == CodeRunState.Stopping)) return
        localRun?.let { it.write(bytes); return }
        val id = job ?: return
        engine.input(id, bytes)
    }

    /** The terminal's grid size changed on screen. */
    fun resize(columns: Int, rows: Int) {
        if (columns <= 0 || rows <= 0) return
        emulator.resize(columns, rows)
        val run = localRun
        if (run != null) run.resize(columns, rows)
        else if (state == CodeRunState.Running || state == CodeRunState.Stopping) job?.let { engine.resize(it, columns, rows) }
    }

    /** The project closed: a run on this device ends now, a machine's job is cancelled; nothing starts after. */
    fun close() {
        if (closed) return
        closed = true
        stopRequested = true
        killJob?.cancel()
        localRun?.kill()
        stream?.cancel()
        engine.close()
        // A card still waiting for its run hears that it never finished here.
        // Each hears only its own run's record (another run's ending is not its own).
        val watchers = endWatchers.toMap()
        endWatchers.clear()
        watchers.forEach { (id, watcher) -> watcher(current?.takeIf { record -> record.id == id && !record.state.isActive }) }
    }

    // State

    private fun output(bytes: ByteArray, generation: Int, skipped: Boolean = false) {
        if (generation != this.generation) return
        if (!hasOutput) hasOutput = true
        if (skipped) {
            // Older output went to keep up: the terminal says so where it went.
            emulator.feed("\r\n\u001b[2m[${skippedNote()}]\u001b[0m\r\n".toByteArray(Charsets.UTF_8))
        }
        if (bytes.isEmpty()) return
        emulator.feed(bytes)
        tail.append(bytes)
        if (BuildConfig.DEBUG) transcriptForTests.write(bytes)
    }

    private fun set(next: CodeRunState, generation: Int) {
        if (generation != this.generation) return
        state = next
        current = current?.copy(state = next)
    }

    private fun finish(end: CodeRunState, generation: Int) {
        if (generation != this.generation) return
        localRun = null
        stream = null
        job = null
        killJob?.cancel()
        set(end, generation)
        current?.let { record -> endWatchers.remove(record.id)?.invoke(record) }
    }

    companion object {
        /** Stop: an interrupt first, then the kill this long after (the engine's STOP_GRACE_MS for a machine's job). */
        const val STOP_GRACE_MS = 3_000L
        const val HISTORY_LIMIT = 20
        const val OUTPUT_TAIL_BYTES = 64 shl 10
        private const val TAG = "CodeRun"
    }
}

/**
 * A run's output on this device, from the runtime's thread to the main one: gathered under a lock and drained by one
 * pending drain at a time ([post] puts it on the main thread), at most [CHUNK] bytes a drain (so taps, Stop included, get
 * the main thread between drains). Past [CAP] bytes waiting, the oldest go and the next drain says output was skipped.
 * The exit is delivered after the last output. iOS twin: CodeRunOutputPump in CodeRunController.swift.
 */
class CodeRunOutputPump(
    private val post: (() -> Unit) -> Unit,
    private val deliver: (ByteArray, Boolean) -> Unit,
    private val exited: (Int) -> Unit,
) {
    private val lock = Any()
    private val pending = java.util.ArrayDeque<ByteArray>()
    private var pendingBytes = 0
    private var skipped = false
    private var exit: Int? = null
    private var scheduled = false

    internal val pendingBytesForTests: Int get() = synchronized(lock) { pendingBytes }

    /** From the runtime's thread. */
    fun output(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        val schedule = synchronized(lock) {
            pending.addLast(bytes)
            pendingBytes += bytes.size
            if (pendingBytes > CAP) {
                // Keep the newest half: the oldest go, and the next drain says so.
                while (pendingBytes > CAP / 2) {
                    val first = pending.removeFirst()
                    val over = pendingBytes - CAP / 2
                    if (first.size > over) {
                        pending.addFirst(first.copyOfRange(over, first.size))
                        pendingBytes -= over
                    } else pendingBytes -= first.size
                }
                skipped = true
            }
            claim()
        }
        if (schedule) post(::drain)
    }

    fun exited(status: Int) {
        val schedule = synchronized(lock) { exit = status; claim() }
        if (schedule) post(::drain)
    }

    private fun claim(): Boolean = if (scheduled) false else { scheduled = true; true }

    private fun drain() {
        var piece: ByteArray
        var wasSkipped: Boolean
        var ended: Int? = null
        val more: Boolean
        synchronized(lock) {
            val out = java.io.ByteArrayOutputStream(minOf(pendingBytes, CHUNK))
            while (pending.isNotEmpty() && out.size() < CHUNK) {
                val first = pending.removeFirst()
                val room = CHUNK - out.size()
                if (first.size <= room) { out.write(first); pendingBytes -= first.size }
                else {
                    out.write(first, 0, room)
                    pending.addFirst(first.copyOfRange(room, first.size))
                    pendingBytes -= room
                }
            }
            piece = out.toByteArray()
            wasSkipped = skipped
            skipped = false
            more = pending.isNotEmpty()
            if (!more) { ended = exit; exit = null }
            scheduled = more
        }
        if (piece.isNotEmpty() || wasSkipped) deliver(piece, wasSkipped)
        ended?.let(exited)
        if (more) post(::drain)
    }

    companion object {
        const val CAP = 1 shl 20
        const val CHUNK = 128 shl 10
    }
}

/** The last [cap] bytes of a run's output, appended in amortized constant time (never the whole tail copied per chunk). */
internal class CodeRunTail(private val cap: Int) {
    private var buffer = ByteArray(cap * 2)
    private var length = 0

    fun clear() { length = 0 }

    fun append(bytes: ByteArray) {
        if (bytes.size >= cap) {
            System.arraycopy(bytes, bytes.size - cap, buffer, 0, cap)
            length = cap
            return
        }
        if (length + bytes.size > buffer.size) {
            val keep = cap - bytes.size
            System.arraycopy(buffer, length - keep, buffer, 0, keep)
            length = keep
        }
        System.arraycopy(bytes, 0, buffer, length, bytes.size)
        length += bytes.size
    }

    fun bytes(): ByteArray = buffer.copyOfRange(maxOf(0, length - cap), length)
}
