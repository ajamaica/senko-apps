package com.usesenko.app.offload

import android.media.MediaPlayer
import com.usesenko.app.sandbox.SandboxKernel
import java.io.File

/** Session history and SDK ownership are distinct: stopped history can outlive its player. */
object MediaPlayerManager {
    private enum class Phase { PLAYING, PAUSED, STOPPED }
    private class Entry(val path: String, var player: MediaPlayer?) {
        var phase = Phase.PLAYING
        var failure: String? = null
    }
    private val entries = linkedMapOf<String, Entry>()
    private val videoExtensions = setOf("mp4", "mkv", "webm", "mov", "avi", "3gp", "m4v", "ts")

    fun play(sessionId: String, filePath: String, resolvedFile: File? = null): String = PlaybackThread.call {
        val previous = entries[sessionId]
        if (previous != null) retire(previous, stop = true)?.let { return@call releaseFailure(sessionId, it) }
        // Resolver errors retain their public propagation; the command adapter reports them.
        val file = resolvedFile ?: SandboxKernel.resolveHostPath(filePath)
            ?: return@call "Error: cannot resolve path '$filePath'"
        if (!file.exists()) return@call "Error: file not found at '$filePath' (resolved: ${file.absolutePath})"
        if (file.extension.lowercase() in videoExtensions) {
            return@call "Error: video playback requires a SurfaceView and is not supported in headless mode. Only audio files can be played."
        }
        var candidate: Entry? = null
        try {
            val player = MediaPlayer()
            val entry = Entry(filePath, player)
            candidate = entry
            player.setDataSource(file.absolutePath)
            player.prepare()
            val duration = player.duration
            player.setOnCompletionListener { finished(sessionId, entry, null) }
            player.setOnErrorListener { _, what, extra ->
                finished(sessionId, entry, "media error ($what, $extra)")
                true
            }
            entries[sessionId] = entry
            player.start()
            entry.failure?.let { "Error: failed to play '$filePath': $it" }
                ?: "Playing '$filePath' (session=$sessionId, type=audio, duration=${clock(duration)})"
        } catch (error: Exception) {
            candidate?.let { entry ->
                val releaseError = retire(entry, stop = false)
                if (releaseError != null) {
                    // Retain the only reference so an explicit stop can retry cleanup.
                    entries[sessionId] = entry
                } else if (entries[sessionId] === entry) {
                    if (previous == null) entries.remove(sessionId) else entries[sessionId] = previous
                }
            }
            "Error: failed to play '$filePath': ${error.message}"
        }
    }

    fun pause(sessionId: String): String = PlaybackThread.call {
        val entry = entries[sessionId] ?: return@call absent(sessionId)
        if (entry.phase != Phase.PLAYING) return@call "Error: session '$sessionId' is not playing (state=${entry.phase})"
        try {
            val player = requireNotNull(entry.player)
            player.pause()
            if (entry.phase == Phase.STOPPED) return@call "Paused session '$sessionId' at N/A"
            entry.phase = Phase.PAUSED
            "Paused session '$sessionId' at ${clock(player.currentPosition)}"
        } catch (error: Exception) { "Error: ${error.message}" }
    }

    fun resume(sessionId: String): String = PlaybackThread.call {
        val entry = entries[sessionId] ?: return@call absent(sessionId)
        if (entry.phase != Phase.PAUSED) return@call "Error: session '$sessionId' is not paused (state=${entry.phase})"
        try {
            val player = requireNotNull(entry.player)
            entry.phase = Phase.PLAYING
            try { player.start() } catch (error: Exception) {
                if (entry.phase == Phase.PLAYING) entry.phase = Phase.PAUSED
                throw error
            }
            if (entry.phase == Phase.STOPPED) return@call entry.failure?.let { "Error: $it" }
                ?: "Resumed session '$sessionId' from N/A"
            "Resumed session '$sessionId' from ${clock(player.currentPosition)}"
        } catch (error: Exception) { "Error: ${error.message}" }
    }

    fun seek(sessionId: String, positionMs: Int): String = PlaybackThread.call {
        val entry = entries[sessionId] ?: return@call absent(sessionId)
        if (entry.phase == Phase.STOPPED) return@call "Error: session '$sessionId' is STOPPED – cannot seek"
        try {
            requireNotNull(entry.player).seekTo(positionMs)
            "Seeked session '$sessionId' to ${clock(positionMs)}"
        } catch (error: Exception) { "Error: ${error.message}" }
    }

    fun stop(sessionId: String): String = PlaybackThread.call {
        val entry = entries[sessionId] ?: return@call absent(sessionId)
        val failure = retire(entry, stop = true)
        if (failure != null) releaseFailure(sessionId, failure)
        else { entries.remove(sessionId); "Stopped and released session '$sessionId'" }
    }

    fun status(sessionId: String): String = PlaybackThread.call {
        val entry = entries[sessionId] ?: return@call absent(sessionId)
        val prefix = "Session '$sessionId': state=${entry.phase}, file=${entry.path}"
        if (entry.phase == Phase.STOPPED) return@call "$prefix, type=audio, position=N/A, duration=N/A"
        try {
            val player = requireNotNull(entry.player)
            "$prefix, type=audio, position=${clock(player.currentPosition)}, duration=${clock(player.duration)}"
        } catch (error: Exception) { "$prefix (player error: ${error.message})" }
    }

    fun listSessions(): String = PlaybackThread.call {
        if (entries.isEmpty()) "No active media sessions."
        else "Active media sessions (${entries.size}):\n" + entries.entries.joinToString("\n") { (id, entry) ->
            "  - $id: state=${entry.phase}, file=${entry.path}, type=audio"
        }
    }

    private fun finished(id: String, entry: Entry, failure: String?) = PlaybackThread.call {
        if (entries[id] === entry) {
            entry.failure = failure
            retire(entry, stop = false)
        }
        Unit
    }

    private fun retire(entry: Entry, stop: Boolean): Exception? {
        val player = entry.player
        if (player != null && stop && entry.phase != Phase.STOPPED) {
            try { player.stop() } catch (_: Exception) { /* Release remains mandatory. */ }
        }
        entry.phase = Phase.STOPPED
        if (player == null) return null
        return try { player.release(); entry.player = null; null }
        catch (error: Exception) { error }
    }

    private fun absent(id: String) = "Error: no session '$id'"
    private fun releaseFailure(id: String, error: Exception) = "Error: failed to release session '$id': ${error.message}"
    private fun clock(milliseconds: Int) = String.format("%d:%02d", milliseconds / 60000, (milliseconds / 1000) % 60)
}
