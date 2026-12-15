package com.usesenko.app.code.ui

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspState
import com.usesenko.app.code.core.CodeLspStop
import com.usesenko.app.code.core.CodeServerRefusal
import com.usesenko.app.code.core.CodeServerStatus
import com.usesenko.app.code.senko.cards.CodeVisibleText
import java.text.NumberFormat

/** A sentence to show: a string resource and its arguments (resolved on screen; tests compare these). */
data class CodeServerText(val res: Int, val args: List<Any> = emptyList()) {
    fun resolve(context: Context): String = if (args.isEmpty()) context.getString(res) else context.getString(res, *args.toTypedArray())
}

/** A chip line's parts, joined by " · " (the same in every language), and its icon's state. */
data class CodeServerChip(val parts: List<CodeServerText>, val raw: List<String>, val icon: Icon) {
    enum class Icon { NONE, NOT_SET_UP, NOT_STARTED, STARTING, READY, INDEXING, STOPPED }
}

/**
 * The language-server screens' words: the status chip, the server sheet and the start card. Names from the person's
 * machines and server text go through CodeVisibleText.plain before they are put in a sentence; server product names are
 * shown as they are (never translated). The sentences are iOS's, word for word. iOS twin: Code/UI/CodeServerMessages.swift.
 */
object CodeServerMessages {
    /** The chip's parts for a language's status: server product names and machine names as they are, words localized. */
    fun chip(status: CodeServerStatus): CodeServerChip = when (status) {
        CodeServerStatus.NoServer -> CodeServerChip(listOf(CodeServerText(R.string.code_server_none)), emptyList(), CodeServerChip.Icon.NONE)
        is CodeServerStatus.NotSetUp -> CodeServerChip(listOf(CodeServerText(R.string.code_server_not_set_up)), listOf(status.server), CodeServerChip.Icon.NOT_SET_UP)
        is CodeServerStatus.NotStarted -> CodeServerChip(listOf(CodeServerText(R.string.code_server_not_started)),
            listOf(status.server, plain(status.machine)), CodeServerChip.Icon.NOT_STARTED)
        is CodeServerStatus.Running -> CodeServerChip(listOf(state(status.state)), listOf(status.server, plain(status.machine)), icon(status.state))
        is CodeServerStatus.Stopped -> CodeServerChip(listOf(CodeServerText(R.string.code_card_stopped)),
            listOf(status.server, plain(status.machine)), CodeServerChip.Icon.STOPPED)
    }

    /** The chip's line: server, machine, then the state (`·` is the same in every language). */
    fun chipText(chip: CodeServerChip, context: Context): String =
        (chip.raw + chip.parts.map { it.resolve(context) }).joinToString(SEPARATOR)

    /** One state, as the chip and the sheet name it. */
    fun state(state: CodeLspState): CodeServerText = when (state) {
        CodeLspState.Starting -> CodeServerText(R.string.code_run_starting)
        CodeLspState.Ready -> CodeServerText(R.string.code_server_ready)
        is CodeLspState.Indexing -> state.percent?.let { CodeServerText(R.string.code_server_indexing_percent, listOf(percent(it))) }
            ?: CodeServerText(R.string.code_server_indexing)
        is CodeLspState.Restarting -> CodeServerText(R.string.code_server_restarting)
        is CodeLspState.Stopped -> CodeServerText(R.string.code_card_stopped)
    }

    private fun percent(value: Int): String = NumberFormat.getPercentInstance().apply { maximumFractionDigits = 0 }.format(value / 100.0)

    fun icon(state: CodeLspState): CodeServerChip.Icon = when (state) {
        CodeLspState.Starting, is CodeLspState.Restarting -> CodeServerChip.Icon.STARTING
        CodeLspState.Ready -> CodeServerChip.Icon.READY
        is CodeLspState.Indexing -> CodeServerChip.Icon.INDEXING
        is CodeLspState.Stopped -> CodeServerChip.Icon.STOPPED
    }

