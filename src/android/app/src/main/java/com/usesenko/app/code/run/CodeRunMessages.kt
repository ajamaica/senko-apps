package com.usesenko.app.code.run

import android.content.Context
import android.text.format.Formatter
import com.usesenko.app.R
import com.usesenko.app.code.senko.cards.CodeVisibleText

/**
 * The Run tab's words. Names from the person's machines and from project files are passed through CodeVisibleText.plain
 * before they go in a sentence (TalkBack reads the same text). iOS twin: Code/Run/CodeRunMessages.swift.
 */
object CodeRunMessages {
    /** A suggestion's label, made from its kind and name (never its title). */
    fun label(context: Context, suggestion: CodeRunSuggestion): String {
        val name = CodeVisibleText.plain(suggestion.name)
        return when (suggestion.knownKind) {
            CodeRunSuggestion.Kind.XCODE_TEST -> context.getString(R.string.code_run_xcode, name)
            CodeRunSuggestion.Kind.GRADLE_TEST -> if (suggestion.name == ".") context.getString(R.string.code_run_gradle)
                else context.getString(R.string.code_run_gradle_in, name)
            CodeRunSuggestion.Kind.CARGO_TEST -> context.getString(R.string.code_run_cargo)
            CodeRunSuggestion.Kind.NPM_SCRIPT -> context.getString(R.string.code_run_npm, name)
            CodeRunSuggestion.Kind.MAKE_TARGET -> context.getString(R.string.code_run_make, name)
            null -> name
        }
    }

    fun blocked(context: Context, block: CodeRunSuggestionBlock): String = when (block) {
        CodeRunSuggestionBlock.NoLocalRuns -> context.getString(R.string.code_run_needs_device)
        is CodeRunSuggestionBlock.MissingTool -> context.getString(R.string.code_run_missing_tool, CodeVisibleText.plain(block.tool))
    }

    fun targetName(context: Context, target: CodeRunTarget, run: CodeRunController): String = when (target) {
        CodeRunTarget.Device -> context.getString(R.string.code_run_this_device)
        is CodeRunTarget.Machine -> run.machine(target.id)?.let { CodeVisibleText.plain(it.name) } ?: context.getString(R.string.code_run_removed_machine)
    }

    fun runsOn(context: Context, machine: BuildMachine): String =
        context.getString(R.string.code_run_runs_on_machine, CodeVisibleText.plain(machine.name), CodeVisibleText.plain(machine.user))

    /** One line for a run's state. */
    fun status(context: Context, record: CodeRunRecord): String {
        val place = record.machine?.let { CodeVisibleText.plain(it.name) }
        return when (val state = record.state) {
            CodeRunState.Idle -> ""
            CodeRunState.Saving -> context.getString(R.string.code_run_saving)
            CodeRunState.Starting -> context.getString(R.string.code_run_starting)
            is CodeRunState.Syncing -> {
                val progress = state.progress
                if (progress != null && progress.total > 0) context.getString(R.string.code_run_copying_count, place.orEmpty(),
                    Formatter.formatShortFileSize(context, progress.done), Formatter.formatShortFileSize(context, progress.total))
                else context.getString(R.string.code_run_copying, place.orEmpty())
            }
            CodeRunState.Running -> if (place != null) context.getString(R.string.code_run_running_on, place) else context.getString(R.string.code_run_running_here)
            CodeRunState.Stopping -> context.getString(R.string.code_run_stopping)
            is CodeRunState.Finished -> when {
                state.signal != null -> context.getString(R.string.code_run_stopped_signal, CodeVisibleText.plain(state.signal))
                state.exit != null -> context.getString(R.string.code_run_exited, state.exit)
                else -> context.getString(R.string.code_card_stopped)
            }
            is CodeRunState.Failed -> message(context, state.problem, record.machine?.name)
            CodeRunState.Lost -> context.getString(R.string.code_run_lost)
        }
    }

    /** A failure's sentence. [machine]: the run's machine name (untrusted) when it had one. */
    fun message(context: Context, problem: CodeRunProblem, machine: String?): String {
        val name = CodeVisibleText.plain(machine.orEmpty())
        return when (problem) {
            CodeRunProblem.HostKeyUnknown -> context.getString(R.string.code_run_host_unknown, name)
            CodeRunProblem.HostKeyChanged -> context.getString(R.string.code_run_host_changed, name)
            CodeRunProblem.ConnectionLost -> context.getString(R.string.code_run_connection_lost, name)
            CodeRunProblem.Network -> context.getString(R.string.code_run_network, name)
            CodeRunProblem.Auth -> context.getString(R.string.code_run_auth, name)
            CodeRunProblem.NotMirror -> context.getString(R.string.code_run_not_mirror, name)
            CodeRunProblem.StoppedBeforeStart -> context.getString(R.string.code_run_stopped_before)
            CodeRunProblem.StoppedWhileStarting -> context.getString(R.string.code_run_stopped_while_starting, name)
            CodeRunProblem.Refused -> context.getString(R.string.code_run_refused)
            CodeRunProblem.Busy -> context.getString(R.string.code_run_busy, name)
            is CodeRunProblem.Conflict -> context.getString(R.string.code_run_conflict, name,
                problem.paths.take(5).joinToString(", ") { CodeVisibleText.plain(it) })
            CodeRunProblem.MachineMissing -> context.getString(R.string.code_run_machine_missing)
            CodeRunProblem.SaveFailed -> context.getString(R.string.code_run_save_failed)
            CodeRunProblem.NoLocalRuns -> context.getString(R.string.code_run_no_local)
            CodeRunProblem.StartFailed -> context.getString(R.string.code_run_start_failed)
            CodeRunProblem.Other -> context.getString(R.string.code_run_other)
        }
    }

    fun commandProblem(context: Context, problem: CodeRunCommandProblem): String = context.getString(when (problem) {
        CodeRunCommandProblem.EMPTY -> R.string.code_run_command_empty
        CodeRunCommandProblem.NUL -> R.string.code_run_command_nul
        CodeRunCommandProblem.TOO_LONG -> R.string.code_run_command_too_long
    })
}
