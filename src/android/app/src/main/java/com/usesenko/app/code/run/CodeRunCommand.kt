package com.usesenko.app.code.run

import com.usesenko.app.code.core.CodeJobProgress
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.senko.CodeRunCommand
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull

/** Where a run command runs. */
sealed interface CodeRunTarget {
    data object Device : CodeRunTarget
    data class Machine(val id: UUID) : CodeRunTarget
}

/** A machine id that isn't a UUID: read as a machine that no longer exists, never as this device. */
private val GONE = UUID(0, 0)

/** Where [this] runs. */
val CodeRunCommand.target: CodeRunTarget
    get() {
        val machine = machine ?: return CodeRunTarget.Device
        return CodeRunTarget.Machine(runCatching { UUID.fromString(machine) }.getOrNull() ?: GONE)
    }

/** [this] with [target] (a machine as its uppercase UUID, as iOS writes it). */
fun CodeRunCommand.on(target: CodeRunTarget): CodeRunCommand = copy(machine = when (target) {
    CodeRunTarget.Device -> null
    is CodeRunTarget.Machine -> target.id.toString().uppercase()
})

/** A new command with a fresh id. */
fun newRunCommand(label: String, command: String, target: CodeRunTarget, id: UUID = UUID.randomUUID()) =
    CodeRunCommand(label, command, null, id.toString().uppercase()).on(target)

enum class CodeRunCommandProblem { EMPTY, NUL, TOO_LONG }

object CodeRunCommands {
    /** Longest command the engine runs on a build machine (`MAX_RUN_COMMAND_BYTES`); the same rule on this device. */
    const val MAX_COMMAND_BYTES = 32 shl 10
    const val MAX_LABEL_CHARACTERS = 80

    /** Why [command] can't be saved or run, or null: blank, a NUL, or over 32 KiB. */
    fun problem(command: String): CodeRunCommandProblem? = when {
        command.isBlank() -> CodeRunCommandProblem.EMPTY
        '\u0000' in command -> CodeRunCommandProblem.NUL
        command.toByteArray(Charsets.UTF_8).size > MAX_COMMAND_BYTES -> CodeRunCommandProblem.TOO_LONG
        else -> null
    }

    /** The saved name: the typed one (trimmed, at most 80 characters), else the command's first line (40). */
    fun label(typed: String, command: String): String {
        val trimmed = typed.trim()
        if (trimmed.isNotEmpty()) return trimmed.take(MAX_LABEL_CHARACTERS)
        return command.lineSequence().firstOrNull { it.isNotBlank() }.orEmpty().trim().take(40)
    }
}

/**
 * One suggestion from the project's files (SE_RUN_SUGGEST): data only, never run by being shown. [title] and [name] are
 * command words from project files (untrusted): the tab builds its own label from [kind] + [name], never [title].
 */
@Serializable
data class CodeRunSuggestion(
    val title: String = "",
    val command: String,
    /** "device" or "machine". */
    val target: String,
    val needsEdit: Boolean = false,
    val kind: String,
    val name: String = "",
) {
    enum class Kind(val wire: String) { XCODE_TEST("xcodeTest"), GRADLE_TEST("gradleTest"), CARGO_TEST("cargoTest"), NPM_SCRIPT("npmScript"), MAKE_TARGET("makeTarget") }

    val knownKind: Kind? get() = Kind.entries.firstOrNull { it.wire == kind }
    val runsOnDevice: Boolean get() = target == "device"

    /** The program a `device` suggestion needs in the runtime, or null. */
    val deviceTool: String?
        get() = when (knownKind) {
            Kind.CARGO_TEST -> "cargo"
            Kind.NPM_SCRIPT -> "npm"
            Kind.MAKE_TARGET -> "make"
            else -> null
        }

    override fun toString(): String = "CodeRunSuggestion($kind)"

    companion object {
        private val JSON = Json { ignoreUnknownKeys = true }

        /** SE_RUN_SUGGEST's answer; rows of an unknown kind or a shape that doesn't read are dropped. */
        fun decode(text: String): List<CodeRunSuggestion> {
            val rows = runCatching { Json.parseToJsonElement(text) as? JsonArray }.getOrNull() ?: return emptyList()
            return rows.mapNotNull { row -> runCatching { JSON.decodeFromJsonElement(serializer(), row) }.getOrNull() }
                .filter { it.knownKind != null && (it.target == "device" || it.target == "machine") }
        }
    }
}

/** Why a suggestion can't be used here. */
sealed interface CodeRunSuggestionBlock {
    data object NoLocalRuns : CodeRunSuggestionBlock
    data class MissingTool(val tool: String) : CodeRunSuggestionBlock
}

/**
 * What a run is doing. [Syncing] and [Running] are a build machine's job phases; [Starting] is the runtime starting a run
 * on this device. Typing reaches the command only while [Running] (the engine drops bytes sent before).
 */
sealed interface CodeRunState {
    data object Idle : CodeRunState
    /** Open files being saved before the run. */
    data object Saving : CodeRunState
    data object Starting : CodeRunState
    data class Syncing(val progress: CodeJobProgress?) : CodeRunState
    data object Running : CodeRunState
    /** Stop was tapped: interrupt sent, killed after [CodeRunController.STOP_GRACE_MS] if still running. */
    data object Stopping : CodeRunState
    data class Finished(val exit: Int?, val signal: String?) : CodeRunState
    data class Failed(val problem: CodeRunProblem) : CodeRunState
    /** The engine no longer knows the job: nobody can tell how it ended. */
    data object Lost : CodeRunState

