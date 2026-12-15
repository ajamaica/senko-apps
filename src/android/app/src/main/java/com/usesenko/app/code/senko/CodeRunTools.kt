package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.run.BuildMachineStore
import com.usesenko.app.code.run.CodeRunCommands
import com.usesenko.app.code.run.CodeRunRecord
import com.usesenko.app.code.run.CodeRunState
import com.usesenko.app.code.run.CodeRunTarget
import com.usesenko.app.code.run.newRunCommand
import com.usesenko.app.code.senko.cards.CodeActionCard
import com.usesenko.app.code.senko.cards.CodeActionNotes
import com.usesenko.app.code.senko.cards.CodeCommandCard
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.chat.CodePlainOutput
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import java.util.UUID
import org.json.JSONObject

/**
 * `build_machine_run` (Phase 4 Task 10): a command on one of the person's build machines. Every call makes a card that
 * shows the machine (name, `user@host:port`, work folder) and the whole command, and waits; nothing is remembered, so every
 * command asks every time (ruling 2026-11-29: no "allow for this project"). The run starts here only from the card's Run
 * once, through the Run tab's own controller (CodeRunController.start, which saves open files, syncs the project's mirror
 * and runs), with exactly the shown text on the shown machine; a machine changed or removed since the card was made, or a
 * host key trusted or forgotten since, stops the card instead. What the machine prints stays in the Run tab; the model gets
 * the exit status and the output's last lines as plain text. Model-facing text is English (l10n-ok). iOS twin:
 * Code/Senko/CodeRunTools.swift.
 */
@MainThread
class CodeRunTools(private val host: CodeEditorHost) {
    private val cards: CodeActionCards get() = host.actionCards

    suspend fun runTool(args: JSONObject, toolUseId: String, key: String): EditorHostToolResult {
        val command = args.optString("command", "")
        if (command.isBlank() || CodeRunCommands.problem(command) != null) {
            return CodeAgentTools.fail("invalid_args", "command is required (at most 32 KiB, no NUL).")
        }
        val machines = cards.machines()
        if (machines.isEmpty()) return CodeAgentTools.fail("no_machine", "The user has no build machines. They add one in Settings › Build machines.")
        val machine: BuildMachine = if (args.has("machine")) {
            val wanted = args.optString("machine", "")
            machines.firstOrNull { it.id.toString().equals(wanted, ignoreCase = true) || it.name == wanted }
                ?: return CodeAgentTools.fail("invalid_args", "No build machine named ${CodeVisibleText.plain(wanted)}. Machines: " + names(machines))
        } else {
            machines.singleOrNull() ?: return CodeAgentTools.fail("which_machine", "Name the machine to use. Machines: " + names(machines))
        }
        return CodeGitTools(host).answer(host.agentTools.requestOncePerProject(machine, command, toolUseId, key))
    }

    /** The card's Run once: the shown command on the shown machine, if both are still exactly as shown. */
    fun run(key: String, card: CodeActionCard) {
        val plan = card.machineRun ?: return
        val machine = cards.machines().firstOrNull { it.id == plan.machineId }
        if (machine == null || !plan.matches(machine) || plan.keyEpoch != BuildMachineStore.keyEpoch) {
            cards.ended(key, CodeActionCard.State.BLOCKED, note = CodeActionNotes.MACHINE_CHANGED,
                answer = CodeActionCards.answer("status" to "failed", "reason" to "the build machine changed or was removed since the card was made; nothing ran"),
                later = "Your build machine card didn't run: the machine changed since it was made.")
            return
        }
        val target = CodeRunTarget.Machine(machine.id)
        // Byte for byte the shown text, on the shown machine.
        val command = newRunCommand("", plan.command, target)
        val start = cards.startRun ?: { shown, on, ended -> host.workspace?.run?.start(shown, on, ended) ?: false }
        val started = start(command, target) { record -> CodeRunTools(host).finished(key, plan, record) }
        if (!started) {
            cards.set(key) { it.copy(state = CodeActionCard.State.READY, note = CodeActionNotes.RUN_BUSY) }
            return
        }
        cards.set(key) { it.copy(state = CodeActionCard.State.WORKING) }
    }

    /** The run ended: a command card for it (Open in Run shows it in the Run tab), and the tool's answer. */
    fun finished(key: String, plan: CodeActionCard.MachineRun, record: CodeRunRecord?) {
        if (record == null) {
            cards.ended(key, CodeActionCard.State.FAILED, note = CodeActionNotes.RUN_NOT_STARTED,
                answer = CodeActionCards.answer("status" to "failed", "reason" to "the run didn't start"),
                later = "The build machine run from your card didn't start.")
            return
        }
        val plain = CodePlainOutput.plain(String(cards.runOutput(), Charsets.UTF_8))
        val lines = plain.split("\n").dropLastWhile { it.isBlank() }
        var tail = lines.takeLast(TAIL_LINES).joinToString("\n")
        if (tail.length > TAIL_CHARACTERS) tail = tail.takeLast(TAIL_CHARACTERS)
        val transcriptId = UUID.randomUUID().toString()
        host.cards.saveTranscript(transcriptId, plain)
        val (state, exit, values) = when (val end = record.state) {
            is CodeRunState.Finished -> Triple(CodeActionCard.State.DONE, end.exit,
                listOfNotNull("status" to "done", "output" to tail, "exitCode" to end.exit, end.signal?.let { "signal" to it }))
            is CodeRunState.Failed -> Triple(CodeActionCard.State.FAILED, null,
                listOf("status" to "failed", "reason" to "the run failed before it finished (${end.problem.id})", "output" to tail))
            else -> Triple(CodeActionCard.State.FAILED, null, listOf("status" to "failed", "reason" to "the run was lost", "output" to tail))
        }
        host.cards.update(key, null) {
            it.copy(command = CodeCommandCard(plan.command, plan.machine, exit, lines.takeLast(CodeCommandCard.TAIL_LINES), transcriptId,
                machineName = plan.name, machineAddress = plan.address))
        }
        cards.ended(key, state, note = if (state == CodeActionCard.State.FAILED) CodeActionNotes.RUN_NOT_FINISHED else null,
            result = exit?.let { "exit:$it" } ?: "stopped", answer = CodeActionCards.answer(*values.toTypedArray()),
            later = "The person ran your build machine command; it ended: ${exit?.toString() ?: "stopped"}.")
    }

    /** A build-machine card can't be built again with another machine: it stays what it was, or stops when that machine changed. */
    fun rebuildRun(card: CodeActionCard): CodeActionCard {
        val plan = card.machineRun ?: return card
        val machine = cards.machines().firstOrNull { it.id == plan.machineId }
        if (machine == null || !plan.matches(machine)) return card.copy(state = CodeActionCard.State.BLOCKED, note = CodeActionNotes.MACHINE_CHANGED)
        return card(machine, plan.command)
    }

    companion object {
        /** The output lines (and characters) a finished run tells the model. */
        const val TAIL_LINES = 40
        const val TAIL_CHARACTERS = 8_000

        // l10n-ok: model-only text.
        fun names(machines: List<BuildMachine>): String = machines.joinToString(", ") { CodeVisibleText.plain(it.name) }

        fun card(machine: BuildMachine, command: String) = CodeActionCard(CodeActionCard.Kind.MACHINE_RUN, CodeActionCard.State.READY,
            machineRun = CodeActionCard.MachineRun.of(machine, command, BuildMachineStore.keyEpoch))
    }
}
