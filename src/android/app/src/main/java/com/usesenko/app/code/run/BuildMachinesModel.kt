package com.usesenko.app.code.run

import com.usesenko.app.code.core.CodeEngineJobs
import com.usesenko.app.code.core.CodeJobEvent
import com.usesenko.app.code.core.CodeJobPort
import com.usesenko.app.code.core.CodeJobStream
import com.usesenko.app.code.core.CodeNative
import java.util.UUID
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

/** The device key's public half as the engine gives it (`SE_SSH_PUBLIC_KEY`): the only part of the key ever shown or copied. */
data class BuildMachinePublicKey(val openssh: String, val fingerprint: String)

/** A host key the engine saw and no pin covers yet, as the person is shown it and, on Trust, as it is pinned. */
data class BuildMachineHostKey(
    /** Normalized by the engine (lowercase, no final dot, an IPv6 address without brackets). */
    val host: String,
    val port: Int,
    val fingerprint: String,
)

/** Why a connection test didn't connect, by the engine's stable code ([wire]). */
enum class BuildMachineProblem(val wire: String) {
    /** No device key, or the machine refused it. */
    AUTH("auth"),
    /** Unreachable, timed out, dropped, or not SSH. */
    NETWORK("network"),
    /** Connected, but the test command failed or there is no usable home folder. */
    INVALID("invalid"),
    CANCELLED("cancelled"),
    /** The pinned keys' file can't be read or written. */
    IO("io"),
    /** The engine isn't set up yet (SE_CONFIGURE). */
    NOT_CONFIGURED("notConfigured"),
    /** The machine's details broke a rule. */
    BAD_REQUEST("badRequest"),
    LIMIT("limit"),
    OTHER("other"),
    ;

    companion object {
        fun of(code: String?): BuildMachineProblem = entries.firstOrNull { it.wire == code } ?: OTHER
    }
}

/**
 * One connection test's outcome (SE_SSH_TEST's job), decoded here from the SSH answer itself (its code and detail), never
 * through the shared CodeFailure.from.
 */
sealed interface BuildMachineCheck {
    /** `uname -a`'s first line and the work folder as the machine resolved it: the machine's text, untrusted. */
    data class Connected(val uname: String, val workFolder: String) : BuildMachineCheck
    /** No pin for this host and port yet: the person checks the fingerprint, and only Trust pins it. */
    data class HostKeyUnknown(val key: BuildMachineHostKey) : BuildMachineCheck
    /** The machine's key isn't the pinned one. Never trusted from here. */
    data class HostKeyChanged(val host: String, val port: Int, val expected: String, val actual: String) : BuildMachineCheck
    data class Failed(val problem: BuildMachineProblem) : BuildMachineCheck