    /** Why a client stopped, in the person's words. */
    fun stopped(stop: CodeLspStop, host: CodeLanguageService.HostStop?, machine: String): CodeServerText {
        val name = plain(machine)
        when (host) {
            CodeLanguageService.HostStop.CLOSED -> return CodeServerText(R.string.code_server_stopped_closed)
            CodeLanguageService.HostStop.BACKGROUND -> return CodeServerText(R.string.code_server_stopped_background)
            CodeLanguageService.HostStop.HOST_KEYS -> return CodeServerText(R.string.code_server_stopped_host_keys)
            CodeLanguageService.HostStop.MACHINE_CHANGED -> return CodeServerText(R.string.code_server_stopped_machine)
            null -> Unit
        }
        return when (stop.kind) {
            "user" -> CodeServerText(R.string.code_server_stopped_user)
            "restartLimit" -> CodeServerText(R.string.code_server_stopped_limit)
            "flood" -> CodeServerText(R.string.code_server_stopped_flood)
            "notInstalled" -> CodeServerText(R.string.code_server_stopped_not_installed, listOf(name))
            "protocol" -> CodeServerText(R.string.code_server_stopped_protocol)
            "initializeFailed" -> CodeServerText(R.string.code_server_stopped_initialize)
            "machineUnreachable" -> when (stop.code) {
                "network" -> CodeServerText(R.string.code_server_stopped_network, listOf(name))
                "hostKeyChanged", "hostKeyUnknown" -> CodeServerText(R.string.code_server_stopped_host_key, listOf(name))
                "auth" -> CodeServerText(R.string.code_server_stopped_auth, listOf(name))
                "badPath" -> CodeServerText(R.string.code_server_stopped_bad_path, listOf(name))
                "noServer" -> CodeServerText(R.string.code_server_stopped_no_server, listOf(name))
                "stale" -> CodeServerText(R.string.code_server_stopped_stale, listOf(name))
                else -> CodeServerText(R.string.code_server_stopped_unreachable, listOf(name))
            }
            else -> CodeServerText(R.string.code_server_stopped_quit)
        }
    }

    /** The start card's plain warning, above What can run. */
    fun warningText(purpose: CodeServerStartCard.Purpose, server: String, machine: String): CodeServerText = when (purpose) {
        CodeServerStartCard.Purpose.Start -> CodeServerText(R.string.code_server_warning_start, listOf(server, plain(machine)))
        is CodeServerStartCard.Purpose.SyncRestart -> CodeServerText(R.string.code_server_warning_sync, listOf(plain(machine), server))
    }

    @Composable
    fun warning(purpose: CodeServerStartCard.Purpose, server: String, machine: String): String =
        warningText(purpose, server, machine).resolve(LocalContext.current)

    /** What can run: the facts the plan named (unknown codes left out), then the hook note. */
    fun factTexts(codes: List<String>, restartLimit: Int = 3): List<CodeServerText> =
        codes.mapNotNull { fact(it, restartLimit) } + CodeServerText(R.string.code_server_fact_hooks)

    @Composable
    fun facts(codes: List<String>, restartLimit: Int): List<String> {
        val context = LocalContext.current
        return factTexts(codes, restartLimit).map { it.resolve(context) }
    }

    fun fact(code: String, restartLimit: Int = 3): CodeServerText? = when (code) {
        "syncsProject" -> CodeServerText(R.string.code_server_fact_syncs)
        "runsWithYourAccount" -> CodeServerText(R.string.code_server_fact_account)
        "mayRunProjectCode" -> CodeServerText(R.string.code_server_fact_project_code)
        "projectFilesChooseWhatRuns" -> CodeServerText(R.string.code_server_fact_files_choose)
        "restartsAfterCrash" -> CodeServerText(R.string.code_server_fact_restarts, listOf(restartLimit))
        "rustToolchainFile" -> CodeServerText(R.string.code_server_fact_rust_toolchain)
        "cargoConfig" -> CodeServerText(R.string.code_server_fact_cargo_config)
        "buildScriptsOff" -> CodeServerText(R.string.code_server_fact_build_scripts_off)
        "projectTypescript" -> CodeServerText(R.string.code_server_fact_typescript)
        "tsconfigPlugins" -> CodeServerText(R.string.code_server_fact_tsconfig)
        "projectInterpreter" -> CodeServerText(R.string.code_server_fact_interpreter)
        "xcodeSelection" -> CodeServerText(R.string.code_server_fact_xcode)
        "packageManifest" -> CodeServerText(R.string.code_server_fact_package)
        "buildServer" -> CodeServerText(R.string.code_server_fact_build_server)
        "gradleOrMaven" -> CodeServerText(R.string.code_server_fact_gradle)
        "goToolchain" -> CodeServerText(R.string.code_server_fact_go)
        "compileCommands" -> CodeServerText(R.string.code_server_fact_clangd)
        else -> null
    }

