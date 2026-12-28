package com.usesenko.app.sandbox.offload

import android.content.Context
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserConfirmationAnswer
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineCheck
import com.usesenko.app.code.run.BuildMachineEngine
import com.usesenko.app.code.run.BuildMachineIssue
import com.usesenko.app.code.run.BuildMachineProblem
import com.usesenko.app.code.run.BuildMachineRunEnd
import com.usesenko.app.code.run.BuildMachineRunner
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.BuildMachinesModel
import com.usesenko.app.code.run.CodeBuildMachineEngine
import com.usesenko.app.code.run.CodeDeviceKey
import com.usesenko.app.code.run.CodeRunCommands
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.office.core.DocsJson
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.ActionConfirmation
import com.usesenko.app.offload.OffloadPermissionManager.ConfirmationIcon
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.ui.chat.CodePlainOutput
import java.text.Normalizer
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * `senko-machines`: an ordinary chat's way to the person's build machines (Settings › Build machines). It lists them,
 * gives the device's public key, tests a connection, and, each behind a card the person answers every time, adds,
 * changes or removes a machine and runs a command in a machine's work folder. Nothing is remembered: every `add`,
 * `update`, `remove` and `run` asks again, whatever the tool's permission says ("Don't allow" turns the tool off).
 * A run here has no project, so nothing is copied to the machine (a project's own run, with its sync, is Senko Code's
 * `build_machine_run`). Host keys are never trusted from here: an unknown or changed key sends the person to
 * Settings › Build machines, where they check the fingerprint. The seed never passes through here.
 * A Code conversation's own shell never reaches it (the dispatch's empty CodeShellHostTools allowlist). Registered only
 * while [CodeFeature] is on ([register]). Runs on the offload worker thread, which waits for the answer and the run (a
 * run can take minutes); the chat's Stop interrupts it, which stops the command on the machine too. iOS twin:
 * Code/Senko/MainChat/MachinesOffloadBridge.swift.
 */
