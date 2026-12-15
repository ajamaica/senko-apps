package com.usesenko.app.sandbox.offload

import android.app.Application
import android.content.Context
import android.content.Intent
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesStore
import com.usesenko.app.images.ImageProject
import com.usesenko.app.images.ask.ImagesEditorHost
import com.usesenko.app.images.ui.ImagesActivity
import com.usesenko.app.office.DocsGuestPaths
import com.usesenko.app.office.core.DocsJson
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking

/** The UI and shell both queue work on the singleton Images native worker. */
class ImagesOffloadHandler(private val context: Context, private val permissionTimeoutMs: Long = 60_000L) : NativeOffloadHandler {
    override fun handle(incoming: NativeOffloadRequest): NativeOffloadResult {
        val origin = OffloadSession.originOf(incoming,context.filesDir)
        val request = incoming.copy(sessionId = (origin as? OffloadSession.Origin.Shell)?.sessionId)
        val args = request.argv.drop(1)
        val action = args.firstOrNull() ?: "help"
        if (action == "help" || args.contains("--help")) return NativeOffloadResult(0,HELP + "\n")
        val grant = if (origin == OffloadSession.Origin.Unknown) request.copy(sessionId = "senko-images-unknown-${UUID.randomUUID()}") else request
        if (action in setOf("create","import","edit","place","export")) {
            val denied = try { OffloadGate.enforceWithin("images","senko-images",OffloadArgs(args),grant,permissionTimeoutMs) }
                finally { if (origin == OffloadSession.Origin.Unknown) grant.sessionId?.let(OffloadPermissionManager::clearSessionGrants) }
            if (denied != null) return denied
        }
        return try {
            val parsed = Arguments(args.drop(1))
            val layout = request.runtime?.layout() ?: DocsOffloadHandler.layout(context,request.sessionId)
            val model = ImagesModel.get(context.applicationContext as Application)
            routed(action, parsed, layout, request.sessionId, model)?.let { data ->
                return NativeOffloadResult(0,DocsJson.write(JSONObject().put("ok",true).put("tool","senko-images").put("action",action).put("data",data)) + "\n")
            }
            val data = model.submit {
                when (action) {
                    "list" -> { parsed.allow(emptySet()); JSONObject().put("projects",JSONArray(model.projectsForAgent().map { JSONObject().put("path",path(it.id)).put("title",it.title) })) }
                    "create" -> {
                        parsed.allow(setOf("name","width","height"))
                        val result = model.createForAgent(parsed.flag("name"),parsed.flag("width").toInt(),parsed.flag("height").toInt())
                        card(result.first,result.second)
                    }
                    "import" -> {
                        parsed.allow(setOf("file"))
                        val file = requireNotNull(DocsGuestPaths.hostFile(parsed.flag("file"),layout))
                        val bytes = read(file,layout,ImagesStore.MAX_BYTES.toLong())
                        val result = model.importForAgent(file.name,bytes)
                        card(result.first,result.second)
                    }
                    "inspect" -> { parsed.allow(setOf("contents"),true); JSONObject().put("document",model.inspectForAgent(parsed.project(),parsed.flags["contents"])) }
                    "commands" -> { parsed.allow(emptySet(),true); JSONObject().put("commands",model.commandsForAgent(parsed.project())) }
                    "edit" -> {
                        val ops = editOps(parsed,layout)
                        val result = model.editForAgent(parsed.project(),parsed.flag("revision").toLong(),ops,parsed.flag("version"))
                        card(result.first,result.second)
                    }
                    "place" -> {
                        val (name,bytes) = placeInput(parsed,layout)
                        val result = model.placeForAgent(parsed.project(),parsed.flag("revision").toLong(),name,bytes,parsed.flag("version"))
                        card(result.first,result.second)
                    }
                    "export" -> {
                        parsed.allow(setOf("format","out"),true)
                        val output = requireNotNull(DocsGuestPaths.outputFile(parsed.flag("out"),layout))
                        require(output.extension.lowercase() != "pcraft") { "Export must not overwrite an editable project." }
                        val (bytes,metadata) = model.exportForAgent(parsed.project(),parsed.flag("format"))
                        val folder = requireNotNull(FdFolder.open(output.parentFile!!) { DocsGuestPaths.inside(it,layout.roots) && !DocsGuestPaths.inside(it,layout.lockedRoots) })
                        folder.use {
                            val temporary = ".images-export-${UUID.randomUUID()}"
                            it.create(temporary,bytes)
                            try { it.rename(temporary,output.name) } finally { runCatching { it.delete(temporary) } }
                        }
                        metadata.put("path",parsed.flag("out"))
                    }
                    "open" -> {
                        parsed.allow(emptySet(),true)
                        require(runBlocking(Dispatchers.Main) { ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) }) {
                            "busy: bring Senko to the foreground before opening an image."
                        }
                        model.openForAgent(parsed.project())
                        runBlocking(Dispatchers.Main) {
                            require(ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) { "busy: Senko is no longer in the foreground." }
                            context.startActivity(Intent(context,ImagesActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
                        }
                        JSONObject().put("path",path(parsed.project())).put("status","shown")
                    }
                    else -> throw IllegalArgumentException(HELP)
                }
            }.get()
            NativeOffloadResult(0,DocsJson.write(JSONObject().put("ok",true).put("tool","senko-images").put("action",action).put("data",data)) + "\n")
        } catch (e: Exception) {
            val message = e.cause?.message ?: e.message ?: "Image command failed."
            NativeOffloadResult(1,DocsJson.write(JSONObject().put("ok",false).put("tool","senko-images").put("action",action)
                .put("error",JSONObject().put("code",when { message.startsWith("stale_revision") -> "stale_revision"; message.startsWith("busy:") -> "busy"; else -> "invalid_args" }).put("message",message))) + "\n")
        }
    }
    /**
     * `edit` and `place` from a chat whose Ask Senko message is running on that image (ImagesEditorHost.messageHost): the
     * write goes through the open editor's host, so it lands in the message's one Undo step and respects its lock. Any other
     * `edit` or `place` while a host holds the image is refused busy ([route]). Null for every other call, which runs on the
     * worker as before. Off the worker: the host's own steps queue there.
     */
    private fun routed(action: String, parsed: Arguments, layout: DocsGuestPaths.Layout, session: String?, model: ImagesModel): JSONObject? {
        val keys = when (action) { "edit" -> EDIT_KEYS; "place" -> PLACE_KEYS; else -> return null }
        parsed.allow(keys,true)
        val id = parsed.project()
        val host = when (val route = runBlocking(Dispatchers.Main) { route(action, id, session) }) {
            is Route.Host -> route.host
            Route.Busy -> throw IllegalStateException(BUSY)
            Route.Worker -> return null
        }
        val expected = parsed.flag("revision").toLong()
        val version = parsed.flag("version")
        val revision = if (action == "edit") {
            val ops = editOps(parsed,layout)
            runBlocking(Dispatchers.Main) { host.agentEdit(expected,ops,version) }
        } else {
            val (name,bytes) = placeInput(parsed,layout)
            runBlocking(Dispatchers.Main) { host.agentPlace(expected,name,bytes,version) }
        }
        return model.submit { card(model.projectsForAgent().first { it.id == id },revision) }.get()
    }
    /** `edit`'s arguments checked and its ops file read (JSON-validated before the worker touches the document). */
    private fun editOps(parsed: Arguments, layout: DocsGuestPaths.Layout): String {
        parsed.allow(EDIT_KEYS,true)
        val file = requireNotNull(DocsGuestPaths.hostFile(parsed.flag("ops"),layout))
        val ops = read(file,layout,1L shl 20).toString(Charsets.UTF_8)
        JSONArray(ops)
        return ops
    }
    /** `place`'s arguments checked and its picture read: the file's name and bytes. */
    private fun placeInput(parsed: Arguments, layout: DocsGuestPaths.Layout): Pair<String,ByteArray> {
        parsed.allow(PLACE_KEYS,true)
        val file = requireNotNull(DocsGuestPaths.hostFile(parsed.flag("file"),layout))
        return file.name to read(file,layout,ImagesStore.MAX_BYTES.toLong())
    }
    private fun read(file: File, layout: DocsGuestPaths.Layout, limit: Long): ByteArray =
        requireNotNull(FdFolder.open(file.parentFile!!) { DocsGuestPaths.inside(it,layout.roots) }).use { it.read(file.name,limit) }
    private fun card(project: ImageProject, revision: Long): JSONObject {
        val model = ImagesModel.get(context.applicationContext as Application)
        val document = model.inspectForAgent(project.id)
        val card = JSONObject().put("path",path(project.id)).put("title",project.title).put("width",document.getInt("width")).put("height",document.getInt("height"))
        return JSONObject().put("path",path(project.id)).put("revision",revision).put("card","```image-project\n${DocsJson.write(card)}\n```")
    }
    private class Arguments(args: List<String>) {
        val flags = mutableMapOf<String,String>()
        val positional = mutableListOf<String>()
        init {
            var i = 0
            while (i < args.size) {
                val value = args[i]
                if (value.startsWith("--")) {
                    val name = value.removePrefix("--")
                    require(i+1 < args.size && name !in flags && !args[i+1].startsWith("--")) { "Invalid option $value" }
                    flags[name] = args[i+1]; i += 2
                } else { positional += value; i++ }
            }
        }
        fun flag(name: String): String = requireNotNull(flags[name]) { "Missing --$name" }
        fun project(): UUID {
            require(positional.size == 1)
            val value = positional.single()
            require(value.startsWith(FOLDER) && value.endsWith(".pcraft")) { "Use a project directly in $FOLDER" }
            return UUID.fromString(value.removePrefix(FOLDER).removeSuffix(".pcraft"))
        }
        fun allow(keys: Set<String>, project: Boolean = false) {
            require(keys.containsAll(flags.keys) && positional.size == if (project) 1 else 0) { "Invalid arguments" }
        }
    }
    /** Where a senko-images call goes ([route]). */
    sealed interface Route {
        /** The open editor's host, whose message from the same chat is editing the image: the write joins its one Undo step. */
        data class Host(val host: ImagesEditorHost) : Route
        /** Senko is editing the image for another chat's message (or a call with no chat): refused, as the editor's lock refuses the user. */
        data object Busy : Route
        /** Everything else (reads among them): the worker, as before. */
        data object Worker : Route
    }

    companion object {
        /** What the model hears when Senko's message in Photos holds the image: the host's own busy refusal, word for word. */
        const val BUSY = "busy: ${ImagesEditorHost.BUSY}"

        /**
         * Where senko-images [action] on image [id] from the chat [session] goes (iOS twin: ImagesOffloadBridge.agentEdit, and
         * VideosOffloadHandler.route): an `edit` or `place` on an image whose Ask Senko host is mid-message for that chat goes
         * through the host, so it lands in the message's one Undo step under its lock; any other `edit` or `place` on an image
         * a host holds is refused busy, as the editor's lock refuses the user, rather than written underneath Senko's steps;
         * everything else (reads among them) goes to the worker.
         */
        @androidx.annotation.MainThread
        fun route(action: String, id: UUID, session: String?): Route {
            if (action != "edit" && action != "place") return Route.Worker
            ImagesEditorHost.messageHost(id, session)?.let { return Route.Host(it) }
            return if (ImagesEditorHost.isHeld(id)) Route.Busy else Route.Worker
        }

        const val FOLDER = "/var/senko/shared/Images/"
        private val EDIT_KEYS = setOf("ops","revision","version")
        private val PLACE_KEYS = setOf("file","revision","version")
        fun path(id: UUID) = "$FOLDER$id.pcraft"
        const val HELP = """senko-images: editable PhotoCraft projects in /var/senko/shared/Images
list; create --name TITLE --width PX --height PX; import --file PATH;
inspect PROJECT [--contents JSON_ARRAY_OF_LAYER_PATHS]; commands PROJECT; edit PROJECT --ops JSON_FILE --revision REVISION --version VERSION;
place PROJECT --file PATH --revision REVISION --version VERSION;
export PROJECT --format png|jpg|webp|tiff|psd --out PATH; open PROJECT.
Write a JSON array of {id,params} with file_write. Inspect first, use its revision and version,
re-read after stale errors. Edits use the live editor and one Senko Edit undo step.
Inspect includes top-to-bottom layerPath indices. Use params.layerPath instead of params.layer
for contents. --contents '[[0],[1,2]]' reads nested embedded Smart Objects without changing
the user's canvas. In an edit, open those contents with layer.smartObjects.editContents
steps and then target the returned layerPath. Contents save back automatically in the batch.
Paste the returned card exactly. Writes require the Images permission."""
    }
}
