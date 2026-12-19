package com.usesenko.app.sandbox.offload

import android.content.Context
import android.content.Intent
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.usesenko.app.office.DocsGuestPaths
import com.usesenko.app.office.OfficeOpenDocuments
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.sheets.EngineSession
import com.usesenko.app.office.sheets.SheetsActivity
import com.usesenko.app.office.sheets.agent.SheetsAgent
import com.usesenko.app.office.sheets.agent.SheetsAgentCommand
import com.usesenko.app.office.sheets.agent.SheetsAgentEnvironment
import com.usesenko.app.office.sheets.agent.SheetsAgentFailure
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.office.core.DocsJson
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import java.io.File
import java.util.UUID

/**
 * `senko-sheets`: outline, read, edit, create and export spreadsheets in /var/senko/shared/Documents (R4,
 * task-r4-shared.md). The command is [SheetsAgentCommand]; this handler gives it the app: the "Sheets" permission for
 * writes (its own "Sheets" entry, as Slides has "Slides", asked with Docs' prompt, scopes and remembered grants), the
 * Documents folder pinned by descriptor, the guest's `--commands-file`, the open Sheets screens and the engine.
 *
 * Threads: the IPC worker thread checks the permission first (the prompt needs the main thread free), then runs the
 * command on the main thread, where the Sheets screens live; engine calls run on the Sheets core thread. iOS mirror:
 * SheetsOffloadBridge.swift.
 */
class SheetsOffloadHandler(
    private val context: Context,
    /** The Documents folder: a resolved app folder the guest can't change, and the fixed path below it. Tests point it elsewhere. */
    private val documents: () -> Pair<File, String> = { context.filesDir.canonicalFile to DocsOffloadHandler.DOCUMENTS },
    private val decisionTimeoutMs: Long = DocsOffloadHandler.DECISION_TIMEOUT_MS,
    private val origin: (NativeOffloadRequest) -> OffloadSession.Origin = { OffloadSession.originOf(it, context.filesDir) },
) : NativeOffloadHandler {
    override fun handle(incoming: NativeOffloadRequest): NativeOffloadResult {
        val from = origin(incoming)
        val request = incoming.copy(sessionId = (from as? OffloadSession.Origin.Shell)?.sessionId)
        val args = request.argv.drop(1)
        val output = OffloadArgs(args.takeWhile { it != "--" })
        if (SheetsAgentCommand.isHelp(args)) return NativeOffloadResult(0, SheetsAgentCommand.HELP + "\n")
        val layout = request.runtime?.layout() ?: DocsOffloadHandler.layout(context, request.sessionId)
        // --commands-file is read here, off the main thread, through a descriptor checked to be inside the mounts.
        val inputs = SheetsAgentCommand.inputPaths(args).associateWith { path ->
            runCatching { DocsGuestPaths.readInput(DocsGuestPaths.hostFile(path, layout), layout.roots, DocsOffloadHandler.descriptorOpener) }.getOrNull()
        }
        val env = environment { inputs[it] }
        // agent.md "Order of checks": the arguments and the path, then the permission, then U-3 and the engine (run).
        SheetsAgentCommand.precheck(args, env)?.let { return NativeOffloadResult(it.exit, body(it, output) + "\n") }
        if (SheetsAgentCommand.isWrite(args)) {
            denied(from, request, args)?.let { return NativeOffloadResult(it.exit, body(it, output) + "\n") }
        }
        val result = runBlocking(Dispatchers.Main) { SheetsAgentCommand.run(args, env) }
        return NativeOffloadResult(result.exit, body(result, output) + "\n")
    }

    /**
     * The "Sheets" permission for a write, asked as Docs asks (the same prompt, scopes and remembered grants), with
     * agent.md's texts when it is denied or times out. An unknown caller gets a one-call grant bucket, so it always asks.
     */
    private fun denied(from: OffloadSession.Origin, request: NativeOffloadRequest, args: List<String>): SheetsAgentCommand.Output? {
        val session = when (from) {
            is OffloadSession.Origin.Shell -> request.sessionId ?: OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID
            OffloadSession.Origin.Unknown -> "$UNKNOWN_GRANTS${UUID.randomUUID()}"
        }
        val allowed = try {
            runBlocking { OffloadPermissionManager.ask(SheetsAgent.PERMISSION, SheetsAgent.TOOL, session, decisionTimeoutMs) }
        } finally {
            if (from == OffloadSession.Origin.Unknown) OffloadPermissionManager.clearSessionGrants(session)
        }
        if (allowed == true) return null
        val action = args.first { it !in setOf("--compact", "-q", "--quiet") }
        return SheetsAgentCommand.failure(
            action, SheetsAgentFailure("permission", if (allowed == null) SheetsAgent.TIMED_OUT_MESSAGE else SheetsAgent.DENIED_MESSAGE),
        )
    }

    /** The production environment; [readInput] answers `--commands-file`. */
    fun environment(readInput: (String) -> String? = { null }): SheetsAgentEnvironment {
        val (base, relative) = documents()
        return SheetsAgentEnvironment(
            documentsDir = File(base, relative),
            openEditor = { OfficeOpenDocuments.sheetEditor(it) },
            isOpen = { OfficeOpenDocuments.isSheetOpen(it) },
            openSession = { name, bytes -> EngineSession.open(name, bytes) },
            createSession = { EngineSession.create() },
            readInput = readInput,
            localeJson = { com.usesenko.app.office.sheets.core.SheetsLocale.json() },
            // Documents walked to name by name from its base, a link anywhere refusing it (as senko-docs).
            openDocuments = { FdFolder.openBelow(base, relative, create = true) },
            showInEditor = ::show,
        )
    }

    private fun show(file: File): DocsShowResult {
        if (OfficeOpenDocuments.sheetEditor(file) != null) {
            if (!ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return DocsShowResult.COVERED
            context.startActivity(SheetsActivity.intent(context, file).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
            return DocsShowResult.ALREADY_OPEN
        }
        if (OfficeOpenDocuments.current != null || OfficeOpenDocuments.isSheetOpen(file)) return DocsShowResult.BUSY
        if (!ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return DocsShowResult.COVERED
        context.startActivity(SheetsActivity.intent(context, file).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return DocsShowResult.SHOWN
    }

    companion object {
        const val UNKNOWN_GRANTS = "senko-sheets-unknown-"

        /** The envelope, as JSON that never escapes `/`; `--compact` on one line, `-q` only `data` or `error` (agent.md). */
        internal fun body(result: SheetsAgentCommand.Output, output: OffloadArgs): String {
            val envelope = result.envelope()
            val payload: Any = if (output.hasFlag("q", "quiet")) envelope.opt("data") ?: envelope.get("error") else envelope
            return DocsJson.write(payload, indent = if (output.hasFlag("compact")) 0 else 2)
        }
    }
}
