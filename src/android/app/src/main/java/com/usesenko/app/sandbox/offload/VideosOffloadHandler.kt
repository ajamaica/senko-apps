package com.usesenko.app.sandbox.offload

import android.content.Context
import androidx.annotation.MainThread
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.videos.NativeVideos
import com.usesenko.app.videos.VideoUpdates
import com.usesenko.app.videos.ask.VideosEditorHost
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Managed-library operations and parameter parsing live in the shared Rust engine. */
class VideosOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = request.argv.drop(1).ifEmpty { listOf("help") }
        val action = args.first()
        if (action !in listOf("help", "--help", "-h")) {
            OffloadGate.enforceWithin("videos", "senko-videos", OffloadArgs(args), request, 30_000)?.let { return it }
        }
        return try {
            // The chat the call came from (the runtime's own session): a run on the project its Ask Senko message is editing
            // goes through that editor's host.
            val session = (OffloadSession.originOf(request, context.filesDir) as? OffloadSession.Origin.Shell)?.sessionId
            val routed = if (action == "run") runBlocking(Dispatchers.Main) { dispatch(args, session) } else null
            val bytes = routed ?: run {
                val library = File(context.filesDir, "Videos").apply { mkdirs() }
                val input = JSONObject().put("library", library.path).put("newProject", UUID.randomUUID().toString()).put("args", JSONArray(args))
                val reply = NativeVideos.call(16, 0, 0, input.toString().toByteArray())
                if (reply.status != 0) return failure(reply.bytes.toString(Charsets.UTF_8))
                reply.bytes
            }
            // The editor refreshes from it (a routed write's editor is held: it already shows the write, and the refresh waits
            // for the release, then finds nothing new).
            if (action in listOf("create", "run", "export", "cancel")) VideoUpdates.changed()
            NativeOffloadResult(0, JSONObject().put("ok", true).put("tool", "senko-videos").put("action", action)
                .put("data", org.json.JSONTokener(bytes.toString(Charsets.UTF_8)).nextValue()).toString() + "\n")
        } catch (e: Exception) { failure(e.localizedMessage) }
        catch (e: LinkageError) { NativeOffloadResult(1, "The Videos engine is unavailable in this build.\n") }
    }

    private fun failure(message: String?) = NativeOffloadResult(1, JSONObject().put("ok", false).put("error", message).toString() + "\n")

    /** Where a senko-videos call goes ([route]). */
    sealed interface Route {
        /** The open editor's host, whose message from the same chat is editing the project: the write joins its one Undo step. */
        data class Host(val host: VideosEditorHost) : Route
        /** Senko is editing the project for another chat's message (or a call with no chat): refused, as the editor's lock refuses the user. */
        data object Busy : Route
        /** Everything else (reads among them): the engine, as before. */
        data object Engine : Route
    }

    companion object {
        /** What the model hears when Senko's message in Videos holds the project: the host's own busy refusal, word for word. */
        const val BUSY = VideosEditorHost.BUSY

        /**
         * A senko-videos call [args] from the chat [session], on the main thread: the [route] and the host's queueing in one
         * turn (agentRun checks its message at enqueue), so the message can't end, nor another host take the project, between
         * the two. The host's reply when routed; null when the engine runs it; refused busy ([VideosAskBusy], [BUSY]) while
         * Senko's message from another chat (or none) holds the project.
         */
        @MainThread
        suspend fun dispatch(args: List<String>, session: String?): ByteArray? = when (val route = route(args, session)) {
            is Route.Host -> route.host.agentRun(args)
            Route.Busy -> throw com.usesenko.app.videos.ask.VideosAskBusy(BUSY)
            Route.Engine -> null
        }

        /**
         * Where senko-videos [args] from the chat [session] go (iOS twin: VideosOffloadBridge.dispatch): a `run` on a project
         * whose Ask Senko host is mid-message for that chat goes through the host (VideosEditorHost.agentRun), so it lands in
         * the message's one Undo step under its lock; any other `run` on a project a host holds is refused busy; everything
         * else goes to the engine.
         */
        @MainThread
        fun route(args: List<String>, session: String?): Route {
            if (args.size != 3 || args[0] != "run") return Route.Engine
            val id = runCatching { UUID.fromString(args[1]) }.getOrNull()?.takeIf { it.toString() == args[1].lowercase() } ?: return Route.Engine
            VideosEditorHost.messageHost(id, session)?.let { return Route.Host(it) }
            return if (VideosEditorHost.isHeld(id)) Route.Busy else Route.Engine
        }
    }
}
