package com.usesenko.app.sandbox.offload

import android.app.Application
import android.content.Context
import android.content.Intent
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.usesenko.app.decks.DeckActivity
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.office.DocsGuestPaths
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.offload.OffloadPermissionManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

class DecksOffloadHandler(private val context: Context): NativeOffloadHandler {
    override fun handle(incoming: NativeOffloadRequest): NativeOffloadResult {
        val origin = OffloadSession.originOf(incoming,context.filesDir)
        val request = incoming.copy(sessionId = (origin as? OffloadSession.Origin.Shell)?.sessionId)
        val args = request.argv.drop(1)
        val action = args.firstOrNull() ?: "help"
        if(action == "help" || args.contains("--help")) return NativeOffloadResult(0,HELP + "\n")
        val grant = if(origin == OffloadSession.Origin.Unknown) request.copy(sessionId = "senko-slides-unknown-${UUID.randomUUID()}") else request
        if(action in setOf("create","edit","export")) {
            val denied = try { OffloadGate.enforceWithin("slides","senko-slides",OffloadArgs(args),grant,60_000) }
                finally { if(origin == OffloadSession.Origin.Unknown) grant.sessionId?.let(OffloadPermissionManager::clearSessionGrants) }
            if(denied != null) return denied
        }
        return try {
            val documents = com.usesenko.app.office.OfficeEnvironment.documentsDir(context)
            val parsed = Arguments(args.drop(1)) { name -> java.io.File(documents,name).takeIf { it.isFile }?.let(DeckModel::idOf) }
            val layout = request.runtime?.layout() ?: DocsOffloadHandler.layout(context,request.sessionId)
            val model = DeckModel.get(context.applicationContext as Application)
            val output = model.submit {
                when(action) {
                    "list" -> { parsed.allow(emptySet()); model.agentList() }
                    "create" -> { parsed.allow(setOf("name")); model.agentCreate(parsed.flag("name")) }
                    "inspect","tools" -> { parsed.allow(emptySet(),true); model.agentRead(parsed.project(),action) }
                    "query" -> { parsed.allow(setOf("id","params"),true); model.agentRead(parsed.project(),action,parsed.flag("id"),parsed.flags["params"]?.let(::JSONObject) ?: JSONObject()) }
                    "edit" -> {
                        parsed.allow(setOf("ops","revision","version"),true)
                        val file = requireNotNull(DocsGuestPaths.hostFile(parsed.flag("ops"),layout))
                        val bytes = requireNotNull(FdFolder.open(file.parentFile!!) { DocsGuestPaths.inside(it,layout.roots) }).use { it.read(file.name,16L shl 20) }
                        model.agentEdit(parsed.project(),parsed.flag("revision").toLong(),parsed.flag("version"),JSONArray(bytes.toString(Charsets.UTF_8)))
                    }
                    "export" -> {
                        parsed.allow(setOf("format","out","options"),true)
                        val file = requireNotNull(DocsGuestPaths.outputFile(parsed.flag("out"),layout))
                        // Other formats may go to Documents; a .deckcraft there would replace or add a presentation.
                        val inLibrary = file.canonicalPath.startsWith(documents.canonicalPath + "/")
                        require(!parsed.flag("out").startsWith(DeckModel.AGENT_PREFIX) && !(inLibrary && file.extension.lowercase() == DeckModel.EXTENSION)) { "Export a .deckcraft file outside the Documents folder." }
                        val bytes = model.agentExport(parsed.project(),parsed.flag("format"),parsed.flags["options"]?.let(::JSONObject) ?: JSONObject())
                        requireNotNull(FdFolder.open(file.parentFile!!) { DocsGuestPaths.inside(it,layout.roots) && !DocsGuestPaths.inside(it,layout.lockedRoots) }).use { folder ->
                            val temporary = ".slides-export-${UUID.randomUUID()}"; folder.create(temporary,bytes)
                            try { folder.rename(temporary,file.name) } finally { runCatching { folder.delete(temporary) } }
                        }
                        JSONObject().put("path",parsed.flag("out"))
                    }
                    "open" -> {
                        parsed.allow(emptySet(),true)
                        runBlocking(Dispatchers.Main) { require(ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) { "busy: bring Senko to the foreground before opening slides." } }
                        model.agentOpen(parsed.project())
                        runBlocking(Dispatchers.Main) {
                            require(ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) { "busy: Senko is no longer in the foreground." }
                            context.startActivity(DeckActivity.intent(context).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
                        }
                        JSONObject().put("project",parsed.project()).put("status","shown")
                    }
                    else -> error(HELP)
                }
            }.get()
            NativeOffloadResult(0,JSONObject().put("ok",true).put("tool","senko-slides").put("action",action).put("data",output).toString() + "\n")
        } catch(e: Exception) {
            val message = e.cause?.message ?: e.message ?: "Slide command failed."
            NativeOffloadResult(1,JSONObject().put("ok",false).put("tool","senko-slides").put("action",action).put("error",JSONObject().put("code",if(message.startsWith("stale_revision")) "stale_revision" else if(message.startsWith("busy:")) "busy" else "invalid_args").put("message",message)).toString() + "\n")
        }
    }
    /** [document] resolves a file name in the shared Documents folder to its presentation id. */
    private class Arguments(args: List<String>, private val document: (String) -> String?) {
        val flags = mutableMapOf<String,String>()
        val positions = mutableListOf<String>()
        init { var i = 0; while(i < args.size) { if(args[i].startsWith("--")) { val key = args[i].removePrefix("--"); require(i+1 < args.size && key !in flags && !args[i+1].startsWith("--")); flags[key] = args[i+1]; i += 2 } else { positions += args[i]; i++ } } }
        fun flag(key: String) = requireNotNull(flags[key]) { "Missing --$key." }
        fun allow(keys: Set<String>,project: Boolean = false) { require(keys.containsAll(flags.keys) && positions.size == if(project) 1 else 0) { "Invalid arguments." } }
        fun project(): String {
            require(positions.size == 1); val input = positions.single(); val prefix = DeckModel.AGENT_PREFIX; val documents = "/var/senko/shared/Documents/"
            if(input.startsWith(documents) && input.lowercase().endsWith(".deckcraft")) return requireNotNull(document(input.removePrefix(documents).substringAfterLast('/'))) { "Presentation no longer exists." }
            val id = if(input.startsWith(prefix) && input.endsWith(".deckcraft")) input.removePrefix(prefix).removeSuffix(".deckcraft") else input; return UUID.fromString(id).toString()
        }
    }
    companion object { const val HELP = """senko-slides — editable DeckCraft presentations
list; create --name TITLE; inspect PROJECT; tools PROJECT;
query PROJECT --id QUERY [--params JSON];
edit PROJECT --ops GUEST_JSON_FILE --revision REVISION --version VERSION;
export PROJECT --format pptx|potx|ppsx|deckcraft|pdf|png|jpeg|outline --out GUEST_PATH [--options JSON]; open PROJECT.
PROJECT is a UUID, /var/senko/shared/Presentations/UUID.deckcraft, or a
presentation's file in /var/senko/shared/Documents (NAME.deckcraft).
Inspect first and use both revision and version. Write an array of {id,params}
with file_write, using tools for real IDs/availability. Reinspect stale errors.
Queries do not edit. Each edit batch saves atomically and is one native undo step.
Use the native picker to embed media. Paste the returned slide-project card exactly.
Writes require the Slides permission.""" }
}
