package com.usesenko.app.sandbox.offload

import android.content.Context
import android.content.Intent
import android.os.ParcelFileDescriptor
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.usesenko.app.office.DocsGuestPaths
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.OfficeOpenDocuments
import com.usesenko.app.office.core.DocsCommand
import com.usesenko.app.office.core.DocsEnvironment
import com.usesenko.app.office.core.DocsJson
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.docs.ask.DocsEditorHost
import com.usesenko.app.office.docs.core.DocsEngineCore
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.sandbox.RootfsManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import java.io.File

/**
 * `senko-docs`: create, read and edit Word documents in /var/senko/shared/Documents
 * (SPEC.md "Agent tool and Draft with Senko" B). The command itself is [DocsCommand]; this
 * handler gives it the app: the "Documents" permission for writes, the guest's files, the
 * open editors and the editors' PDF.
 *
 * Threads: the IPC worker thread checks the permission first (the prompt needs the main
 * thread free) and reads the input files, then runs the command on the main thread,
 * serialized with the editor (ruling 18). The guest's argv arrives untranslated, so every
 * file argument is a guest path ([DocsGuestPaths]). iOS mirror: DocsOffloadBridge.swift.
 */
class DocsOffloadHandler(
    private val context: Context,
    /**
     * The Documents folder: a resolved app folder the guest can't change, and the fixed path
     * below it (review N5). Tests point it elsewhere.
     */
    private val documents: () -> Pair<File, String> = { context.filesDir.canonicalFile to DOCUMENTS },
    /** How long a write waits for the user to answer the permission prompt. */
    private val decisionTimeoutMs: Long = DECISION_TIMEOUT_MS,
    /** Where a call comes from; tests inject it. */
    private val origin: (NativeOffloadRequest) -> OffloadSession.Origin = { OffloadSession.originOf(it, context.filesDir) },
) : NativeOffloadHandler {
    override fun handle(incoming: NativeOffloadRequest): NativeOffloadResult {
        // The chat comes from the shell the socket's peer runs in, never from what the guest says
        // (review N2, N7). It keys both what the guest can reach and the "Allow in this session" grants.
        val from = origin(incoming)
        val request = incoming.copy(sessionId = (from as? OffloadSession.Origin.Shell)?.sessionId)
        // The "Documents" grant bucket: the chat's, the terminal's for a terminal shell, and for an
        // unknown origin a fresh one for this call only, so it always asks and nothing it is granted
        // is reused (review round 3, M2). Never the terminal's bucket for an unknown caller.
        val grants = when (from) {
            is OffloadSession.Origin.Shell -> request
            OffloadSession.Origin.Unknown -> request.copy(sessionId = "$UNKNOWN_GRANTS${java.util.UUID.randomUUID()}")
        }
        val args = request.argv.drop(1)
        // Output flags count only before `--` (B.13); after it everything is positional.
        val options = args.takeWhile { it != "--" }
        val output = OffloadArgs(options)
        if (DocsCommand.isWrite(args)) {
            val denied = try {
                OffloadGate.enforceWithin(PERMISSION_TOOL, DocsCommand.TOOL, output, grants, decisionTimeoutMs)
            } finally {
                if (from == OffloadSession.Origin.Unknown) grants.sessionId?.let(OffloadPermissionManager::clearSessionGrants)
            }
            denied?.let { return it }
        }
        val layout = request.runtime?.layout() ?: layout(context, request.sessionId)
        // Input files are read here, off the main thread, through a descriptor checked to be inside the mounts.
        val inputs = inputPaths(options).associateWith { path ->
            DocsGuestPaths.readInput(DocsGuestPaths.hostFile(path, layout), layout.roots, DESCRIPTOR_OPENER)
        }
        val env = environment(layout, request.sessionId) { inputs[it] }
        val result = runBlocking(Dispatchers.Main) { DocsCommand.run(args, env) }
        if (result.action == "help") return NativeOffloadResult(0, DocsCommand.HELP + "\n")
        return NativeOffloadResult(result.exit, body(result, output) + "\n")
    }

    /** The production [DocsEnvironment] for a chat ([sessionId]) or the terminal (null). Input files are read as they are asked for. */
    fun environment(sessionId: String?): DocsEnvironment {
        val layout = layout(context, sessionId)
        return environment(layout, sessionId) { DocsGuestPaths.readInput(DocsGuestPaths.hostFile(it, layout), layout.roots, DESCRIPTOR_OPENER) }
    }

    private fun environment(layout: DocsGuestPaths.Layout, sessionId: String?, readInput: (String) -> String?): DocsEnvironment {
        val (base, relative) = documents()
        return environment(layout, sessionId, base, relative, readInput)
    }

    private fun environment(
        layout: DocsGuestPaths.Layout, sessionId: String?, base: File, relative: String, readInput: (String) -> String?,
    ) = DocsEnvironment(
        // Never resolved through the guest-writable folders on the way: the path as it must be.
        documentsDir = File(base, relative),
        template = { OfficeEnvironment.template(context, it) },
        readInput = readInput,
        readBinary = { guestPath ->
            val file = DocsGuestPaths.hostFile(guestPath, layout)
            val parent = file?.parentFile
            if (file == null || parent == null) null
            else runCatching {
                FdFolder.open(parent) { real -> DocsGuestPaths.inside(real, layout.roots) }?.use { it.read(file.name, 20L shl 20) }
            }.getOrNull()
        },
        resolveOutput = { DocsGuestPaths.outputFile(it, layout) },
        // While Ask Senko's message runs on the open document, this chat's writes go through its host (one Undo step,
        // under its lock, no banner); another chat's writes to a held document are refused busy by the editor's own
        // session; reads are unaffected (phase 5 plan, Global Constraints "Routing").
        openDocument = { file -> DocsEditorHost.messageHost(file, sessionId) ?: OfficeOpenDocuments.model(file) },
        showInEditor = ::show,
        // Folders are pinned by descriptor (review N1, N4, N5): an export's folder inside the mounts and
        // unlocked; Documents walked to name by name from its base, a link anywhere refusing it.
        openFolder = { folder ->
            FdFolder.open(folder) { real -> DocsGuestPaths.inside(real, layout.roots) && !DocsGuestPaths.inside(real, layout.lockedRoots) }
        },
        openDocuments = { FdFolder.openBelow(base, relative, create = true) },
        isLocked = layout.lockedGuest,
        // Documents no editor has open are read, edited, created and exported on WordCraft's model in the Rust core.
        openCore = { name, file -> DocsEngineCore.open(name, file) },
    )

    /**
     * B.8: shows [file] in the editor. When the app isn't in front nothing can show (Android
     * doesn't start an activity for an app in the background): `busy`, covered. Another
     * document open: `busy`. This one open: brought to the front. Main thread.
     */
    private fun show(file: File): DocsShowResult {
        val current = OfficeOpenDocuments.current
        if (current != null && OfficeOpenDocuments.model(file) !== current) return DocsShowResult.BUSY
        if (!ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return DocsShowResult.COVERED
        val intent = OfficeEditorActivity.intent(context, current?.session?.target ?: file).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (current != null) intent.addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
        context.startActivity(intent)
        return if (current != null) DocsShowResult.ALREADY_OPEN else DocsShowResult.SHOWN
    }

    companion object {
        /** The permission entry writes check (OffloadPermissionManager, ruling 5). */
        const val PERMISSION_TOOL = "documents"
        /** A write's prompt is answered within this, or the write is denied and nothing is written. */
        const val DECISION_TIMEOUT_MS = 60_000L
        /** The prefix of the one-call grant bucket an unknown caller gets. */
        const val UNKNOWN_GRANTS = "senko-docs-unknown-"
        /** Where Documents is below the app's files folder (OfficeEnvironment.documentsDir). */
        const val DOCUMENTS = "senko-global/shared/Documents"
        private val SESSION_FOLDERS = listOf("attachments", "offloads", "workspace", "browser")
        private val GLOBAL_FOLDERS = listOf("memory", "skills", "shared", "mcp-servers")
        private const val MOUNTS = "/var/senko/mounts/"
        private val INPUT_FLAGS = listOf("--ops", "--markdown", "--from-markdown")

        /**
         * The output: the result's data (or `{error, message}`) as JSON that never escapes `/`,
         * shaped by `--compact` and `-q`/`--quiet` as OffloadOutput shapes other commands.
         */
        internal fun body(result: DocsCommand.Output, output: OffloadArgs): String {
            val data = result.data ?: JSONObject().put("error", result.code).put("message", result.message)
            val payload: Any = if (output.hasFlag("q", "quiet") && result.data == null) result.code.orEmpty() else data
            if (payload is String) return payload
            return DocsJson.write(payload, indent = if (output.hasFlag("compact")) 0 else 2)
        }

        /** The input-file values in [options] (the arguments before `--`), in both the `--x v` and `--x=v` forms. */
        internal fun inputPaths(options: List<String>): Set<String> {
            val paths = linkedSetOf<String>()
            for ((i, arg) in options.withIndex()) {
                for (flag in INPUT_FLAGS) {
                    if (arg == flag) options.getOrNull(i + 1)?.let(paths::add)
                    if (arg.startsWith("$flag=")) paths += arg.removePrefix("$flag=")
                }
            }
            return paths
        }

        /**
         * Opens an input file without blocking (a FIFO swapped in can't stall the worker) and only
         * as a regular file (fstat), then names the descriptor actually opened (`/proc/self/fd/N`),
         * so a link swapped in after the check is seen.
         */
        /** [DESCRIPTOR_OPENER], for `senko-sheets`' `--commands-file`. */
        internal val descriptorOpener: (File) -> DocsGuestPaths.Opened get() = DESCRIPTOR_OPENER

        private val DESCRIPTOR_OPENER: (File) -> DocsGuestPaths.Opened = { file ->
            val fd = android.system.Os.open(
                file.path,
                android.system.OsConstants.O_RDONLY or android.system.OsConstants.O_NOFOLLOW or
                    android.system.OsConstants.O_NONBLOCK or OsCompat.oCloexec,
                0,
            )
            val descriptor = FdFolder.adopt(fd)
            val regular = try {
                android.system.OsConstants.S_ISREG(android.system.Os.fstat(descriptor.fileDescriptor).st_mode)
            } catch (e: Exception) {
                false
            }
            if (!regular) {
                descriptor.close()
                throw java.io.IOException("not a regular file")
            }
            // Without a name for the descriptor, nothing is read.
            DocsGuestPaths.Opened(ParcelFileDescriptor.AutoCloseInputStream(descriptor), FdFolder.realPath(descriptor.fd) ?: File("/proc/unknown"))
        }

        /**
         * What a guest can reach, as its shell does: this chat's folders (none without a
         * chat: the terminal's `/var/senko/workspace` is the root filesystem's), the global
         * folders, the user's mounted folders (locked ones read-only), then the root filesystem.
         * Another chat's folders are never reachable.
         */
        fun layout(context: Context, sessionId: String?): DocsGuestPaths.Layout {
            // Roots are the app's own resolved folders joined with fixed names: never resolved again,
            // so a link the guest plants in a root's place can't move the root.
            val files = context.filesDir.canonicalFile
            val sessionBase = sessionId?.takeIf { OffloadSession.plausible(files, it) }?.let { File(files, "senko-sessions/$it") }
            val globalBase = File(files, "senko-global")
            // A snapshot: the map is written from other threads, and a failed copy only shrinks what is reachable.
            val mounts: Map<String, File> = try {
                HashMap(SandboxKernel.bindMounts).filterKeys { it.startsWith(MOUNTS) }.mapValues { File(it.value).canonicalFile }
            } catch (e: Exception) {
                emptyMap()
            }
            val locked = mounts.filterKeys { SandboxKernel.isLinuxPathUnderReadOnlyMount(it) }.values.toList()
            fun under(raw: String, prefix: String): String? {
                val path = com.usesenko.app.sandbox.GuestPaths.normalize(raw)
                return when {
                    path == prefix -> ""
                    path.startsWith("$prefix/") -> path.removePrefix("$prefix/")
                    else -> null
                }
            }
            val lookup: (String) -> File? = lookup@{ path ->
                for (folder in SESSION_FOLDERS) {
                    val rest = under(path, "/var/senko/$folder") ?: continue
                    if (sessionBase == null) break
                    return@lookup File(sessionBase, folder).let { if (rest.isEmpty()) it else File(it, rest) }
                }
                for (folder in GLOBAL_FOLDERS) {
                    val rest = under(path, "/var/senko/$folder") ?: continue
                    return@lookup File(globalBase, folder).let { if (rest.isEmpty()) it else File(it, rest) }
                }
                for ((mount, host) in mounts) {
                    val rest = under(path, mount) ?: continue
                    return@lookup if (rest.isEmpty()) host else File(host, rest)
                }
                null // Base files require a runtime invocation with commit ownership.
            }
            val roots = buildList {
                sessionBase?.let { base -> SESSION_FOLDERS.forEach { add(File(base, it)) } }
                GLOBAL_FOLDERS.forEach { add(File(globalBase, it)) }
                addAll(mounts.values)
            }
            return DocsGuestPaths.Layout(lookup, roots, locked) { SandboxKernel.isLinuxPathUnderReadOnlyMount(it) }
        }
    }
}