class MachinesOffloadHandler(
    private val context: Context,
    /** Null: the app's ([Environment.live], made on first use). */
    environmentOverride: Environment? = null,
) : NativeOffloadHandler {
    private val environment: Environment by lazy { environmentOverride ?: Environment.live(context) }

    /** What the tool reaches; tests swap it. */
    class Environment(
        val store: () -> BuildMachineStore,
        val engine: BuildMachineEngine,
        val runner: BuildMachineRunner,
        /** Makes the device key if there is none; throws when secure storage refuses. Called off the main thread. */
        val ensureKey: () -> Unit,
        val comment: () -> String,
        val confirm: suspend (ActionConfirmation) -> BrowserConfirmationAnswer,
        val isForeground: suspend () -> Boolean,
        val level: () -> PermissionLevel,
        /** Removes a machine with its pin ([BuildMachinesModel.delete]). */
        val delete: suspend (UUID) -> Unit,
        /** A card's words in the person's language. */
        val text: (Int) -> String,
        /** How long a run may take before it is stopped. */
        val runLimitMs: Long = RUN_LIMIT_MS,
    ) {
        companion object {
            fun live(context: Context): Environment {
                val app = context.applicationContext
                val engine = CodeBuildMachineEngine({ CodeCoordinator.prepareEngine(app) })
                val store = { BuildMachineStore.application(app) }
                return Environment(
                    store = store,
                    engine = engine,
                    runner = engine,
                    ensureKey = { CodeDeviceKey.app(app).ensure() },
                    comment = { CodeDeviceKey.comment(CodeDeviceKey.deviceName(app)) },
                    confirm = { card -> OffloadPermissionManager.confirmAnswer(card, ANSWER_TIMEOUT_MS) },
                    isForeground = {
                        withContext(Dispatchers.Main) { ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) }
                    },
                    level = { OffloadPermissionManager.getLevel(OffloadPermissionManager.MACHINES_TOOL) },
                    delete = { id ->
                        BuildMachinesModel(store(), engine, ensureKey = { CodeDeviceKey.app(app).ensure() }, comment = "", copy = { false }).delete(id)
                    },
                    text = { id -> app.getString(id) },
                )
            }
        }
    }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = request.argv.drop(1)
        if (wantsHelp(args)) return NativeOffloadResult(0, HELP + "\n")
        // A background check has no one to answer a card.
        if (request.runtime?.scope?.backgroundCheck == true && asks(args.first())) {
            return failure(args.first(), "authorization_denied",
                "senko-machines ${args.first()} needs the user's answer and can't run in a senko-wait background check.", exit = 4)
        }
        return try {
            runBlocking { execute(args) }
        } catch (_: InterruptedException) {
            // The chat stopped the command: the card went away, or the run's job was cancelled.
            Thread.currentThread().interrupt()
            NativeOffloadResult(130, "")
        }
    }

    /** [args] without argv[0]. Cancelling the caller is the chat's Stop. */
    suspend fun execute(args: List<String>): NativeOffloadResult {
        if (wantsHelp(args)) return NativeOffloadResult(0, HELP + "\n")
        val env = environment
        val action = args[0]
        val parsed = Arguments.parse(args.drop(1)) ?: return invalid(action)
        if (env.level() == PermissionLevel.NOT_ALLOWED) {
            return failure(action, "authorization_denied",
                "The user turned senko-machines off. They can change it: [Open Permissions](senko://settings/permissions)", exit = 4)
        }
        val store = env.store()
        return when (action) {
            "list" -> {
                if (parsed.positional.isNotEmpty() || parsed.flags.isNotEmpty()) return invalid(action)
                val machines = JSONArray()
                for (machine in store.machines.value) machines.put(describe(machine, store))
                ok(action, JSONObject().put("machines", machines))
            }
            "key" -> {
                if (parsed.positional.isNotEmpty() || parsed.flags.isNotEmpty()) return invalid(action)
                key(env)
            }
            "test" -> {
                val machine = one(parsed, store).takeIf { parsed.flags.isEmpty() } ?: return notFound(action, parsed, store)
                test(machine, env, store)
            }
            "add" -> {
                if (parsed.positional.isNotEmpty()) return invalid(action)
                save(action, BuildMachine(), parsed.flags, setOf("name", "host", "user"), env, store)
            }
            "update" -> {
                if (parsed.flags.isEmpty()) return invalid(action)
                val machine = one(parsed, store) ?: return notFound(action, parsed, store)
                save(action, machine, parsed.flags, emptySet(), env, store)
            }
            "remove" -> {
                val machine = one(parsed, store).takeIf { parsed.flags.isEmpty() } ?: return notFound(action, parsed, store)
                remove(machine, env, store)
            }
            "run" -> {
                val command = parsed.flags["command"]
                if (parsed.flags.keys != setOf("command") || command == null) {
                    return failure(action, "invalid_args", "run needs <machine> --command <text>.\n$HELP")
                }
                val machine = one(parsed, store) ?: return notFound(action, parsed, store)
                run(machine, command, env, store)
            }
            else -> invalid(action)
        }
    }

    // The actions

    private suspend fun key(env: Environment): NativeOffloadResult {
        val made = withContext(Dispatchers.IO) { runCatching { env.ensureKey() }.isSuccess }
        val key = try {
            if (made && env.engine.prepare()) env.engine.publicKey(env.comment()) else null
        } catch (stopped: kotlinx.coroutines.CancellationException) {
            throw stopped
        } catch (_: Exception) {
            null
        }
        if (key == null) return failure("key", "unavailable", "This device's key couldn't be read. The user can open $SETTINGS_LINK to see why.")
        return ok("key", JSONObject().put("publicKey", key.openssh).put("fingerprint", key.fingerprint)
            .put("use", "The user adds publicKey as one line to ~/.ssh/authorized_keys on the machine. It is not a secret."))
    }

    private suspend fun test(machine: BuildMachine, env: Environment, store: BuildMachineStore): NativeOffloadResult =
        when (val check = env.engine.test(machine)) {
            is BuildMachineCheck.Connected -> {
                store.recordTest(machine.id, passed = true)
                ok("test", JSONObject().put("name", machine.name).put("status", "connected")
                    .put("system", CodeVisibleText.plain(check.uname)).put("workFolder", CodeVisibleText.plain(check.workFolder)))
            }
            is BuildMachineCheck.HostKeyUnknown -> hostKey("test", machine, changed = false)
            is BuildMachineCheck.HostKeyChanged -> {
                store.recordTest(machine.id, passed = false)
                hostKey("test", machine, changed = true)
            }
            is BuildMachineCheck.Failed -> {
                if (check.problem != BuildMachineProblem.CANCELLED) store.recordTest(machine.id, passed = false)
                failure("test", code(check.problem), explain(check.problem))
            }
        }

    private suspend fun save(
        action: String, before: BuildMachine, flags: Map<String, String>, required: Set<String>, env: Environment, store: BuildMachineStore,
    ): NativeOffloadResult {
        val known = setOf("name", "host", "user", "port", "folder")
        if (!known.containsAll(flags.keys) || !flags.keys.containsAll(required)) return invalid(action)
        var machine = before
        flags["name"]?.let { machine = machine.copy(name = it) }
        flags["host"]?.let { machine = machine.copy(host = it) }
        flags["user"]?.let { machine = machine.copy(user = it) }
        flags["folder"]?.let { machine = machine.copy(workFolder = it) }
        flags["port"]?.let { port ->
            val number = port.toIntOrNull() ?: return failure(action, "invalid_args", "port is a number from 1 to 65535.")
            machine = machine.copy(port = number)
        }
        val issues = store.validate(machine)
        if (issues.isNotEmpty()) {
            return failure(action, "invalid_args", "Nothing was saved. " + issues.joinToString(" ") { explain(it) })
        }
        val adding = action == "add"
        if (store.machines.value.any { it.id != machine.id && it.name == machine.name }) {
            return failure(action, "invalid_args", "Another build machine is already named \"${machine.name}\". Pick another name; nothing was saved.")
        }
        if (machine == before) return ok(action, JSONObject().put("status", "unchanged").put("machine", describe(machine, store)))
        if (!env.isForeground()) return background(action)
        val shownName = CodeVisibleText.plain(machine.name)
        val subject = if (before.name.isEmpty() || before.name == machine.name) shownName else "${CodeVisibleText.plain(before.name)} → $shownName"
        val card = ActionConfirmation(
            title = env.text(if (adding) R.string.code_machines_confirm_add_title else R.string.code_machines_confirm_change_title),
            app = env.text(R.string.code_machines_title), subject = subject,
            detail = env.text(R.string.code_machines_confirm_save_detail), icon = ConfirmationIcon.BUILD_MACHINE,
            code = summary(machine))
        when (env.confirm(card)) {
            BrowserConfirmationAnswer.ALLOWED -> Unit
            BrowserConfirmationAnswer.DECLINED -> return declined(action)
            BrowserConfirmationAnswer.UNANSWERED -> return unanswered(action)
        }
        // The store as it is now: the answer took time.
        if (!adding && store.machine(before.id) != before) {
            return failure(action, "conflict", "That build machine changed while the sheet was up. Nothing was saved; run list and try again.")
        }
        try { store.save(machine) } catch (_: BuildMachineStore.Failure) {
            return failure(action, "internal_error", "The build machine couldn't be saved.")
        }
        val data = JSONObject().put("status", if (adding) "added" else "updated").put("machine", describe(machine, store))
        if (adding || before.host != machine.host || before.port != machine.port || before.user != machine.user) {
            data.put("next", "Run test ${machine.name}. The first connection asks the user to check the machine's host key in $SETTINGS_LINK.")
        }
        return ok(action, data)
    }

    private suspend fun remove(machine: BuildMachine, env: Environment, store: BuildMachineStore): NativeOffloadResult {
        if (!env.isForeground()) return background("remove")
        val card = ActionConfirmation(
            title = env.text(R.string.code_machines_confirm_remove_title), app = env.text(R.string.code_machines_title),
            subject = CodeVisibleText.plain(machine.name), detail = env.text(R.string.code_machines_confirm_remove_detail),
            icon = ConfirmationIcon.BUILD_MACHINE, code = summary(machine))
        when (env.confirm(card)) {
            BrowserConfirmationAnswer.ALLOWED -> Unit
            BrowserConfirmationAnswer.DECLINED -> return declined("remove")
            BrowserConfirmationAnswer.UNANSWERED -> return unanswered("remove")
        }
        if (store.machine(machine.id) != machine) {
            return failure("remove", "conflict", "That build machine changed while the sheet was up. Nothing was removed.")
        }
        env.delete(machine.id)
        return ok("remove", JSONObject().put("status", "removed").put("name", machine.name))
    }

    private suspend fun run(machine: BuildMachine, command: String, env: Environment, store: BuildMachineStore): NativeOffloadResult {
        if (CodeRunCommands.problem(command) != null || command.codePointCount(0, command.length) > MAX_COMMAND_CHARACTERS) {
            return failure("run", "invalid_args",
                "command is 1 to $MAX_COMMAND_CHARACTERS characters, without NUL. Put a longer script in a file on the machine and run that. Nothing ran.")
        }
        if (!env.isForeground()) return background("run")
        val epoch = BuildMachineStore.keyEpoch
        val card = ActionConfirmation(
            title = env.text(R.string.code_machines_confirm_run_title), app = env.text(R.string.code_machines_title),
            subject = CodeVisibleText.plain(machine.name),
            detail = CodeVisibleText.plain(machine.address) + " · " + CodeVisibleText.plain(machine.workFolder),
            icon = ConfirmationIcon.BUILD_MACHINE, code = CodeVisibleText.plain(command),
            allowLabel = env.text(R.string.code_action_run_once), denyLabel = env.text(R.string.code_action_dont_run))
        when (env.confirm(card)) {
            BrowserConfirmationAnswer.ALLOWED -> Unit
            BrowserConfirmationAnswer.DECLINED -> return declined("run")
            BrowserConfirmationAnswer.UNANSWERED -> return unanswered("run")
        }
        // Exactly what was shown, where it was shown: a machine or a pinned key changed since stops it.
        if (store.machine(machine.id) != machine || epoch != BuildMachineStore.keyEpoch) {
            return failure("run", "conflict", "The build machine changed while the sheet was up. Nothing ran; run list and ask again.")
        }
        val (end, bytes) = env.runner.run(machine, command, env.runLimitMs)
        val tail = tail(bytes)
        return when (end) {
            is BuildMachineRunEnd.Finished -> {
                val data = JSONObject().put("status", "done").put("name", machine.name)
                    .put("exitCode", end.exit ?: JSONObject.NULL).put("output", tail)
                end.signal?.let { data.put("signal", it) }
                ok("run", data)
            }
            is BuildMachineRunEnd.HostKey -> hostKey("run", machine, end.changed)
            BuildMachineRunEnd.TimedOut -> failure("run", "timeout",
                "The run passed 30 minutes and was stopped. The command may have changed things on the machine before it stopped.",
                data = JSONObject().put("output", tail))
            is BuildMachineRunEnd.Failed -> failure("run", code(end.problem),
                explain(end.problem) + (if (bytes.isNotEmpty()) " The command had started; it may still be running there." else " Nothing ran."),
                data = JSONObject().put("output", tail))
        }
    }

    // Model-only text (English: only the model reads it)

    // l10n-ok: everything below is model-only text.

    private fun describe(machine: BuildMachine, store: BuildMachineStore): JSONObject {
        val row = JSONObject().put("name", machine.name).put("address", machine.address).put("workFolder", machine.workFolder)
        store.lastTests.value[machine.id]?.let { last ->
            row.put("lastTest", JSONObject().put("connected", last.passed).put("at", Instant.ofEpochMilli(last.at).toString()))
        }
        return row
    }

    /** The machine as the card shows it, one field a line. */
    private fun summary(machine: BuildMachine): String =
        listOf(machine.name, machine.address, machine.workFolder).joinToString("\n") { CodeVisibleText.plain(it) }

    private fun notFound(action: String, parsed: Arguments, store: BuildMachineStore): NativeOffloadResult {
        if (parsed.positional.size != 1 || (action != "update" && action != "run" && parsed.flags.isNotEmpty())) return invalid(action)
        val names = store.machines.value.joinToString(", ") { it.name }
        return failure(action, "not_found",
            "No build machine is named \"${parsed.positional[0]}\". Machines: ${names.ifEmpty { "none; add one with add" }}.")
    }

    private fun hostKey(action: String, machine: BuildMachine, changed: Boolean): NativeOffloadResult =
        failure(action, if (changed) "host_key_changed" else "host_key_unknown",
            if (changed) "${machine.name} answered with another host key than the one the user trusted. Nothing ran. Only the user can look into it: send them to $SETTINGS_LINK."
            else "The user hasn't checked ${machine.name}'s host key yet. Nothing ran. Ask them to open $SETTINGS_LINK, tap the machine, then Test connection, and trust the key if its fingerprint is right. Then try again.")

    private fun code(problem: BuildMachineProblem): String = when (problem) {
        BuildMachineProblem.AUTH -> "auth"
        BuildMachineProblem.NETWORK -> "network"
        BuildMachineProblem.CANCELLED -> "cancelled"
        BuildMachineProblem.BAD_REQUEST -> "invalid_args"
        BuildMachineProblem.INVALID, BuildMachineProblem.IO, BuildMachineProblem.NOT_CONFIGURED, BuildMachineProblem.LIMIT,
        BuildMachineProblem.OTHER -> "unavailable"
    }

    private fun explain(problem: BuildMachineProblem): String = when (problem) {
        BuildMachineProblem.AUTH -> "The machine didn't accept this device's key. The user adds the line from senko-machines key to ~/.ssh/authorized_keys there."
        BuildMachineProblem.NETWORK -> "The machine couldn't be reached (off, asleep, another network, or the wrong address or port)."
        BuildMachineProblem.INVALID -> "The machine connected but couldn't run the command (no usable home folder or shell)."
        BuildMachineProblem.CANCELLED -> "Cancelled."
        BuildMachineProblem.BAD_REQUEST -> "The machine's details or the command break a rule."
        BuildMachineProblem.IO, BuildMachineProblem.NOT_CONFIGURED, BuildMachineProblem.LIMIT, BuildMachineProblem.OTHER -> "Senko couldn't do that right now."
    }

    private fun explain(issue: BuildMachineIssue): String = when (issue) {
        BuildMachineIssue.EMPTY_NAME -> "name is needed."
        BuildMachineIssue.BAD_NAME -> "name is at most 128 bytes, without control characters."
        BuildMachineIssue.BAD_HOST -> "host is a host name or an IP address alone (no user@, no :port)."
        BuildMachineIssue.BAD_PORT -> "port is 1 to 65535."
        BuildMachineIssue.EMPTY_USER -> "user is needed."
        BuildMachineIssue.BAD_USER -> "user is 1 to 64 of A-Z a-z 0-9 . _ - and doesn't start with -."
        BuildMachineIssue.WORK_FOLDER_UNSAFE -> "folder is absolute (/…) or in the home folder (~/…), never / or ~ itself, with no .. part."
    }

    private fun declined(action: String) =
        failure(action, "declined", "The user said no. Nothing was done. Don't try another way.", exit = 4)

    private fun unanswered(action: String) =
        failure(action, "declined", "The user didn't answer the sheet in time. Nothing was done. Ask them before trying again.", exit = 4)

    private fun background(action: String) =
        failure(action, "busy", "Senko is in the background, so the user can't be asked. Nothing was done.")

    private fun invalid(action: String) = failure(action, "invalid_args", HELP)

    private fun ok(action: String, data: JSONObject) =
        NativeOffloadResult(0, DocsJson.write(JSONObject().put("ok", true).put("tool", TOOL).put("action", action).put("data", data)) + "\n")

    /** A refusal; [data] rides along when there is something to tell anyway (a run's last lines). */
    private fun failure(action: String, code: String, message: String, exit: Int = 1, data: JSONObject? = null): NativeOffloadResult {
        val body = JSONObject().put("ok", false).put("tool", TOOL).put("action", action)
            .put("error", JSONObject().put("code", code).put("message", message))
        if (data != null) body.put("data", data)
        return NativeOffloadResult(exit, DocsJson.write(body) + "\n")
    }

    /** `senko-machines`'s words after the subcommand: the bare ones, and each `--flag` with its value. Pure. */
    class Arguments private constructor(val positional: List<String>, val flags: Map<String, String>) {
        companion object {
            /** Null: a flag without a value, or one given twice. */
            fun parse(args: List<String>): Arguments? {
                val positional = ArrayList<String>()
                val flags = LinkedHashMap<String, String>()
                var i = 0
                while (i < args.size) {
                    val arg = args[i]
                    if (arg.startsWith("--") && arg.length > 2) {
                        val key = arg.substring(2)
                        if (i + 1 >= args.size || key in flags) return null
                        flags[key] = args[i + 1]
                        i += 2
                    } else {
                        positional += arg
                        i++
                    }
                }
                return Arguments(positional, flags)
            }
        }
    }

    companion object {
        const val TOOL = "senko-machines"
        /** The longest command `run` takes from a chat, in characters: short enough to read whole on the card. */
        const val MAX_COMMAND_CHARACTERS = 4_000
        /** How long a run may take before it is stopped. */
        const val RUN_LIMIT_MS = 30 * 60 * 1000L
        /** The output lines (and characters) a finished run tells the model: `build_machine_run`'s. */
        const val TAIL_LINES = 40
        const val TAIL_CHARACTERS = 8_000
        /** How long a card waits for the person. */
        const val ANSWER_TIMEOUT_MS = 120_000L
        const val SETTINGS_LINK = "[Build machines](senko://settings/build-machines)" // l10n-ok: model-only.

        // l10n-ok: model-only help (iOS MachinesAgentTool.help, word for word).
        const val HELP = """senko-machines — the user's build machines: their own computers, reached over SSH with this device's key
  list
  key
  test <machine>
  add --name <name> --host <host> --user <user> [--port <n>] [--folder <path>]
  update <machine> [--name <name>] [--host <host>] [--user <user>] [--port <n>] [--folder <path>]
  remove <machine>
  run <machine> --command <text>
A machine is a name from list. add, update, remove and run each show the user a sheet and wait for
their answer, every time; if they decline, don't try another way. run starts the command in the
machine's work folder (no files are copied there) and returns its exit code and last lines; it waits
up to 30 minutes. To set a machine up: the user adds the line from key to ~/.ssh/authorized_keys on
the machine, then you add it, then test it. A host key is checked by the user only, in
[Build machines](senko://settings/build-machines): send them there when test says so.
For a Senko Code project (its files copied first), use senko-code ask instead."""

        /** Registers the tool while [code] is on; with it off nothing is registered (ApplicationStartup). */
        fun register(code: Boolean, context: Context, register: (String, NativeOffloadHandler) -> Unit) {
            if (code) register(TOOL, MachinesOffloadHandler(context))
        }

        /** The subcommands that show a card. */
        fun asks(action: String?): Boolean = action in setOf("add", "update", "remove", "run")

        /** Help: no arguments, `help`, or `--help` anywhere except as a flag's value (a command can be any text). */
        fun wantsHelp(args: List<String>): Boolean {
            if (args.isEmpty() || args.first() == "help" || args.first() == "--help") return true
            var i = 1
            while (i < args.size) {
                if (args[i] == "--help") return true
                i += if (args[i].startsWith("--")) 2 else 1
            }
            return false
        }

        private val OSC = Regex("\u001B\\][^\u0007\u001B]*(?:\u0007|\u001B\\\\)")
        private val CSI = Regex("\u001B\\[[0-?]*[ -/]*[@-~]")

        /** The last lines of a run's terminal bytes as plain text: colour and cursor sequences dropped, `\r\n` as `\n`. */
        fun tail(bytes: ByteArray): String {
            var text = String(bytes, Charsets.UTF_8)
            text = CSI.replace(OSC.replace(text, ""), "")
            text = text.replace("\r\n", "\n").replace("\r", "\n")
            val lines = CodePlainOutput.plain(text).split("\n").dropLastWhile { it.isBlank() }
            val tail = lines.takeLast(TAIL_LINES).joinToString("\n")
            return if (tail.length > TAIL_CHARACTERS) tail.takeLast(TAIL_CHARACTERS) else tail
        }

        /** The one machine a call names: its exact name, else the only one that matches ignoring case and accents. */
        fun one(parsed: Arguments, store: BuildMachineStore): BuildMachine? {
            if (parsed.positional.size != 1) return null
            val name = parsed.positional[0]
            val machines = store.machines.value
            machines.firstOrNull { it.name == name }?.let { return it }
            val wanted = folded(name)
            return machines.filter { folded(it.name) == wanted }.singleOrNull()
        }

        private val MARKS = Regex("\\p{Mn}+")
        private fun folded(text: String): String = MARKS.replace(Normalizer.normalize(text, Normalizer.Form.NFD), "").lowercase()
    }
}