    companion object {
        private fun obj(json: String?): JsonObject? = json?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() }
        private fun JsonObject.string(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

        /**
         * The job's end: status 0 and `{"uname","workFolder"}`, or a failure's status and `{"failure","detail"}`. A host-key
         * failure without its detail is `Failed(OTHER)`: there is nothing the person could check.
         */
        fun job(status: Int, result: String?): BuildMachineCheck {
            val body = obj(result) ?: return Failed(BuildMachineProblem.OTHER)
            if (status == CodeNative.OK) {
                val uname = body.string("uname") ?: return Failed(BuildMachineProblem.OTHER)
                val folder = body.string("workFolder") ?: return Failed(BuildMachineProblem.OTHER)
                return Connected(uname, folder)
            }
            val failure = body.string("failure") ?: return Failed(BuildMachineProblem.OTHER)
            return of(failure, body["detail"] as? JsonObject)
        }

        /** A call's refusal: its code and the bridge's `detail` JSON. */
        fun of(code: String?, detailJson: String?): BuildMachineCheck = of(code, obj(detailJson))

        private fun of(code: String?, detail: JsonObject?): BuildMachineCheck {
            val host = detail?.string("host")
            val port = (detail?.get("port") as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
            return when (code) {
                "hostKeyUnknown" -> {
                    val fingerprint = detail?.string("fingerprint")
                    if (host == null || port == null || fingerprint == null) Failed(BuildMachineProblem.OTHER)
                    else HostKeyUnknown(BuildMachineHostKey(host, port, fingerprint))
                }
                "hostKeyChanged" -> {
                    val expected = detail?.string("expected")
                    val actual = detail?.string("actual")
                    if (host == null || port == null || expected == null || actual == null) Failed(BuildMachineProblem.OTHER)
                    else HostKeyChanged(host, port, expected, actual)
                }
                else -> Failed(BuildMachineProblem.of(code))
            }
        }
    }
}

/** How a chat's run on a build machine ended (`senko-machines run`). iOS twin: BuildMachineRunEnd. */
sealed interface BuildMachineRunEnd {
    /** The machine's word: an exit status, or the signal that ended the command. */
    data class Finished(val exit: Int?, val signal: String?) : BuildMachineRunEnd
    /** No pinned key, or another key than the pinned one: nothing ran. */
    data class HostKey(val changed: Boolean) : BuildMachineRunEnd
    data class Failed(val problem: BuildMachineProblem) : BuildMachineRunEnd
    /** Stopped by the time limit. (The chat's Stop cancels the caller instead, which stops the command too.) */
    data object TimedOut : BuildMachineRunEnd