    val isActive: Boolean get() = this is Saving || this is Starting || this is Syncing || this is Running || this is Stopping
}

/**
 * Why a run didn't finish. Decoded only from the Run tab's own answers (SE_RUN_REMOTE's call and job), never through the
 * shared CodeFailure.from.
 */
sealed interface CodeRunProblem {
    /** Notice test id (`code.run.notice.<id>`). */
    val id: String

    data object HostKeyUnknown : CodeRunProblem { override val id = "hostKeyUnknown" }
    data object HostKeyChanged : CodeRunProblem { override val id = "hostKeyChanged" }
    /** The connection went once the command could have started: it may still be running on the machine. */
    data object ConnectionLost : CodeRunProblem { override val id = "connectionLost" }
    /** The machine couldn't be reached, before anything could run. */
    data object Network : CodeRunProblem { override val id = "network" }
    data object Auth : CodeRunProblem { override val id = "auth" }
    data object NotMirror : CodeRunProblem { override val id = "notMirror" }
    /** Stop came before the command started: nothing ran. */
    data object StoppedBeforeStart : CodeRunProblem { override val id = "stoppedBeforeStart" }
    /** Stop came while the command was being started on the machine: it may have started and may still run there. */
    data object StoppedWhileStarting : CodeRunProblem { override val id = "stoppedWhileStarting" }
    /** The machine refused to run the command. */
    data object Refused : CodeRunProblem { override val id = "refused" }
    data object Busy : CodeRunProblem { override val id = "busy" }
    data class Conflict(val paths: List<String>) : CodeRunProblem { override val id = "conflict" }
    data object MachineMissing : CodeRunProblem { override val id = "machineMissing" }
    data object SaveFailed : CodeRunProblem { override val id = "saveFailed" }
    data object NoLocalRuns : CodeRunProblem { override val id = "noLocalRuns" }
    data object StartFailed : CodeRunProblem { override val id = "startFailed" }
    data object Other : CodeRunProblem { override val id = "other" }

    /** Settings › Build machines is where it's fixed. */
    val opensMachines: Boolean get() = this is HostKeyUnknown || this is HostKeyChanged || this is Auth || this is MachineMissing

    companion object {
        /**
         * A refusal's or a job failure's code. [mayHaveStarted]: the job had got past connecting (any progress came), so
         * the exec request may have reached the machine; a dropped connection is then [ConnectionLost], never "nothing ran".
         * The engine reports `running` only after the machine answered the exec request, so a drop between the request and
         * its answer reaches here before `running`: that is why any progress counts.
         */
        fun of(code: String?, detail: JsonObject?, mayHaveStarted: Boolean): CodeRunProblem = when (code) {
            "hostKeyUnknown" -> HostKeyUnknown
            "hostKeyChanged" -> HostKeyChanged
            "network" -> if (mayHaveStarted) ConnectionLost else Network
            "auth" -> Auth
            "notMirror" -> NotMirror
            "cancelled" -> StoppedBeforeStart
            "invalid" -> Refused
            "busy" -> Busy
            "conflict", "escapes" -> Conflict((detail?.get("paths") as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }.orEmpty())
            else -> Other
        }

        /**
         * A run job's end: status 0 and `{"exit":n|null,"signal"?:s}`, or a failure's status and `{"failure",…}`.
         * [running]: the `running` phase had come; [progressed]: any progress had come.
         */
        fun ending(status: Int, result: String?, running: Boolean, progressed: Boolean): CodeRunState {
            val body = result?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() } ?: return CodeRunState.Failed(Other)
            if (status == CodeNative.OK) {
                if (!body.containsKey("exit")) return CodeRunState.Failed(Other)
                val exit = (body["exit"] as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
                val signal = (body["signal"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                return CodeRunState.Finished(exit, signal)
            }
            val failure = (body["failure"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return CodeRunState.Failed(Other)
            return CodeRunState.Failed(of(failure, body["detail"] as? JsonObject, running || progressed))
        }

        internal fun detailOf(json: String?): JsonObject? = json?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() }
    }
}

/**
 * A build machine as a run showed it at its start: name, address (user, host, port) and work folder (untrusted text),
 * drawn in the run's panel. Run again goes only while the machine is still exactly this.
 */
data class CodeRunMachineShown(val id: UUID, val name: String, val address: String, val workFolder: String = "") {
    override fun toString(): String = "CodeRunMachineShown($id)"

    companion object {
        fun of(machine: BuildMachine) = CodeRunMachineShown(machine.id, machine.name, machine.address, machine.workFolder)
    }
}

/**
 * One run this session: the exact command text that ran, where (the machine as it was at the start, or null for this
 * device), when, and how it ended. The output panel draws [command]'s text and [machine]; Run again runs exactly those.
 */
data class CodeRunRecord(
    val id: UUID,
    val command: CodeRunCommand,
    val target: CodeRunTarget,
    val machine: CodeRunMachineShown?,
    val started: Long,
    val state: CodeRunState,
) {
    override fun toString(): String = "CodeRunRecord($id)"
}
