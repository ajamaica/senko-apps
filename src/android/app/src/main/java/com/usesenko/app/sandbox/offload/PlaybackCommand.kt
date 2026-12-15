package com.usesenko.app.sandbox.offload

import com.usesenko.app.offload.MediaPlayerManager
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject

class PlayerOffloadHandler : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
      return try {
        val options = OffloadArgs(request.argv.drop(1))
        val words = options.positional
        val command = words.firstOrNull() ?: "list"
        fun missing(usage: String) = NativeOffloadResult(2, "android-player $command: need $usage\n")
        if (options.hasFlag("help", "h")) NativeOffloadResult(0, help)
        else {
            val id = words.getOrNull(1)
            val output = when (command) {
                "list" -> MediaPlayerManager.listSessions()
                "play" -> {
                    val path = words.getOrNull(2)
                    if (id == null || path == null) return missing("<session> <path>")
                    MediaPlayerManager.play(id, path, request.runtime?.job?.file(path))
                }
                "seek" -> {
                    val position = words.getOrNull(2)?.toIntOrNull()
                    if (id == null || position == null) return missing("<session> <position_ms>")
                    MediaPlayerManager.seek(id, position)
                }
                "pause", "resume", "stop", "status" -> {
                    if (id == null) return missing("<session>")
                    when (command) {
                        "pause" -> MediaPlayerManager.pause(id)
                        "resume" -> MediaPlayerManager.resume(id)
                        "stop" -> MediaPlayerManager.stop(id)
                        else -> MediaPlayerManager.status(id)
                    }
                }
                else -> return NativeOffloadResult(2, "android-player: unknown subcommand '$command'\n$help")
            }
            NativeOffloadResult(if (output.startsWith("Error:")) 1 else 0, "$output\n")
        }
    } catch (error: Exception) {
        NativeOffloadResult(1, JSONObject().put("error", "player_failed").put("message", error.message).toString() + "\n")
    }
    }

    companion object {
        private val help = """
            android-player - control audio playback sessions.

            Usage:
              android-player play <session> <path>    Play the audio file at <path> in the session named <session>
              android-player pause <session>          Pause the session
              android-player resume <session>         Continue a paused session
              android-player stop <session>           Stop the session
              android-player status <session>         Report what the session is doing
              android-player seek <session> <ms>      Move the session to a position, in ms
              android-player list                     List the sessions (default)

            Options:
              -h, --help    Show this help

            Output:
              Plain text, not JSON: one line that says what happened. list prints a header
              line and then one line per session, or a single line when there are no
              sessions. A failure line starts with "Error:" and the exit status is 1.
        """.trimIndent() + "\n"
    }
}