    /** A refused plan or start, in plain words. */
    fun refusalText(refusal: CodeServerRefusal, server: String, serverName: String, machine: String): CodeServerText {
        val name = plain(machine)
        return when (refusal) {
            CodeServerRefusal.NoServer -> CodeServerText(R.string.code_server_refused_no_server,
                listOf((CodeServerPrograms.names[server] ?: listOf(serverName)).joinToString(" / "), name))
            is CodeServerRefusal.BadPath -> when (refusal.pathEntry) {
                "empty" -> CodeServerText(R.string.code_server_refused_path_empty, listOf(name))
                "relative" -> CodeServerText(R.string.code_server_refused_path_relative, listOf(name))
                "project" -> CodeServerText(R.string.code_server_refused_path_project, listOf(name))
                "unreadable" -> CodeServerText(R.string.code_server_refused_path_unreadable, listOf(name))
                else -> CodeServerText(R.string.code_server_refused_mirror_path, listOf(name))
            }
            is CodeServerRefusal.HostKeyUnknown -> CodeServerText(R.string.code_server_refused_host_key_unknown, listOf(name))
            is CodeServerRefusal.HostKeyChanged -> CodeServerText(R.string.code_server_refused_host_key_changed, listOf(name))
            CodeServerRefusal.Starting -> CodeServerText(R.string.code_server_refused_starting)
            CodeServerRefusal.Busy -> CodeServerText(R.string.code_run_busy, listOf(name))
            CodeServerRefusal.Limit -> CodeServerText(R.string.code_server_refused_limit)
            CodeServerRefusal.NotConfigured -> CodeServerText(R.string.code_server_refused_not_configured)
            CodeServerRefusal.Network -> CodeServerText(R.string.code_server_refused_network, listOf(name))
            CodeServerRefusal.Auth -> CodeServerText(R.string.code_server_refused_auth, listOf(name))
            CodeServerRefusal.NotMirror -> CodeServerText(R.string.code_run_not_mirror, listOf(name))
            is CodeServerRefusal.Conflict -> CodeServerText(R.string.code_run_conflict,
                listOf(name, refusal.paths.take(5).joinToString(", ") { plain(it) }))
            CodeServerRefusal.Invalid -> CodeServerText(R.string.code_server_refused_invalid, listOf(name))
            CodeServerRefusal.MachineChanged -> CodeServerText(R.string.code_server_refused_machine_changed)
            CodeServerRefusal.Other -> CodeServerText(R.string.code_server_refused_other)
        }
    }

    @Composable
    fun refusal(refusal: CodeServerRefusal, server: String, serverName: String, machine: String): String =
        refusalText(refusal, server, serverName, machine).resolve(LocalContext.current)

    private fun plain(text: String) = CodeVisibleText.plain(text)

    /** Between a chip's parts. */
    const val SEPARATOR = " · " // l10n-ok: a separator, not a word
}

/**
 * The programs each catalogue row starts (src/shared/core/code/engine's catalogue), named on a `noServer` card so the
 * person knows what to install on the machine. Senko installs nothing. Kept equal to iOS's CodeServerPrograms.
 */
object CodeServerPrograms {
    // l10n-ok: program names
    val names: Map<String, List<String>> = mapOf(
        "typescript" to listOf("typescript-language-server"),
        "pyright" to listOf("pyright-langserver"),
        "rust-analyzer" to listOf("rust-analyzer"),
        "sourcekit-lsp" to listOf("sourcekit-lsp"),
        "kotlin" to listOf("kotlin-lsp", "kotlin-language-server"),
        "clangd" to listOf("clangd"),
        "gopls" to listOf("gopls"),
        "jdtls" to listOf("jdtls"),
    )
}