    companion object {
        /** A run job's end: status 0 and `{"exit":n|null,"signal"?:s}`, or a failure's status and `{"failure",…}`. */
        fun job(status: Int, result: String?): BuildMachineRunEnd {
            val body = result?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() }
                ?: return Failed(BuildMachineProblem.OTHER)
            if (status == CodeNative.OK) {
                if (!body.containsKey("exit")) return Failed(BuildMachineProblem.OTHER)
                val exit = (body["exit"] as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
                val signal = (body["signal"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                return Finished(exit, signal)
            }
            val failure = (body["failure"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return Failed(BuildMachineProblem.OTHER)
            return of(failure)
        }

        /** A refusal's or a failure's code. */
        fun of(code: String?): BuildMachineRunEnd = when (code) {
            "hostKeyUnknown" -> HostKey(changed = false)
            "hostKeyChanged" -> HostKey(changed = true)
            else -> Failed(BuildMachineProblem.of(code))
        }
    }
}

/** Runs a command in a machine's work folder (`SE_SSH_RUN`, project 0). Tests stub it. iOS twin: BuildMachineRunner. */
interface BuildMachineRunner {
    /**
     * The run's end and the last of what it printed (the terminal's bytes, at most [KEPT_OUTPUT]). Cancelling the caller
     * stops the command (`^C`, INT, then KILL), and so does [limitMs] passing ([BuildMachineRunEnd.TimedOut]).
     */
    suspend fun run(machine: BuildMachine, command: String, limitMs: Long): Pair<BuildMachineRunEnd, ByteArray>

    companion object {
        /** The bytes of a run's output kept for its last lines. */
        const val KEPT_OUTPUT = 256 shl 10
    }
}

/**
 * The engine's SSH actions Settings › Build machines uses. Every one runs off the main thread; the seed never passes
 * through here (the engine asks the credential provider for it inside the call or job). Tests stub it.
 */
interface BuildMachineEngine {
    /** The engine configured (SE_CONFIGURE), even when no project was opened this launch. */
    suspend fun prepare(): Boolean

    /** Throws [CodeNative.BridgeException] when refused. */
    suspend fun publicKey(comment: String): BuildMachinePublicKey

    suspend fun test(machine: BuildMachine): BuildMachineCheck

    suspend fun trust(key: BuildMachineHostKey)

    suspend fun forget(host: String, port: Int)
}

/**
 * The engine's SSH actions: `SE_SSH_PUBLIC_KEY` (112), `SE_SSH_TRUST` (113), `SE_SSH_FORGET` (114), `SE_SSH_TEST` (115), all
 * project 0, on [dispatcher] (never the main thread: SE_SSH_PUBLIC_KEY asks the credential provider on its caller's thread;
 * never the shared Code IO worker). A test's job is followed by [CodeJobStream] on its own dispatcher and cancelled when
 * the caller stops waiting; the engine asks for the seed on its job thread (code_jni.c attaches it to the JVM). [prepare]
 * runs before every call (the app's: [com.usesenko.app.code.core.CodeCoordinator.prepareEngine]).
 */
class CodeBuildMachineEngine(
    private val configure: suspend () -> Boolean,
    private val dispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val jobs: CodeJobPort = CodeEngineJobs,
) : BuildMachineEngine, BuildMachineRunner {
    override suspend fun prepare(): Boolean = configure()

    private suspend fun call(action: Int, input: JsonObject): CodeNative.Output {
        if (!configure()) throw CodeNative.BridgeException(CodeNative.INVALID, "notConfigured", "", 0)
        return withContext(dispatcher) { CodeNative.run(action, 0, 0, input.toString().toByteArray(Charsets.UTF_8)) }
    }

    override suspend fun publicKey(comment: String): BuildMachinePublicKey {
        val answer = Json.parseToJsonElement(call(CodeNative.SSH_PUBLIC_KEY, JsonObject(mapOf("comment" to JsonPrimitive(comment)))).text()) as JsonObject
        val openssh = (answer["openssh"] as? JsonPrimitive)?.content ?: throw CodeNative.BridgeException(CodeNative.INVALID, "other", "", 0)
        val fingerprint = (answer["fingerprint"] as? JsonPrimitive)?.content ?: throw CodeNative.BridgeException(CodeNative.INVALID, "other", "", 0)
        return BuildMachinePublicKey(openssh, fingerprint)
    }

    override suspend fun trust(key: BuildMachineHostKey) {
        call(CodeNative.SSH_TRUST, JsonObject(mapOf("host" to JsonPrimitive(key.host), "port" to JsonPrimitive(key.port),
            "fingerprint" to JsonPrimitive(key.fingerprint))))
    }

    override suspend fun forget(host: String, port: Int) {
        call(CodeNative.SSH_FORGET, JsonObject(mapOf("host" to JsonPrimitive(host), "port" to JsonPrimitive(port))))
    }

    override suspend fun test(machine: BuildMachine): BuildMachineCheck {
        val job = try {
            val answer = Json.parseToJsonElement(call(CodeNative.SSH_TEST, JsonObject(mapOf("machine" to machine.engineForm()))).text()) as? JsonObject
            (answer?.get("job") as? JsonPrimitive)?.longOrNull ?: return BuildMachineCheck.Failed(BuildMachineProblem.OTHER)
        } catch (refused: CodeNative.BridgeException) {
            return BuildMachineCheck.of(refused.code, refused.detailJson)
        } catch (_: Exception) {
            return BuildMachineCheck.Failed(BuildMachineProblem.OTHER)
        }
        val end = CodeJobStream(job, timeoutMs = 250, port = jobs, dispatcher = dispatcher).events
            .firstOrNull { it is CodeJobEvent.Done || it == CodeJobEvent.Lost }
        return when (end) {
            is CodeJobEvent.Done -> BuildMachineCheck.job(end.status, end.result)
            CodeJobEvent.Lost -> BuildMachineCheck.Failed(BuildMachineProblem.OTHER)
            else -> BuildMachineCheck.Failed(BuildMachineProblem.CANCELLED)
        }
    }
    /**
     * `SE_SSH_RUN` (121, project 0): [command] in [machine]'s work folder on a 120×40 terminal, its job followed to the
     * end. A caller that stops waiting (the chat's Stop, or [limitMs]) cancels the job: [CodeJobStream] does it when its
     * collector leaves.
     */
    override suspend fun run(machine: BuildMachine, command: String, limitMs: Long): Pair<BuildMachineRunEnd, ByteArray> {
        val request = buildJsonObject {
            put("machine", machine.engineForm())
            put("command", command)
            put("cols", 120)
            put("rows", 40)
        }
        val job = try {
            val answer = Json.parseToJsonElement(call(CodeNative.SSH_RUN, request).text()) as? JsonObject
            (answer?.get("job") as? JsonPrimitive)?.longOrNull ?: return BuildMachineRunEnd.Failed(BuildMachineProblem.OTHER) to ByteArray(0)
        } catch (refused: CodeNative.BridgeException) {
            return BuildMachineRunEnd.of(refused.code) to ByteArray(0)
        } catch (_: Exception) {
            return BuildMachineRunEnd.Failed(BuildMachineProblem.OTHER) to ByteArray(0)
        }
        var output = ByteArray(0)
        var end: BuildMachineRunEnd? = null
        val finished = withTimeoutOrNull(limitMs) {
            CodeJobStream(job, timeoutMs = 250, port = jobs, dispatcher = dispatcher).events.collect { event ->
                when (event) {
                    is CodeJobEvent.Output -> {
                        output += event.bytes
                        if (output.size > BuildMachineRunner.KEPT_OUTPUT * 2) output = output.copyOfRange(output.size - BuildMachineRunner.KEPT_OUTPUT, output.size)
                    }
                    is CodeJobEvent.Done -> end = BuildMachineRunEnd.job(event.status, event.result)
                    CodeJobEvent.Lost -> end = BuildMachineRunEnd.Failed(BuildMachineProblem.OTHER)
                    is CodeJobEvent.Progress -> Unit
                }
            }
            true
        }
        val kept = if (output.size > BuildMachineRunner.KEPT_OUTPUT) output.copyOfRange(output.size - BuildMachineRunner.KEPT_OUTPUT, output.size) else output
        if (finished == null) return BuildMachineRunEnd.TimedOut to kept
        return (end ?: BuildMachineRunEnd.Failed(BuildMachineProblem.CANCELLED)) to kept
    }
}

/** The host-key question a test raised, shown as its own sheet. */
sealed interface BuildMachineHostKeyPrompt {
    val machine: UUID

    data class Unknown(override val machine: UUID, val key: BuildMachineHostKey) : BuildMachineHostKeyPrompt
    data class Changed(override val machine: UUID, val host: String, val port: Int, val expected: String, val actual: String) : BuildMachineHostKeyPrompt
}

/** A short status line under a machine after an action that isn't a test. */
enum class BuildMachineNote { KEY_FORGOTTEN }

/**
 * Settings › Build machines: the device key (made on first open, [CodeDeviceKey.ensure], off the main thread), its public
 * line for Copy, and each machine's connection test with its host-key questions. Everything here starts from the person's
 * own tap: nothing a model writes can add a machine, pin a host key or start a connection. A host key is pinned only by
 * [trust], for exactly the fingerprint the person was shown ([prompt]); a changed key is explained and never trusted from
 * that flow: its sheet offers only Forget saved key, and the next test asks about the new key again. Called from the
 * screen's main-thread scope; engine and key work hop to [io]. iOS twin: Code/Run/BuildMachinesModel.swift.
 */
class BuildMachinesModel(
    val store: BuildMachineStore,
    private val engine: BuildMachineEngine,
    private val ensureKey: () -> CodeDeviceKey.Ensured,
    private val comment: String,
    private val copy: (String) -> Unit,
    private val io: CoroutineDispatcher = Dispatchers.IO,
    /**
     * Where the person's actions run: the model's own, so leaving the machine's page (Back, Delete's return to the list, a
     * dialog closing) never cancels a delete, a pin, a forget or a test halfway; the caller only waits for the result.
     */
    private val work: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) {
    sealed interface KeyState {
        data object Loading : KeyState
        /** [newKey]: made again because the old one couldn't be read ("This device has a new key…"). */
        data class Ready(val key: BuildMachinePublicKey, val newKey: Boolean) : KeyState
        /** Secure storage refused or the engine couldn't make the key: no key to show or copy. */
        data object Unavailable : KeyState
    }

    private val _key = MutableStateFlow<KeyState>(KeyState.Loading)
    private val _copied = MutableStateFlow(false)
    private val _checks = MutableStateFlow<Map<UUID, BuildMachineCheck>>(emptyMap())
    private val _testing = MutableStateFlow<Set<UUID>>(emptySet())
    private val _notes = MutableStateFlow<Map<UUID, BuildMachineNote>>(emptyMap())
    private val _prompt = MutableStateFlow<BuildMachineHostKeyPrompt?>(null)
    val key: StateFlow<KeyState> = _key.asStateFlow()
    val copiedKey: StateFlow<Boolean> = _copied.asStateFlow()
    /** This session's last test of each machine. */
    val checks: StateFlow<Map<UUID, BuildMachineCheck>> = _checks.asStateFlow()
    val testing: StateFlow<Set<UUID>> = _testing.asStateFlow()
    val notes: StateFlow<Map<UUID, BuildMachineNote>> = _notes.asStateFlow()
    val prompt: StateFlow<BuildMachineHostKeyPrompt?> = _prompt.asStateFlow()
    private var loaded = false

    /** First open: the device key made if there is none, the engine configured, the public line read. Again is a no-op once the key showed. */
    suspend fun load() {
        if (loaded) return
        val ensured = withContext(io) { runCatching { ensureKey() }.getOrNull() }
        if (ensured == null || !engine.prepare()) { _key.value = KeyState.Unavailable; return }
        _key.value = try {
            KeyState.Ready(engine.publicKey(comment), newKey = ensured == CodeDeviceKey.Ensured.REPLACED).also { loaded = true }
        } catch (_: Exception) {
            KeyState.Unavailable
        }
    }

    /** The public key's line on the clipboard: the line and nothing else. */
    fun copyKey() {
        val ready = _key.value as? KeyState.Ready ?: return
        copy(ready.key.openssh)
        _copied.value = true
    }

    /** Tests the machine (SE_SSH_TEST). An unknown host key becomes [prompt] (nothing pinned); a changed one the changed-key [prompt], a failed test. */
    suspend fun test(id: UUID) = detached { testNow(id) }

    /** [block] in [work]: it finishes even if the caller (a page, a dialog) goes away first. */
    private suspend fun <T> detached(block: suspend () -> T): T = work.async { block() }.await()

    private suspend fun testNow(id: UUID) {
        val machine = store.machine(id) ?: return
        // Claimed atomically: two taps (or a tap and a trust's own test) never test the same machine at once.
        var claimed = false
        _testing.update { now -> claimed = id !in now; if (claimed) now + id else now }
        if (!claimed) return
        _notes.update { it - id }
        try {
            finish(id, engine.test(machine))
        } finally {
            _testing.update { it - id }
        }
    }

    private suspend fun finish(id: UUID, check: BuildMachineCheck) {
        _checks.update { it + (id to check) }
        when (check) {
            is BuildMachineCheck.Connected -> record(id, true)
            is BuildMachineCheck.HostKeyUnknown -> _prompt.value = BuildMachineHostKeyPrompt.Unknown(id, check.key)
            is BuildMachineCheck.HostKeyChanged -> {
                record(id, false)
                _prompt.value = BuildMachineHostKeyPrompt.Changed(id, check.host, check.port, check.expected, check.actual)
            }
            is BuildMachineCheck.Failed -> if (check.problem != BuildMachineProblem.CANCELLED) record(id, false)
        }
    }

    private suspend fun record(id: UUID, passed: Boolean) = withContext(io) { store.recordTest(id, passed) }

    /**
     * Trust on the unknown-key sheet: pins exactly [shown] (the prompt that was on screen, by value), and only while it is
     * still the current prompt: another test's answer in between pins nothing (the sheet shows that one instead). Then
     * tests again. Nothing for a changed key (never trusted from here).
     */
    suspend fun trust(shown: BuildMachineHostKeyPrompt) = detached { trustNow(shown) }

    private suspend fun trustNow(shown: BuildMachineHostKeyPrompt) {
        val prompt = shown as? BuildMachineHostKeyPrompt.Unknown ?: return
        // Compare and clear in one step: the prompt on screen is the one pinned, or nothing is.
        if (!_prompt.compareAndSet(prompt, null)) return
        try {
            engine.trust(prompt.key)
            BuildMachineStore.hostKeysChanged()
        } catch (refused: CodeNative.BridgeException) {
            finish(prompt.machine, BuildMachineCheck.of(refused.code, refused.detailJson))
            return
        } catch (_: Exception) {
            finish(prompt.machine, BuildMachineCheck.Failed(BuildMachineProblem.OTHER))
            return
        }
        testNow(prompt.machine)
    }

    /** Cancel or Close on either sheet: nothing pinned, nothing forgotten. */
    fun dismissPrompt() { _prompt.value = null }

    /**
     * Forget saved key on the changed-key sheet (after its confirmation), for exactly [shown] while it is still the current
     * prompt: the pin goes; nothing connects and nothing new is pinned until the person tests again and trusts.
     */
    suspend fun forgetFromPrompt(shown: BuildMachineHostKeyPrompt) = detached {
        val prompt = shown as? BuildMachineHostKeyPrompt.Changed ?: return@detached
        if (!_prompt.compareAndSet(prompt, null)) return@detached
        forget(prompt.machine, prompt.host, prompt.port)
    }

    /** Forget saved key in the machine's settings. */
    suspend fun forgetKey(id: UUID) = detached {
        val machine = store.machine(id) ?: return@detached
        val host = BuildMachine.normalizedHost(machine.host) ?: return@detached
        forget(id, host, machine.port)
    }

    private suspend fun forget(id: UUID, host: String, port: Int) {
        try {
            engine.forget(host, port)
            BuildMachineStore.hostKeysChanged()
            _checks.update { it - id }
            _notes.update { it + (id to BuildMachineNote.KEY_FORGOTTEN) }
        } catch (refused: CodeNative.BridgeException) {
            finish(id, BuildMachineCheck.of(refused.code, refused.detailJson))
        } catch (_: Exception) {
            finish(id, BuildMachineCheck.Failed(BuildMachineProblem.OTHER))
        }
    }

    /**
     * Deletes the machine; its pinned key goes too unless another machine uses the same host and port. The whole of it
     * runs in [work], so a page closing doesn't cut it short. False when nothing was deleted (no such machine, or the file
     * couldn't be written: then the machine and its key stay).
     */
    suspend fun delete(id: UUID): Boolean = detached { deleteNow(id) }

    private suspend fun deleteNow(id: UUID): Boolean {
        val machine = store.machine(id) ?: return false
        if (!withContext(io) { store.delete(id) }) return false
        _checks.update { it - id }
        _notes.update { it - id }
        val host = BuildMachine.normalizedHost(machine.host) ?: return true
        if (store.machines.value.any { BuildMachine.normalizedHost(it.host) == host && it.port == machine.port }) return true
        runCatching { engine.forget(host, machine.port) }
        BuildMachineStore.hostKeysChanged()
        return true
    }

    /** Saves the editor's machine ([BuildMachineStore.save], which throws its [BuildMachineStore.Failure]); a changed address drops this session's result. */
    fun save(machine: BuildMachine) {
        val before = store.machine(machine.id)
        store.save(machine)
        if (before?.host != machine.host || before?.port != machine.port || before?.user != machine.user) {
            _checks.update { it - machine.id }
            _notes.update { it - machine.id }
        }
    }
}
